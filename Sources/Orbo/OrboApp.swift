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
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in MemoryTrim.run() }
        UISwitch.appearance().onTintColor = UIColor(Theme.brand)   // toggles keep the Orbo purple (Cane 18/12)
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
            .scrollIndicators(.hidden)   // no white scroll bar on the right edge anywhere (Cane 29/12; the web hides it too)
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
            .onChange(of: app.currentID) { _ in WidgetFeed.update(app) }
            .onChange(of: app.langTick) { _ in WidgetFeed.update(app) }
            .environmentObject(app)
            .environmentObject(downloads)
            .preferredColorScheme(.dark)
            .toggleStyle(SwitchToggleStyle(tint: Theme.brand))
            .task { await app.boot(); await Prefetch.run(app); await app.pullTrackers() }
            .overlay { if let r = app.remote, r.blocked { BlockedView(cfg: r).transition(.opacity) } }
            .sheet(item: $app.showNotice) { n in NoticeSheet(notice: n) }
            .onOpenURL { if !Nav.shared.open($0) { app.handleAuthURL($0) } }   // widgets / Live Activity use orbo://title|resume|open (APP_SPEC 17)
            .sheet(isPresented: Binding(get: { app.recoveryToken != nil }, set: { if !$0 { app.recoveryToken = nil } })) { NewPasswordSheet() }
            .onChange(of: phase) { p in
                if p != .active { Task { await app.flushSaves(); await app.flushHistory() }; Notifier.schedule(); WidgetFeed.update(app) }
                if p == .background { MemoryTrim.run() }   // a long stay in the background must not keep hundreds of MB of decoded images
                else if app.remote == nil || Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastRemote") > 600 {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastRemote"); Task { await app.refreshRemote() }
                }
                if p == .active { Task { await app.refreshOnForeground(); await app.pullTrackers() } }   // other devices' changes (APP_SPEC 9.11)
                if p == .active, let cur = app.current, Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastScan") > 3 * 3600 {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastScan")
                    Task { await Notifier.scan(cur) }
                }
            }
        }
    }
}


/// Drops the in-memory caches (decoded images, prefetched metas, response copies). Everything is still on disk (URLCache / ResponseCache),
/// so nothing is downloaded again. Runs when the app goes to the background and on a memory warning (APP_SPEC "Memory").
enum MemoryTrim {
    static func run() {
        ImageLoader.trim(); LogoTone.trim(); DetailMemo.trim(); MetaPrefetch.trim()
        URLCache.shared.removeAllCachedResponses(onlyMemory: ())
        Task { await ResponseCache.shared.trimMemory() }
    }
}

private extension URLCache {
    /// Empties the RAM part only: setting the memory capacity to 0 and back releases it without touching the disk cache.
    func removeAllCachedResponses(onlyMemory: Void) { let c = memoryCapacity; memoryCapacity = 0; memoryCapacity = c }
}
