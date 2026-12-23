    /// Refresh tokens rotate: two refreshes at once (launch + a 401 retry) make the second one fail and could wipe the session.
    /// All callers share ONE in-flight refresh (Android TV had the same logout, PR 384).
    private let restoreLock = NSLock()
    private var restoring: Task<String?, Never>?
    func restore() async -> String? {
        restoreLock.lock()
        if let t = restoring { restoreLock.unlock(); return await t.value }
        let t = Task { await self.doRestore() }
        restoring = t
        restoreLock.unlock()
        let r = await t.value
        restoreLock.lock(); restoring = nil; restoreLock.unlock()
        return r
    }
    /// nil only when GoTrue really rejects the refresh token. A network hiccup / server error / rate limit (typical right after launch)
    /// is retried, and if it still fails the saved account is kept: no login screen for a connection problem.
    private func doRestore() async -> String? {
        guard let rt = refresh, !rt.isEmpty else { return nil }
        for attempt in 0..<3 {
            if let (c, d) = try? await call("POST", "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": rt], anonymous: true) {
                if c == 200, let e = apply(d) { UserDefaults.standard.set(e, forKey: "sb.email"); return e }
                if (400...403).contains(c) || c == 422 { return nil }   // refresh token revoked / used: really signed out
            }
            if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(1_500_000_000 * (attempt + 1))) }
        }
        return UserDefaults.standard.string(forKey: "sb.email")   // still unreachable: stay signed in with the saved account, refresh on the next request
    }

    /// Authenticated request: an expired access token (401) refreshes once and retries (profile reads/saves used to just fail after an hour).
    private func callAuthed(_ method: String, _ path: String, body: Any? = nil, extra: [String: String] = [:]) async throws -> (Int, Data) {
        var r = try await call(method, path, body: body, extra: extra)
        if r.0 == 401, await restore() != nil { r = try await call(method, path, body: body, extra: extra) }
        return r
    }

import Foundation
import CryptoKit

enum AuthFailure: Error {
    case invalidCredentials, notConfirmed, exists, weakPassword, rateLimited, network, unavailable, other(String)
}

protocol Backend {
    var isRemote: Bool { get }
    var accessToken: String? { get }
    func restore() async -> String?
    func signIn(email: String, password: String) async throws -> String
    /// Returns the email when signed in straight away, nil when an email confirmation is required.
    func signUp(email: String, password: String) async throws -> String?
    func resetPassword(email: String) async throws
    /// Native Google sign-in: exchange the Google ID token for a Supabase session.
    func signInWithIdToken(provider: String, idToken: String) async throws -> String
    /// Adopt tokens delivered by an email link (confirmation / recovery).
    func adopt(access: String, refresh: String?) async -> String?
    func updatePassword(access: String, newPassword: String) async throws
    func signOut() async
    /// GoTrue logout with a scope: "global" (every device, this one included) or "others" (APP_SPEC 9.10).
    func signOut(scope: String) async throws
    /// PostgREST RPC (`/rest/v1/rpc/<fn>`) with the user's token; refreshes once on 401. 404 (function not installed) -> `.unavailable`.
    func rpc(_ fn: String, _ args: [String: Any]) async throws -> Any?
    /// Change the password of the signed-in account (APP_SPEC 9.10).
    func changePassword(_ newPassword: String) async throws
    func loadProfiles() async throws -> [Profile]
    func save(_ p: Profile) async throws
    func remove(_ id: UUID) async throws
}

// MARK: - Local (no server)

final class LocalBackend: Backend {
    var isRemote: Bool { false }
    var accessToken: String? { nil }
    private let d = UserDefaults.standard
    private func hash(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }

    func restore() async -> String? { d.string(forKey: "local.signedIn") }
    func signIn(email: String, password: String) async throws -> String {
        let e = email.lowercased()
        guard d.string(forKey: "local.email") == e, d.string(forKey: "local.hash") == hash(password) else { throw AuthFailure.invalidCredentials }
        d.set(e, forKey: "local.signedIn")
        return e
    }
    func signUp(email: String, password: String) async throws -> String? {
        let e = email.lowercased()
        if d.string(forKey: "local.email") != nil { throw AuthFailure.exists }
        d.set(e, forKey: "local.email"); d.set(hash(password), forKey: "local.hash"); d.set(e, forKey: "local.signedIn")
        return e
    }
    func resetPassword(email: String) async throws { throw AuthFailure.unavailable }
    func signInWithIdToken(provider: String, idToken: String) async throws -> String { throw AuthFailure.unavailable }
    func adopt(access: String, refresh: String?) async -> String? { nil }
    func updatePassword(access: String, newPassword: String) async throws { throw AuthFailure.unavailable }
    func signOut() async { d.removeObject(forKey: "local.signedIn") }
    func signOut(scope: String) async throws { throw AuthFailure.unavailable }
    func rpc(_ fn: String, _ args: [String: Any]) async throws -> Any? { throw AuthFailure.unavailable }
    func changePassword(_ newPassword: String) async throws { d.set(hash(newPassword), forKey: "local.hash") }
    func loadProfiles() async throws -> [Profile] { [] }
    func save(_ p: Profile) async throws {}
    func remove(_ id: UUID) async throws {}
}

// MARK: - Supabase (GoTrue + PostgREST over plain URLSession)

final class SupabaseBackend: Backend {
    var isRemote: Bool { true }
    var accessToken: String? { access }
    static let redirect = "orbo://auth"
    private let url = Config.supabaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    private let anon = Config.supabaseAnonKey
    private var access: String?
    private var refresh: String? {
        get { Keychain.get("sb.refresh") }
        set { Keychain.set(newValue, "sb.refresh") }
    }

    private func call(_ method: String, _ path: String, body: Any? = nil, extra: [String: String] = [:], token: String? = nil, anonymous: Bool = false) async throws -> (Int, Data) {
        guard let u = URL(string: url + path) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.timeoutInterval = 20
        r.setValue(anon, forHTTPHeaderField: "apikey")
        // New-style publishable keys (sb_publishable_...) are not JWTs: send them only as `apikey`.
        let bearer = token ?? (anonymous ? nil : access) ?? (anon.hasPrefix("eyJ") ? anon : nil)
        if let b = bearer { r.setValue("Bearer " + b, forHTTPHeaderField: "Authorization") }
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
        if let b = body { r.httpBody = try JSONSerialization.data(withJSONObject: b) }
        do {
            let (d, resp) = try await URLSession.shared.data(for: r)
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
        } catch { throw AuthFailure.network }
    }

    private func failure(_ code: Int, _ d: Data) -> AuthFailure {
        let o = (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        let ec = (o["error_code"] as? String) ?? ""
        let msg = ((o["msg"] as? String) ?? (o["error_description"] as? String) ?? (o["message"] as? String) ?? "").lowercased()
        if ec == "invalid_credentials" || msg.contains("invalid login") { return .invalidCredentials }
        if ec == "email_not_confirmed" || msg.contains("not confirmed") { return .notConfirmed }
        if ec == "user_already_exists" || msg.contains("already registered") { return .exists }
        if ec == "weak_password" || msg.contains("password should") { return .weakPassword }
        if ec.contains("rate_limit") || code == 429 { return .rateLimited }
        return .other(msg.isEmpty ? "HTTP \(code)" : msg)
    }

    private func apply(_ d: Data) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = o["access_token"] as? String else { return nil }
        access = a
        refresh = o["refresh_token"] as? String
        let em = (o["user"] as? [String: Any])?["email"] as? String ?? ""
        if !em.isEmpty { UserDefaults.standard.set(em, forKey: "sb.email") }
        return em
    }

    func restore() async -> String? {
        guard let rt = refresh, !rt.isEmpty,
              let (c, d) = try? await call("POST", "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": rt], anonymous: true), c == 200 else { return nil }
        return apply(d)
    }

    func signIn(email: String, password: String) async throws -> String {
        let (c, d) = try await call("POST", "/auth/v1/token?grant_type=password", body: ["email": email, "password": password], anonymous: true)
        guard c == 200, let e = apply(d) else { throw failure(c, d) }
        return e.isEmpty ? email : e
    }

    func signUp(email: String, password: String) async throws -> String? {
        let (c, d) = try await call("POST", "/auth/v1/signup?redirect_to=" + Self.redirect, body: ["email": email, "password": password], anonymous: true)
        guard c < 300 else { throw failure(c, d) }
        if let e = apply(d) { return e.isEmpty ? email : e }
        return nil
    }

    func signInWithIdToken(provider: String, idToken: String) async throws -> String {
        let (c, d) = try await call("POST", "/auth/v1/token?grant_type=id_token", body: ["provider": provider, "id_token": idToken], anonymous: true)
        guard c == 200, let e = apply(d) else { throw failure(c, d) }
        return e
    }

    func resetPassword(email: String) async throws {
        let (c, d) = try await call("POST", "/auth/v1/recover?redirect_to=" + Self.redirect, body: ["email": email], anonymous: true)
        guard c < 300 else { throw failure(c, d) }
    }

    func adopt(access a: String, refresh r: String?) async -> String? {
        access = a
        if let r { refresh = r }
        guard let (c, d) = try? await call("GET", "/auth/v1/user"), c == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o["email"] as? String
    }

    func updatePassword(access a: String, newPassword: String) async throws {
        let (c, d) = try await call("PUT", "/auth/v1/user", body: ["password": newPassword], token: a)
        guard c < 300 else { throw failure(c, d) }
    }

    func signOut() async {
        _ = try? await call("POST", "/auth/v1/logout?scope=local")
        access = nil; refresh = nil
        UserDefaults.standard.removeObject(forKey: "sb.email")
    }

    func signOut(scope: String) async throws {
        var (c, d) = try await call("POST", "/auth/v1/logout?scope=" + scope)
        if c == 401, await restore() != nil { (c, d) = try await call("POST", "/auth/v1/logout?scope=" + scope) }
        guard c < 300 else { throw failure(c, d) }
        if scope == "global" { access = nil; refresh = nil; UserDefaults.standard.removeObject(forKey: "sb.email") }
    }

    func rpc(_ fn: String, _ args: [String: Any]) async throws -> Any? {
        var (c, d) = try await call("POST", "/rest/v1/rpc/" + fn, body: args)
        if c == 401, await restore() != nil { (c, d) = try await call("POST", "/rest/v1/rpc/" + fn, body: args) }
        if c == 404 { throw AuthFailure.unavailable }
        guard c < 300 else { throw failure(c, d) }
        return d.isEmpty ? nil : try? JSONSerialization.jsonObject(with: d, options: .fragmentsAllowed)
    }

    func changePassword(_ newPassword: String) async throws {
        var (c, d) = try await call("PUT", "/auth/v1/user", body: ["password": newPassword])
        if c == 401, await restore() != nil { (c, d) = try await call("PUT", "/auth/v1/user", body: ["password": newPassword]) }
        guard c < 300 else { throw failure(c, d) }
    }

    func loadProfiles() async throws -> [Profile] {
        let (c, d) = try await callAuthed("GET", "/rest/v1/profiles?select=data&order=updated_at.asc")
        guard c == 200, let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { throw AuthFailure.other("HTTP \(c)") }
        return arr.compactMap { row in
            guard let data = row["data"], let j = try? JSONSerialization.data(withJSONObject: data) else { return nil }
            return try? JSONDecoder().decode(Profile.self, from: j)
        }
    }

    func save(_ p: Profile) async throws {
        let j = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p))
        let row: [String: Any] = ["id": p.id.uuidString.lowercased(), "data": j, "updated_at": ISO8601DateFormatter().string(from: Date())]
        let (c, d) = try await callAuthed("POST", "/rest/v1/profiles", body: [row], extra: ["Prefer": "resolution=merge-duplicates,return=minimal"])
        guard c < 300 else { throw failure(c, d) }
    }

    func remove(_ id: UUID) async throws {
        _ = try await callAuthed("DELETE", "/rest/v1/profiles?id=eq.\(id.uuidString.lowercased())")
    }
}
