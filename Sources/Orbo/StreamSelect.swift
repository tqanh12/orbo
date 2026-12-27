import Foundation

struct StreamPrefs: Codable, Hashable {
    var mode = "highest"          // manual | first | highest | regex
    var regex = ""
    var fallback = true
    var timeout = 3.0             // seconds to wait for addons before selecting
    var scope = "all"             // all | movies | series (where auto-play applies)
    var allowedAddons: [String] = []   // addon ids; empty = all
    var reuseLast = false
    var allowP2P = false          // P2P is never used; torrent/infoHash sources stay hidden
    var onlyDebrid = false        // on: the stream list keeps debrid links only (Orbo's own TorBox/RD entries + addon links marked [RD+], [TB+], ⚡...). Default off.
}

extension StreamPrefs {
    /// Missing keys keep their default (profiles saved before a field existed must not lose their other stream settings).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StreamPrefs()
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? d.mode
        regex = (try? c.decodeIfPresent(String.self, forKey: .regex)) ?? d.regex
        fallback = (try? c.decodeIfPresent(Bool.self, forKey: .fallback)) ?? d.fallback
        timeout = (try? c.decodeIfPresent(Double.self, forKey: .timeout)) ?? d.timeout
        scope = (try? c.decodeIfPresent(String.self, forKey: .scope)) ?? d.scope
        allowedAddons = (try? c.decodeIfPresent([String].self, forKey: .allowedAddons)) ?? d.allowedAddons
        reuseLast = (try? c.decodeIfPresent(Bool.self, forKey: .reuseLast)) ?? d.reuseLast
        allowP2P = (try? c.decodeIfPresent(Bool.self, forKey: .allowP2P)) ?? d.allowP2P
        onlyDebrid = (try? c.decodeIfPresent(Bool.self, forKey: .onlyDebrid)) ?? d.onlyDebrid
    }
}

struct StreamInfo {
    var res = 0
    var hdr = false
    var dv = false
    var codec = ""
    var sizeGB = 0.0
    var likelyPlayable = true
    var audio = ""   // "TrueHD Atmos", "DD+ Atmos", "DTS-HD", "Atmos"...

    var label: String {
        var p: [String] = []
        if res >= 2160 { p.append("4K") } else if res > 0 { p.append("\(res)p") }
        if dv { p.append("Dolby Vision") } else if hdr { p.append("HDR") }
        if !codec.isEmpty { p.append(codec) }
        if !audio.isEmpty { p.append(audio) }
        if sizeGB > 0 { p.append(String(format: "%.1f GB", sizeGB)) }
        return p.joined(separator: " · ")
    }
}

extension StreamItem {
    var text: String { name + " " + detail }

    /// Debrid link (APP_SPEC "Only debrid links"): Orbo's own orbo-debrid:// entries, or an addon's http link that goes through a debrid
    /// service (Torrentio/StremThru "[RD+]" "[TB download]", Comet "[RD⚡]", MediaFusion "RD ⚡", or the service's host / resolve path in the URL).
    var isDebrid: Bool {
        guard let u = url else { return false }
        if u.scheme == Debrid.scheme { return true }
        let n = name.lowercased(), s = u.absoluteString.lowercased()
        func m(_ str: String, _ p: String) -> Bool { str.range(of: p, options: .regularExpression) != nil }
        return m(n, StreamItem.debridNameRx) || m(s, StreamItem.debridURLRx)
    }
    static let debridNameRx = "\\[(rd|tb|ad|pm|dl|ed|oc|pio|pkp)[+⚡ ]|\\b(rd|tb|ad|pm|dl|ed|oc)\\s?(\\+|⚡)|debrid|torbox|premiumize|offcloud"
    static let debridURLRx = "real-?debrid|torbox|alldebrid|premiumize|debrid-?link|offcloud|easydebrid|/resolve/|/playback/|/streaming_provider/"

    var info: StreamInfo {
        let t = text.lowercased()
        var i = StreamInfo()
        func has(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
        if has("2160p|\\b4k\\b|\\buhd\\b") { i.res = 2160 }
        else if has("1440p") { i.res = 1440 }
        else if has("1080p|\\bfhd\\b") { i.res = 1080 }
        else if has("720p") { i.res = 720 }
        else if has("480p|\\bsd\\b") { i.res = 480 }
        i.dv = has("dolby.?vision|\\bdovi\\b|\\bdv\\b")
        i.hdr = has("hdr")
        if has("av1") { i.codec = "AV1" }
        else if has("hevc|x265|h\\.?265") { i.codec = "HEVC" }
        else if has("x264|h\\.?264|\\bavc\\b") { i.codec = "H.264" }
        // audio format (same rules on Android): base codec + Atmos
        var au: [String] = []
        if has("truehd") { au.append("TrueHD") }
        else if has("dts.?x\\b") { au.append("DTS:X") }
        else if has("dts.?hd|dts.?ma") { au.append("DTS-HD") }
        else if has("\\bddp|dd\\+|e-?ac-?3|dolby digital plus") { au.append("DD+") }
        if has("atmos") { au.append("Atmos") }
        i.audio = au.joined(separator: " ")
        if let r = t.range(of: "(\\d+(?:[.,]\\d+)?)\\s?(gb|gib|mb|mib)", options: .regularExpression) {
            let s = String(t[r])
            let num = Double(s.components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz ")).first!.replacingOccurrences(of: ",", with: ".")) ?? 0
            i.sizeGB = s.hasSuffix("mb") || s.hasSuffix("mib") ? num / 1024 : num
        }
        let ext = url?.pathExtension.lowercased() ?? ""
        if ["mkv", "avi", "wmv", "flv", "webm", "ts"].contains(ext) || i.codec == "AV1" { i.likelyPlayable = false }
        return i
    }

    var score: Double {
        let i = info
        return (i.likelyPlayable ? 1_000_000 : 0) + Double(i.res) * 100 + (i.dv ? 30 : 0) + (i.hdr ? 20 : 0)
            + (i.codec == "HEVC" ? 5 : 0) + (i.audio.contains("Atmos") ? 3 : 0)
    }
}

extension StreamItem {
    /// Release group of the file ("Show.S01E02.1080p.WEB.h264-NTb.mkv" -> "ntb"), from the file name or the addon's text lines. Empty if none.
    var releaseGroup: String {
        let lines = [filename ?? ""] + detail.components(separatedBy: .newlines) + [name]
        for l in lines where !l.isEmpty {
            guard let m = StreamItem.groupRx.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)),
                  let r = Range(m.range(at: 1), in: l) else { continue }
            let g = l[r].lowercased()
            if !StreamItem.notGroups.contains(g) { return g }
        }
        return ""
    }
    // a release-looking token (episode tag, resolution, codec or source) followed later in the same word by "-GROUP"
    static let groupRx = try! NSRegularExpression(pattern: "(?i)(?:s\\d{1,2}e\\d{1,3}|\\d{3,4}p|x26[45]|h\\.?26[45]|hevc|web|bluray|hdtv)\\S*-([a-z0-9]{2,15})(?:\\.(?:mkv|mp4|avi|m4v|ts))?(?![a-z0-9.])")
    static let notGroups: Set<String> = ["dl", "rip", "hd", "sdr", "hdr", "x264", "x265", "h264", "h265", "hevc", "web", "ma", "audio", "dts", "uhd", "mkv", "mp4"]
}

enum StreamPicker {
    /// The source used for a series, remembered for its next episodes (APP_SPEC "Same source for the next episode").
    static func makePick(_ s: StreamItem, old: SeriesPick?) -> SeriesPick {
        let i = s.info
        var p = old ?? SeriesPick()
        p.addon = s.addon; p.group = s.releaseGroup; p.res = i.res; p.hdr = i.hdr; p.dv = i.dv; p.codec = i.codec; p.debrid = s.isDebrid
        return p
    }
    /// How close a stream is to the remembered one: release group counts most, then quality, then addon.
    static func pickScore(_ s: StreamItem, _ p: SeriesPick) -> Int {
        let i = s.info
        var sc = 0
        if !p.group.isEmpty, s.releaseGroup == p.group { sc += 8 }
        if p.res > 0, i.res == p.res { sc += 4 }
        if s.addon == p.addon { sc += 2 }
        if i.dv == p.dv && i.hdr == p.hdr { sc += 1 }
        if s.isDebrid == p.debrid { sc += 1 }
        if !p.codec.isEmpty, i.codec == p.codec { sc += 1 }
        return sc
    }
    /// Streams like the remembered one go first (same group, or same quality from the same addon), best match first; the rest keep their order.
    static func pickFirst(_ list: [StreamItem], _ pick: SeriesPick?) -> [StreamItem] {
        guard let p = pick, !p.addon.isEmpty else { return list }
        let scored = list.enumerated().map { ($0.offset, $0.element, pickScore($0.element, p)) }
        let good = scored.filter { $0.2 >= 6 }.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }.map { $0.1 }
        let ids = Set(good.map { $0.id })
        return good + list.filter { !ids.contains($0.id) }
    }

    /// Playable (direct URL) streams in the order they should be tried. `pick`: the series' remembered source.
    static func order(_ all: [StreamItem], _ prefs: StreamPrefs, pick: SeriesPick? = nil) -> [StreamItem] {
        pickFirst(baseOrder(all, prefs), pick)
    }
    private static func baseOrder(_ all: [StreamItem], _ prefs: StreamPrefs) -> [StreamItem] {
        let direct = all.filter { $0.playable }
        switch prefs.mode {
        case "first":
            return direct
        case "regex":
            let rx = try? NSRegularExpression(pattern: prefs.regex, options: .caseInsensitive)
            let match = direct.filter { s in rx.map { $0.firstMatch(in: s.text, range: NSRange(s.text.startIndex..., in: s.text)) != nil } ?? false }
            return match + direct.filter { s in !match.contains { $0.id == s.id } }
        default: // highest, manual
            return direct.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }.map { $0.element }
        }
    }
}

/// Smart stream filter + merge (APP_SPEC 5.6d; identical rules on Android and web). Never returns an empty list when the input was not empty.
enum StreamFilter {
    private static let epRx = try! NSRegularExpression(pattern: "(?i)\\bs(\\d{1,2})\\s?e(\\d{1,3})\\b")
    private static let seasonRx = try! NSRegularExpression(pattern: "(?i)\\bs(\\d{1,2})\\b(?!\\s?e\\d)")
    private static let yearRx = try! NSRegularExpression(pattern: "(?<!\\d)(?<!\\d[.,])(19\\d{2}|20\\d{2})(?!\\d)(?!\\s?(?:kbps|mbps|mb|gb|hz|p\\b|k\\b))", options: .caseInsensitive)

    private static func texts(_ s: StreamItem) -> [String] { [s.filename ?? ""] + s.detail.components(separatedBy: .newlines) + [s.name] }
    private static func ints(_ rx: NSRegularExpression, _ str: String, _ g: Int) -> [Int] {
        rx.matches(in: str, range: NSRange(str.startIndex..., in: str)).compactMap { m in Range(m.range(at: g), in: str).flatMap { Int(str[$0]) } }
    }

    /// Wrong episode: the file name / text names an episode (S01E05) or season (S02) that is not the requested one.
    static func wrongEpisode(_ s: StreamItem, season: Int, episode: Int) -> Bool {
        var eps: [(Int, Int)] = [], seasons: [Int] = []
        for t in texts(s) where !t.isEmpty {
            for m in epRx.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
                if let a = Range(m.range(at: 1), in: t), let b = Range(m.range(at: 2), in: t), let x = Int(t[a]), let y = Int(t[b]) { eps.append((x, y)) }
            }
            seasons += ints(seasonRx, t, 1)
        }
        if eps.isEmpty && seasons.isEmpty { return false }
        return !eps.contains { $0.0 == season && $0.1 == episode } && !seasons.contains(season)
    }

    /// Wrong year (movies): release years in the text that are all more than 1 year away from the movie's year (years that belong to the title itself are ignored).
    static func wrongYear(_ s: StreamItem, year: Int, title: String?) -> Bool {
        let tl = (title ?? "").lowercased()
        var ys = Set<Int>()
        for t in texts(s) where !t.isEmpty { for y in ints(yearRx, t, 1) where !tl.contains(String(y)) { ys.insert(y) } }
        return !ys.isEmpty && !ys.contains { abs($0 - year) <= 1 }
    }

    static func clean(_ list: [StreamItem], type: String, id: String, year: Int?, title: String?) -> [StreamItem] {
        guard list.count > 1 else { return list }
        var kept = list
        let parts = id.split(separator: ":")
        if type == "series", parts.count >= 3, let se = Int(parts[parts.count - 2]), let ep = Int(parts[parts.count - 1]) {
            kept = kept.filter { !wrongEpisode($0, season: se, episode: ep) }
        } else if type == "movie", let y = year, y > 1900 {
            kept = kept.filter { !wrongYear($0, year: y, title: title) }
        }
        if kept.isEmpty { kept = list }
        // merge duplicates: same link, same torrent hash, or same file name + size on the same host; the first one stays and takes over what it lacks
        var out: [StreamItem] = [], index: [String: Int] = [:]
        for s in kept {
            var keys: [String] = []
            if let u = s.url { keys.append("u:" + u.absoluteString) } else if let h = s.infoHash?.lowercased(), !h.isEmpty { keys.append("h:" + h) }
            if let f = s.filename?.lowercased(), !f.isEmpty, let z = s.videoSize { keys.append("f:\(f)|\(z)|\(s.url?.host ?? "")") }
            if let i = keys.compactMap({ index[$0] }).first {
                var m = out[i]
                if m.filename == nil { m.filename = s.filename }
                if m.videoSize == nil { m.videoSize = s.videoSize }
                if m.videoHash == nil { m.videoHash = s.videoHash }
                for x in s.subs where !m.subs.contains(where: { $0.url == x.url }) { m.subs.append(x) }
                if s.addon != m.addon, !m.detail.contains("＋ " + s.addon) { m.detail += (m.detail.isEmpty ? "" : "\n") + "＋ " + s.addon }
                out[i] = m
                for k in keys { index[k] = i }
            } else {
                for k in keys { index[k] = out.count }
                out.append(s)
            }
        }
        return out
    }
}

actor StreamCollector {
    private var items: [(Int, [StreamItem])] = []
    private var done = 0
    func add(_ i: Int, _ s: [StreamItem]) { items.append((i, s)); done += 1 }
    func snapshot() -> ([StreamItem], Int) { (items.sorted { $0.0 < $1.0 }.flatMap { $0.1 }, done) }
}

actor StreamMemo {
    static let shared = StreamMemo()
    private var m: [String: (Date, [StreamItem])] = [:]
    func get(_ k: String) -> [StreamItem]? { if let e = m[k], Date().timeIntervalSince(e.0) < 600, !e.1.isEmpty { return e.1 }; return nil }
    func set(_ k: String, _ v: [StreamItem]) {
        guard !v.isEmpty else { return }
        m = m.filter { Date().timeIntervalSince($0.value.0) < 600 }   // expired lists were never removed: grew all session long
        m[k] = (Date(), v)
    }
    func clear() { m.removeAll() }
}

extension AddonClient {
    /// Collect streams from the addons; returns after `wait` seconds if at least one stream is in, else keeps waiting (max 25s).
    static func collectStreams(_ addons: [Addon], type: String, id: String, wait: Double, year: Int? = nil, title: String? = nil) async -> [StreamItem] {
        let list = addons.filter { $0.has("stream") }
        guard !list.isEmpty else { return [] }
        let memoKey = list.map { $0.base }.joined(separator: ",") + "|" + type + "|" + id
        if let hit = await StreamMemo.shared.get(memoKey) { return debridOnly(hit) }   // prefetched on the detail page
        let col = StreamCollector()
        for (i, a) in list.enumerated() {
            Task { await col.add(i, await streams([a], type: type, id: id)) }
        }
        let start = Date()
        while true {
            try? await Task.sleep(nanoseconds: 150_000_000)
            let (items, done) = await col.snapshot()
            let el = Date().timeIntervalSince(start)
            if done == list.count || (el >= wait && !items.isEmpty) || el > 25 {
                let out = StreamFilter.clean(await Debrid.expand(items), type: type, id: id, year: year, title: title)   // torrent streams -> debrid entries (only when a TorBox / Real-Debrid key is set); then drop wrong episode/year, merge duplicates
                await StreamMemo.shared.set(memoKey, out); return debridOnly(out)
            }
        }
    }

    /// Profile toggle "Only debrid links" (off by default): drop every stream that does not go through a debrid service.
    /// Applied after the memo, so switching the toggle takes effect at once.
    static func debridOnly(_ items: [StreamItem]) -> [StreamItem] { Debrid.onlyDebrid ? items.filter { $0.isDebrid } : items }
}
