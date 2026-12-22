import SwiftUI
import AVFoundation
import UIKit

/// Trailer inside the focused card / Spotlight picture (APP_SPEC 16.8). Source: IMDb's own trailer file (plain mp4 up to 1080p, no ads),
/// the same query as Android TvTrailerExo. Never takes focus. Settings > Playback "tvTrailers" (default on). Only one trailer at a time.
@MainActor
final class TVTrailers: ObservableObject {
    static let shared = TVTrailers()
    @Published private(set) var url: URL?
    @Published private(set) var forID: String?
    @Published var playing = false
    private var job: Task<Void, Never>?
    private static var cache: [String: URL?] = [:]
    static var on: Bool { UserDefaults.standard.object(forKey: "tvTrailers") as? Bool ?? true }

    /// A title got focus: after 0.25 s (so passing through loads nothing) its trailer starts loading hidden; it shows once it really plays.
    func focus(_ m: Meta?) {
        guard let m, Self.on, m.imdbID.hasPrefix("tt") else { stop(); return }
        if forID == m.id { return }
        stop()
        forID = m.id
        job = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let u: URL?
            if let c = Self.cache[m.imdbID] { u = c } else { u = await Self.imdb(m.imdbID); Self.cache[m.imdbID] = .some(u) }
            guard !Task.isCancelled, forID == m.id else { return }
            url = u
        }
    }
    func stop() { job?.cancel(); job = nil; url = nil; forID = nil; playing = false }
    func ended() { playing = false; url = nil }   // back to the picture (never an end screen); refocusing the title plays it again

    private static func imdb(_ id: String) async -> URL? {
        let q = "query T($id: ID!) { title(id: $id) { latestTrailer { playbackURLs { displayName { value } videoMimeType url } } } }"
        guard let body = try? JSONSerialization.data(withJSONObject: ["operationName": "T", "query": q, "variables": ["id": id]]),
              var r = URLRequest(url: URL(string: "https://api.graphql.imdb.com/")!) as URLRequest? else { return nil }
        r.httpMethod = "POST"; r.httpBody = body; r.timeoutInterval = 10
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("imdb-web-next-localized", forHTTPHeaderField: "x-imdb-client-name")
        r.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let t = ((j["data"] as? [String: Any])?["title"] as? [String: Any])?["latestTrailer"] as? [String: Any],
              let urls = t["playbackURLs"] as? [[String: Any]] else { return nil }
        var best: (Int, String)?
        for u in urls where u["videoMimeType"] as? String == "MP4" {
            let name = ((u["displayName"] as? [String: Any])?["value"] as? String) ?? ""
            let h = name.range(of: "\\d{3,4}(?=p)", options: .regularExpression).flatMap { Int(name[$0]) } ?? (name.lowercased() == "sd" ? 480 : 0)
            if h > 1080 { continue }
            if best == nil || h > best!.0, let s = u["url"] as? String { best = (h, s) }
        }
        return best.flatMap { URL(string: $0.1) }
    }
}

/// The picture layer of a trailer (fills its box, centred, no zoom beyond covering). Sound on; reports when frames really play and when it ends.
struct TVTrailerLayer: UIViewRepresentable {
    let url: URL
    var onPlaying: () -> Void
    var onEnded: () -> Void
    func makeCoordinator() -> Coord { Coord() }
    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        let p = AVPlayer(url: url)
        p.isMuted = false
        v.layer_.player = p
        v.layer_.videoGravity = .resizeAspectFill
        context.coordinator.attach(p, onPlaying: onPlaying, onEnded: onEnded)
        p.play()
        return v
    }
    func updateUIView(_ v: PlayerView, context: Context) {}
    static func dismantleUIView(_ v: PlayerView, coordinator: Coord) { coordinator.stop(); v.layer_.player?.pause(); v.layer_.player = nil }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var layer_: AVPlayerLayer { layer as! AVPlayerLayer }
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; backgroundColor = .clear }
        required init?(coder: NSCoder) { fatalError() }
    }
    final class Coord {
        var obs: NSKeyValueObservation?; var end: NSObjectProtocol?; var stopped = false
        func attach(_ p: AVPlayer, onPlaying: @escaping () -> Void, onEnded: @escaping () -> Void) {
            obs = p.observe(\.timeControlStatus, options: [.new]) { pl, _ in if pl.timeControlStatus == .playing { DispatchQueue.main.async { onPlaying() } } }
            end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in onEnded() }
        }
        func stop() { stopped = true; obs = nil; if let e = end { NotificationCenter.default.removeObserver(e) } }
    }
}

/// Shows the trailer of `m` over whatever is under it when it is the focused title; fades in once it really plays.
struct TVTrailerOverlay: View {
    let id: String
    @ObservedObject private var t = TVTrailers.shared
    var body: some View {
        if t.forID == id, let u = t.url {
            TVTrailerLayer(url: u, onPlaying: { t.playing = true }, onEnded: { t.ended() })
                .id(u).opacity(t.playing ? 1 : 0).animation(.easeInOut(duration: 0.5), value: t.playing).allowsHitTesting(false)
        }
    }
}
