import SwiftUI

struct DownloadItem: Codable, Identifiable {
    var id = UUID()
    var title: String
    var remote: String
    var file: String?
    var progress: Double = 0
    var done = false
    var failed = false
    var paused = false
    var resumeFile: String?
    var bytes: Int64 = 0
    var metaID: String?
    var metaType: String?
    var videoID: String?
    var poster: String?
    var subs: [SavedSub]?
    var metaName: String?
    var season: Int?
    var episode: Int?
    var epName: String?
    /// Started by "smart downloads" (next episode on Wi-Fi), APP_SPEC 17.4.
    var auto: Bool?
}

extension DownloadItem {
    /// Film / series name without an "S1E1" suffix (older downloads only stored the combined title).
    var displayName: String {
        if let n = metaName, !n.isEmpty { return n }
        return title.replacingOccurrences(of: #"\s+S\d+E\d+$"#, with: "", options: .regularExpression)
    }
    private var titleNumbers: (Int, Int)? {
        guard let r = title.range(of: #"S(\d+)E(\d+)$"#, options: .regularExpression) else { return nil }
        let nums = title[r].dropFirst().split(separator: "E").compactMap { Int($0) }
        return nums.count == 2 ? (nums[0], nums[1]) : nil
    }
    var seasonNo: Int? { season ?? titleNumbers?.0 }
    var episodeNo: Int? { episode ?? titleNumbers?.1 }
}

struct SavedSub: Codable, Hashable {
    var lang: String
    var file: String
}

@MainActor
final class DownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = DownloadManager()
    @Published var items: [DownloadItem] = []
    private var session: URLSession!
    private var taskOf: [UUID: URLSessionDownloadTask] = [:]
    /// Set by the app delegate when iOS wakes the app for finished background downloads.
    static var backgroundDone: (() -> Void)?
    static let sessionID = "app.orbo.Orbo.downloads"

    private var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    override init() {
        super.init()
        // Background session: downloads keep going when Orbo is in the background or closed, and the Live Activity
        // shows them on the lock screen (APP_SPEC 17.3).
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        if let d = UserDefaults.standard.data(forKey: "downloads"), let i = try? JSONDecoder().decode([DownloadItem].self, from: d) {
            // unfinished downloads from a previous run come back paused (resume data is kept when the server allowed it),
            // unless the background session is still running them: those are picked up again just below
            items = i.map { var x = $0; if !x.done { x.paused = true; x.failed = false }; return x }
        }
        session.getAllTasks { tasks in
            Task { @MainActor in
                for case let t as URLSessionDownloadTask in tasks {
                    guard let uid = t.taskDescription.flatMap(UUID.init(uuidString:)), let i = self.items.firstIndex(where: { $0.id == uid }), !self.items[i].done else { t.cancel(); continue }
                    if t.state == .running || t.state == .suspended { self.taskOf[uid] = t; self.items[i].paused = false; if t.state == .suspended { t.resume() } }
                }
                self.changed()
            }
        }
    }

    /// Every state change: Live Activity + smart-download bookkeeping.
    private func changed() {
        if #available(iOS 16.1, *) { DownloadActivity.refresh(items, lang: UserDefaults.standard.string(forKey: "lastLang") ?? "en") }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "downloads") }
        changed()
    }

    func item(videoID: String) -> DownloadItem? { items.first { $0.videoID == videoID } }

    func start(title: String, url: URL, meta: Meta, videoID: String, subs: [SubItem], auto: Bool = false) {
        guard self.item(videoID: videoID) == nil else { return }
        var item = DownloadItem(title: title, remote: url.absoluteString)
        if auto { item.auto = true }
        item.metaID = meta.id; item.metaType = meta.type; item.videoID = videoID; item.poster = meta.poster; item.metaName = meta.name
        if meta.type == "series" {
            let v = meta.videos?.first { $0.id == videoID }
            let parts = videoID.split(separator: ":")
            item.season = v?.season ?? (parts.count >= 3 ? Int(parts[parts.count - 2]) : nil)
            item.episode = v?.episode ?? (parts.count >= 3 ? Int(parts[parts.count - 1]) : nil)
            item.epName = v?.title
        }
        let itemID = item.id
        let folder = dir
        Task {
            var saved: [SavedSub] = []
            for (i, s) in subs.prefix(8).enumerated() {
                guard let d = try? await Net.data(s.url, timeout: 25) else { continue }
                let name = "\(itemID.uuidString).\(i).\(s.lang).srt"
                if (try? d.write(to: folder.appendingPathComponent(name))) != nil { saved.append(SavedSub(lang: s.lang, file: name)) }
            }
            if let i = items.firstIndex(where: { $0.id == itemID }) { items[i].subs = saved; persist() }
        }
        items.insert(item, at: 0)
        launch(item.id, resumeData: nil)
        persist()
    }

    private func launch(_ id: UUID, resumeData: Data?) {
        guard let i = items.firstIndex(where: { $0.id == id }), let url = URL(string: items[i].remote) else { return }
        let t = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        t.taskDescription = id.uuidString   // survives app restarts (task identifiers do not)
        taskOf[id] = t
        items[i].paused = false; items[i].failed = false
        t.resume()
    }

    private func resumeURL(_ f: String) -> URL { dir.appendingPathComponent(f) }

    func pause(_ id: UUID) {
        guard let t = taskOf[id], let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].paused = true
        taskOf[id] = nil
        t.cancel { data in
            Task { @MainActor in
                guard let i = self.items.firstIndex(where: { $0.id == id }) else { return }
                if let data {
                    let f = id.uuidString + ".resume"
                    try? data.write(to: self.resumeURL(f))
                    self.items[i].resumeFile = f
                }
                self.persist()
            }
        }
    }

    func resume(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].done else { return }
        var data: Data?
        if let f = items[i].resumeFile { data = try? Data(contentsOf: resumeURL(f)); try? FileManager.default.removeItem(at: resumeURL(f)); items[i].resumeFile = nil }
        launch(id, resumeData: data)
        persist()
    }

    func toggle(_ id: UUID) {
        guard let it = items.first(where: { $0.id == id }), !it.done else { return }
        if it.paused || it.failed { resume(id) } else { pause(id) }
    }

    /// Cancel an unfinished download (the partial file is deleted) or delete a finished one.
    func remove(_ id: UUID) {
        taskOf[id]?.cancel(); taskOf[id] = nil
        if let i = items.firstIndex(where: { $0.id == id }) {
            if let f = items[i].file { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
            if let f = items[i].resumeFile { try? FileManager.default.removeItem(at: resumeURL(f)) }
            for s in items[i].subs ?? [] { try? FileManager.default.removeItem(at: dir.appendingPathComponent(s.file)) }
            items.remove(at: i); persist()
        }
    }

    /// Smart downloads: removes a finished episode file after it was watched (never the one playing right now).
    func removeWatched(videoID: String) {
        guard let it = items.first(where: { $0.videoID == videoID && $0.done }) else { return }
        remove(it.id)
    }

    func localURL(_ item: DownloadItem) -> URL? { item.file.map { dir.appendingPathComponent($0) } }
    func localURL(file: String) -> URL? { dir.appendingPathComponent(file) }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        guard e > 0, let uid = t.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        Task { @MainActor in
            if let i = items.firstIndex(where: { $0.id == uid }) {
                let p = Double(w) / Double(e)
                guard p - items[i].progress >= 0.01 || p >= 1 else { return }   // ≥1% steps: every published change re-renders observers
                items[i].progress = p; items[i].bytes = e
                if taskOf[uid] == nil { taskOf[uid] = t; items[i].paused = false }
                changed()
            }
        }
    }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
        let uidOpt = t.taskDescription.flatMap(UUID.init(uuidString:))
        let ext = t.originalRequest?.url?.pathExtension ?? ""
        let name = UUID().uuidString + "." + (ext.isEmpty || ext.count > 5 ? "mp4" : ext)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? FileManager.default.moveItem(at: loc, to: tmp)
        Task { @MainActor in
            guard let uid = uidOpt, let i = items.firstIndex(where: { $0.id == uid }) else { try? FileManager.default.removeItem(at: tmp); return }
            do {
                try FileManager.default.moveItem(at: tmp, to: dir.appendingPathComponent(name))
                items[i].file = name; items[i].done = true; items[i].progress = 1; items[i].paused = false
            } catch { items[i].failed = true }
            taskOf[uid] = nil
            persist()
        }
    }

    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let uid = t.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        let resume = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor in
            // a user pause cancels the task on purpose: that is not a failure
            if let i = items.firstIndex(where: { $0.id == uid }), !items[i].done, !items[i].paused {
                if let resume { let f = uid.uuidString + ".resume"; try? resume.write(to: resumeURL(f)); items[i].resumeFile = f }   // tap play continues where it stopped
                items[i].failed = true; taskOf[uid] = nil; persist()
            }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in Self.backgroundDone?(); Self.backgroundDone = nil }
    }
}

/// Circular progress button: arrow when idle, ring + pause/play while downloading, check when finished.
struct DownloadRing: View {
    @EnvironmentObject var dl: DownloadManager
    let videoID: String
    var size: CGFloat = 30
    var pad: CGFloat = 8
    let start: () -> Void

    var body: some View {
        let it = dl.item(videoID: videoID)
        Button {
            if let it { if !it.done { dl.toggle(it.id) } } else { start() }
        } label: {
            ZStack {
                if let it {
                    Circle().stroke(Color.white.opacity(0.25), lineWidth: 2.5)
                    if it.done { Image(systemName: "checkmark").font(.system(size: size * 0.45, weight: .bold)) }
                    else {
                        Circle().trim(from: 0, to: max(0.03, it.progress)).stroke(Theme.light, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                        Image(systemName: (it.paused || it.failed) ? "play.fill" : "pause.fill").font(.system(size: size * 0.38))
                    }
                } else { Image(systemName: "arrow.down.to.line").font(.system(size: size * 0.55)) }
            }
            .foregroundColor(.white).frame(width: size, height: size).padding(pad).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct DownloadsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var dl: DownloadManager
    var embedded = false
    @State private var play: PlayRequest?
    @State private var cancelTarget: DownloadItem?

    /// One entry per film / series, in the order of the newest download.
    private var groups: [(key: String, items: [DownloadItem])] {
        var order: [String] = []
        var map: [String: [DownloadItem]] = [:]
        for it in dl.items { let k = it.metaID ?? it.id.uuidString; if map[k] == nil { order.append(k) }; map[k, default: []].append(it) }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if dl.items.isEmpty { Text(app.t("empty")).foregroundColor(.secondary).padding(.top, 40) }
                ForEach(groups, id: \.key) { g in
                    if g.items.first?.metaType == "series" {
                        NavigationLink { DownloadEpisodesView(items: g.items, name: g.items[0].displayName, play: $play) } label: { card(g.items) }.buttonStyle(.plain)
                    } else if let it = g.items.first {
                        card(g.items).onTapGesture { open(it) }
                    }
                }
            }.padding(.horizontal).padding(.vertical, 8)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(embedded ? "" : app.t("downloads"))
        .alert(cancelTarget?.done == true ? app.t("dlDeleteTitle") : app.t("dlCancelTitle"), isPresented: Binding(get: { cancelTarget != nil }, set: { if !$0 { cancelTarget = nil } })) {
            Button(cancelTarget?.done == true ? app.t("delete") : app.t("dlCancel"), role: .destructive) { if let t = cancelTarget { dl.remove(t.id) }; cancelTarget = nil }
            Button(app.t("back"), role: .cancel) { cancelTarget = nil }
        } message: { Text(cancelTarget?.done == true ? app.t("dlDeleteMsg") : app.t("dlCancelMsg")) }
        .fullScreenCover(item: $play) { PlayerScreen(request: $0) }
    }

    /// Wide card: poster on the left, film info on the right.
    private func card(_ items: [DownloadItem]) -> some View {
        let first = items[0]
        let isSeries = first.metaType == "series"
        let doneCount = items.filter { $0.done }.count
        let active = items.filter { !$0.done }
        return HStack(spacing: 14) {
            AsyncImage(url: URL(string: first.poster ?? "")) { $0.resizable().scaledToFill() } placeholder: { Theme.surface }
                .frame(width: 78, height: 117).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 6) {
                Text(first.displayName).font(.headline).foregroundColor(Theme.text).lineLimit(2)
                Text(isSeries ? app.t("filmsSeriesLabel") : app.t("films")).font(.caption).foregroundColor(Theme.text.opacity(0.6))
                if isSeries {
                    Text(String(format: app.t("episodesDownloaded"), doneCount)).font(.subheadline).foregroundColor(Theme.light)
                    if !active.isEmpty { Text(String(format: app.t("episodesDownloading"), active.count)).font(.caption).foregroundColor(.secondary) }
                } else if first.done {
                    Label(app.t("play"), systemImage: "play.fill").font(.subheadline).foregroundColor(Theme.light)
                } else {
                    ProgressView(value: first.progress).tint(Theme.light)
                    Text(first.failed ? app.t("dlFailed") : first.paused ? app.t("dlPaused") : "\(Int(first.progress * 100))%").font(.caption2).foregroundColor(first.failed ? .red : .secondary)
                }
            }
            Spacer(minLength: 0)
            if isSeries { Image(systemName: "chevron.right").foregroundColor(.secondary) }
            else if !first.done {
                Button { dl.toggle(first.id) } label: { Image(systemName: (first.paused || first.failed) ? "play.circle" : "pause.circle").font(.system(size: 28)) }.buttonStyle(.plain)
                Button { cancelTarget = first } label: { Image(systemName: "xmark.circle").font(.system(size: 28)).foregroundColor(.red.opacity(0.9)) }.buttonStyle(.plain)
            } else {
                Button { cancelTarget = first } label: { Image(systemName: "trash").font(.system(size: 20)).foregroundColor(.red.opacity(0.9)) }.buttonStyle(.plain)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
    }

    private func open(_ it: DownloadItem) {
        DownloadsView.open(it, dl: dl, play: $play)
    }

    static func open(_ it: DownloadItem, dl: DownloadManager, play: Binding<PlayRequest?>) {
        guard it.done, let u = dl.localURL(it) else { return }
        let m = Meta(id: it.metaID ?? it.id.uuidString, type: it.metaType ?? "movie", name: it.displayName, poster: it.poster)
        let subs = (it.subs ?? []).compactMap { s in dl.localURL(file: s.file).map { SubItem(id: s.file, url: $0.absoluteString, lang: s.lang, addon: "offline") } }
        play.wrappedValue = PlayRequest(meta: m, videoID: it.videoID ?? it.id.uuidString, title: it.title, url: u, start: 0, extraSubs: subs, offline: true)
    }
}

/// Episodes of one downloaded series, with clear names.
struct DownloadEpisodesView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var dl: DownloadManager
    let items: [DownloadItem]
    let name: String
    @Binding var play: PlayRequest?
    @State private var cancel: DownloadItem?

    private var eps: [DownloadItem] {
        let ids = Set(items.map { $0.id })
        return dl.items.filter { ids.contains($0.id) }.sorted { ($0.seasonNo ?? 0, $0.episodeNo ?? 0) < ($1.seasonNo ?? 0, $1.episodeNo ?? 0) }
    }

    private func label(_ it: DownloadItem) -> String {
        var s = String(format: app.t("seasonEpisode"), it.seasonNo ?? 0, it.episodeNo ?? 0)
        if let n = it.epName, !n.isEmpty { s += " · " + n }
        return s
    }

    var body: some View {
        List {
            ForEach(eps) { it in
                HStack(spacing: 12) {
                    Button { DownloadsView.open(it, dl: dl, play: $play) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(label(it)).foregroundColor(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                            if it.done { Text(app.t("play")).font(.caption).foregroundColor(Theme.light) }
                            else {
                                ProgressView(value: it.progress).tint(Theme.light)
                                Text(it.failed ? app.t("dlFailed") : it.paused ? app.t("dlPaused") : "\(Int(it.progress * 100))%").font(.caption2).foregroundColor(it.failed ? .red : .secondary)
                            }
                        }
                    }.buttonStyle(.plain)
                    Spacer(minLength: 0)
                    if !it.done {
                        Button { dl.toggle(it.id) } label: { Image(systemName: (it.paused || it.failed) ? "play.circle" : "pause.circle").font(.system(size: 26)) }.buttonStyle(.plain)
                        Button { cancel = it } label: { Image(systemName: "xmark.circle").font(.system(size: 26)).foregroundColor(.red.opacity(0.9)) }.buttonStyle(.plain)
                    } else {
                        Button { cancel = it } label: { Image(systemName: "trash").font(.system(size: 20)).foregroundColor(.red.opacity(0.9)) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle(name)
        .alert(cancel?.done == true ? app.t("dlDeleteTitle") : app.t("dlCancelTitle"), isPresented: Binding(get: { cancel != nil }, set: { if !$0 { cancel = nil } })) {
            Button(cancel?.done == true ? app.t("delete") : app.t("dlCancel"), role: .destructive) { if let t = cancel { dl.remove(t.id) }; cancel = nil }
            Button(app.t("back"), role: .cancel) { cancel = nil }
        } message: { Text(cancel?.done == true ? app.t("dlDeleteMsg") : app.t("dlCancelMsg")) }
    }
}
