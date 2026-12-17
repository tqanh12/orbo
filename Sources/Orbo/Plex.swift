import SwiftUI
import SafariServices

// Plex Media Server as an external source (next to Jellyfin / Emby in MediaSources.swift).
// Sign-in uses the plex.tv PIN flow (no password typed into Orbo); every server on the account is added.
// Plays the original file (no transcoding), like Jellyfin / Emby.

enum PX {
    static let product = "Orbo"
    /// Connection that answered last, per server id (the saved url is the first pick; alts are retried when it fails).
    static var live: [String: String] = [:]

    static func headers(_ token: String?) -> [String: String] {
        var h = ["X-Plex-Client-Identifier": JF.deviceID, "X-Plex-Product": product, "X-Plex-Version": "1.0",
                 "X-Plex-Platform": "iOS", "X-Plex-Device": "iPhone", "X-Plex-Device-Name": "Orbo",
                 "Accept": "application/json"]
        if let t = token, !t.isEmpty { h["X-Plex-Token"] = t }
        return h
    }

    static func call(_ url: String, token: String?, method: String = "GET", timeout: TimeInterval = 20) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.timeoutInterval = timeout
        for (k, v) in headers(token) { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw URLError(.userAuthenticationRequired) }
        return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
    }

    // MARK: sign-in (PIN)

    struct Pin { var id: Int; var code: String }

    static func newPin() async throws -> Pin {
        let j = try await call("https://plex.tv/api/v2/pins?strong=true", token: nil, method: "POST")
        guard let id = j["id"] as? Int, let code = j["code"] as? String else { throw URLError(.cannotParseResponse) }
        return Pin(id: id, code: code)
    }

    static func authURL(_ p: Pin) -> URL? {
        var c = URLComponents()
        c.queryItems = [URLQueryItem(name: "clientID", value: JF.deviceID), URLQueryItem(name: "code", value: p.code),
                        URLQueryItem(name: "context[device][product]", value: product)]
        return URL(string: "https://app.plex.tv/auth#" + (c.url?.absoluteString ?? ""))
    }

    /// Polls every 2 s for up to 5 minutes; returns the account token once the user approved on plex.tv.
    /// `closed` = the Plex page was closed: one last check, then give up.
    static func waitToken(_ p: Pin, closed: @escaping () -> Bool) async throws -> String {
        for _ in 0..<150 {
            try Task.checkCancellation()
            let wasClosed = closed()
            if let j = try? await call("https://plex.tv/api/v2/pins/\(p.id)", token: nil),
               let t = j["authToken"] as? String, !t.isEmpty { return t }
            if wasClosed { throw CancellationError() }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        throw URLError(.timedOut)
    }

    /// Every server of the account (owned and shared) that answers from this device.
    static func servers(account: String) async throws -> [ExtServer] {
        guard let u = URL(string: "https://plex.tv/api/v2/resources?includeHttps=1&includeRelay=1") else { return [] }
        var r = URLRequest(url: u)
        r.timeoutInterval = 20
        for (k, v) in headers(account) { r.setValue(v, forHTTPHeaderField: k) }
        let (d, _) = try await URLSession.shared.data(for: r)
        let arr = (try? JSONSerialization.jsonObject(with: d) as? [[String: Any]]) ?? []
        var out: [ExtServer] = []
        for res in arr where (res["provides"] as? String ?? "").contains("server") {
            let tok = res["accessToken"] as? String ?? account
            let conns = (res["connections"] as? [[String: Any]]) ?? []
            // local first, then remote, relay last
            let ranked = conns.sorted { rank($0) < rank($1) }.compactMap { $0["uri"] as? String }
            guard let best = await probe(ranked, token: tok) else { continue }
            var s = ExtServer(kind: "plex", name: res["name"] as? String ?? "Plex", url: best, userID: res["clientIdentifier"] as? String ?? "")
            s.alts = ranked
            Keychain.set(tok, "ext_" + s.id)
            out.append(s)
        }
        return out
    }

    private static func rank(_ c: [String: Any]) -> Int {
        if c["relay"] as? Bool == true { return 2 }
        return c["local"] as? Bool == true ? 0 : 1
    }

    /// Tries all connections at once; the best-ranked one that answers /identity within 5 s wins.
    static func probe(_ uris: [String], token: String) async -> String? {
        let ok = await withTaskGroup(of: (Int, Bool).self) { g -> Set<Int> in
            for (i, u) in uris.enumerated() {
                g.addTask { (i, (try? await PX.call(u + "/identity", token: token, timeout: 5)) != nil) }
            }
            var s = Set<Int>()
            for await (i, good) in g where good { s.insert(i) }
            return s
        }
        return ok.min().map { uris[$0] }
    }

    // MARK: items

    static func item(_ j: [String: Any]) -> JFItem {
        var it = JFItem()
        it.id = j["ratingKey"] as? String ?? (j["key"] as? String ?? "")
        it.name = j["title"] as? String ?? ""
        switch j["type"] as? String {
        case "movie": it.type = "Movie"
        case "episode": it.type = "Episode"
        case "show": it.type = "Series"
        case "season": it.type = "Season"
        case "clip": it.type = "Video"
        default: it.type = "Folder"
        }
        it.overview = j["summary"] as? String ?? ""
        it.year = j["year"] as? Int
        if let ms = j["duration"] as? Int { it.minutes = ms / 60_000 }
        it.index = j["index"] as? Int
        it.parentIndex = j["parentIndex"] as? Int
        it.played = (j["viewCount"] as? Int ?? 0) > 0
        if let o = j["viewOffset"] as? Int { it.resumeSec = Double(o) / 1000 }
        it.thumb = j["thumb"] as? String ?? j["grandparentThumb"] as? String
        it.hasImage = it.thumb != nil
        if let media = (j["Media"] as? [[String: Any]])?.first, let part = (media["Part"] as? [[String: Any]])?.first {
            it.partKey = part["key"] as? String
            it.container = part["container"] as? String ?? media["container"] as? String ?? "mkv"
            for st in (part["Stream"] as? [[String: Any]]) ?? [] {
                // sidecar subtitle files only (embedded ones are read by the player itself)
                guard st["streamType"] as? Int == 3, let key = st["key"] as? String,
                      ["srt", "vtt"].contains((st["codec"] as? String ?? "").lowercased()) else { continue }
                let lang = st["languageCode"] as? String ?? "und"
                it.subs.append(JFSub(index: st["id"] as? Int ?? it.subs.count, lang: lang, title: st["displayTitle"] as? String ?? lang, key: key))
            }
        }
        return it
    }
}

extension ExtServer {
    /// GET on the Plex server; when the saved connection fails, the other connections are probed once and the winner remembered.
    func plex(_ path: String) async throws -> [String: Any] {
        let mc: [String: Any]
        do {
            mc = try await PX.call(base + path, token: token)
        } catch let e as URLError where e.code != .userAuthenticationRequired {
            guard let alt = await PX.probe(alts ?? [url], token: token), alt != base else { throw e }
            PX.live[id] = alt
            mc = try await PX.call(alt + path, token: token)
        }
        return mc["MediaContainer"] as? [String: Any] ?? [:]
    }

    func plexItems(_ path: String) async throws -> [JFItem] {
        ((try await plex(path))["Metadata"] as? [[String: Any]] ?? []).map(PX.item)
    }

    func plexViews() async throws -> [JFItem] {
        let dirs = (try await plex("/library/sections"))["Directory"] as? [[String: Any]] ?? []
        return dirs.filter { ["movie", "show"].contains($0["type"] as? String ?? "") }.map { d in
            var it = JFItem()
            it.id = "section:" + (d["key"] as? String ?? "")
            it.name = d["title"] as? String ?? ""
            it.type = "Folder"
            return it
        }
    }

    func plexChildren(_ it: JFItem) async throws -> [JFItem] {
        if it.id.hasPrefix("section:") { return try await plexItems("/library/sections/\(it.id.dropFirst(8))/all?sort=titleSort") }
        if it.type == "Series" { return try await plexItems("/library/metadata/\(it.id)/allLeaves") }
        return try await plexItems("/library/metadata/\(it.id)/children")
    }

    func plexImage(_ thumb: String) -> URL? {
        var c = URLComponents(string: base + "/photo/:/transcode")
        c?.queryItems = [URLQueryItem(name: "width", value: "240"), URLQueryItem(name: "height", value: "360"), URLQueryItem(name: "minSize", value: "1"),
                         URLQueryItem(name: "upscale", value: "1"), URLQueryItem(name: "url", value: thumb), URLQueryItem(name: "X-Plex-Token", value: token)]
        return c?.url
    }

    /// Lists carry no subtitle streams: the item is read again (one request) to get its sidecar subtitles.
    func plexRequest(for it: JFItem, title: String) async -> PlayRequest? {
        var full = it
        if let j = try? await plex("/library/metadata/\(it.id)"), let m = (j["Metadata"] as? [[String: Any]])?.first { full = PX.item(m) }
        guard let key = full.partKey ?? it.partKey, let u = URL(string: base + key + "?X-Plex-Token=" + token) else { return nil }
        let mid = "ext:plex:\(id):\(it.id)"
        var meta = Meta(id: mid, type: "movie", name: title, poster: full.thumb.flatMap { plexImage($0)?.absoluteString })
        meta.background = meta.poster
        let subs: [SubItem] = full.subs.map { s in
            var si = SubItem(id: "\(it.id)-\(s.index)", url: base + (s.key ?? "") + "?X-Plex-Token=" + token, lang: s.lang, addon: name)
            si.stream = false
            return si
        }
        return PlayRequest(meta: meta, videoID: mid, title: title, url: u, start: 0, extraSubs: subs, offline: true)
    }
}

/// Runs the plex.tv sign-in: opens the Plex page in an in-app Safari sheet, waits for approval, returns the servers found.
@MainActor
enum PlexLogin {
    static func run() async throws -> [ExtServer] {
        let pin = try await PX.newPin()
        guard let url = PX.authURL(pin) else { throw URLError(.badURL) }
        let sf = SFSafariViewController(url: url)
        let d = Watch()
        sf.delegate = d
        ExtPickers.present(sf)
        let token: String
        do {
            token = try await PX.waitToken(pin) { d.closed }
        } catch {
            if !d.closed { sf.dismiss(animated: true) }
            throw error
        }
        if !d.closed { sf.dismiss(animated: true) }
        return try await PX.servers(account: token)
    }

    private final class Watch: NSObject, SFSafariViewControllerDelegate {
        var closed = false
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { closed = true }
    }
}
