import SwiftUI
import AVKit
import Libmpv

// Playback for Apple TV: source choice (same rules as the phone: StreamPicker, same source for the next episode, reuse last link),
// AVPlayer for MP4 / HLS and mpv (MPVKit) for MKV and for external subtitles. Progress goes to history -> Cinesense / Trakt / Simkl.

extension SubItem {
    /// A track inside the film's file ("embedded:<number>").
    var embedded: Bool { url.hasPrefix("embedded:") }
    /// No readable language (loose files of a stream, release names, tracks without a tag): the group "Unknown".
    var unknown: Bool { stream || (!embedded && noLang) }
    private var noLang: Bool { lang.count > 8 || lang.contains { !$0.isLetter && $0 != "-" && $0 != "_" } }
    /// In this language. A stream's own file counts here too when its language is known, though the list shows it under "Unknown".
    func speaks(_ code: String) -> Bool { !(embedded ? stream : noLang) && Langs.matches(lang, code) }
}

/// Choice of the subtitle, the same rules as the iPhone (`PlayerModel.autoPick`, APP_SPEC 6.6).
struct TVSubPick: Codable {
    var video: String
    var url: String      // "" = subtitles off
    var lang = ""
    var title = ""

    /// The first language of the profile's list that has a subtitle; in it the stream's own loose file, then a track of the file, then the subtitle addons
    /// (a file made for this release first). "Prefer loose" comes before all of it.
    static func auto(_ list: [SubItem], _ prio: [String], preferLoose: Bool) -> SubItem? {
        if preferLoose, let s = list.first(where: { !$0.embedded && $0.unknown }) { return s }
        for c in prio {
            let l = list.filter { c == "unknown" ? $0.unknown : $0.speaks(c) }
            if let s = l.first(where: { !$0.embedded && $0.stream }) ?? l.first(where: { $0.embedded }) ?? l.first(where: { $0.matched }) ?? l.first { return s }
        }
        return nil
    }

    /// The addons' subtitles once each: same address, or the same file name for loose files.
    static func merge(loose: [SubItem], addons: [SubItem]) -> [SubItem] {
        let all = loose.map { s in var x = s; x.stream = true; return x } + addons
        let named = Set(all.filter { $0.stream }.map { $0.addon })
        var seen = Set<String>()
        return all.filter { x in
            if x.bitmap || (x.unknown && !x.stream && named.contains(x.addon)) { return false }   // the same loose file again, listed by its number only
            let file = (x.url.split(separator: "?").first ?? "").split(separator: "/").last.map { ($0.removingPercentEncoding ?? String($0)).lowercased() } ?? ""
            let keys = ["u|" + x.url] + (x.unknown && file.count > 4 ? ["n|" + file] : [])
            guard seen.isDisjoint(with: keys) else { return false }
            seen.formUnion(keys); return true
        }
    }

    // What was picked by hand, per film or episode: on this device only, the newest 200.
    private static var all: [TVSubPick] {
        get { UserDefaults.standard.data(forKey: "subPicks").flatMap { try? JSONDecoder().decode([TVSubPick].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "subPicks") }
    }
    static func saved(_ video: String) -> TVSubPick? { all.first { $0.video == video } }
    static func save(_ video: String, _ s: SubItem?) {
        all = Array(([TVSubPick(video: video, url: s?.url ?? "", lang: s?.lang ?? "", title: s?.id ?? "")] + all.filter { $0.video != video }).prefix(200))
    }
    /// The picked subtitle in this list. The number of a built-in track says nothing when another source plays: there the language and the title decide, then the language.
    func find(_ list: [SubItem]) -> SubItem? {
        guard url.hasPrefix("embedded:") else { return list.first { $0.url == url } }
        let same = list.filter { $0.embedded && $0.lang == lang }
        return same.first { $0.url == url && $0.id == title } ?? same.first { $0.id == title } ?? (lang == "und" ? nil : same.first)
    }
}

struct TVPlayCtx: Identifiable {
    let id = UUID()
    var meta: Meta
    var videoID: String
    var stream: StreamItem
    var url: URL
    var headers: [String: String]?
    var start: Double
    var subs: [SubItem]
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

    /// The subtitle a video starts with (APP_SPEC 6.6): what was picked by hand for it, else the automatic one, nil = none.
    /// Asked twice: with the addons' files before the player starts, and with the whole list once the file's own tracks are known.
    func startSub(_ list: [SubItem], _ m: Meta, _ videoID: String, audio: String? = nil) -> SubItem? {
        guard let p = current else { return nil }
        if let pick = TVSubPick.saved(videoID) {
            if pick.url.isEmpty { return nil }
            if let s = pick.find(list) { return s }
        }
        let series = m.isSeries ? p.seriesPicks[m.imdbID]?.sub : nil
        guard p.autoSubs, series != "off" else { return nil }
        let prio = series.map { s in [s] + p.subPriority.filter { $0 != s } } ?? p.subPriority
        // "Forced only": the film speaks the language of the main subtitle, so only its forced track is wanted
        if let audio, !audio.isEmpty, UserDefaults.standard.bool(forKey: "sub_forced"), let main = p.subPriority.first(where: { $0 != "unknown" }), Langs.matches(audio, main) {
            return list.first { $0.embedded && $0.forced && Langs.matches($0.lang, main) }
        }
        return TVSubPick.auto(list, prio, preferLoose: p.preferLooseSubs)
    }

    /// A subtitle picked (nil = switched off) in the player: kept for this video on this Apple TV, and its language for the rest of the series.
    func subPicked(_ s: SubItem?, _ ctx: TVPlayCtx) {
        TVSubPick.save(ctx.videoID, s)
        rememberPick(ctx.meta, stream: nil, sub: s.map { s in s.unknown ? "unknown" : (current?.subPriority.first { $0 != "unknown" && Langs.matches(s.lang, $0) } ?? s.lang) } ?? "off")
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
        let subs = TVSubPick.merge(loose: s.subs, addons: await AddonClient.subtitles(addons, type: m.type, id: videoID))
        if Task.isCancelled { return nil }   // Back was pressed while the source was looked for
        let h = p.history.filter { $0.videoID == videoID && !$0.completed && $0.progress < 0.95 }.max { $0.watchedAt < $1.watchedAt }
        let start = startAt ?? (fromStart ? 0 : (h?.position ?? 0))
        rememberLink(videoID, url); rememberPick(m, stream: s)
        playCtx = TVPlayCtx(meta: m, videoID: videoID, stream: s, url: url, headers: s.headers, start: (startAt != nil ? start > 1 : start > 30) ? start : 0, subs: subs, videos: videos,
                            useMPV: forceMPV || isMKV(s) || startSub(subs, m, videoID) != nil)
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

