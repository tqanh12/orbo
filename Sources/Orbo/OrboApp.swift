import SwiftUI
import AVFoundation

@main
struct OrboApp: App {
    @StateObject private var app = AppState()
    @StateObject private var downloads = DownloadManager.shared
    @State private var introDone = false
    @Environment(\.scenePhase) private var phase

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setSupportsMultichannelContent(true)
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if !introDone || app.booting {
                    IntroView { withAnimation(.easeInOut(duration: 0.6)) { introDone = true } }
                        .transition(.opacity)
                } else if app.current == nil {
                    GateView().transition(.opacity)
                } else {
                    RootTabView().transition(.opacity)
                }
            }
            .environmentObject(app)
            .environmentObject(downloads)
            .preferredColorScheme(.dark)
            .task { await app.boot() }
            .onOpenURL { app.handleAuthURL($0) }
            .sheet(isPresented: Binding(get: { app.recoveryToken != nil }, set: { if !$0 { app.recoveryToken = nil } })) { NewPasswordSheet() }
            .onChange(of: phase) { p in
                if p != .active { Task { await app.flushHistory() } }
            }
        }
    }
}
