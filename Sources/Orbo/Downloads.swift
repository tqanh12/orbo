import SwiftUI

struct DownloadItem: Codable, Identifiable {
    var id = UUID()
    var title: String
    var remote: String
    var file: String?
    var progress: Double = 0
    var done = false
    var failed = false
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

    func start(title: String, url: URL) {
        let item = DownloadItem(title: title, remote: url.absoluteString)
        items.insert(item, at: 0)
        let t = session.downloadTask(with: url)
        tasks[t.taskIdentifier] = item.id
        t.resume()
        persist()
    }

    func remove(_ id: UUID) {
        if let i = items.firstIndex(where: { $0.id == id }) {
            if let f = items[i].file { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
            items.remove(at: i); persist()
        }
    }

    func localURL(_ item: DownloadItem) -> URL? { item.file.map { dir.appendingPathComponent($0) } }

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
                        play = PlayRequest(meta: Meta(id: it.id.uuidString, type: "movie", name: it.title), videoID: it.id.uuidString, title: it.title, url: u, start: 0)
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
