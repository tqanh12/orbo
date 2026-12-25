#if DEBUG
import UIKit

// Simulator test (`UITests/RemoteTests.swift`, job "remote-test" of build-tvos.yml): the real app with a made-up account and made-up servers.
// Only in Debug builds, and only when started with ORBO_TEST; the IPA (Release) does not contain it.
//
// ORBO_UI = cine | full, ORBO_SUBS = subtitles picked automatically, ORBO_DUAL = the profile has bilingual subtitles on,
// ORBO_PREF = the profile's subtitle languages ("en,vi"), ORBO_LOOSE = the streams bring a subtitle file of their own ("on": and the profile prefers those),
// ORBO_MKV = every film is an MKV with two subtitle tracks of its own, ORBO_SLOW = slides take that many times longer, ORBO_FILM = address of the test film's folder (UITests/film-server.py),
// ORBO_ROWS = both profiles have an order of Home rows of their own and only the first one has settings; what the app saves is written to /tmp/orbo-profiles.json.

enum TVTest {
    static let env = ProcessInfo.processInfo.environment
    static var on: Bool { env["ORBO_TEST"] != nil }
    static let film = env["ORBO_FILM"] ?? "http://127.0.0.1:8099"

    /// Before anything reads a setting.
    static func setup() {
        guard on else { return }
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        UserDefaults.standard.set(env["ORBO_UI"] ?? "full", forKey: "tvUi")
        URLProtocol.registerClass(TVTestServer.self)
        URLCache.shared.removeAllCachedResponses()
    }

    /// Films first, then series, with both Top 10 rows side by side: the order the app would mix by itself.
    static let rowsA = ["3", "1", "topMovies", "topSeries", "5", "7", "9", "11", "2", "4", "6", "8", "12", "10"]
    static let rowsB = ["topSeries", "topMovies", "12", "8", "6", "4", "2", "11", "9", "7", "5", "3", "1", "10"]

    static func profiles() -> [Profile] {
        var a = Profile(name: "Cane", language: "vi")
        a.createdAt = 1; a.avatar = 1; a.autoSubs = env["ORBO_SUBS"] != nil; a.preferredSubs = (env["ORBO_PREF"] ?? "vi,en").split(separator: ",").map(String.init); a.preferLooseSubs = env["ORBO_LOOSE"] != "off"
        if env["ORBO_DUAL"] != nil { a.prefs["bilingual"] = .b(true) }
        a.addons = [Addon(id: "cinesense", name: "Cinesense", base: Cinesense.base + "/test", catalogs: TVTestServer.catalogs, provides: ["catalog", "meta"], builtin: true),
                    Addon(id: "films", name: "Films", base: "https://films.test", catalogs: [], provides: ["stream", "subtitles"])]
        let now = Date().timeIntervalSince1970 * 1000
        func seen(_ id: String, _ v: String, _ type: String, _ part: Double, _ ago: Double) -> HistItem {
            HistItem(videoID: v, imdb: id, type: type, name: TVTestServer.name(id), poster: "https://img.test/poster/\(id).png", watchedAt: now - ago * 3_600_000, position: 1500 * part, duration: 1500, completed: part > 0.95)
        }
        a.history = [seen("tt1000901", "tt1000901", "movie", 0.4, 1), seen("tt2000902", "tt2000902:2:3", "series", 0.6, 2), seen("tt1000903", "tt1000903", "movie", 0.2, 3)]
        a.watchlist = (1...14).map { let id = String(format: "tt10008%02d", $0); return Saved(id: id, type: "movie", name: TVTestServer.name(id), poster: "https://img.test/poster/\(id).png") }
        a.hidden = [Saved(id: "tt1000701", type: "movie", name: TVTestServer.name("tt1000701"), poster: nil), Saved(id: "tt1000702", type: "movie", name: TVTestServer.name("tt1000702"), poster: nil)]
        var b = Profile(name: "Bi", language: "en"); b.createdAt = 2; b.avatar = 3; b.addons = a.addons
        if env["ORBO_ROWS"] != nil {
            func rows(_ l: [String]) -> [HomeRow] { l.map { HomeRow(key: $0.hasPrefix("top") ? $0 : "cat:cinesense|\(Int($0)! % 2 == 1 ? "movie" : "series")|row\($0)", on: true) } }
            a.history = []; a.homeRows = rows(rowsA); a.rowsCustom = true; a.prefs["mdblistKey"] = .s("key-of-cane"); a.prefs["subSize"] = .n(40)
            b.homeRows = rows(rowsB); b.rowsCustom = true
        }
        guard env["ORBO_PIN"] != nil else { return [a, b] }
        var c = Profile(name: "Kho", language: "vi"); c.createdAt = 3; c.avatar = 4; c.addons = a.addons; c.pin = "1234"
        return [a, b, c]
    }
}

final class TVTestBackend: Backend {
    private var list = TVTest.profiles()
    var isRemote: Bool { true }
    var accessToken: String? { "test" }
    func restore() async -> String? { "test@orbo.test" }
    func signIn(email: String, password: String) async throws -> String { email }
    func signUp(email: String, password: String) async throws -> String? { email }
    func resetPassword(email: String) async throws {}
    func signInWithIdToken(provider: String, idToken: String) async throws -> String { "" }
    func adopt(access: String, refresh: String?) async -> String? { "test@orbo.test" }
    func updatePassword(access: String, newPassword: String) async throws {}
    func signOut() async {}
    func signOut(scope: String) async throws {}
    func rpc(_ fn: String, _ args: [String: Any]) async throws -> Any? { nil }
    func changePassword(_ newPassword: String) async throws {}
    func loadProfiles() async throws -> [Profile] { list }
    func save(_ p: Profile) async throws { if let i = list.firstIndex(where: { $0.id == p.id }) { list[i] = p } else { list.append(p) }
        if TVTest.env["ORBO_ROWS"] != nil, let d = try? JSONEncoder().encode(list) { try? d.write(to: URL(fileURLWithPath: "/tmp/orbo-profiles.json")) }
    }
    func remove(_ id: UUID) async throws { list.removeAll { $0.id == id } }
}

/// Answers every web request of the app itself. The film and the trailers are read by the players from the local film server.
final class TVTestServer: URLProtocol {
    static let catalogs: [CatalogDef] = (1...12).map { CatalogDef(type: $0 % 2 == 1 ? "movie" : "series", id: "row\($0)", name: "Hàng số \($0)", searchable: $0 <= 2, searchOnly: false, requiresExtra: false) }

    /// tt1 = film, tt2 = series, then two digits for the row and two for the place in it.
    static func name(_ id: String) -> String { let d = id.suffix(4); return (id.hasPrefix("tt2") ? "Series " : "Phim ") + d.prefix(2) + "-" + d.suffix(2) }
    private static func item(_ series: Bool, _ row: Int, _ i: Int, _ named: String? = nil) -> [String: Any] {
        let id = String(format: series ? "tt200%02d%02d" : "tt100%02d%02d", row, i)
        return ["id": id, "type": series ? "series" : "movie", "name": named ?? name(id), "poster": "https://img.test/poster/\(id).png"]
    }

    override class func canInit(with r: URLRequest) -> Bool { ["http", "https"].contains(r.url?.scheme ?? "") && r.url?.host != "127.0.0.1" }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let (code, type, data) = Self.answer(url)
        // a little slower than instant, like a real connection
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) { [self] in
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": type])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private static func answer(_ u: URL) -> (Int, String, Data) {
        func json(_ o: Any) -> (Int, String, Data) { (200, "application/json", (try? JSONSerialization.data(withJSONObject: o)) ?? Data()) }
        let host = u.host ?? "", p = u.path.removingPercentEncoding ?? u.path
        let parts = p.split(separator: "/").map(String.init)
        if host == "img.test" || host.hasSuffix("tmdb.org") && !host.hasPrefix("api.") || host == "images.metahub.space" { return (200, "image/png", picture(u)) }
        if host == "api.graphql.imdb.com" { return json(["data": ["title": ["latestTrailer": ["playbackURLs": [["displayName": ["value": "480p"], "videoMimeType": "MP4", "url": TVTest.film + "/trailer.mp4"]]]]]]) }
        if p.hasSuffix("/api/app/top10") {
            func top(_ s: Bool) -> [[String: Any]] { (1...10).map { let x = item(s, 10, $0); return ["imdb": x["id"]!, "type": x["type"]!, "title": x["name"]!, "poster": "/poster-\(x["id"]!).png", "backdrop": "/backdrop-\(x["id"]!).png", "date": "2026-01-01", "age": 12] } }
            return json(["generatedAt": 1, "movie": top(false), "tv": top(true)])
        }
        if p.hasSuffix("/manifest.json") {
            if host == "films.test" { return json(["id": "films", "name": "Films", "resources": ["stream", "subtitles"], "catalogs": []]) }
            return json(["id": "cinesense", "name": "Cinesense", "resources": ["catalog", "meta"], "catalogs": catalogs.map { ["type": $0.type, "id": $0.id, "name": $0.name ?? "", "extra": $0.searchable ? [["name": "search"]] : []] as [String: Any] }])
        }
        if let i = parts.firstIndex(of: "catalog"), i + 2 < parts.count {
            let series = parts[i + 1] == "series", extra = parts.count > i + 3 ? parts[i + 3].replacingOccurrences(of: ".json", with: "") : ""
            if extra.hasPrefix("skip") { return json(["metas": []]) }
            if extra.hasPrefix("search=") { let q = String(extra.dropFirst(7)); return json(["metas": (1...15).map { item(series, 50, $0, "\(q) \(series ? "S" : "P")\($0)") }]) }
            if extra.hasPrefix("genre=") { return json(["metas": (1...20).map { item(series, 60, $0) }]) }
            let row = Int(parts[i + 2].replacingOccurrences(of: ".json", with: "").replacingOccurrences(of: "row", with: "")) ?? 40
            return json(["metas": (1...24).map { item(series, row, $0) }])
        }
        if let i = parts.firstIndex(of: "meta"), i + 2 < parts.count {
            let id = parts[i + 2].replacingOccurrences(of: ".json", with: ""), series = id.hasPrefix("tt2"), n = Int(id.suffix(2)) ?? 1
            var m: [String: Any] = ["id": id, "type": series ? "series" : "movie", "name": name(id), "poster": "https://img.test/poster/\(id).png", "background": "https://img.test/backdrop/\(id).png",
                                    "description": n % 5 == 0 ? "Một câu ngắn." : "Trong một thành phố không bao giờ ngủ, hai người lạ tìm thấy cùng một bí mật. Để giữ được nó, họ phải học cách tin nhau trước khi trời sáng, trong lúc cả thành phố đang đi tìm họ và từng cánh cửa lần lượt đóng lại.",
                                    "genres": ["Chính kịch", "Bí ẩn", "Phiêu lưu"], "runtime": "1h 52m", "imdbRating": "7.\(n % 10)", "year": "20\(10 + n % 15)", "cast": ["Lan Vu", "Minh Tran", "Hoa Le"]]
            if series { m["videos"] = (1...3).flatMap { s in (1...8).map { e in ["id": "\(id):\(s):\(e)", "season": s, "episode": e, "title": "Tập \(s)-\(e)", "thumbnail": "https://img.test/still/\(id)-\(s)-\(e).png", "overview": "Chuyện xảy ra trong tập \(e) của mùa \(s), kể trong khoảng hai dòng chữ để xem khung có vừa không."] as [String: Any] } } }
            return json(["meta": m])
        }
        if let i = parts.firstIndex(of: "stream"), i + 2 < parts.count {
            let mkv = TVTest.env["ORBO_MKV"] != nil || parts[i + 2].contains("tt10008")   // the titles of My List play the MKV (the other engine)
            return json(["streams": ["1080p", "720p", "480p"].enumerated().map { n, q in ["name": "Films \(q)", "title": "film.\(q).\(mkv ? "mkv" : "mp4")", "url": TVTest.film + "/film.\(mkv ? "mkv" : "mp4")?s=\(n)", "behaviorHints": ["filename": "film.\(q).WEB.\(mkv ? "mkv" : "mp4")"],
                "subtitles": TVTest.env["ORBO_LOOSE"] == nil ? [] : [["id": "loose", "lang": "eng", "url": TVTest.film + "/subtitles/loose.srt"]]] as [String: Any] }])
        }
        if parts.contains("subtitles") {
            return json(["subtitles": ["vie", "vie", "vie", "eng", "eng", "ger", "fre", "spa"].enumerated().map { ["id": "sub\($0)", "lang": $1, "url": TVTest.film + "/subtitles/\($0).srt"] }])
        }
        return (404, "application/json", Data("{}".utf8))
    }

    /// A plain picture in a colour of its own, with the title's number on it.
    private static func picture(_ u: URL) -> Data {
        let s = u.absoluteString, wide = !(s.contains("poster") && !s.contains("/backdrop"))
        let size = wide ? CGSize(width: 1280, height: 720) : CGSize(width: 342, height: 513)
        let id = s.range(of: "tt\\d{7}", options: .regularExpression).map { String(s[$0]) } ?? "tt1000000"
        let hue = CGFloat((Int(id.dropFirst(2)) ?? 0) * 37 % 360) / 360
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        return UIGraphicsImageRenderer(size: size, format: f).pngData { c in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(hue: hue, saturation: 0.6, brightness: 0.75, alpha: 1).cgColor, UIColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.3, alpha: 1).cgColor] as CFArray, locations: nil)!
            c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            let d = id.suffix(4), t = "\(d.prefix(2))-\(d.suffix(2))" as NSString
            t.draw(at: CGPoint(x: wide ? 760 : 60, y: wide ? 240 : 200), withAttributes: [.font: UIFont.systemFont(ofSize: wide ? 130 : 84, weight: .heavy), .foregroundColor: UIColor.white.withAlphaComponent(0.85)])
        }
    }
}
#endif
