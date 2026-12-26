import SwiftUI
import AVFoundation
import AVKit
import UIKit

/// Trailer inside the focused card / Spotlight picture (APP_SPEC 16.8). Source: IMDb's own trailer file (plain mp4 up to 1080p, no ads),
/// the same query as Android TvTrailerExo. Never takes focus. Settings > Playback "tvTrailers" (default on). Only one trailer at a time.
@MainActor
final class TVTrailers: ObservableObject {
    static let shared = TVTrailers()
    @Published private(set) var url: URL?
    @Published private(set) var forID: String?
    @Published var playing = false
    /// The remote has rested 2 s: the loaded trailer may start, picture and sound together.
    @Published private(set) var go = false
    /// Width / height of the trailer's picture.
    @Published var ratio: CGFloat = 16 / 9
    private var job: Task<Void, Never>?
    private static var cache: [String: URL?] = [:]
    static var on: Bool { UserDefaults.standard.object(forKey: "tvTrailers") as? Bool ?? true }

    /// A title got focus: after 0.7 s (passing through loads nothing) its trailer loads hidden and paused, from 2 s on it plays (Samsung / LG, Cane 24/12).
    func focus(_ m: Meta?) {
        guard let m, Self.on, m.imdbID.hasPrefix("tt") else { stop(); return }
        if forID == m.id { return }
        stop()
        forID = m.id
        job = Task {
            let t0 = Date()
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            let u: URL?
            if let c = Self.cache[m.imdbID] { u = c } else { u = await Self.resolve(m); if !Task.isCancelled { Self.cache[m.imdbID] = .some(u) } }   // a cancelled lookup fails like "no trailer": never remembered
            guard !Task.isCancelled, forID == m.id, u != nil else { return }
            ratio = 16 / 9; url = u
            try? await Task.sleep(nanoseconds: UInt64(max(0, 2 - Date().timeIntervalSince(t0)) * 1e9))
            if !Task.isCancelled { go = true }
        }
    }
    /// Players of the trailer layers still alive: stop() silences them at once, without waiting for SwiftUI to remove the view (the old trailer's sound kept playing for seconds, Cane 25/12).
    static let players = NSHashTable<AVPlayer>.weakObjects()
    func stop() { for p in Self.players.allObjects { p.isMuted = true; p.pause() }; job?.cancel(); job = nil; if url != nil { url = nil }; if forID != nil { forID = nil }; if playing { playing = false }; if go { go = false } }
    func ended() { playing = false; url = nil }   // back to the picture (never an end screen); refocusing the title plays it again

    /// IMDb's own mp4 first; when IMDb has none, the YouTube trailer TMDB lists, through the iOS app's player API (HLS, else the best muxed file).
    static func url(for m: Meta) async -> URL? {
        if let c = cache[m.imdbID] { return c }
        let u = await resolve(m); cache[m.imdbID] = .some(u); return u
    }
    private static func resolve(_ m: Meta) async -> URL? {
        if let u = await imdb(m.imdbID) { return u }
        let lang = AddonClient.cineLang
        var key = await TmdbDetail.load(imdb: m.imdbID, series: m.isSeries, lang: lang, seasons: [])?.trailers.first?.key
        if key == nil, lang != "en" { key = await TmdbDetail.load(imdb: m.imdbID, series: m.isSeries, lang: "en", seasons: [])?.trailers.first?.key }
        guard let key else { return nil }
        return await youtube(key)
    }

    private static func youtube(_ key: String) async -> URL? {
        let ua = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        let client: [String: Any] = ["clientName": "IOS", "clientVersion": "20.10.4", "deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82", "userAgent": ua, "hl": "en", "gl": "US"]
        let body: [String: Any] = ["videoId": key, "context": ["client": client], "contentCheckOk": true, "racyCheckOk": true]
        guard let data = try? JSONSerialization.data(withJSONObject: body), var r = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!) as URLRequest? else { return nil }
        r.httpMethod = "POST"; r.httpBody = data; r.timeoutInterval = 10
        r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.setValue(ua, forHTTPHeaderField: "User-Agent")
        r.setValue("5", forHTTPHeaderField: "X-YouTube-Client-Name"); r.setValue("20.10.4", forHTTPHeaderField: "X-YouTube-Client-Version")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let sd = j["streamingData"] as? [String: Any] else { return nil }
        if let h = sd["hlsManifestUrl"] as? String, let u = URL(string: h) { return u }
        var best: (Int, String)?
        for f in (sd["formats"] as? [[String: Any]]) ?? [] {
            guard let u = f["url"] as? String, (f["mimeType"] as? String ?? "").hasPrefix("video/mp4") else { continue }
            let h = f["height"] as? Int ?? 0
            if best == nil || h > best!.0 { best = (h, u) }
        }
        return best.flatMap { URL(string: $0.1) }
    }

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
    let go: Bool
    var onRatio: (CGFloat) -> Void
    var onPlaying: () -> Void
    var onEnded: () -> Void
    func makeCoordinator() -> Coord { Coord() }
    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        let p = AVPlayer(url: url)
        p.isMuted = false
        TVTrailers.players.add(p)
        v.layer_.player = p
        v.layer_.videoGravity = .resizeAspectFill
        context.coordinator.attach(p, onRatio: onRatio, onPlaying: onPlaying, onEnded: onEnded)
        if go { p.play() }
        return v
    }
    func updateUIView(_ v: PlayerView, context: Context) { if go, !context.coordinator.gone { context.coordinator.gone = true; v.layer_.player?.play() } }
    static func dismantleUIView(_ v: PlayerView, coordinator: Coord) { coordinator.stop(); v.layer_.player?.pause(); v.layer_.player = nil }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var layer_: AVPlayerLayer { layer as! AVPlayerLayer }
        override init(frame: CGRect) { super.init(frame: frame); isUserInteractionEnabled = false; backgroundColor = .clear }
        required init?(coder: NSCoder) { fatalError() }
    }
    final class Coord {
        var obs: NSKeyValueObservation?; var size: NSKeyValueObservation?; var end: NSObjectProtocol?; var gone = false
        func attach(_ p: AVPlayer, onRatio: @escaping (CGFloat) -> Void, onPlaying: @escaping () -> Void, onEnded: @escaping () -> Void) {
            obs = p.observe(\.timeControlStatus, options: [.new]) { pl, _ in if pl.timeControlStatus == .playing { DispatchQueue.main.async { onPlaying() } } }
            size = p.currentItem?.observe(\.presentationSize, options: [.new]) { i, _ in let s = i.presentationSize; if s.width > 0, s.height > 0 { DispatchQueue.main.async { onRatio(s.width / s.height) } } }
            end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in onEnded() }
        }
        func stop() { obs = nil; size = nil; if let e = end { NotificationCenter.default.removeObserver(e) } }
    }
}

/// Shows the trailer of `m` over whatever is under it when it is the focused title; fades in once it really plays.
struct TVTrailerOverlay: View {
    let id: String
    @ObservedObject private var t = TVTrailers.shared
    var body: some View {
        if t.forID == id, let u = t.url {
            TVTrailerLayer(url: u, go: t.go, onRatio: { t.ratio = $0 }, onPlaying: { t.playing = true }, onEnded: { t.ended() })
                .id(u).opacity(t.playing ? 1 : 0).animation(.easeInOut(duration: 0.5), value: t.playing).allowsHitTesting(false)
        }
    }
}

/// Full-screen trailer (detail page "Trailer" button): system player, Back closes it.
struct TVTrailerFull: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController(); let p = AVPlayer(url: url); vc.player = p; p.play(); return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: ()) { vc.player?.pause() }
}
