import Foundation
import AuthenticationServices
import CryptoKit
import Security

struct TrackerError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Trakt / Simkl / MDBList / WeTrakr links done by Orbo itself, per profile. Tokens live in the Keychain. When a service is linked the
/// history is read once and sent to Cinesense (nothing is pulled again later); from then on Orbo pushes watched titles and
/// ratings to the linked services.
@MainActor
enum Trackers {
    static let services = ["trakt", "simkl", "mdblist", "wetrakr"]
    static let redirect = "https://orbo-tv.pages.dev/trakt/callback"   // the one https redirect registered with Trakt; that page forwards state "app.*" to orbo://trakt

    private static func k(_ s: String, _ pid: UUID, _ f: String) -> String { "trk.\(s).\(pid.uuidString).\(f)" }
    static func token(_ s: String, _ pid: UUID) -> String? { Keychain.get(k(s, pid, "token")) }
    static func isLinked(_ s: String, _ pid: UUID) -> Bool { token(s, pid) != nil }
    static func username(_ s: String, _ pid: UUID) -> String? { UserDefaults.standard.string(forKey: k(s, pid, "user")) }
    static func needsReauth(_ s: String, _ pid: UUID) -> Bool { UserDefaults.standard.bool(forKey: k(s, pid, "reauth")) }

    /// Set by AppState: every login change is also written into the profile (account sync) so other devices/platforms get it.
    static var onChange: ((UUID, String, TrackerSecret?) -> Void)?

    private static func save(_ s: String, _ pid: UUID, token: String, refresh: String? = nil, user: String?) {
        Keychain.set(token, k(s, pid, "token"))
        Keychain.set(refresh, k(s, pid, "refresh"))
        UserDefaults.standard.set(user, forKey: k(s, pid, "user"))
        UserDefaults.standard.set(false, forKey: k(s, pid, "reauth"))
        UserDefaults.standard.set(token, forKey: synced(s, pid))
        onChange?(pid, s, TrackerSecret(token: token, refresh: refresh, user: user))
    }

    /// A login made through a hand-over (QR on the phone): keep it for this profile.
    static func install(_ s: String, _ pid: UUID, access: String, refresh: String?, user: String?) { save(s, pid, token: access, refresh: refresh, user: user) }

    /// The token this device last had in step with the account. Account has none + device still holds exactly this = it was removed elsewhere.
    static func synced(_ s: String, _ pid: UUID) -> String { "sync." + k(s, pid, "token") }

    /// Account -> device: a login made on another device/platform is installed here (the account copy wins when this device has none or a different one).
    static func adopt(_ s: String, _ pid: UUID, _ x: TrackerSecret) {
        UserDefaults.standard.set(x.token, forKey: synced(s, pid))
        guard token(s, pid) != x.token else { return }
        Keychain.set(x.token, k(s, pid, "token")); Keychain.set(x.refresh, k(s, pid, "refresh"))
        UserDefaults.standard.set(x.user, forKey: k(s, pid, "user")); UserDefaults.standard.set(false, forKey: k(s, pid, "reauth"))
        if s == "mdblist" { UserDefaults.standard.set(x.token, forKey: "mdblistKey") }
    }
    /// Device -> account: what this device has and the profile does not.
    static func local(_ s: String, _ pid: UUID) -> TrackerSecret? {
        token(s, pid).map { TrackerSecret(token: $0, refresh: Keychain.get(k(s, pid, "refresh")), user: username(s, pid)) }
    }

    static func disconnect(_ s: String, _ pid: UUID, quiet: Bool = false) {
        UserDefaults.standard.removeObject(forKey: synced(s, pid))
        Keychain.set(nil, k(s, pid, "token")); Keychain.set(nil, k(s, pid, "refresh"))
        UserDefaults.standard.removeObject(forKey: k(s, pid, "user")); UserDefaults.standard.removeObject(forKey: k(s, pid, "reauth"))
        if !quiet { onChange?(pid, s, nil) }
    }

    // MARK: client ids (public values handed out by Cinesense)
    static func clientID(_ s: String, profile p: Profile?) async -> String? {
        if s == "wetrakr" { let c = Config.wetrakrClientID; return c.isEmpty ? nil : c }
        let key = "trkClient.\(s)"
        if let v = UserDefaults.standard.string(forKey: key), !v.isEmpty { return v }
        guard let t = p?.cinesenseToken, let a = p?.appKey, let ids = await Cinesense.trackingKeys(token: t, appKey: a) else { return nil }
        if let v = ids.trakt { UserDefaults.standard.set(v, forKey: "trkClient.trakt") }
        if let v = ids.simkl { UserDefaults.standard.set(v, forKey: "trkClient.simkl") }
        return UserDefaults.standard.string(forKey: key)
    }

    private static func send(_ url: String, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) async throws -> (Int, Data) {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        var r = URLRequest(url: u); r.httpMethod = method; r.timeoutInterval = 30
        for (a, b) in headers { r.setValue(b, forHTTPHeaderField: a) }
        r.httpBody = body
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }
    private static func json(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:] }
    private static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    // MARK: Trakt (PKCE, no client secret)
    private static func traktHeaders(_ cid: String, _ token: String? = nil) -> [String: String] {
        var h = ["Content-Type": "application/json", "trakt-api-version": "2", "trakt-api-key": cid]
        if let token { h["Authorization"] = "Bearer \(token)" }
        return h
    }

#if !os(tvOS)
    static func connectTrakt(_ p: Profile) async throws {
        guard let cid = await clientID("trakt", profile: p) else { throw TrackerError(message: "Missing Trakt client ID (Cinesense account needed)") }
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = b64url(Data(bytes))
        let challenge = b64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = "app." + UUID().uuidString
        var c = URLComponents(string: "https://auth.trakt.tv/oauth/authorize")!
        c.queryItems = [.init(name: "response_type", value: "code"), .init(name: "client_id", value: cid), .init(name: "redirect_uri", value: redirect),
                        .init(name: "state", value: state), .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256")]
        let cb: URL = try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: "orbo") { url, err in
                if let url { cont.resume(returning: url) } else { cont.resume(throwing: err ?? URLError(.cancelled)) }
            }
            s.presentationContextProvider = WebAuth.shared
            s.prefersEphemeralWebBrowserSession = false
            WebAuth.shared.keep(s)
            if !s.start() { cont.resume(throwing: URLError(.cannotOpenFile)) }
        }
        let items = URLComponents(url: cb, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state, let code = items.first(where: { $0.name == "code" })?.value else {
            throw TrackerError(message: "Trakt: login cancelled")
        }
        let body = try JSONSerialization.data(withJSONObject: ["code": code, "client_id": cid, "redirect_uri": redirect, "grant_type": "authorization_code", "code_verifier": verifier])
        let (status, d) = try await send("https://api.trakt.tv/oauth/token", method: "POST", headers: traktHeaders(cid), body: body)
        let o = json(d)
        guard status == 200, let access = o["access_token"] as? String else { throw TrackerError(message: "Trakt: \(o["error_description"] as? String ?? "HTTP \(status)")") }
        var user: String?
        if let (_, sd) = try? await send("https://api.trakt.tv/users/settings", headers: traktHeaders(cid, access)) { user = ((json(sd)["user"] as? [String: Any])?["username"] as? String) }
        save("trakt", p.id, token: access, refresh: o["refresh_token"] as? String, user: user)
    }
#endif

    static func refreshTrakt(_ pid: UUID, cid: String) async -> String? {
        guard let rt = Keychain.get(k("trakt", pid, "refresh")),
              let body = try? JSONSerialization.data(withJSONObject: ["refresh_token": rt, "client_id": cid, "redirect_uri": redirect, "grant_type": "refresh_token"]),
              let (status, d) = try? await send("https://api.trakt.tv/oauth/token", method: "POST", headers: traktHeaders(cid), body: body),
              status == 200, let access = json(d)["access_token"] as? String else { return nil }
        Keychain.set(access, k("trakt", pid, "token"))
        if let n = json(d)["refresh_token"] as? String { Keychain.set(n, k("trakt", pid, "refresh")) }
        if let x = local("trakt", pid) { onChange?(pid, "trakt", x) }
        return access
    }

    // MARK: Simkl (device flow, PIN fallback)
    struct SimklPin { var flow: String; var code: String; var userCode: String; var url: URL; var interval: Int }
    private static let simklUA = ["User-Agent": "orbo/1.0"]
    private static func simklQS(_ cid: String) -> String { "client_id=\(cid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cid)&app-name=orbo&app-version=1.0" }
    private static func form(_ o: [String: String]) -> Data { o.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.value)" }.joined(separator: "&").data(using: .utf8)! }

    static func simklStart(_ p: Profile) async throws -> SimklPin {
        guard let cid = await clientID("simkl", profile: p) else { throw TrackerError(message: "Missing Simkl client ID (Cinesense account needed)") }
        var h = simklUA; h["Content-Type"] = "application/x-www-form-urlencoded"
        let (st, d) = try await send("https://api.simkl.com/oauth2/device?\(simklQS(cid))", method: "POST", headers: h, body: form(["client_id": cid]))
        let o = json(d)
        if st == 200, let code = o["device_code"] as? String {
            let u = (o["verification_uri_complete"] as? String) ?? (o["verification_uri"] as? String) ?? "https://simkl.com/pin"
            return SimklPin(flow: "device", code: code, userCode: o["user_code"] as? String ?? "", url: URL(string: u)!, interval: o["interval"] as? Int ?? 5)
        }
        let (st1, d1) = try await send("https://api.simkl.com/oauth/pin?\(simklQS(cid))", headers: simklUA)
        let o1 = json(d1)
        guard st1 == 200, let uc = o1["user_code"] as? String else { throw TrackerError(message: "Simkl: \(o1["message"] as? String ?? o["error_description"] as? String ?? "HTTP \(st1)")") }
        let u = (o1["verification_url"] as? String) ?? (o1["verification_uri"] as? String) ?? "https://simkl.com/pin"
        return SimklPin(flow: "pin", code: uc, userCode: uc, url: URL(string: u)!, interval: o1["interval"] as? Int ?? 5)
    }

    /// true = linked, false = still waiting.
    static func simklCheck(_ p: Profile, _ pin: SimklPin) async throws -> Bool {
        guard let cid = await clientID("simkl", profile: p) else { return false }
        var access: String?
        if pin.flow == "device" {
            var h = simklUA; h["Content-Type"] = "application/x-www-form-urlencoded"
            let (_, d) = try await send("https://api.simkl.com/oauth2/token?\(simklQS(cid))", method: "POST", headers: h,
                                        body: form(["grant_type": "urn:ietf:params:oauth:grant-type:device_code", "client_id": cid, "device_code": pin.code]))
            let o = json(d)
            access = o["access_token"] as? String
            if access == nil, let e = o["error"] as? String, e != "authorization_pending", e != "slow_down" { throw TrackerError(message: "Simkl: \(o["error_description"] as? String ?? e)") }
        } else {
            let (_, d) = try await send("https://api.simkl.com/oauth/pin/\(pin.code)?\(simklQS(cid))", headers: simklUA)
            let o = json(d)
            if o["result"] as? String == "OK" { access = o["access_token"] as? String }
        }
        guard let access else { return false }
        var user: String?
        var h = simklUA; h["Authorization"] = "Bearer \(access)"; h["simkl-api-key"] = cid
        if let (_, sd) = try? await send("https://api.simkl.com/users/settings?\(simklQS(cid))", method: "POST", headers: h) {
            user = ((json(sd)["user"] as? [String: Any])?["name"] as? String)
        }
        save("simkl", p.id, token: access, user: user)
        return true
    }

    // MARK: WeTrakr (device flow; access token 7 days, rotating refresh token 180 days)
    private static let wtr = "https://api.wetrakr.com"
    private static func wtrHeaders(_ cid: String, _ token: String? = nil) -> [String: String] {
        var h = ["Content-Type": "application/json", "wetrakr-api-version": "1", "wetrakr-api-key": cid, "User-Agent": "orbo/1.0"]
        if let token { h["Authorization"] = "Bearer \(token)" }
        return h
    }

    static func wetrakrStart(_ p: Profile) async throws -> SimklPin {
        guard let cid = await clientID("wetrakr", profile: p) else { throw TrackerError(message: "WeTrakr: app key missing (WETRAKR_CLIENT_ID)") }
        let (st, d) = try await send(wtr + "/oauth/device/code", method: "POST", headers: wtrHeaders(cid), body: try JSONSerialization.data(withJSONObject: ["client_id": cid]))
        let o = json(d)
        guard st == 200, let code = o["device_code"] as? String, let uc = o["user_code"] as? String else {
            throw TrackerError(message: "WeTrakr: \(o["message"] as? String ?? o["error"] as? String ?? "HTTP \(st)")")
        }
        let u = (o["verification_url"] as? String) ?? (o["verification_uri"] as? String) ?? "https://wetrakr.com/activate"
        return SimklPin(flow: "wetrakr", code: code, userCode: uc, url: URL(string: u) ?? URL(string: "https://wetrakr.com/activate")!, interval: o["interval"] as? Int ?? 5)
    }

    /// true = linked, false = still waiting.
    static func wetrakrCheck(_ p: Profile, _ pin: SimklPin) async throws -> Bool {
        guard let cid = await clientID("wetrakr", profile: p) else { return false }
        let (st, d) = try await send(wtr + "/oauth/device/token", method: "POST", headers: wtrHeaders(cid),
                                     body: try JSONSerialization.data(withJSONObject: ["code": pin.code, "client_id": cid]))
        let o = json(d)
        if st == 400 || st == 429 { return false }   // authorization_pending / slow down
        guard st == 200, let access = o["access_token"] as? String else {
            throw TrackerError(message: st == 410 ? "WeTrakr: code expired" : st == 418 ? "WeTrakr: access denied" : "WeTrakr: HTTP \(st)")
        }
        var user: String?
        if let (_, sd) = try? await send(wtr + "/account/settings", headers: wtrHeaders(cid, access)) {
            let j = json(sd), u = (j["user"] as? [String: Any]) ?? j
            user = (u["username"] as? String) ?? (u["slug"] as? String) ?? (u["name"] as? String)
        }
        save("wetrakr", p.id, token: access, refresh: o["refresh_token"] as? String, user: user)
        return true
    }

    private static func refreshWetrakr(_ pid: UUID, cid: String) async -> String? {
        guard let rt = Keychain.get(k("wetrakr", pid, "refresh")),
              let body = try? JSONSerialization.data(withJSONObject: ["refresh_token": rt]),
              let (status, d) = try? await send(wtr + "/oauth/token/refresh", method: "POST", headers: wtrHeaders(cid), body: body),
              status == 200, let access = json(d)["access_token"] as? String else { return nil }
        Keychain.set(access, k("wetrakr", pid, "token"))
        if let n = json(d)["refresh_token"] as? String { Keychain.set(n, k("wetrakr", pid, "refresh")) }   // rotated: the old one dies
        if let x = local("wetrakr", pid) { onChange?(pid, "wetrakr", x) }
        return access
    }

    /// Every play WeTrakr has (compact pages, cursor in X-Pagination-Next), sent to Cinesense in chunks of 500.
    private static func importWetrakr(_ p: Profile, token: String, appKey: String) async throws -> Int {
        guard let cid = await clientID("wetrakr", profile: p), var tok = self.token("wetrakr", p.id) else { return 0 }
        let iso = ISO8601DateFormatter()
        let isoFrac = ISO8601DateFormatter(); isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func when(_ x: [String: Any]) -> Double {
            let s = (x["watched_at"] ?? x["tracked_at"]) as? String
            return ((s.flatMap { iso.date(from: $0) ?? isoFrac.date(from: $0) })?.timeIntervalSince1970 ?? Date().timeIntervalSince1970) * 1000
        }
        func imdb(_ o: Any?) -> String? { ((o as? [String: Any])?["imdb"]) as? String }
        var events: [HistItem] = []
        for target in ["movies", "episodes"] {
            var after: String?
            for _ in 0..<40 {
                var url = wtr + "/sync/tracking/watched/history/\(target)?compact=true&limit=5000"
                if let a = after { url += "&after=" + (a.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? a) }
                guard let u = URL(string: url) else { break }
                var r = URLRequest(url: u); r.timeoutInterval = 60
                for (a, b) in wtrHeaders(cid, tok) { r.setValue(b, forHTTPHeaderField: a) }
                let (d, resp) = try await URLSession.shared.data(for: r)
                let http = resp as? HTTPURLResponse
                if http?.statusCode == 401, let n = await refreshWetrakr(p.id, cid: cid) { tok = n; continue }
                guard http?.statusCode == 200 else { throw TrackerError(message: "WeTrakr: HTTP \(http?.statusCode ?? 0)") }
                let rows = ((try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]]) ?? []
                for x in rows {
                    if target == "movies" {
                        guard let id = imdb(x["ids"]) ?? imdb((x["movie"] as? [String: Any])?["ids"]) else { continue }
                        events.append(HistItem(videoID: id, imdb: id, type: "movie", name: "", poster: nil, watchedAt: when(x), position: 1, duration: 1, completed: true))
                    } else {
                        guard let id = imdb(x["show_ids"]) ?? imdb(((x["episode"] as? [String: Any])?["show"] as? [String: Any])?["ids"]),
                              let s = (x["season_number"] as? Int) ?? ((x["episode"] as? [String: Any])?["season_number"] as? Int),
                              let n = (x["number"] as? Int) ?? ((x["episode"] as? [String: Any])?["number"] as? Int) else { continue }
                        events.append(HistItem(videoID: "\(id):\(s):\(n)", imdb: id, type: "series", name: "", poster: nil, watchedAt: when(x), position: 1, duration: 1, completed: true))
                    }
                }
                after = http?.value(forHTTPHeaderField: "X-Pagination-Next")
                if after == nil || after?.isEmpty == true || rows.isEmpty { break }
            }
        }
        var i = 0
        while i < events.count {
            let chunk = Array(events[i..<min(i + 500, events.count)]); i += 500
            try await Cinesense.postHistory(token: token, appKey: appKey, events: chunk, sync: i >= events.count)
        }
        return events.count
    }

    /// Same history as Trakt's, in WeTrakr's shape: status "watched" + tracked_at on every item.
    private static func wetrakrHistoryBody(_ ev: [HistItem]) -> [String: Any] {
        var movies: [[String: Any]] = []
        var shows: [String: [Int: [[String: Any]]]] = [:]
        for e in ev {
            let at = iso.string(from: Date(timeIntervalSince1970: e.watchedAt / 1000))
            if e.type == "movie" { movies.append(["ids": ["imdb": e.imdb], "status": "watched", "tracked_at": at]); continue }
            let parts = e.videoID.split(separator: ":")
            guard parts.count >= 3, let s = Int(parts[parts.count - 2]), let n = Int(parts[parts.count - 1]) else { continue }
            shows[e.imdb, default: [:]][s, default: []].append(["number": n, "status": "watched", "tracked_at": at])
        }
        let sh = shows.map { (imdb, seasons) -> [String: Any] in
            ["ids": ["imdb": imdb], "seasons": seasons.map { ["number": $0.key, "episodes": $0.value] as [String: Any] }]
        }
        return ["movies": movies, "shows": sh]
    }

    // MARK: MDBList (API key)
    static func connectMDB(_ p: Profile, key: String) async throws {
        let k0 = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k0.isEmpty else { throw TrackerError(message: "API key?") }
        let enc = k0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? k0
        let (st, d) = try await send("https://api.mdblist.com/user?apikey=\(enc)")
        guard st == 200 else { throw TrackerError(message: "MDBList: API key invalid (HTTP \(st))") }
        save("mdblist", p.id, token: k0, user: json(d)["username"] as? String)
        UserDefaults.standard.set(k0, forKey: "mdblistKey")   // the ratings badge uses the same key
    }

    // MARK: one-time import into Cinesense
    /// Reads what the service has and sends it to Cinesense once. Returns how many titles/episodes were sent.
    static func importOnce(_ svc: String, _ p: Profile) async throws -> Int {
        guard let t = p.cinesenseToken, let a = p.appKey else { return 0 }
        guard let tok = token(svc, p.id) else { return 0 }
        switch svc {
        case "mdblist":
            return try await importMDB(tok, token: t, appKey: a)
        case "wetrakr":
            return try await importWetrakr(p, token: t, appKey: a)
        default:
            guard let cid = await clientID(svc, profile: p) else { throw TrackerError(message: "Missing client ID") }
            return try await Cinesense.importToken(service: svc, token: t, appKey: a, accessToken: tok, clientId: cid)
        }
    }

    /// MDBList /sync/watched, one bucket at a time (movie / episode), following the cursor; sent to Cinesense in chunks of 500.
    private static func importMDB(_ key: String, token: String, appKey: String) async throws -> Int {
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        let iso = ISO8601DateFormatter()
        let isoFrac = ISO8601DateFormatter(); isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func when(_ x: [String: Any]) -> Double {
            let s = (x["watched_at"] ?? x["last_watched_at"]) as? String
            let d = s.flatMap { iso.date(from: $0) ?? isoFrac.date(from: $0) }
            return (d?.timeIntervalSince1970 ?? Date().timeIntervalSince1970) * 1000
        }
        func imdb(_ o: [String: Any]?) -> String? { ((o?["ids"] as? [String: Any])?["imdb"]) as? String }
        var events: [HistItem] = []
        for kind in ["movie", "episode"] {
            var cursor: String?
            for _ in 0..<40 {
                var url = "https://api.mdblist.com/sync/watched?apikey=\(enc)&mediatype=\(kind)&limit=1000"
                if let c = cursor { url += "&cursor=\(c.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? c)" }
                let (st, d) = try await send(url)
                guard st == 200 else { throw TrackerError(message: "MDBList: HTTP \(st)") }
                let o = json(d)
                for m in (o["movies"] as? [[String: Any]]) ?? [] {
                    guard let id = imdb(m["movie"] as? [String: Any]) else { continue }
                    events.append(HistItem(videoID: id, imdb: id, type: "movie", name: "", poster: nil, watchedAt: when(m), position: 1, duration: 1, completed: true))
                }
                for e in (o["episodes"] as? [[String: Any]]) ?? [] {
                    guard let ep = e["episode"] as? [String: Any], let id = imdb(ep["show"] as? [String: Any]),
                          let s = ep["season"] as? Int, let n = ep["number"] as? Int else { continue }
                    events.append(HistItem(videoID: "\(id):\(s):\(n)", imdb: id, type: "series", name: "", poster: nil, watchedAt: when(e), position: 1, duration: 1, completed: true))
                }
                cursor = ((o["pagination"] as? [String: Any])?["next_cursor"] as? String)
                if cursor == nil || cursor?.isEmpty == true { break }
            }
        }
        var i = 0
        while i < events.count {
            let chunk = Array(events[i..<min(i + 500, events.count)]); i += 500
            try await Cinesense.postHistory(token: token, appKey: appKey, events: chunk, sync: i >= events.count)
        }
        return events.count
    }

    // MARK: push watched titles and ratings to the linked services
    static func scrobble(_ events: [HistItem], profile p: Profile) async {
        // a title already pushed as watched is not pushed again each time its progress is recorded
        let doneKey = "trkDone.\(p.id.uuidString)"
        var done = UserDefaults.standard.stringArray(forKey: doneKey) ?? []
        let watched = events.filter { $0.completed && !$0.imdb.isEmpty && !done.contains($0.videoID) }
        let rated = events.filter { $0.rating != nil && !$0.imdb.isEmpty }
        guard !watched.isEmpty || !rated.isEmpty else { return }
        defer {
            done.append(contentsOf: watched.map { $0.videoID })
            UserDefaults.standard.set(Array(done.suffix(1500)), forKey: doneKey)
        }
        for svc in services where isLinked(svc, p.id) {
            if !watched.isEmpty {
                if svc == "wetrakr" { await push(svc, p, path: "/sync/tracking", body: wetrakrHistoryBody(watched)) }
                else { await push(svc, p, path: "/sync/history", body: historyBody(watched)) }
            }
            let set = rated.filter { ($0.rating ?? 0) > 0 }, clear = rated.filter { $0.rating == 0 }
            if !set.isEmpty { await push(svc, p, path: "/sync/ratings", body: ratingBody(set)) }
            if !clear.isEmpty { await push(svc, p, path: "/sync/ratings/remove", body: ratingBody(clear)) }
        }
    }

    /// "My List" -> Trakt watchlist (Trakt only; the other services keep their own lists).
    static func watchlist(_ m: Meta, add: Bool, profile p: Profile) async {
        let imdb = String(m.id.split(separator: ":").first ?? "")
        guard imdb.hasPrefix("tt"), isLinked("trakt", p.id) else { return }
        let o: [String: Any] = ["ids": ["imdb": imdb]]
        await push("trakt", p, path: add ? "/sync/watchlist" : "/sync/watchlist/remove", body: m.type == "movie" ? ["movies": [o]] : ["shows": [o]])
    }

    private static let iso = ISO8601DateFormatter()
    private static func historyBody(_ ev: [HistItem]) -> [String: Any] {
        var movies: [[String: Any]] = []
        var shows: [String: [Int: [[String: Any]]]] = [:]
        for e in ev {
            let at = iso.string(from: Date(timeIntervalSince1970: e.watchedAt / 1000))
            if e.type == "movie" { movies.append(["ids": ["imdb": e.imdb], "watched_at": at]); continue }
            let parts = e.videoID.split(separator: ":")
            guard parts.count >= 3, let s = Int(parts[parts.count - 2]), let n = Int(parts[parts.count - 1]) else { continue }   // a whole show can't be marked from one episode
            shows[e.imdb, default: [:]][s, default: []].append(["number": n, "watched_at": at])
        }
        let sh = shows.map { (imdb, seasons) -> [String: Any] in
            ["ids": ["imdb": imdb], "seasons": seasons.map { ["number": $0.key, "episodes": $0.value] as [String: Any] }]
        }
        return ["movies": movies, "shows": sh]
    }

    /// dislike = 1, like = 8, love = 10 on the 1-10 scale of the services.
    private static func ratingBody(_ ev: [HistItem]) -> [String: Any] {
        var movies: [[String: Any]] = [], shows: [[String: Any]] = []
        for e in ev {
            var o: [String: Any] = ["ids": ["imdb": e.imdb]]
            if let r = e.rating, r > 0 { o["rating"] = [1: 1, 2: 8, 3: 10][r] ?? 8 }
            if e.type == "movie" { movies.append(o) } else { shows.append(o) }
        }
        return ["movies": movies, "shows": shows]
    }

    private static func push(_ svc: String, _ p: Profile, path: String, body: [String: Any]) async {
        guard let data = try? JSONSerialization.data(withJSONObject: body), var tok = token(svc, p.id) else { return }
        for attempt in 0..<2 {
            var url = ""; var h: [String: String] = ["Content-Type": "application/json"]
            switch svc {
            case "trakt":
                guard let cid = await clientID("trakt", profile: p) else { return }
                url = "https://api.trakt.tv" + path; h = traktHeaders(cid, tok)
            case "simkl":
                guard let cid = await clientID("simkl", profile: p) else { return }
                url = "https://api.simkl.com" + path + "?\(simklQS(cid))"; h.merge(simklUA) { a, _ in a }
                h["Authorization"] = "Bearer \(tok)"; h["simkl-api-key"] = cid
            case "wetrakr":
                guard let cid = await clientID("wetrakr", profile: p) else { return }
                url = wtr + path; h = wtrHeaders(cid, tok)
            default:
                let enc = tok.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? tok
                url = "https://api.mdblist.com" + path + "?apikey=\(enc)"
            }
            guard let (st, _) = try? await send(url, method: "POST", headers: h, body: data) else { return }
            if st == 401 || (st == 403 && svc != "simkl") {
                if svc == "trakt", attempt == 0, let cid = await clientID("trakt", profile: p), let n = await refreshTrakt(p.id, cid: cid) { tok = n; continue }
                if svc == "wetrakr", attempt == 0, let cid = await clientID("wetrakr", profile: p), let n = await refreshWetrakr(p.id, cid: cid) { tok = n; continue }
                UserDefaults.standard.set(true, forKey: k(svc, p.id, "reauth")); return
            }
            return
        }
    }
}
