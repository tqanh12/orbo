import SwiftUI
import AuthenticationServices

/// "Continue with Google" through Supabase OAuth (needs the Google provider enabled in the Supabase dashboard).
/// Sign in with Apple / iCloud Keychain need entitlements of a paid developer account, so they are not offered.
@MainActor
final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WebAuth()
    private var session: ASWebAuthenticationSession?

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
