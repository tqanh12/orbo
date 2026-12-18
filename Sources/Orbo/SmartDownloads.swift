import SwiftUI
import Network
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Smart downloads (APP_SPEC 17.4), off by default, Profile > Downloads and storage.
/// For a series that has downloads on this device: once an episode is watched (≥ 90 %), the next episode is downloaded
/// while on Wi-Fi (queued until Wi-Fi is back), and the watched episode's file is deleted when the player closes.
@MainActor
enum SmartDownloads {
    static let key = "smartDownloads"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }

    private static var handled = Set<String>()
    private static var toDelete = Set<String>()
    private static var queue: [(meta: Meta, video: Video)] = []
    private static var running = false
    private static var onWifi = false
    private static let monitor: NWPathMonitor = {
        let m = NWPathMonitor()
        m.pathUpdateHandler = { p in
            let wifi = p.status == .satisfied && (p.usesInterfaceType(.wifi) || p.usesInterfaceType(.wiredEthernet)) && !p.isExpensive
            Task { @MainActor in onWifi = wifi; if wifi { await drain() } }
        }
        m.start(queue: .global(qos: .utility))
        return m
    }()

    /// Called by AppState.record once an episode counts as watched.
    static func watched(meta: Meta, videoID: String, app: AppState) {
        guard enabled, meta.type == "series", handled.insert(videoID).inserted else { return }
        _ = monitor
        let dl = DownloadManager.shared
        let ids: Set<String> = [meta.id, meta.imdbID]
        guard dl.items.contains(where: { ids.contains($0.metaID ?? "") }) else { return }   // only series downloaded on this device
        if dl.item(videoID: videoID)?.done == true { toDelete.insert(videoID) }
        Task {
            var m = meta
            if (m.videos ?? []).isEmpty, let full = await AddonClient.meta(app.addons, type: "series", id: meta.imdbID) { m = m.merged(with: full) }
            let eps = (m.videos ?? []).filter { ($0.season ?? 0) > 0 }.sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
            guard let i = eps.firstIndex(where: { $0.id == videoID }), i + 1 < eps.count else { return }
            let next = eps[i + 1]
            // only episodes that are out already
            if let r = next.released, let d = ISO8601DateFormatter().date(from: r) ?? Self.day.date(from: String(r.prefix(10))), d > Date() { return }
            guard dl.item(videoID: next.id) == nil, !queue.contains(where: { $0.video.id == next.id }) else { return }
            queue.append((m, next))
            await drain(app)
        }
    }

    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()

    /// The player closed: delete what was watched (never while it could still be playing).
    static func playerClosed() {
        for v in toDelete { DownloadManager.shared.removeWatched(videoID: v) }
        toDelete.removeAll()
    }

    private static weak var lastApp: AppState?

    static func drain(_ app: AppState? = nil) async {
        if let app { lastApp = app }
        guard onWifi, !running, let app = lastApp, !queue.isEmpty else { return }
        running = true; defer { running = false }
        while onWifi, !queue.isEmpty {
            let (m, v) = queue.removeFirst()
            await start(m, v, app: app)
        }
    }

    private static func start(_ m: Meta, _ v: Video, app: AppState) async {
        let prefs = app.current?.stream ?? StreamPrefs()
        let list = app.addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
        let all = await AddonClient.collectStreams(list, type: "series", id: v.id, wait: max(prefs.timeout, 6))
        guard let s = StreamPicker.order(all, prefs, pick: app.seriesPick(m)).first(where: { $0.playable }), var link = s.url else { return }
        if link.scheme == Debrid.scheme {
            guard let real = await Debrid.resolve(link, videoID: v.id) else { return }
            link = real
        }
        // subtitles like a manual download: the stream's own + the first two preferred languages
        var subs = s.subs
        let net = await AddonClient.subtitles(app.addons, type: "series", id: v.id)
        for code in Array((app.current?.subPriority ?? []).prefix(2)) {
            if let b = net.first(where: { Langs.matches($0.lang, code) }) { subs.append(b) }
        }
        let title = "\(m.name) S\(v.season ?? 0)E\(v.episode ?? 0)"
        DownloadManager.shared.start(title: title, url: link, meta: m, videoID: v.id, subs: subs, auto: true)
    }
}

#if canImport(ActivityKit)
/// One Live Activity for all running downloads (lock screen + Dynamic Island), APP_SPEC 17.3. Local updates only
/// (no push server): it moves while Orbo runs or iOS wakes it for the background download session.
@available(iOS 16.1, *)
@MainActor
enum DownloadActivity {
    private static var activity: Activity<DownloadActivityAttributes>?
    private static var last: DownloadActivityAttributes.ContentState?
    private static var lastAt = Date.distantPast
    private static var sawActive = false

    static func refresh(_ items: [DownloadItem], lang: String) {
        if activity == nil { activity = Activity<DownloadActivityAttributes>.activities.first }
        let vi = lang == "vi"
        let unfinished = items.filter { !$0.done }
        let active = unfinished.filter { !$0.paused && !$0.failed }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        if unfinished.isEmpty {
            // all finished (or removed): show "done" for a while if something completed, else close at once
            guard let a = activity else { return }
            let finished = sawActive && items.contains { $0.done }
            let st = DownloadActivityAttributes.ContentState(title: last?.title ?? "Orbo", progress: 1, count: 0, finished: true, paused: false,
                                                            label: vi ? "Đã tải xong" : "Download complete")
            activity = nil; last = nil; sawActive = false
            Task { await a.end(using: finished ? st : nil, dismissalPolicy: finished ? .after(Date().addingTimeInterval(15 * 60)) : .immediate) }
            return
        }
        let front = active.first ?? unfinished[0]
        var name = front.displayName
        if let s = front.seasonNo, let e = front.episodeNo, front.metaType == "series" { name += " · S\(s) E\(e)" }
        let paused = active.isEmpty
        let label: String
        if paused { label = vi ? "Đã tạm dừng" : "Paused" }
        else if active.count > 1 { label = vi ? "Đang tải \(active.count) mục" : "Downloading \(active.count) items" }
        else { label = vi ? "Đang tải" : "Downloading" }
        let st = DownloadActivityAttributes.ContentState(title: name, progress: front.progress, count: active.count, finished: false, paused: paused, label: label)
        if !paused { sawActive = true }
        guard st != last else { return }
        // progress alone: at most every 2 s (ActivityKit has an update budget)
        if let l = last, l.title == st.title, l.count == st.count, l.paused == st.paused, Date().timeIntervalSince(lastAt) < 2 { return }
        last = st; lastAt = Date()
        if let a = activity {
            Task { await a.update(using: st) }
        } else if !paused, UIApplication.shared.applicationState == .active {
            activity = try? Activity.request(attributes: DownloadActivityAttributes(poster: front.poster), contentState: st, pushType: nil)
        }
    }
}
#endif
