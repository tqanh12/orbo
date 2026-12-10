import SwiftUI

@main
struct OrboApp: App {
    @State private var stage: Stage = .intro
    @State private var profile: String?

    enum Stage { case intro, login, profiles, main }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Theme.bg.ignoresSafeArea()
                switch stage {
                case .intro: IntroView { stage = .login }
                case .login: LoginView { stage = .profiles }
                case .profiles: ProfilePickerView { profile = $0; stage = .main }
                case .main: RootTabView(profile: profile ?? "")
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
