import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One signed-in session of the account (APP_SPEC 9.10). Same JSON on iOS, tvOS, Android and web.
struct SignedInDevice: Identifiable, Equatable {
    let id: String              // Supabase session id
    let name: String?
    let platform: String?       // ios | ipados | tvos | android | androidtv | web
    let app: String?
    let userAgent: String?
    let signedIn: Date?
    let lastActive: Date?
    let current: Bool

    /// Registered name, or a guess from the user agent for sessions an older app made.
    var title: String { (name?.isEmpty == false ? name : nil) ?? Devices.guess(userAgent) }
    var icon: String {
        switch platform ?? Devices.guessPlatform(userAgent) {
        case "ios": return "iphone"
        case "ipados": return "ipad"
        case "tvos", "androidtv": return "tv"
        case "android": return "candybarphone"
        case "web": return "globe"
        default: return "questionmark.square.dashed"
        }
    }
}

enum Devices {
    /// Stable per install (Keychain, survives app updates).
    static var deviceID: String {
        if let v = Keychain.get("orbo.deviceID"), !v.isEmpty { return v }
        let v = UUID().uuidString.lowercased()
        Keychain.set(v, "orbo.deviceID")
        return v
    }

    static var platform: String {
        #if os(tvOS)
        return "tvos"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
        #endif
    }

    static var name: String {
        #if os(tvOS)
        return "Apple TV"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    static var app: String {
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        #if os(tvOS)
        let os = "tvOS"
        #else
        let os = UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        #endif
        return "Orbo b\(b) · \(os) \(UIDevice.current.systemVersion)"
    }

    /// `session_id` claim of a Supabase access token.
    static func sessionID(_ jwt: String?) -> String? {
        guard let parts = jwt?.split(separator: "."), parts.count > 1 else { return nil }
        var b = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let d = Data(base64Encoded: b), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o["session_id"] as? String
    }

    /// Tie this install to its current session. At most once per 6 h per session (one tiny RPC), forced after a new sign-in.
    static func hello(_ backend: Backend) async {
        guard backend.isRemote, let sid = sessionID(backend.accessToken) else { return }
        let d = UserDefaults.standard
        if d.string(forKey: "deviceHello.s") == sid, Date().timeIntervalSince1970 - d.double(forKey: "deviceHello.t") < 6 * 3600 { return }
        let args: [String: Any] = ["p_device": deviceID, "p_name": name, "p_platform": platform, "p_app": app]
        do {
            _ = try await backend.rpc("orbo_device_hello", args)
            d.set(sid, forKey: "deviceHello.s"); d.set(Date().timeIntervalSince1970, forKey: "deviceHello.t")
        } catch {}
    }

    static func list(_ backend: Backend) async throws -> [SignedInDevice] {
        let rows = (try await backend.rpc("orbo_devices", [:]) as? [[String: Any]]) ?? []
        return rows.compactMap { r in
            guard let id = r["session_id"] as? String else { return nil }
            return SignedInDevice(id: id, name: r["name"] as? String, platform: r["platform"] as? String, app: r["app"] as? String,
                                  userAgent: r["user_agent"] as? String, signedIn: date(r["signed_in"]), lastActive: date(r["last_active"]),
                                  current: r["current"] as? Bool ?? false)
        }
    }

    static func logout(_ backend: Backend, session: String) async throws {
        _ = try await backend.rpc("orbo_device_logout", ["p_session": session])
    }

    /// Postgres timestamps: "2026-12-18T10:24:35.123456+00:00".
    static func date(_ v: Any?) -> Date? {
        guard var s = v as? String else { return nil }
        if let r = s.range(of: #"\.\d+"#, options: .regularExpression) { s.removeSubrange(r) }
        return ISO8601DateFormatter().date(from: s)
    }

    static func guessPlatform(_ ua: String?) -> String {
        let u = (ua ?? "").lowercased()
        if u.contains("appletv") || u.contains("tvos") { return "tvos" }
        if u.contains("android") || u.contains("dalvik") || u.contains("okhttp") { return u.contains("tv") ? "androidtv" : "android" }
        if u.contains("mozilla") { return "web" }
        if u.contains("ipad") { return "ipados" }
        if u.contains("cfnetwork") || u.contains("darwin") || u.contains("iphone") || u.contains("orbo") { return "ios" }
        return ""
    }

    /// Same rules as web `deviceGuess` and Android `Devices.guess`.
    static func guess(_ ua: String?) -> String {
        let u = ua ?? ""
        let l = u.lowercased()
        if l.contains("mozilla") {
            let browser = l.contains("edg/") ? "Edge" : l.contains("firefox") ? "Firefox" : (l.contains("chrome") || l.contains("crios")) ? "Chrome" : l.contains("safari") ? "Safari" : "Browser"
            let os = l.contains("iphone") ? "iPhone" : l.contains("ipad") ? "iPad" : l.contains("android") ? "Android" : l.contains("windows") ? "Windows" : l.contains("mac os") ? "Mac" : l.contains("linux") ? "Linux" : ""
            return os.isEmpty ? browser : "\(browser) · \(os)"
        }
        switch guessPlatform(ua) {
        case "tvos": return "Apple TV"
        case "androidtv": return "Android TV"
        case "android": return "Android"
        case "ipados": return "iPad"
        case "ios": return "iPhone / iPad"
        default: return "?"
        }
    }
}

#if os(iOS)
/// Account → Signed-in devices (APP_SPEC 9.10). Loads once when opened (and on pull-to-refresh); no polling.
struct DevicesView: View {
    @EnvironmentObject var app: AppState
    @State private var items: [SignedInDevice] = []
    @State private var loading = true
    @State private var error: String?
    @State private var confirm: SignedInDevice?
    @State private var confirmAll = false
    @State private var busy = false

    private func ago(_ d: Date?) -> String {
        guard let d else { return "" }
        if Date().timeIntervalSince(d) < 120 { return app.tr("vừa xong", "just now") }
        let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: app.lang); f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }

    private func row(_ d: SignedInDevice) -> some View {
        HStack(spacing: 14) {
            Image(systemName: d.icon).font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.light)
                .frame(width: 34, height: 34).background(Theme.surface.opacity(0.7)).clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(d.title).foregroundColor(Theme.text)
                if let a = d.app, !a.isEmpty { Text(a).font(.caption).foregroundColor(Theme.text.opacity(0.55)) }
                Text(d.current ? app.tr("Thiết bị này", "This device") : app.tr("Hoạt động ", "Active ") + ago(d.lastActive))
                    .font(.caption).foregroundColor(d.current ? Theme.light : Theme.text.opacity(0.55))
            }
            Spacer()
            if !d.current {
                Button(app.tr("Đăng xuất", "Sign out")) { confirm = d }
                    .font(.subheadline.weight(.semibold)).foregroundColor(.red).buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 2)
    }

    var body: some View {
        Form {
            if loading && items.isEmpty {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            } else if let e = error {
                Section { Text(e).foregroundColor(.secondary) }
            } else {
                Section(footer: Text(app.tr("Thiết bị bị đăng xuất sẽ thoát trong vòng 1 giờ.", "A signed-out device is logged out within an hour."))) {
                    ForEach(items) { row($0) }
                }
                Section {
                    Button(role: .destructive) { confirmAll = true } label: {
                        HStack { Text(app.tr("Đăng xuất mọi thiết bị", "Sign out of all devices")); Spacer(); if busy { ProgressView() } }
                    }.disabled(busy)
                }
            }
        }
        .navigationTitle(app.tr("Thiết bị đã đăng nhập", "Signed-in devices"))
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(app.tr("Đăng xuất \(confirm?.title ?? "")?", "Sign out \(confirm?.title ?? "")?"),
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(app.tr("Đăng xuất", "Sign out"), role: .destructive) {
                guard let d = confirm else { return }
                Task {
                    do { try await Devices.logout(app.backend, session: d.id); items.removeAll { $0.id == d.id }; Haptic.success() }
                    catch { self.error = app.authMessage(error) }
                }
            }
        }
        .confirmationDialog(app.tr("Đăng xuất mọi thiết bị, kể cả thiết bị này?", "Sign out of every device, this one included?"),
                            isPresented: $confirmAll, titleVisibility: .visible) {
            Button(app.tr("Đăng xuất mọi thiết bị", "Sign out of all devices"), role: .destructive) {
                Task {
                    busy = true; defer { busy = false }
                    do { try await app.backend.signOut(scope: "global"); await app.signOut() }
                    catch { self.error = app.authMessage(error) }
                }
            }
        }
    }

    private func load() async {
        loading = true; defer { loading = false }
        await Devices.hello(app.backend)
        do { items = try await Devices.list(app.backend); error = nil }
        catch AuthFailure.unavailable { error = app.tr("Danh sách thiết bị chưa được bật trên máy chủ.", "The device list isn't enabled on the server yet.") }
        catch { self.error = app.authMessage(error) }
    }
}

/// Account → Change password (APP_SPEC 9.10). Google accounts can set one here to sign in with email too.
struct ChangePasswordView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var pw = ""
    @State private var pw2 = ""
    @State private var signOutOthers = true
    @State private var busy = false
    @State private var error: String?

    private var valid: Bool { pw.count >= 6 && pw == pw2 }

    var body: some View {
        Form {
            Section(footer: Text(app.tr("Ít nhất 6 ký tự.", "At least 6 characters."))) {
                SecureField(app.tr("Mật khẩu mới", "New password"), text: $pw).textContentType(.newPassword)
                SecureField(app.tr("Nhập lại mật khẩu mới", "Confirm new password"), text: $pw2).textContentType(.newPassword)
                if !pw2.isEmpty && pw != pw2 { Text(app.tr("Hai mật khẩu không khớp.", "The passwords don't match.")).font(.caption).foregroundColor(.red) }
            }
            Section(footer: Text(app.tr("Các thiết bị khác phải đăng nhập lại bằng mật khẩu mới.", "Other devices have to sign in again with the new password."))) {
                Toggle(app.tr("Đăng xuất các thiết bị khác", "Sign out of other devices"), isOn: $signOutOthers)
            }
            if let e = error { Section { Text(e).foregroundColor(.red) } }
            Section {
                Button {
                    Task {
                        busy = true; defer { busy = false }
                        do {
                            try await app.backend.changePassword(pw)
                            if signOutOthers { try? await app.backend.signOut(scope: "others") }
                            app.showToast(app.tr("Đã đổi mật khẩu", "Password changed"))
                            dismiss()
                        } catch { self.error = app.authMessage(error) }
                    }
                } label: { HStack { Text(app.tr("Lưu mật khẩu", "Save password")).bold(); Spacer(); if busy { ProgressView() } } }
                .disabled(!valid || busy)
            }
        }
        .navigationTitle(app.tr("Đổi mật khẩu", "Change password"))
    }
}
#endif
