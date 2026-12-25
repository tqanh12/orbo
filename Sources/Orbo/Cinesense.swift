import Foundation
import UIKit

struct CinesenseError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum Cinesense {
    static let base = "https://cinesense.cinesense.workers.dev"
    /// Addon links saved before the move to Cloudflare still carry the old host: only the host is rewritten.
    /// Saved to the account with the old host: apps released before the move find the Cinesense link by it.
    static func legacy(_ u: String) -> String { u.hasPrefix(base) ? "https://cinesense-eta.vercel.app" + u.dropFirst(base.count) : u }
    static func host(_ u: String) -> String { u.hasPrefix("https://cinesense-eta.vercel.app") ? base + u.dropFirst("https://cinesense-eta.vercel.app".count) : u }

    private static func message(_ d: Data, _ code: Int) -> String {
        if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let e = o["error"] as? String { return e }
        return "HTTP \(code)"
    }

    /// POST /api/app/profiles, authorised with the user's Supabase access token -> config token + app key.
    static func createProfile(name: String, lang: String, bearer: String) async throws -> (token: String, appKey: String) {
        let (code, d) = try await Net.post(base + "/api/app/profiles", json: ["name": name, "lang": lang], headers: ["Authorization": "Bearer " + bearer])
        guard code == 200, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let t = o["token"] as? String, let k = o["appKey"] as? String else { throw CinesenseError(message: message(d, code)) }
        return (t, k)
    }

    /// Best effort: drop the Cinesense link of a deleted profile (endpoint shape to be confirmed with the Cinesense side).
    static func deleteProfile(token: String, bearer: String) async {
        _ = try? await Net.post("\(base)/api/app/profiles/\(token)", json: [:], headers: ["Authorization": "Bearer " + bearer], method: "DELETE")
    }

    private struct MetasBody: Decodable { var metas: [Lossy<Meta>]? }
    /// Batch of title heads (name, text, art, logo) in one request. nil = endpoint missing / failed.
    static func metas(token: String, appKey: String, items: [(type: String, id: String)], lang: String) async -> [Meta]? {
        let body: [String: Any] = ["items": items.prefix(50).map { ["type": $0.type, "id": $0.id] }, "lang": lang]
        guard let (code, d) = try? await Net.post("\(base)/api/\(token)/metas", json: body, headers: ["Authorization": "Bearer \(appKey)"], timeout: 40),
              code == 200, let r = try? JSONDecoder().decode(MetasBody.self, from: d) else { return nil }
        return (r.metas ?? []).compactMap { $0.value }.map { var m = $0; m.fromCinesense = true; return m }
    }

    static func configURL(token: String, lang: String) -> URL? { URL(string: "\(base)/\(token)/configure?lang=\(lang)") }

    /// Kid profiles: Cinesense filters catalogs/search/meta by TMDB certification up to this age (null = no limit).
    static func saveMaxAge(token: String, age: Int?) async {
        let sig = "age\(age.map(String.init) ?? "-")"
        guard lastSent(token, "maxAge") != sig else { return }   // unchanged since the last successful save: no request
        if let (code, _) = try? await Net.post("\(base)/api/\(token)/save", json: ["maxAge": age as Any? ?? NSNull()]), code == 200 { setSent(token, "maxAge", sig) }
    }
    private static func lastSent(_ t: String, _ k: String) -> String? { UserDefaults.standard.string(forKey: "cineSent-\(t)-\(k)") }
    private static func setSent(_ t: String, _ k: String, _ v: String) { UserDefaults.standard.set(v, forKey: "cineSent-\(t)-\(k)") }

    /// Server-side filters (config keys releasedOnly / streamableOnly) so Cinesense catalogs arrive already filtered.
    static func saveFlags(token: String, releasedOnly: Bool, streamableOnly: Bool) async {
        let sig = "\(releasedOnly)|\(streamableOnly)"
        guard lastSent(token, "flags") != sig else { return }
        if let (code, _) = try? await Net.post("\(base)/api/\(token)/save", json: ["releasedOnly": releasedOnly, "streamableOnly": streamableOnly]), code == 200 { setSent(token, "flags", sig) }
    }

    @discardableResult
    static func saveLang(token: String, lang: String) async -> Bool {
        guard let (code, _) = try? await Net.post("\(base)/api/\(token)/save", json: ["lang": lang]) else { return false }
        return code == 200
    }

    static var device: String { switch UIDevice.current.userInterfaceIdiom { case .pad: return "ipad"; case .tv: return "tv"; default: return "ios" } }

    static func postHistory(token: String, appKey: String, events: [HistItem], sync: Bool? = nil) async throws {
        let batch = events.prefix(500).map { e -> [String: Any] in
            var o: [String: Any] = ["imdb": e.imdb, "type": e.type, "watchedAt": Int(e.watchedAt), "progress": e.progress, "completed": e.completed]
            if let f = e.favorite { o["favorite"] = f }
            if let r = e.rating { o["rating"] = r }
            if let s = e.secs, s > 0 { o["secs"] = Int(s); o["dev"] = Cinesense.device }
            if let d = e.day { o["day"] = d }
            if let h = e.hour { o["hour"] = h }
            if e.type == "series" {
                let parts = e.videoID.split(separator: ":")
                if parts.count >= 3, let s = Int(parts[parts.count - 2]), let ep = Int(parts[parts.count - 1]) { o["season"] = s; o["episode"] = ep }
            }
            return o
        }
        let (code, d) = try await Net.post("\(base)/api/\(token)/history", json: ["events": Array(batch), "sync": sync ?? events.contains { $0.completed || $0.favorite != nil || $0.rating != nil }], headers: ["Authorization": "Bearer \(appKey)"])
        guard code == 200 else { throw CinesenseError(message: message(d, code)) }
    }

    // MARK: tracker links done by Orbo itself (Trakt / Simkl tokens are used once for an import, never stored on the server)
    static func trackingKeys(token: String, appKey: String) async -> (trakt: String?, simkl: String?)? {
        guard let d = try? await Net.data("\(base)/api/\(token)/tracking-keys", headers: ["Authorization": "Bearer \(appKey)"], fresh: true),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return (o["traktClientId"] as? String, o["simklClientId"] as? String)
    }

    /// POST /api/:token/import/<trakt|simkl>/token: Cinesense reads the history once and forgets the token.
    static func importToken(service: String, token: String, appKey: String, accessToken: String, clientId: String) async throws -> Int {
        let (code, d) = try await Net.post("\(base)/api/\(token)/import/\(service)/token", json: ["accessToken": accessToken, "clientId": clientId, "sync": true],
                                           headers: ["Authorization": "Bearer \(appKey)"], timeout: 120)
        guard code == 200 else { throw CinesenseError(message: message(d, code)) }
        return ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["count"] as? Int) ?? 0
    }

    struct Seed: Codable, Hashable, Identifiable { var id: String; var type: String; var name: String }

    static func seeds(token: String, appKey: String) async -> [Seed]? {
        guard let d = try? await Net.data("\(base)/api/\(token)/seeds", headers: ["Authorization": "Bearer \(appKey)"], fresh: true),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = o["items"] as? [[String: Any]] else { return nil }
        return a.compactMap { x in
            guard let id = x["id"] as? String, let t = x["type"] as? String else { return nil }
            return Seed(id: id, type: t, name: x["name"] as? String ?? "")
        }
    }

    static func putSeeds(token: String, appKey: String, items: [Seed]) async -> Bool {
        let arr = items.map { ["id": $0.id, "type": $0.type, "name": $0.name] }
        guard let (code, _) = try? await Net.post("\(base)/api/\(token)/seeds", json: ["items": arr], headers: ["Authorization": "Bearer \(appKey)"], method: "PUT") else { return false }
        return code == 200
    }

    struct LinkInfo { var connected = false; var username: String?; var needsReauth = false; var lastError: String? }

    /// GET /api/:token/links -> state of each linked tracking service.
    static func links(token: String, appKey: String) async -> [String: LinkInfo]? {
        guard let d = try? await Net.data("\(base)/api/\(token)/links", headers: ["Authorization": "Bearer \(appKey)"]),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        var out: [String: LinkInfo] = [:]
        for s in ["trakt", "simkl"] {
            guard let x = o[s] as? [String: Any] else { continue }
            out[s] = LinkInfo(connected: x["connected"] as? Bool ?? false, username: x["username"] as? String,
                              needsReauth: x["needsReauth"] as? Bool ?? false, lastError: x["lastError"] as? String)
        }
        return out
    }

    @discardableResult
    static func unlink(token: String, appKey: String, service: String) async -> Bool {
        guard let (code, _) = try? await Net.post("\(base)/api/\(token)/link/\(service)", json: [:], headers: ["Authorization": "Bearer \(appKey)"], method: "DELETE") else { return false }
        return code == 200
    }

    // Trakt (PKCE handled by Cinesense): returns the authorize URL, then poll `traktCheck`.
    static func traktStart(token: String) async throws -> URL {
        let (code, d) = try await Net.post("\(base)/api/\(token)/import/trakt/start", json: [:])
        guard code == 200, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["url"] as? String, let u = URL(string: s) else { throw CinesenseError(message: message(d, code)) }
        return u
    }
    static func traktCheck(token: String) async throws -> Int? {
        let (code, d) = try await Net.post("\(base)/api/\(token)/import/trakt/check", json: [:])
        if code >= 400 { throw CinesenseError(message: message(d, code)) }
        let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        return (o?["ok"] as? Bool) == true ? (o?["count"] as? Int ?? 0) : nil
    }

    struct SimklPin { var code: String; var flow: String; var userCode: String; var url: URL? }
    static func simklStart(token: String) async throws -> SimklPin {
        let (code, d) = try await Net.post("\(base)/api/\(token)/import/simkl/start", json: [:])
        guard code == 200, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw CinesenseError(message: message(d, code)) }
        return SimklPin(code: o["code"] as? String ?? "", flow: o["flow"] as? String ?? "device",
                        userCode: o["user_code"] as? String ?? "", url: (o["verification_url"] as? String).flatMap { URL(string: $0) })
    }
    static func simklCheck(token: String, pin: SimklPin) async throws -> Int? {
        let (code, d) = try await Net.post("\(base)/api/\(token)/import/simkl/check", json: ["code": pin.code, "flow": pin.flow])
        if code >= 400 { throw CinesenseError(message: message(d, code)) }
        let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        return (o?["ok"] as? Bool) == true ? (o?["count"] as? Int ?? 0) : nil
    }
}
