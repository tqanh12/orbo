import SwiftUI

struct DownloadItem: Codable, Identifiable {
    var id = UUID()
    var title: String
    var remote: String
    var file: String?
    var progress: Double = 0
    var done = false
    var failed = false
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

    private var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    override init() {
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        if let d = UserDefaults.standard.data(forKey: "downloads"), let i = try? JSONDecoder().decode([DownloadItem].self, from: d) {
            items = i.map { var x = $0; if !x.done { x.failed = true }; return x }
        }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: "downloads") }
    }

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
        let t = session.downloadTask(with: url)
        tasks[t.taskIdentifier] = item.id
        t.resume()
        persist()
    }

    func remove(_ id: UUID) {
        if let i = items.firstIndex(where: { $0.id == id }) {
            if let f = items[i].file { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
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
            if let uid = tasks[id], let i = items.firstIndex(where: { $0.id == uid }) { items[i].progress = Double(w) / Double(e) }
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
                items[i].file = name; items[i].done = true; items[i].progress = 1
            } catch { items[i].failed = true }
            persist()
        }
    }

    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return }
        let id = t.taskIdentifier
        Task { @MainActor in
            if let uid = tasks[id], let i = items.firstIndex(where: { $0.id == uid }), !items[i].done { items[i].failed = true; persist() }
        }
    }
}

struct DownloadsView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var dl: DownloadManager
    var embedded = false
    @State private var play: PlayRequest?

    var body: some View {
        List {
            if dl.items.isEmpty { Text(app.t("empty")).foregroundColor(.secondary) }
            ForEach(dl.items) { it in
                Button {
                    if it.done, let u = dl.localURL(it) {
                        let m = Meta(id: it.metaID ?? it.id.uuidString, type: it.metaType ?? "movie", name: it.title, poster: it.poster)
                        let subs = (it.subs ?? []).compactMap { s in dl.localURL(file: s.file).map { SubItem(id: s.file, url: $0.absoluteString, lang: s.lang, addon: "offline") } }
                        play = PlayRequest(meta: m, videoID: it.videoID ?? it.id.uuidString, title: it.title, url: u, start: 0, extraSubs: subs, offline: true)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(it.title).foregroundColor(Theme.text)
                        if it.done { Text(app.t("play")).font(.caption).foregroundColor(Theme.light) }
                        else if it.failed { Text("✕").font(.caption).foregroundColor(.red) }
                        else { ProgressView(value: it.progress) }
                    }
                }
                .swipeActions { Button(app.t("delete"), role: .destructive) { dl.remove(it.id) } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(embedded ? "" : app.t("downloads"))
        .fullScreenCover(item: $play) { PlayerScreen(request: $0) }
    }
}
