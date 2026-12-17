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
            + (i.codec == "HEVC" ? 5 : 0) + (i.audio.contains("Atmos") ? 3 : 0) + min(i.sizeGB, 99) * 0.01
    }
}

enum StreamPicker {
    /// Playable (direct URL) streams in the order they should be tried.
    static func order(_ all: [StreamItem], _ prefs: StreamPrefs) -> [StreamItem] {
        let direct = all.filter { $0.playable }
        switch prefs.mode {
        case "first":
            return direct
        case "regex":
            let rx = try? NSRegularExpression(pattern: prefs.regex, options: .caseInsensitive)
            let match = direct.filter { s in rx.map { $0.firstMatch(in: s.text, range: NSRange(s.text.startIndex..., in: s.text)) != nil } ?? false }
            return match + direct.filter { s in !match.contains { $0.id == s.id } }
        default: // highest, manual
            return direct.sorted { $0.score > $1.score }
        }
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
    static func collectStreams(_ addons: [Addon], type: String, id: String, wait: Double) async -> [StreamItem] {
        let list = addons.filter { $0.has("stream") }
        guard !list.isEmpty else { return [] }
        let memoKey = list.map { $0.base }.joined(separator: ",") + "|" + type + "|" + id
        if let hit = await StreamMemo.shared.get(memoKey) { return hit }   // prefetched on the detail page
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
                let out = await Debrid.expand(items)   // torrent streams -> debrid entries (only when a TorBox / Real-Debrid key is set)
                await StreamMemo.shared.set(memoKey, out); return out
            }
        }
    }
}
