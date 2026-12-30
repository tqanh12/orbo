import SwiftUI
import WidgetKit

/// Where a widget, an app-icon shortcut or the download Live Activity sends the user (APP_SPEC 17.2).
enum DeepLink: Equatable {
    case search, downloads, home, continueWatching
    case title(type: String, id: String)
    case resume(videoID: String)

    init?(_ url: URL) {
        guard url.scheme == "orbo", let host = url.host else { return nil }
        let parts = url.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        switch host {
        case "open":
            switch parts.first {
            case "search": self = .search
            case "downloads": self = .downloads
            case "continue": self = .continueWatching
            default: self = .home
            }
        case "title": guard parts.count >= 2 else { return nil }; self = .title(type: parts[0], id: parts[1])
        case "resume": guard let v = parts.first else { return nil }; self = .resume(videoID: v)
        default: return nil
        }
    }
}

/// App-wide navigation requests. Kept out of AppState so a push or a tab change does not re-render every view.
@MainActor
final class Nav: ObservableObject {
    static let shared = Nav()
    /// Waiting until a profile is open (cold start: the intro and the profile picker come first).
    @Published var pending: DeepLink?
    @Published var homePath = NavigationPath()
    @Published var tabRequest: Int?
    @Published var openDownloads = false
    @Published var focusSearch = false

    /// true = the URL was one of ours (not an auth callback).
    @discardableResult func open(_ url: URL) -> Bool {
        guard let l = DeepLink(url) else { return false }
        pending = l
        return true
    }
}

/// Long-press on the app icon: Search, Continue watching, Downloads (APP_SPEC 17.2). Titles follow the profile language.
enum QuickActions {
    @MainActor static func install(_ app: AppState) {
        UIApplication.shared.shortcutItems = [
            UIApplicationShortcutItem(type: "orbo.search", localizedTitle: app.t("search"), localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass")),
            UIApplicationShortcutItem(type: "orbo.continue", localizedTitle: app.t("history"), localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "play.circle")),
            UIApplicationShortcutItem(type: "orbo.downloads", localizedTitle: app.t("downloads"), localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: "arrow.down.circle")),
        ]
    }
    static func link(_ item: UIApplicationShortcutItem) -> DeepLink? {
        switch item.type {
        case "orbo.search": return .search
        case "orbo.continue": return .continueWatching
        case "orbo.downloads": return .downloads
        default: return nil
        }
    }
}

/// SwiftUI apps get shortcut presses through a scene delegate (cold launch: in the connection options).
final class OrboSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let item = options.shortcutItem, let l = QuickActions.link(item) { Task { @MainActor in Nav.shared.pending = l } }
    }
    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        guard let l = QuickActions.link(item) else { completionHandler(false); return }
        Task { @MainActor in Nav.shared.pending = l }
        completionHandler(true)
    }
}

/// Writes what the Home-screen widgets show (Continue watching + Top 10) and asks WidgetKit to redraw (APP_SPEC 17.1).
@MainActor
enum WidgetFeed {
    private static var payload = SharedStore.load() ?? SharedStore.Payload()
    private static var pendingWrite: Task<Void, Never>?

    static func continueItems(_ app: AppState) -> [SharedStore.Item] {
        var seen = Set<String>(); let hid = app.hiddenIDs
        let list = (app.current?.history ?? []).filter { !$0.completed && $0.position > 30 && $0.progress < 0.95 && !hid.contains($0.imdb) && seen.insert($0.imdb).inserted }.prefix(8)
        return list.map { h in
            let c = h.videoID.split(separator: ":")
            var label: String?
            let mins = Int(max(0, h.duration - h.position) / 60)
            let left = mins > 0 ? String(format: app.tr("còn %d phút", "%d min left"), mins) : nil
            if h.type == "series", c.count >= 3 { label = ["S\(c[1]) E\(c[2])", left].compactMap { $0 }.joined(separator: " · ") } else { label = left }
            return SharedStore.Item(id: h.imdb, type: h.type, name: h.name, poster: h.poster, videoID: h.videoID, progress: h.progress, label: label)
        }
    }

    /// Continue watching + titles: on profile switch, language switch and whenever the app leaves the foreground.
    static func update(_ app: AppState) {
        payload.signedIn = app.current != nil
        payload.lang = app.lang
        payload.continueTitle = app.t("history")
        payload.topMoviesTitle = app.t("top10MoviesToday")
        payload.topSeriesTitle = app.t("top10SeriesToday")
        payload.continueItems = app.current == nil ? [] : continueItems(app)
        if app.current == nil { payload.topMovies = []; payload.topSeries = [] }
        write()
        if app.current != nil { QuickActions.install(app) } else { UIApplication.shared.shortcutItems = [] }
    }

    /// The Top 10 rows report what they finally show (already filtered: released, kid age, hidden).
    static func top(series: Bool, _ metas: [Meta]) {
        let items = metas.prefix(10).map { SharedStore.Item(id: $0.id, type: $0.type, name: $0.name, poster: $0.poster) }
        if series { guard payload.topSeries != items else { return }; payload.topSeries = items }
        else { guard payload.topMovies != items else { return }; payload.topMovies = items }
        write()
    }

    static func item(id: String) -> SharedStore.Item? {
        (payload.continueItems + payload.topMovies + payload.topSeries).first { $0.id == id }
    }

    /// Several changes in a row become one write and one widget reload.
    private static func write() {
        pendingWrite?.cancel()
        pendingWrite = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            payload.updated = Date().timeIntervalSince1970
            SharedStore.save(payload)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

/// Runs a pending deep link once a profile is open: switches tab, pushes the detail page or starts playback.
struct DeepLinkHost: ViewModifier {
    @EnvironmentObject var app: AppState
    @ObservedObject private var nav = Nav.shared
    @Binding var tab: Int
    @State private var play: PlayRequest?

    func body(content: Content) -> some View {
        content
            .onAppear { run() }
            .onChange(of: nav.pending) { _ in run() }
            .onChange(of: play?.id) { _ in if let r = play { play = nil; app.playing = r } }   // the root shows the player
    }

    private func run() {
        guard let l = nav.pending, app.current != nil else { return }
        nav.pending = nil
        switch l {
        case .home: tab = 0
        case .search: tab = 2; nav.focusSearch = true
        case .downloads: tab = 0; nav.openDownloads = true
        case .title(let type, let id): tab = 0; openDetail(meta(type: type, id: id))
        case .continueWatching:
            tab = 0
            if let h = WidgetFeed.continueItems(app).first, let vid = h.videoID { resume(vid) }
        case .resume(let vid): tab = 0; resume(vid)
        }
    }

    private func meta(type: String, id: String) -> Meta {
        let w = WidgetFeed.item(id: id)
        return Meta(id: id, type: type, name: w?.name ?? "", poster: w?.poster)
    }

    private func openDetail(_ m: Meta) {
        if AppState.isPad { app.padDetail = m } else { nav.homePath.append(m) }
    }

    private func resume(_ vid: String) {
        guard let h = app.current?.history.first(where: { $0.videoID == vid }) else {
            let id = String(vid.split(separator: ":").first ?? "")
            if !id.isEmpty { openDetail(meta(type: vid.contains(":") ? "series" : "movie", id: id)) }
            return
        }
        let base = Meta(id: h.imdb, type: h.type, name: h.name, poster: h.poster)
        Task {
            openDetail(base)   // detail page under the player: leaving the player lands on it (Cane 30/12)
            if let r = await Resume.request(h, base: base, app: app) { play = r }
        }
    }
}
