import Foundation

/// Trakt / Simkl -> Orbo: what was watched or paused in OTHER apps linked to the same Trakt/Simkl account shows up in this profile's
/// history and "Continue watching". Few requests: one "last activities" call per service (at most every 15 min); the playback
/// list / new history are fetched only when that call says something changed. See docs/APP_SPEC.md 8.3.
struct TrackerRemote {
    var videoID: String     // tt123 or tt123:1:2
    var imdb: String
    var type: String        // movie | series
    var name: String
    var at: Double          // ms
    var progress: Double    // 0...1
    var runtime: Double     // seconds, 0 = unknown
    var completed: Bool
}

@MainActor
extension Trackers {
    static let pullEvery: Double = 15 * 60
    private static func pk(_ s: String, _ pid: UUID, _ f: String) -> String { "trkPull.\(s).\(pid.uuidString).\(f)" }
    private static let isoF: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let isoP = ISO8601DateFormatter()
    static func ms(_ s: Any?) -> Double? {
        guard let s = s as? String else { return nil }
        return (isoF.date(from: s) ?? isoP.date(from: s)).map { $0.timeIntervalSince1970 * 1000 }
    }
    private static func obj(_ d: Data) -> Any? { try? JSONSerialization.jsonObject(with: d) }
    private static func dict(_ x: Any?) -> [String: Any] { x as? [String: Any] ?? [:] }
    private static func imdbOf(_ x: Any?) -> String? {
        guard let v = dict(dict(x)["ids"])["imdb"] as? String, v.hasPrefix("tt") else { return nil }
        return v
    }

    /// Titles pulled from a service are never pushed back as "watched" (would double the plays).
    static func markPushed(_ videoIDs: [String], _ pid: UUID) {
        let key = "trkDone.\(pid.uuidString)"
        var done = UserDefaults.standard.stringArray(forKey: key) ?? []
        done.append(contentsOf: videoIDs.filter { !done.contains($0) })
        UserDefaults.standard.set(Array(done.suffix(1500)), forKey: key)
    }

    /// nil = not linked / throttled / failed (nothing changes locally).
    static func pull(_ svc: String, _ p: Profile, force: Bool = false) async -> [TrackerRemote]? {
        guard isLinked(svc, p.id), !needsReauth(svc, p.id) else { return nil }
        let atKey = pk(svc, p.id, "at")
        let now = Date().timeIntervalSince1970
        if !force, now - UserDefaults.standard.double(forKey: atKey) < pullEvery { return nil }
        UserDefaults.standard.set(now, forKey: atKey)
        switch svc {
        case "trakt": return await pullTrakt(p)
        case "simkl": return await pullSimkl(p)
        default: return nil
        }
    }

    // MARK: Trakt
    private static func traktGet(_ path: String, _ p: Profile, cid: String) async -> Data? {
        guard var tok = token("trakt", p.id) else { return nil }
        for attempt in 0..<2 {
            var r = URLRequest(url: URL(string: "https://api.trakt.tv" + path)!); r.timeoutInterval = 30
            for (a, b) in ["Content-Type": "application/json", "trakt-api-version": "2", "trakt-api-key": cid, "Authorization": "Bearer \(tok)"] { r.setValue(b, forHTTPHeaderField: a) }
            guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return nil }
            let st = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if st == 401 || st == 403 {
                if attempt == 0, let n = await refreshTrakt(p.id, cid: cid) { tok = n; continue }
                UserDefaults.standard.set(true, forKey: "trk.trakt.\(p.id.uuidString).reauth"); return nil
            }
            return st == 200 ? d : nil
        }
        return nil
    }

    private static func pullTrakt(_ p: Profile) async -> [TrackerRemote]? {
        guard let cid = await clientID("trakt", profile: p), let ad = await traktGet("/sync/last_activities", p, cid: cid) else { return nil }
        let a = dict(obj(ad)), mv = dict(a["movies"]), ep = dict(a["episodes"])
        let paused = "\(mv["paused_at"] ?? "")|\(ep["paused_at"] ?? "")"
        let watched = "\(mv["watched_at"] ?? "")|\(ep["watched_at"] ?? "")"
        let d = UserDefaults.standard
        var out: [TrackerRemote] = []
        if paused != d.string(forKey: pk("trakt", p.id, "paused")) {
            guard let pd = await traktGet("/sync/playback?extended=full", p, cid: cid) else { return nil }
            for x in (obj(pd) as? [[String: Any]]) ?? [] {
                guard let at = ms(x["paused_at"]) else { continue }
                let prog = min(1, max(0, (x["progress"] as? Double ?? 0) / 100))
                if let r = traktItem(x, at: at, progress: prog, completed: false) { out.append(r) }
            }
            d.set(paused, forKey: pk("trakt", p.id, "paused"))
        }
        if watched != d.string(forKey: pk("trakt", p.id, "watched")) {
            let since = d.string(forKey: pk("trakt", p.id, "since")) ?? isoP.string(from: Date().addingTimeInterval(-14 * 86400))
            let q = since.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? since
            guard let hd = await traktGet("/sync/history?start_at=\(q)&limit=100", p, cid: cid) else { return out }
            var newest = since
            for x in (obj(hd) as? [[String: Any]]) ?? [] {
                guard let s = x["watched_at"] as? String, let at = ms(s) else { continue }
                if (ms(newest) ?? 0) < at { newest = s }
                if let r = traktItem(x, at: at, progress: 1, completed: true) { out.append(r) }
            }
            d.set(newest, forKey: pk("trakt", p.id, "since"))
            d.set(watched, forKey: pk("trakt", p.id, "watched"))
        }
        return out
    }

    private static func traktItem(_ x: [String: Any], at: Double, progress: Double, completed: Bool) -> TrackerRemote? {
        if x["type"] as? String == "movie" {
            let m = dict(x["movie"])
            guard let id = imdbOf(m) else { return nil }
            return TrackerRemote(videoID: id, imdb: id, type: "movie", name: m["title"] as? String ?? "", at: at, progress: progress,
                                 runtime: Double(m["runtime"] as? Int ?? 0) * 60, completed: completed)
        }
        let e = dict(x["episode"]), s = dict(x["show"])
        guard let id = imdbOf(s), let sn = e["season"] as? Int, let n = e["number"] as? Int else { return nil }
        return TrackerRemote(videoID: "\(id):\(sn):\(n)", imdb: id, type: "series", name: s["title"] as? String ?? "", at: at, progress: progress,
                             runtime: Double(e["runtime"] as? Int ?? 0) * 60, completed: completed)
    }

    // MARK: Simkl
    private static func simklCall(_ path: String, _ p: Profile, cid: String, method: String = "GET") async -> Data? {
        guard let tok = token("simkl", p.id) else { return nil }
        let qs = "client_id=\(cid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? cid)&app-name=orbo&app-version=1.0"
        var r = URLRequest(url: URL(string: "https://api.simkl.com" + path + (path.contains("?") ? "&" : "?") + qs)!); r.timeoutInterval = 30; r.httpMethod = method
        for (a, b) in ["User-Agent": "orbo/1.0", "Authorization": "Bearer \(tok)", "simkl-api-key": cid, "Content-Type": "application/json"] { r.setValue(b, forHTTPHeaderField: a) }
        guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return nil }
        let st = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if st == 401 { UserDefaults.standard.set(true, forKey: "trk.simkl.\(p.id.uuidString).reauth"); return nil }   // 401 = the token is bad; 403 is the app / request, not the user's session
        return st == 200 ? d : nil
    }

    private static func pullSimkl(_ p: Profile) async -> [TrackerRemote]? {
        guard let cid = await clientID("simkl", profile: p), let ad = await simklCall("/sync/activities", p, cid: cid, method: "POST") else { return nil }
        let a = dict(obj(ad))
        guard let all = a["all"] as? String else { return nil }
        let d = UserDefaults.standard
        let prevAll = d.string(forKey: pk("simkl", p.id, "all"))
        if prevAll == all { return [] }
        let buckets = ["movies", "tv_shows", "anime"].map { dict(a[$0]) }
        let playback = buckets.map { "\($0["playback"] ?? "")" }.joined(separator: "|")
        let lists = buckets.map { "\($0["all"] ?? "")" }.joined(separator: "|")
        var out: [TrackerRemote] = []
        if playback != d.string(forKey: pk("simkl", p.id, "playback")) {
            guard let pd = await simklCall("/sync/playback", p, cid: cid) else { return nil }
            for x in (obj(pd) as? [[String: Any]]) ?? [] {
                guard let at = ms(x["paused_at"]) else { continue }
                let prog = min(1, max(0, (x["progress"] as? Double ?? 0) / 100))
                if x["type"] as? String == "movie" {
                    let m = dict(x["movie"]); guard let id = imdbOf(m) else { continue }
                    out.append(TrackerRemote(videoID: id, imdb: id, type: "movie", name: m["title"] as? String ?? "", at: at, progress: prog, runtime: 0, completed: false))
                } else {
                    let e = dict(x["episode"]), s = dict(x["show"] ?? x["anime"])
                    guard let id = imdbOf(s), let sn = e["season"] as? Int, let n = e["number"] as? Int else { continue }
                    out.append(TrackerRemote(videoID: "\(id):\(sn):\(n)", imdb: id, type: "series", name: s["title"] as? String ?? "", at: at, progress: prog, runtime: 0, completed: false))
                }
            }
            d.set(playback, forKey: pk("simkl", p.id, "playback"))
        }
        if lists != d.string(forKey: pk("simkl", p.id, "lists")) {
            let from = prevAll ?? isoP.string(from: Date().addingTimeInterval(-14 * 86400))
            let since = ms(from) ?? 0
            let q = from.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? from
            for kind in ["movies", "shows", "anime"] {
                let extra = kind == "movies" ? "" : "&extended=full&episode_watched_at=yes"
                guard let hd = await simklCall("/sync/all-items/\(kind)?date_from=\(q)\(extra)", p, cid: cid) else { return out }
                for x in (dict(obj(hd))[kind] as? [[String: Any]]) ?? [] {
                    if kind == "movies" {
                        let m = dict(x["movie"])
                        guard x["status"] as? String == "completed", let id = imdbOf(m), let at = ms(x["last_watched_at"]), at > since else { continue }
                        out.append(TrackerRemote(videoID: id, imdb: id, type: "movie", name: m["title"] as? String ?? "", at: at, progress: 1, runtime: 0, completed: true))
                        continue
                    }
                    let s = dict(x["show"] ?? x["anime"])
                    guard let id = imdbOf(s) else { continue }
                    for season in (x["seasons"] as? [[String: Any]]) ?? [] {
                        guard let sn = season["number"] as? Int else { continue }
                        for e in (season["episodes"] as? [[String: Any]]) ?? [] {
                            guard let n = e["number"] as? Int, let at = ms(e["watched_at"]), at > since else { continue }
                            out.append(TrackerRemote(videoID: "\(id):\(sn):\(n)", imdb: id, type: "series", name: s["title"] as? String ?? "", at: at, progress: 1, runtime: 0, completed: true))
                        }
                    }
                }
            }
            d.set(lists, forKey: pk("simkl", p.id, "lists"))
        }
        d.set(all, forKey: pk("simkl", p.id, "all"))
        return out
    }

    /// "45 min", "1h 30min", "PT45M"-ish strings -> seconds.
    static func runtimeSeconds(_ s: String?) -> Double {
        guard let s = s?.lowercased() else { return 0 }
        let nums = s.split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
        guard let first = nums.first else { return 0 }
        if s.contains("h"), nums.count >= 2 { return (first * 60 + nums[1]) * 60 }
        if s.contains("h") && !s.contains("m") { return first * 3600 }
        return first * 60
    }
}
