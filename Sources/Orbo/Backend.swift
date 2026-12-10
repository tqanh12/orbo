import Foundation
import CryptoKit

struct BackendError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

protocol Backend {
    var isRemote: Bool { get }
    /// Restore a previous session; returns the account email if still signed in.
    func restore() async -> String?
    /// Sign in (or create the account when `create` is true). Returns the account email.
    func signIn(email: String, password: String, create: Bool) async throws -> String
    func signOut() async
    func loadProfiles() async throws -> [Profile]
    func save(_ p: Profile) async throws
    func remove(_ id: UUID) async throws
}

// MARK: - Local (no server)

final class LocalBackend: Backend {
    var isRemote: Bool { false }
    private let d = UserDefaults.standard

    private func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    func restore() async -> String? { d.string(forKey: "local.signedIn") }
    func signIn(email: String, password: String, create: Bool) async throws -> String {
        let e = email.lowercased()
        if let stored = d.string(forKey: "local.hash"), d.string(forKey: "local.email") == e {
            guard stored == hash(password) else { throw BackendError(message: "auth") }
        } else if d.string(forKey: "local.email") == nil {
            d.set(e, forKey: "local.email"); d.set(hash(password), forKey: "local.hash")
        } else {
            throw BackendError(message: "auth")
        }
        d.set(e, forKey: "local.signedIn")
        return e
    }
    func signOut() async { d.removeObject(forKey: "local.signedIn") }
    func loadProfiles() async throws -> [Profile] { [] }
    func save(_ p: Profile) async throws {}
    func remove(_ id: UUID) async throws {}
}

// MARK: - Supabase (GoTrue + PostgREST over plain URLSession)

final class SupabaseBackend: Backend {
    var isRemote: Bool { true }
    private let url = Config.supabaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    private let anon = Config.supabaseAnonKey
    private var access: String?
    private var refresh: String? { get { UserDefaults.standard.string(forKey: "sb.refresh") } set { UserDefaults.standard.set(newValue, forKey: "sb.refresh") } }

    private func call(_ method: String, _ path: String, body: Any? = nil, extra: [String: String] = [:], auth: Bool = true) async throws -> (Int, Data) {
        guard let u = URL(string: url + path) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.timeoutInterval = 20
        r.setValue(anon, forHTTPHeaderField: "apikey")
        r.setValue("Bearer " + (auth ? (access ?? anon) : anon), forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
        if let b = body { r.httpBody = try JSONSerialization.data(withJSONObject: b) }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }

    private func apply(_ d: Data) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let a = o["access_token"] as? String else { return nil }
        access = a
        refresh = o["refresh_token"] as? String
        return (o["user"] as? [String: Any])?["email"] as? String
    }

    func restore() async -> String? {
        guard let rt = refresh, !rt.isEmpty,
              let (c, d) = try? await call("POST", "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": rt], auth: false), c == 200 else { return nil }
        return apply(d)
    }

    func signIn(email: String, password: String, create: Bool) async throws -> String {
        if create {
            let (c, d) = try await call("POST", "/auth/v1/signup", body: ["email": email, "password": password], auth: false)
            if c >= 400 {
                let msg = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["msg"] as? String
                if !(msg ?? "").lowercased().contains("registered") { throw BackendError(message: msg ?? "HTTP \(c)") }
            }
        }
        let (c, d) = try await call("POST", "/auth/v1/token?grant_type=password", body: ["email": email, "password": password], auth: false)
        guard c == 200, let e = apply(d) ?? Optional(email) else { throw BackendError(message: "auth") }
        return e
    }

    func signOut() async { access = nil; refresh = nil }

    func loadProfiles() async throws -> [Profile] {
        let (c, d) = try await call("GET", "/rest/v1/profiles?select=data&order=updated_at.asc")
        guard c == 200, let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { throw BackendError(message: "HTTP \(c)") }
        return arr.compactMap { row in
            guard let data = row["data"], let j = try? JSONSerialization.data(withJSONObject: data) else { return nil }
            return try? JSONDecoder().decode(Profile.self, from: j)
        }
    }

    func save(_ p: Profile) async throws {
        let j = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p))
        let row: [String: Any] = ["id": p.id.uuidString.lowercased(), "data": j, "updated_at": ISO8601DateFormatter().string(from: Date())]
        let (c, _) = try await call("POST", "/rest/v1/profiles", body: [row], extra: ["Prefer": "resolution=merge-duplicates,return=minimal"])
        guard c < 300 else { throw BackendError(message: "HTTP \(c)") }
    }

    func remove(_ id: UUID) async throws {
        _ = try await call("DELETE", "/rest/v1/profiles?id=eq.\(id.uuidString.lowercased())")
    }
}
