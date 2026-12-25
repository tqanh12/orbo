import SwiftUI
import AVKit
import UIKit

// Apple TV client. UI = the Android TV app ("Orbo Cinema", APP_SPEC 16); data/logic shared with iOS (Models, AddonClient, Backend, Cinesense, Tmdb...).
// Rules: Back never exits the app; the main screen (TVNav, TVRemote) keeps its own selection and never moves by itself; title pages, Settings and the player use tvOS focus.

@main
struct OrboTVApp: App {
    @StateObject private var tv = TVState()
    #if DEBUG
    init() { TVTest.setup() }
    #endif
    var body: some Scene {
        WindowGroup {
            RootTV().environmentObject(tv).preferredColorScheme(.dark).task { await tv.boot() }
        }
    }
}

enum TVRoute: Hashable {
    case detail(Meta, autoPlay: Bool)
    case player
}

@MainActor
final class TVState: ObservableObject {
    enum Phase { case boot, login, profiles, home }
    @Published var phase = Phase.boot
    @Published var profiles: [Profile] = []
    @Published var current: Profile?
    @Published var error: String?
    /// bumped when every row must reload (profile language changed)
    @Published var reloadTick = 0
    @Published var stack: [TVRoute] = []
    /// Which interface this TV uses (per device, key tvUi): "cine" = Orbo Spotlight, "full" = Orbo Cinema; nil = not chosen yet.
    @Published var ui: String? = UserDefaults.standard.string(forKey: "tvUi")
    func setUI(_ m: String) { UserDefaults.standard.set(m, forKey: "tvUi"); ui = m }
    /// Settings row to come back to after the layout was switched there (the whole main screen is built again).
    var keepSettings: String?
    /// When the account's profiles were last read (profile list or a foreground refresh): a refresh waits 30 s, like Android.
    var lastPull = Date.distantPast
    /// What the player is playing (set by `play`, read by the player screen).
    @Published var playCtx: TVPlayCtx?
    var saveTasks: [UUID: Task<Void, Never>] = [:]
    var savesInFlight = 0
    let backend: Backend = {
        #if DEBUG
        if TVTest.on { return TVTestBackend() }
        #endif
        if Config.supabaseURL.isEmpty { return LocalBackend() }
        return SupabaseBackend()
    }()

    var lang: String { current?.language ?? "en" }
    /// The shared texts say "profile" in a few Vietnamese strings; the TV app says "hồ sơ" everywhere.
    func t(_ k: String) -> String {
        let s = Strings.t(k, lang)
        return lang == "vi" ? s.replacingOccurrences(of: "profile", with: "hồ sơ").replacingOccurrences(of: "Profile", with: "Hồ sơ") : s
    }
    func tr(_ vi: String, _ en: String) -> String { lang == "vi" ? vi : en }
    var email: String? { UserDefaults.standard.string(forKey: "tv.email") }

    var addons: [Addon] { (current?.addons ?? [Addon.openSubtitles]).filter { $0.disabled != true } + [Addon.cinemeta] }
    var hidden: Set<String> { Set((current?.hidden ?? []).map { $0.id }) }
    func unhidden(_ l: [Meta]) -> [Meta] { let h = hidden; return l.filter { !h.contains($0.id) && !h.contains($0.imdbID) } }

    func boot() async {
        #if DEBUG
        if TVTest.on { await ResponseCache.shared.clear() }
        #endif
        guard backend.isRemote else { error = "Supabase is not configured for this build."; phase = .login; return }
        if let e = await backend.restore() { UserDefaults.standard.set(e, forKey: "tv.email"); await loadProfiles() } else { phase = .login }
    }
    func signIn(_ email: String, _ pw: String) async {
        error = nil
        do { let e = try await backend.signIn(email: email, password: pw); UserDefaults.standard.set(e, forKey: "tv.email"); await loadProfiles() }
        catch { self.error = t("errInvalid") }
    }
    /// QR login: the phone approved, the server gave a one-time magic-link hash -> own session for this TV.
    func signIn(tokenHash: String) async {
        guard let u = URL(string: Config.supabaseURL + "/auth/v1/verify") else { return }
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["type": "magiclink", "token_hash": tokenHash])
        guard let (d, _) = try? await URLSession.shared.data(for: r), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let a = o["access_token"] as? String else { error = t("errInvalid"); return }
        if let e = await backend.adopt(access: a, refresh: o["refresh_token"] as? String) { UserDefaults.standard.set(e, forKey: "tv.email"); await loadProfiles() }
        else { error = t("errInvalid") }
    }
    func loadProfiles() async {
        let list = (try? await backend.loadProfiles()) ?? []
        profiles = list.sorted { $0.createdKey < $1.createdKey }
        lastPull = Date()
        Trackers.onChange = { [weak self] pid, svc, secret in self?.edit(pid) { $0.setTracker(svc, secret) } }
        syncTrackerSecrets()
        phase = .profiles
        Task { await Devices.hello(backend) }   // shows up in the phone's device list (APP_SPEC 9.10)
    }
    func pick(_ p: Profile) {
        current = p; stack = []
        let before = UserDefaults.standard.string(forKey: "tv.lastProfile")
        UserDefaults.standard.set(p.id.uuidString, forKey: "tv.lastProfile")
        if let before, before != p.id.uuidString { SettingsSync.clearOthers(p.prefs) }   // the previous profile's settings stay with it
        UserDefaults.standard.removeObject(forKey: "mdblistKey")   // was one per device
        AddonClient.cineLang = p.language
        SettingsSync.apply(p.prefs)
        Debrid.onlyDebrid = p.stream.onlyDebrid
        applyDebridKeys()
        phase = .home
        Task { await refreshAddons(); await flushHistory() }
    }
    func switchProfile() { Task { await flushSaves() }; current = nil; stack = []; phase = .profiles; Task { await loadProfiles() } }
    func signOut() async { await backend.signOut(); current = nil; profiles = []; stack = []; phase = .login }
    func open(_ m: Meta, autoPlay: Bool = false) { TVTrailers.shared.stop(); stack.append(.detail(m, autoPlay: autoPlay)) }
}

struct RootTV: View {
    @EnvironmentObject var tv: TVState
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Group {
            if tv.ui == nil && tv.phase != .boot { TVUIChooser() } else {
            switch tv.phase {
            case .boot: TVWordmark(size: 64 * 2)
            case .login: TVLogin()
            case .profiles: TVProfiles().overlay(alignment: .bottom) { TVUpdateNote() }
            case .home: TVMain(tv: tv).id("\(tv.ui ?? "full")|\(tv.current?.id.uuidString ?? "")")
            }
            }
            }.ignoresSafeArea()   // full screen: no tvOS overscan inset (the pages keep their own side padding)
        }
        // Back never leaves the app, on any screen (screens that need Back handle it lower down)
        .onExitCommand { }
        .onOpenURL { u in   // Top Shelf: orbo://detail?id=tt..&type=movie|series&name=..&poster=..
            guard u.scheme == "orbo", u.host == "detail", let c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return }
            func q(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
            guard let id = q("id"), tv.phase == .home else { return }
            tv.stack = []
            tv.open(Meta(id: id, type: q("type") ?? "movie", name: q("name") ?? "", poster: q("poster").flatMap { $0.isEmpty ? nil : $0 }))
        }
        .onAppear { TVLan.shared.tv = tv }
        // back in the app: other devices' changes (add-ons, rows, settings, history) arrive without a restart (APP_SPEC 9.11)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Task { await tv.refreshOnForeground(); await tv.pullTrackers() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in TVTrailers.shared.stop() }
        .onChange(of: tv.phase) { _, p in TVLan.shared.tv = tv; if p == .home { TVLan.shared.start() } else { TVLan.shared.stop() } }
    }
}
