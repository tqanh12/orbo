import SwiftUI
import AVFoundation
import UserNotifications

@main
struct OrboApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var app = AppState()
    private let downloads = DownloadManager.shared   // not observed here: progress ticks would re-render the whole app
    @State private var introDone = false
    @Environment(\.scenePhase) private var phase

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 600 << 20)   // posters/backdrops: fewer downloads
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setSupportsMultichannelContent(true)
        UNUserNotificationCenter.current().delegate = NotifDelegate.shared
        Notifier.register()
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
            .overlay {
                if app.switchingLanguage {
                    ZStack {
                        Theme.bg.opacity(0.92).ignoresSafeArea()
                        VStack(spacing: 14) {
                            ProgressView().tint(.white).scaleEffect(1.3)
                            Text(app.t("applyingLanguage")).font(.callout).foregroundColor(.white.opacity(0.85))
                            if let e = app.langError { Text(e).font(.caption).foregroundColor(.orange).multilineTextAlignment(.center).padding(.horizontal, 30) }
                        }
                    }.transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: app.switchingLanguage)
            .environmentObject(app)
            .environmentObject(downloads)
            .preferredColorScheme(.dark)
            .task { await app.boot(); await Prefetch.run(app); await app.pullTrackers() }
            .overlay { if let r = app.remote, r.blocked { BlockedView(cfg: r).transition(.opacity) } }
            .sheet(item: $app.showNotice) { n in NoticeSheet(notice: n) }
            .onOpenURL { app.handleAuthURL($0) }
            .sheet(isPresented: Binding(get: { app.recoveryToken != nil }, set: { if !$0 { app.recoveryToken = nil } })) { NewPasswordSheet() }
            .onChange(of: phase) { p in
                if p != .active { Task { await app.flushSaves(); await app.flushHistory() }; Notifier.schedule() }
                else if app.remote == nil || Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastRemote") > 600 {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastRemote"); Task { await app.refreshRemote() }
                }
                if p == .active { Task { await app.pullTrackers() } }
                if p == .active, let cur = app.current, Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastScan") > 3 * 3600 {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastScan")
                    Task { await Notifier.scan(cur) }
                }
            }
        }
    }
}
