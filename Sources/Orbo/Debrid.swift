import Foundation

/// Debrid services (TorBox, Real-Debrid, AllDebrid, Premiumize): turn the torrent (infoHash) streams that addons return into plain HTTP links.
/// Keys live in the Keychain and are shared by every profile of the device. Logic is identical on iOS and Android (docs/APP_SPEC.md, "Debrid").
enum Debrid {
    /// Placeholder link of a debrid stream: orbo-debrid://<torbox|rd|ad|pm>/<infoHash>. It becomes a real https link only when played (resolve).
    static let scheme = "orbo-debrid"
    static var torboxKey: String { Keychain.get("debrid.torbox") ?? "" }
    static var rdKey: String { Keychain.get("debrid.rd") ?? "" }
    static var adKey: String { Keychain.get("debrid.ad") ?? "" }
    static var pmKey: String { Keychain.get("debrid.pm") ?? "" }
    static var enabled: Bool { !torboxKey.isEmpty || !rdKey.isEmpty || !adKey.isEmpty || !pmKey.isEmpty }
    /// Every supported service: (id, Keychain slot, display name). Same ids on Android and in profiles.data.debridKeys.
    static let services: [(id: String, slot: String, name: String)] = [("torbox", "debrid.torbox", "TorBox"), ("rd", "debrid.rd", "Real-Debrid"),
                                                                        ("ad", "debrid.ad", "AllDebrid"), ("pm", "debrid.pm", "Premiumize")]
    /// Current profile's "Only debrid links" toggle (StreamPrefs.onlyDebrid), kept in step by AppState.
    static var onlyDebrid = false

    private static let tb = "https://api.torbox.app/v1/api"
    private static let rd = "https://api.real-debrid.com/rest/1.0"
    private static let ad = "https://api.alldebrid.com"
    private static let pm = "https://www.premiumize.me/api"
    private static let videoExt: Set<String> = ["mkv", "mp4", "avi", "m4v", "mov", "ts", "webm", "wmv", "mpg", "mpeg"]
    private static var resolved: [String: (URL, Date)] = [:]
    private static let resolvedLock = NSLock()

    // MARK: HTTP

    private static func call(_ method: String, _ url: String, key: String, form: [String: String]? = nil, timeout: TimeInterval = 20) async -> (Int, Any?)? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u)
        r.httpMethod = method; r.timeoutInterval = timeout; r.cachePolicy = .reloadIgnoringLocalCacheData
        if !key.isEmpty { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }   // Premiumize takes its key as ?apikey= instead
        if let f = form {
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var cs = CharacterSet.alphanumerics; cs.insert(charactersIn: "-._~")
            r.httpBody = f.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: cs) ?? "")" }.joined(separator: "&").data(using: .utf8)
        }
        guard let (d, resp) = try? await URLSession.shared.data(for: r) else { return nil }
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, try? JSONSerialization.jsonObject(with: d))
    }

    // MARK: connection test (Settings)

    /// A short line for the Settings screen: the account's plan / user name, or nil when the key is rejected.
    static func test(service: String, key: String) async -> String? {
        if service == "ad" {
            guard let (c, j) = await call("GET", ad + "/v4/user", key: key), c == 200, let o = (j as? [String: Any])?["data"] as? [String: Any],
                  let u = o["user"] as? [String: Any] else { return nil }
            let name = (u["username"] as? String) ?? "AllDebrid"
            return (u["isPremium"] as? Bool) == true ? name + " · premium" : name + " · free"
        }
        if service == "pm" {
            guard let (c, j) = await call("GET", pm + "/account/info?apikey=" + q(key), key: ""), c == 200, let o = j as? [String: Any],
                  (o["status"] as? String) == "success" else { return nil }
            let until = (o["premium_until"] as? Double).map { Date(timeIntervalSince1970: $0) }
            return "Premiumize" + (until.map { $0 > Date() ? " · premium" : " · free" } ?? "")
        }
        if service == "torbox" {
            guard let (c, j) = await call("GET", tb + "/user/me", key: key), c == 200, let o = (j as? [String: Any])?["data"] as? [String: Any] else { return nil }
            return (o["email"] as? String) ?? "TorBox"
        }
        guard let (c, j) = await call("GET", rd + "/user", key: key), c == 200, let o = j as? [String: Any] else { return nil }
        let name = (o["username"] as? String) ?? "Real-Debrid"
        return (o["type"] as? String) == "premium" ? name + " · premium" : name + " · free"
    }

    // MARK: stream list

    /// Adds playable debrid entries for the torrent streams of a title. TorBox: only hashes it already has cached (one request for all hashes).
    /// Real-Debrid / AllDebrid have no cache check any more: their top candidates are offered and tried when played. Premiumize is checked like TorBox.
    /// Torrent items stay hidden themselves.
    static func expand(_ items: [StreamItem]) async -> [StreamItem] {
        guard enabled else { return items }
        var seen = Set<String>()
        var cands: [StreamItem] = []
        for t in items.filter({ $0.url == nil && !($0.infoHash ?? "").isEmpty }).sorted(by: { $0.score > $1.score }) {
            let h = t.infoHash!.lowercased()
            if seen.insert(h).inserted { cands.append(t) }
            if cands.count >= 16 { break }
        }
        var out = items
        // Usenet (Stremio `nzbUrl` streams): TorBox downloads the NZB for the user; no free cache check exists, so they are tried when played.
        if !torboxKey.isEmpty {
            var nseen = Set<String>(), added = 0
            for t in items where t.url == nil && (t.infoHash ?? "").isEmpty && !(t.nzbUrl ?? "").isEmpty {
                guard added < 8, let nz = t.nzbUrl, nseen.insert(nz).inserted,
                      let b64 = nz.data(using: .utf8)?.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: ""),
                      let u = URL(string: "\(scheme)://tbnzb/\(b64)") else { continue }
                var n = t; n.url = u; n.name = "📰 TorBox Usenet · " + t.name
                out.append(n); added += 1
            }
        }
        guard !cands.isEmpty else { return out }
        let hashes = cands.map { $0.infoHash!.lowercased() }
        // the cache checks of TorBox and Premiumize run at the same time (one request each for all hashes)
        async let tbC = torboxCached(hashes)
        async let pmC = premiumizeCached(hashes)
        let (tbCached, pmCached) = await (tbC, pmC)
        // services with no cache check (Real-Debrid, AllDebrid): their top candidates are offered and tried when played
        let hasCacheCheck = !torboxKey.isEmpty || !pmKey.isEmpty
        var left: [String: Int] = [:]
        if !rdKey.isEmpty { left["rd"] = hasCacheCheck ? 3 : 5 }
        if !adKey.isEmpty { left["ad"] = hasCacheCheck || !rdKey.isEmpty ? 3 : 5 }
        for c in cands {
            let h = c.infoHash!.lowercased()
            var svcs: [String] = []
            if tbCached.contains(h) { svcs.append("torbox") }
            if pmCached.contains(h) { svcs.append("pm") }
            if svcs.isEmpty { for s in ["rd", "ad"] where (left[s] ?? 0) > 0 { svcs.append(s); left[s]! -= 1 } }
            for s in svcs {
                guard let u = URL(string: "\(scheme)://\(s)/\(h)") else { continue }
                var n = c
                n.url = u
                n.name = label(s) + " · " + c.name
                out.append(n)
            }
        }
        return out
    }

    /// ⚡ = the service already has the file (instant). RD / AD have no cache check any more.
    static func label(_ s: String) -> String {
        switch s { case "torbox": return "⚡ TorBox"; case "pm": return "⚡ Premiumize"; case "ad": return "AD"; default: return "RD" }
    }

    private static func q(_ s: String) -> String {
        var cs = CharacterSet.alphanumerics; cs.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: cs) ?? s
    }

    private static func premiumizeCached(_ hashes: [String]) async -> Set<String> {
        guard !pmKey.isEmpty else { return [] }
        let items = hashes.map { "items[]=" + $0 }.joined(separator: "&")
        guard let (c, j) = await call("GET", pm + "/cache/check?apikey=\(q(pmKey))&" + items, key: ""), c == 200,
              let flags = (j as? [String: Any])?["response"] as? [Bool] else { return [] }
        return Set(zip(hashes, flags).filter { $0.1 }.map { $0.0 })
    }

    private static func torboxCached(_ hashes: [String]) async -> Set<String> {
        guard !torboxKey.isEmpty else { return [] }
        guard let (c, j) = await call("GET", tb + "/torrents/checkcached?format=list&hash=" + hashes.joined(separator: ","), key: torboxKey), c == 200,
              let data = (j as? [String: Any])?["data"] else { return [] }
        if let a = data as? [String] { return Set(a.map { $0.lowercased() }) }
        if let a = data as? [[String: Any]] { return Set(a.compactMap { ($0["hash"] as? String)?.lowercased() }) }
        if let o = data as? [String: Any] { return Set(o.keys.map { $0.lowercased() }) }
        return []
    }

    // MARK: play time

    /// Placeholder -> real https link (nil when the service does not have the file / the key is wrong). videoID picks the episode inside a pack.
    static func resolve(_ url: URL, videoID: String) async -> URL? {
        guard url.scheme == scheme, let svc = url.host, let hash = url.path.split(separator: "/").first.map(String.init) else { return nil }
        let ck = "\(svc)|\(hash)|\(videoID)"
        if let u = cachedLink(ck) { return u }
        let found: URL?
        switch svc {
        case "torbox": found = await torboxLink(hash, videoID)
        case "tbnzb": found = await torboxNzbLink(hash, videoID)
        case "ad": found = await adLink(hash, videoID)
        case "pm": found = await pmLink(hash, videoID)
        default: found = await rdLink(hash, videoID)
        }
        if let f = found { remember(ck, f) }
        return found
    }

    // synchronous helpers: the lock is never held across an await
    private static func cachedLink(_ ck: String) -> URL? {
        resolvedLock.lock(); defer { resolvedLock.unlock() }
        guard let (u, t) = resolved[ck], Date().timeIntervalSince(t) < 3 * 3600 else { return nil }
        return u
    }
    /// The most recently resolved debrid link that is still valid (sample file for the speed test, APP_SPEC 6.14), nil if none.
    static func latestResolved() -> URL? {
        resolvedLock.lock(); defer { resolvedLock.unlock() }
        return resolved.values.filter { Date().timeIntervalSince($0.1) < 3 * 3600 }.max { $0.1 < $1.1 }?.0
    }
    private static func remember(_ ck: String, _ u: URL) {
        resolvedLock.lock(); defer { resolvedLock.unlock() }
        resolved = resolved.filter { Date().timeIntervalSince($0.value.1) < 3 * 3600 }   // expired links are dropped (long sessions)
        resolved[ck] = (u, Date())
    }

    private struct File { var id: Int; var name: String; var size: Int64 }

    /// The video to play: for a series id (tt123:1:2) the file named S01E02 / 1x02, else the biggest video of the torrent.
    private static func pick(_ files: [File], videoID: String) -> File? {
        let vids = files.filter { videoExt.contains(($0.name as NSString).pathExtension.lowercased()) }
        let pool = vids.isEmpty ? files : vids
        let p = videoID.split(separator: ":")
        if p.count >= 3, let s = Int(p[p.count - 2]), let e = Int(p[p.count - 1]) {
            let pats = ["s0*\(s)[ ._-]*e0*\(e)(?!\\d)", "(?<!\\d)\(s)x0*\(e)(?!\\d)"]
            let hit = pool.filter { f in pats.contains { f.name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } }
            if let m = hit.max(by: { $0.size < $1.size }) { return m }
            return pool.count == 1 ? pool[0] : nil
        }
        return pool.max { $0.size < $1.size }
    }

    private static func torboxLink(_ hash: String, _ videoID: String) async -> URL? {
        let key = torboxKey
        guard !key.isEmpty,
              let (c1, j1) = await call("POST", tb + "/torrents/createtorrent", key: key, form: ["magnet": "magnet:?xt=urn:btih:" + hash, "seed": "3"], timeout: 30),
              (200..<300).contains(c1), let d1 = (j1 as? [String: Any])?["data"] as? [String: Any],
              let tid = (d1["torrent_id"] as? Int) ?? (d1["torrent_id"] as? String).flatMap({ Int($0) }) else { return nil }
        guard let (c2, j2) = await call("GET", tb + "/torrents/mylist?bypass_cache=true&id=\(tid)", key: key), c2 == 200,
              let d2 = (j2 as? [String: Any])?["data"] as? [String: Any], let raw = d2["files"] as? [[String: Any]] else { return nil }
        let files = raw.compactMap { f -> File? in
            guard let id = f["id"] as? Int else { return nil }
            return File(id: id, name: (f["name"] as? String) ?? (f["short_name"] as? String) ?? "", size: (f["size"] as? Int64) ?? Int64((f["size"] as? Int) ?? 0))
        }
        guard let f = pick(files, videoID: videoID),
              let (c3, j3) = await call("GET", tb + "/torrents/requestdl?token=\(key)&torrent_id=\(tid)&file_id=\(f.id)&zip_link=false&redirect=false", key: key),
              c3 == 200, let s = (j3 as? [String: Any])?["data"] as? String else { return nil }
        return URL(string: s)
    }

    /// Usenet via TorBox: send the NZB url (path = base64url of it), wait until TorBox has downloaded it (up to ~90 s), then ask for the file's link.
    private static func torboxNzbLink(_ b64: String, _ videoID: String) async -> URL? {
        let key = torboxKey
        var std = b64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while std.count % 4 != 0 { std += "=" }
        guard !key.isEmpty, let d = Data(base64Encoded: std), let nzb = String(data: d, encoding: .utf8),
              let (c1, j1) = await call("POST", tb + "/usenet/createusenetdownload", key: key, form: ["link": nzb, "post_processing": "-1"], timeout: 30),
              (200..<300).contains(c1), let d1 = (j1 as? [String: Any])?["data"] as? [String: Any],
              let uid = (d1["usenetdownload_id"] as? Int) ?? (d1["usenetdownload_id"] as? String).flatMap({ Int($0) }) else { return nil }
        for _ in 0..<45 {
            guard let (c2, j2) = await call("GET", tb + "/usenet/mylist?bypass_cache=true&id=\(uid)", key: key), c2 == 200,
                  let o = (j2 as? [String: Any])?["data"] as? [String: Any] else { try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
            if (o["download_finished"] as? Bool) == true || (o["download_present"] as? Bool) == true, let raw = o["files"] as? [[String: Any]] {
                let files = raw.compactMap { f -> File? in
                    guard let id = f["id"] as? Int else { return nil }
                    return File(id: id, name: (f["name"] as? String) ?? (f["short_name"] as? String) ?? "", size: (f["size"] as? Int64) ?? Int64((f["size"] as? Int) ?? 0))
                }
                guard let f = pick(files, videoID: videoID),
                      let (c3, j3) = await call("GET", tb + "/usenet/requestdl?token=\(key)&usenet_id=\(uid)&file_id=\(f.id)&zip_link=false&redirect=false", key: key),
                      c3 == 200, let s = (j3 as? [String: Any])?["data"] as? String else { return nil }
                return URL(string: s)
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return nil
    }

    /// AllDebrid: upload the magnet; when it is ready at once (cached) list its files, pick the video and unlock its link.
    /// Not ready within ~12 s = not cached: the magnet is removed again so nothing is left downloading in the account.
    private static func adLink(_ hash: String, _ videoID: String) async -> URL? {
        let key = adKey
        guard !key.isEmpty,
              let (c1, j1) = await call("POST", ad + "/v4/magnet/upload", key: key, form: ["magnets[]": hash], timeout: 30), c1 == 200,
              let m = (((j1 as? [String: Any])?["data"] as? [String: Any])?["magnets"] as? [[String: Any]])?.first,
              let id = (m["id"] as? Int) ?? (m["id"] as? String).flatMap({ Int($0) }) else { return nil }
        func drop() async { _ = await call("POST", ad + "/v4/magnet/delete", key: key, form: ["id": "\(id)"]) }
        var ready = (m["ready"] as? Bool) == true
        for _ in 0..<10 where !ready {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let (c, j) = await call("POST", ad + "/v4.1/magnet/status", key: key, form: ["id": "\(id)"]), c == 200,
                  let d = (j as? [String: Any])?["data"] as? [String: Any] else { continue }
            let mm = (d["magnets"] as? [String: Any]) ?? (d["magnets"] as? [[String: Any]])?.first
            let code = (mm?["statusCode"] as? Int) ?? -1
            if code == 4 { ready = true } else if code >= 5 { break }
        }
        guard ready else { await drop(); return nil }
        guard let (c2, j2) = await call("POST", ad + "/v4/magnet/files", key: key, form: ["id[]": "\(id)"]), c2 == 200,
              let tree = ((((j2 as? [String: Any])?["data"] as? [String: Any])?["magnets"] as? [[String: Any]])?.first)?["files"] as? [[String: Any]] else { return nil }
        var flat: [(name: String, size: Int64, link: String)] = []
        func walk(_ nodes: [[String: Any]], _ prefix: String) {
            for n in nodes {
                let name = prefix + ((n["n"] as? String) ?? "")
                if let kids = n["e"] as? [[String: Any]] { walk(kids, name + "/") }
                else if let l = n["l"] as? String { flat.append((name, (n["s"] as? Int64) ?? Int64((n["s"] as? Int) ?? 0), l)) }
            }
        }
        walk(tree, "")
        guard let f = pick(flat.enumerated().map { File(id: $0.offset, name: $0.element.name, size: $0.element.size) }, videoID: videoID),
              let (c3, j3) = await call("POST", ad + "/v4/link/unlock", key: key, form: ["link": flat[f.id].link]), c3 == 200,
              let s = ((j3 as? [String: Any])?["data"] as? [String: Any])?["link"] as? String, !s.isEmpty else { return nil }
        return URL(string: s)
    }

    /// Premiumize: one call (transfer/directdl) returns every file of a cached torrent with its direct link.
    private static func pmLink(_ hash: String, _ videoID: String) async -> URL? {
        let key = pmKey
        guard !key.isEmpty,
              let (c, j) = await call("POST", pm + "/transfer/directdl?apikey=" + q(key), key: "", form: ["src": "magnet:?xt=urn:btih:" + hash], timeout: 30), c == 200,
              let o = j as? [String: Any], (o["status"] as? String) == "success", let content = o["content"] as? [[String: Any]] else { return nil }
        let files = content.enumerated().map { File(id: $0.offset, name: ($0.element["path"] as? String) ?? "", size: ($0.element["size"] as? Int64) ?? Int64(($0.element["size"] as? Int) ?? 0)) }
        guard let f = pick(files, videoID: videoID), let s = content[f.id]["link"] as? String else { return nil }
        return URL(string: s)
    }

    private static func rdLink(_ hash: String, _ videoID: String) async -> URL? {
        let key = rdKey
        guard !key.isEmpty,
              let (c1, j1) = await call("POST", rd + "/torrents/addMagnet", key: key, form: ["magnet": "magnet:?xt=urn:btih:" + hash]),
              (200..<300).contains(c1), let id = (j1 as? [String: Any])?["id"] as? String else { return nil }
        func info() async -> [String: Any]? {
            guard let (c, j) = await call("GET", rd + "/torrents/info/" + id, key: key), c == 200 else { return nil }
            return j as? [String: Any]
        }
        func drop() async { _ = await call("DELETE", rd + "/torrents/delete/" + id, key: key) }
        guard let i0 = await info(), let raw = i0["files"] as? [[String: Any]] else { await drop(); return nil }
        let files = raw.compactMap { f -> File? in
            guard let fid = f["id"] as? Int else { return nil }
            return File(id: fid, name: (f["path"] as? String) ?? "", size: Int64((f["bytes"] as? Int) ?? 0))
        }
        guard let f = pick(files, videoID: videoID), let (cs, _) = await call("POST", rd + "/torrents/selectFiles/" + id, key: key, form: ["files": "\(f.id)"]), (200..<300).contains(cs) else { await drop(); return nil }
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let i = await info() else { continue }
            if (i["status"] as? String) == "downloaded", let links = i["links"] as? [String], let link = links.first {
                guard let (cu, ju) = await call("POST", rd + "/unrestrict/link", key: key, form: ["link": link]), (200..<300).contains(cu),
                      let s = (ju as? [String: Any])?["download"] as? String else { return nil }
                return URL(string: s)
            }
            if let st = i["status"] as? String, ["magnet_error", "error", "virus", "dead"].contains(st) { break }
        }
        await drop()   // not cached on Real-Debrid: do not leave a pending download in the account
        return nil
    }
}
