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
    private var tasks: [Int: UUID] = [:]
    private var taskOf: [UUID: URLSessionDownloadTask] = [:]

    private var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    override init() {
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        if let d = UserDefaults.standard.data(forKey: "downloads"), let i = try? JSONDecoder().decode([DownloadItem].self, from: d) {
            // unfinished downloads from a previous run come back paused (resume data is kept when the server allowed it)
            items = i.map { var x = $0; if !x.done { x.paused = true; x.failed = false }; return x }
        }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "downloads") }
    }

    func item(videoID: String) -> DownloadItem? { items.first { $0.videoID == videoID } }

    func start(title: String, url: URL, meta: Meta, videoID: String, subs: [SubItem]) {
        var item = DownloadItem(title: title, remote: url.absoluteString)
        item.metaID = meta.id; item.metaType = meta.type; item.videoID = videoID; item.poster = meta.poster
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
        tasks[t.taskIdentifier] = id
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

    func localURL(_ item: DownloadItem) -> URL? { item.file.map { dir.appendingPathComponent($0) } }
    func localURL(file: String) -> URL? { dir.appendingPathComponent(file) }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        let id = t.taskIdentifier
        guard e > 0 else { return }
        Task { @MainActor in
            if let uid = tasks[id], let i = items.firstIndex(where: { $0.id == uid }) { items[i].progress = Double(w) / Double(e); items[i].bytes = e }
        }
    }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo loc: URL) {
        let id = t.taskIdentifier
        let ext = t.originalRequest?.url?.pathExtension ?? ""
        let name = UUID().uuidString + "." + (ext.isEmpty || ext.count > 5 ? "mp4" : ext)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? FileManager.default.moveItem(at: loc, to: tmp)
        Task { @MainActor in
            guard let uid = tasks[id], let i = items.firstIndex(where: { $0.id == uid }) else { return }
            do {
                try FileManager.default.moveItem(at: tmp, to: dir.appendingPathComponent(name))
                items[i].file = name; items[i].done = true; items[i].progress = 1; items[i].paused = false
            } catch { items[i].failed = true }
            taskOf[uid] = nil
            persist()
        }
    }

    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return }
        let id = t.taskIdentifier
        Task { @MainActor in
            // a user pause cancels the task on purpose: that is not a failure
            if let uid = tasks[id], let i = items.firstIndex(where: { $0.id == uid }), !items[i].done, !items[i].paused { items[i].failed = true; persist() }
        }
    }
}

/// Circular progress button: arrow when idle, ring + pause/play while downloading, check when finished.
struct DownloadRing: View {
    @EnvironmentObject var dl: DownloadManager
    let videoID: String
    var size: CGFloat = 30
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
            .foregroundColor(.white).frame(width: size, height: size).padding(8).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct DownloadsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var dl: DownloadManager
    var embedded = false
    @State private var play: PlayRequest?
    @State private var cancelTarget: DownloadItem?

    var body: some View {
        List {
            if dl.items.isEmpty { Text(app.t("empty")).foregroundColor(.secondary) }
            ForEach(dl.items) { it in
                HStack(spacing: 12) {
                    Button { open(it) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(it.title).foregroundColor(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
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
                        Button { cancelTarget = it } label: { Image(systemName: "xmark.circle").font(.system(size: 26)).foregroundColor(.red.opacity(0.9)) }.buttonStyle(.plain)
                    } else {
                        Button { cancelTarget = it } label: { Image(systemName: "trash").font(.system(size: 20)).foregroundColor(.red.opacity(0.9)) }.buttonStyle(.plain)
                    }
                }
                .swipeActions { Button(app.t("delete"), role: .destructive) { dl.remove(it.id) } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .safeAreaInset(edge: .top, spacing: 0) {
            Capsule().fill(Color.white.opacity(0.85)).frame(width: 44, height: 5).padding(.top, 8).padding(.bottom, 4).frame(maxWidth: .infinity)
        }
        .navigationTitle(embedded ? "" : app.t("downloads"))
        .alert(cancelTarget?.done == true ? app.t("dlDeleteTitle") : app.t("dlCancelTitle"), isPresented: Binding(get: { cancelTarget != nil }, set: { if !$0 { cancelTarget = nil } })) {
            Button(cancelTarget?.done == true ? app.t("delete") : app.t("dlCancel"), role: .destructive) { if let t = cancelTarget { dl.remove(t.id) }; cancelTarget = nil }
            Button(app.t("back"), role: .cancel) { cancelTarget = nil }
        } message: { Text(cancelTarget?.done == true ? app.t("dlDeleteMsg") : app.t("dlCancelMsg")) }
        .fullScreenCover(item: $play) { PlayerScreen(request: $0) }
    }

    private func open(_ it: DownloadItem) {
        guard it.done, let u = dl.localURL(it) else { return }
        let m = Meta(id: it.metaID ?? it.id.uuidString, type: it.metaType ?? "movie", name: it.title, poster: it.poster)
        let subs = (it.subs ?? []).compactMap { s in dl.localURL(file: s.file).map { SubItem(id: s.file, url: $0.absoluteString, lang: s.lang, addon: "offline") } }
        play = PlayRequest(meta: m, videoID: it.videoID ?? it.id.uuidString, title: it.title, url: u, start: 0, extraSubs: subs, offline: true)
    }
}
