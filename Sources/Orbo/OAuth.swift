import SwiftUI
import AuthenticationServices
import CryptoKit

/// "Continue with Google" through Supabase OAuth (needs the Google provider enabled in the Supabase dashboard).
/// Sign in with Apple / iCloud Keychain need entitlements of a paid developer account, so they are not offered.
@MainActor
final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WebAuth()
    private var session: ASWebAuthenticationSession?
    func keep(_ s: ASWebAuthenticationSession) { session = s }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }

    func signIn(provider: String, app: AppState) {
        let base = Config.supabaseURL
        guard !base.isEmpty,
              let url = URL(string: "\(base)/auth/v1/authorize?provider=\(provider)&redirect_to=orbo://auth") else { return }
        let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "orbo") { cb, _ in
            guard let cb else { return }
            Task { @MainActor in app.handleAuthURL(cb) }
        }
        s.presentationContextProvider = self
        s.prefersEphemeralWebBrowserSession = false
        session = s
        s.start()
    }
}

/// Google sign-in straight from the app (OAuth code + PKCE with the iOS client): the consent screen shows "Orbo", and
/// `prompt=select_account` always lets you pick (or add) another Google account. The ID token is exchanged with Supabase.
@MainActor
enum GoogleAuth {
    static var isNative: Bool { !Config.googleIOSClientID.isEmpty }
    private static var holder: WebAuth { WebAuth.shared }

    private static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func signIn(app: AppState) async throws {
        guard isNative else { WebAuth.shared.signIn(provider: "google", app: app); return }
        let cid = Config.googleIOSClientID
        let scheme = "com.googleusercontent.apps." + cid.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
        let redirect = scheme + ":/oauth2redirect"
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = b64url(Data(bytes))
        let challenge = b64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: cid), .init(name: "redirect_uri", value: redirect), .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email profile"), .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "prompt", value: "select_account"),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: scheme) { url, err in
                if let url { cont.resume(returning: url) } else { cont.resume(throwing: err ?? URLError(.cancelled)) }
            }
            s.presentationContextProvider = holder
            s.prefersEphemeralWebBrowserSession = false
            holder.keep(s)
            s.start()
        }
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw AuthFailure.other("no code")
        }
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var f = URLComponents()
        f.queryItems = [.init(name: "client_id", value: cid), .init(name: "code", value: code), .init(name: "code_verifier", value: verifier),
                        .init(name: "redirect_uri", value: redirect), .init(name: "grant_type", value: "authorization_code")]
        r.httpBody = Data((f.percentEncodedQuery ?? "").utf8)
        let (d, _) = try await URLSession.shared.data(for: r)
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let idToken = o["id_token"] as? String else {
            throw AuthFailure.other("token exchange")
        }
        try await app.signInWithGoogle(idToken: idToken)
    }
}
