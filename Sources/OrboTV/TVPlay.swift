import SwiftUI
import AVKit
import Libmpv

// Playback for Apple TV: source choice (same rules as the phone: StreamPicker, same source for the next episode, reuse last link),
// AVPlayer for MP4 / HLS and mpv (MPVKit) for MKV and for external subtitles. Progress goes to history -> Cinesense / Trakt / Simkl.

struct TVPlayCtx: Identifiable {
    let id = UUID()
    var meta: Meta
    var videoID: String
    var stream: StreamItem
    var url: URL
    var headers: [String: String]?
    var start: Double
    var subs: [SubItem]
    var chosenSub: SubItem?
    var videos: [Video]
    var useMPV: Bool
}

struct TVSeg: Equatable { var kind: String; var start: Double; var end: Double }

@MainActor
extension TVState {
    func isMKV(_ s: StreamItem) -> Bool {
        let ext = s.url?.pathExtension.lowercased() ?? ""
        return ["mkv", "avi", "ts", "webm", "flv", "wmv", "mpg", "mpeg"].contains(ext) || (s.filename?.lowercased().hasSuffix(".mkv") ?? false)
    }

    /// Subtitle for this stream by the profile's language priority (APP_SPEC 3.8): matched file first, then ones the stream addon ships, then the rest.
    func chooseSub(_ subs: [SubItem], _ p: Profile) -> SubItem? {
        guard p.autoSubs, !subs.isEmpty else { return nil }
        for lang in p.subPriority {
            let c = subs.filter { Langs.matches($0.lang, lang) && !$0.bitmap }
            if let m = c.first(where: { $0.matched }) ?? (p.preferLooseSubs ? c.first(where: { $0.stream }) : nil) ?? c.first { return m }
        }
        return nil
    }

    /// Picks the source and subtitle and starts the player. Returns an error text, or nil when it started.
    func play(meta m: Meta, videos: [Video], videoID: String, fromStart: Bool = false, source: StreamItem? = nil, forceMPV: Bool = false, startAt: Double? = nil) async -> String? {
        guard let p = current else { return nil }
        var chosen = source
        var all: [StreamItem] = []
        if chosen == nil {
            if p.stream.reuseLast, let l = p.lastLinks[videoID], let u = URL(string: l) {
                chosen = StreamItem(addon: "", name: "", detail: "", url: u)
            } else {
                all = await AddonClient.collectStreams(addons, type: m.type, id: videoID, wait: max(4, p.stream.timeout))
                let ordered = StreamPicker.order(all, p.stream, pick: p.seriesPicks[m.imdbID])
                chosen = ordered.first
            }
        }
        guard let s = chosen, let url = s.url else { return tr("Không có nguồn phát.", "No playable source.") }
        var subs = s.subs
        for x in await AddonClient.subtitles(addons, type: m.type, id: videoID) where !subs.contains(where: { $0.url == x.url }) { subs.append(x) }
        if Task.isCancelled { return nil }   // Back was pressed while the source was looked for
        let sub = chooseSub(subs, p)
        let h = p.history.filter { $0.videoID == videoID && !$0.completed && $0.progress < 0.95 }.max { $0.watchedAt < $1.watchedAt }
        let start = startAt ?? (fromStart ? 0 : (h?.position ?? 0))
        rememberLink(videoID, url); rememberPick(m, stream: s)
        playCtx = TVPlayCtx(meta: m, videoID: videoID, stream: s, url: url, headers: s.headers, start: (startAt != nil ? start > 1 : start > 30) ? start : 0, subs: subs, chosenSub: sub, videos: videos,
                            useMPV: forceMPV || isMKV(s) || sub != nil)
        TVTrailers.shared.stop()
        if stack.last != .player { stack.append(.player) }
        return nil
    }

    func nextVideoID(after videoID: String, in videos: [Video]) -> String? {
        let eps = videos.filter { ($0.season ?? 0) > 0 && $0.episode != nil }.sorted { ($0.season!, $0.episode!) < ($1.season!, $1.episode!) }
        guard let i = eps.firstIndex(where: { $0.id == videoID }), i + 1 < eps.count else { return nil }
        return eps[i + 1].id
    }

    /// Called by the player: save where it stopped (history -> Cinesense, Trakt, Simkl).
    func saveProgress(_ ctx: TVPlayCtx, position: Double, duration: Double, watched: Double) {
        guard duration > 60, position > 5 else { return }
        record(meta: ctx.meta, videoID: ctx.videoID, position: position, duration: duration, watched: watched)
    }

    /// IntroDB segments (recap / intro / outro) of an episode.
    func loadSegments(_ videoID: String) async -> [TVSeg] {
        let parts = videoID.split(separator: ":").map(String.init)
        guard parts.count == 3, let sn = Int(parts[1]), let ep = Int(parts[2]), parts[0].hasPrefix("tt") else { return [] }
        let urlS = "https://api.introdb.app/segments?imdb_id=\(parts[0])&season=\(sn)&episode=\(ep)"
        var raw = await ResponseCache.shared.get(urlS)
        if raw == nil, let d = await Inflight.shared.data(urlS, { try? await Net.data(urlS) }) { await ResponseCache.shared.set(urlS, d); raw = d }
        guard let d = raw, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        var out: [TVSeg] = []
        for k in ["recap", "intro", "outro"] { if let o = j[k] as? [String: Any], let a = o["start_sec"] as? Double, let b = o["end_sec"] as? Double, b > a { out.append(TVSeg(kind: k, start: a, end: b)) } }
        return out
    }

    var autoNext: Bool { UserDefaults.standard.bool(forKey: "autoNext") }
    var autoSkipIntro: Bool { UserDefaults.standard.bool(forKey: "autoSkipIntro") }
}

struct AudioTrack: Identifiable { let id: String; let title: String; var selected: Bool; var lang: String = "" }

@MainActor
extension TVState {
    /// The film / episode finished: next episode when "autoplay next" is on, else back to the page.
    func playerEnded(_ ctx: TVPlayCtx) {
        if autoNext, ctx.meta.isSeries, let nid = nextVideoID(after: ctx.videoID, in: ctx.videos) {
            Task { if let e = await play(meta: ctx.meta, videos: ctx.videos, videoID: nid) { error = e; if stack.last == .player { stack.removeLast() } } }
        } else if stack.last == .player { stack.removeLast() }
    }
}

