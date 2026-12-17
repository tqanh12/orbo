import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// App colour presets (APP_SPEC 1.4 "App colour"). White is the default; "purple" is the original blue-violet look.
/// Every coloured UI piece reads Theme.*, so a later theme feature only adds presets / fields here.
struct Palette {
    var bg: UInt32, deep: UInt32, surface: UInt32, accent: UInt32, light: UInt32, text: UInt32
    /// intro orb: halo glow, mid ring, bright rim; second = the second stop of accent gradients (poster wall glow)
    var glow: UInt32, orbMid: UInt32, rim: UInt32, second: UInt32
    /// soft light the orb casts on the intro background (centre of the radial background)
    var ambient: UInt32
    /// text / icons drawn on an accent-filled background
    var onAccentDark: Bool
}

enum AccentPreset: String, CaseIterable, Identifiable {
    case white, purple, red, green, yellow, blue
    var id: String { rawValue }
    static let key = "orbo.accent"
    static var current: AccentPreset { AccentPreset(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .white }
    var nameKey: String { "color" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var palette: Palette {
        switch self {
        case .white:  return Palette(bg: 0x000000, deep: 0x0E0E10, surface: 0x1C1C20, accent: 0xF2F2F2, light: 0xD9D9D9, text: 0xF5F5F5, glow: 0xFFFFFF, orbMid: 0x1A1A1A, rim: 0xFFFFFF, second: 0x9A9A9A, ambient: 0x2A2A2E, onAccentDark: true)
        case .purple: return Palette(bg: 0x02030D, deep: 0x0B0F35, surface: 0x10165A, accent: 0x4658F0, light: 0x8FA6FF, text: 0xDFE6FF, glow: 0x6A7BFF, orbMid: 0x10165A, rim: 0xCFE0FF, second: 0x8A4DFF, ambient: 0x0B0F35, onAccentDark: false)
        case .red:    return Palette(bg: 0x000000, deep: 0x140607, surface: 0x2A1012, accent: 0xE5484D, light: 0xFF9A9A, text: 0xFFE8E8, glow: 0xFF5A5F, orbMid: 0x3A0B0E, rim: 0xFFD6D6, second: 0xFF7A45, ambient: 0x2E0C0F, onAccentDark: false)
        case .green:  return Palette(bg: 0x000000, deep: 0x06140B, surface: 0x10291A, accent: 0x2FBF71, light: 0x8FE3B5, text: 0xE4FFEF, glow: 0x3DDC84, orbMid: 0x0B3A1F, rim: 0xD6FFE8, second: 0x22C3A6, ambient: 0x0C2E19, onAccentDark: true)
        case .yellow: return Palette(bg: 0x000000, deep: 0x141106, surface: 0x2A2410, accent: 0xF2C94C, light: 0xFFE08A, text: 0xFFF8E1, glow: 0xFFD54F, orbMid: 0x3A300B, rim: 0xFFF4CC, second: 0xFF9F1C, ambient: 0x2E270C, onAccentDark: true)
        case .blue:   return Palette(bg: 0x000000, deep: 0x06101C, surface: 0x0F2236, accent: 0x2F80ED, light: 0x8CC3FF, text: 0xE3F1FF, glow: 0x4DA3FF, orbMid: 0x0B2547, rim: 0xD6ECFF, second: 0x00C2FF, ambient: 0x0C2140, onAccentDark: false)
        }
    }
    var swatch: Color { Color(hex: palette.accent) }
}

enum Theme {
    private(set) static var preset = AccentPreset.current
    private static var p = preset.palette
    /// Changes the app colour (stored per device). Views re-read Theme.* on their next render (AppState publishes the change).
    static func set(_ a: AccentPreset) { UserDefaults.standard.set(a.rawValue, forKey: AccentPreset.key); preset = a; p = a.palette }
    static var bg: Color { Color(hex: p.bg) }
    static var deep: Color { Color(hex: p.deep) }
    static var surface: Color { Color(hex: p.surface) }
    static var accent: Color { Color(hex: p.accent) }
    static var light: Color { Color(hex: p.light) }
    static var text: Color { Color(hex: p.text) }
    static var glow: Color { Color(hex: p.glow) }
    static var orbMid: Color { Color(hex: p.orbMid) }
    static var rim: Color { Color(hex: p.rim) }
    static var second: Color { Color(hex: p.second) }
    static var ambient: Color { Color(hex: p.ambient) }
    static var onAccent: Color { p.onAccentDark ? .black : .white }
    /// Continue-watching progress bar keeps the original blue -> violet gradient in every preset ("heritage", Cane 17/12).
    static let heritageBar = [Color(hex: 0x4658F0), Color(hex: 0x8A4DFF)]
}

extension KeyedDecodingContainer {
    func lenientString(_ key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) { return String(d) }
        return nil
    }
    func lenientInt(_ key: Key) -> Int? {
        if let i = try? decode(Int.self, forKey: key) { return i }
        if let s = try? decode(String.self, forKey: key) { return Int(s) }
        return nil
    }
}

struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

enum Net {
    static func data(_ s: String, headers: [String: String] = [:], timeout: TimeInterval = 15, fresh: Bool = false) async throws -> Data {
        guard let u = URL(string: s) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        if fresh { r.cachePolicy = .reloadIgnoringLocalCacheData }
        r.timeoutInterval = timeout
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (d, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw URLError(.badServerResponse) }
        return d
    }
    static func post(_ s: String, json: [String: Any], headers: [String: String] = [:], timeout: TimeInterval = 30, method: String = "POST") async throws -> (Int, Data) {
        guard let u = URL(string: s) else { throw URLError(.badURL) }
        var r = URLRequest(url: u)
        r.httpMethod = method
        r.timeoutInterval = timeout
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = try JSONSerialization.data(withJSONObject: json)
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }
}

/// Memory + disk cache for addon/TMDB responses. Fresh entries are served without touching the network (saves bandwidth for
/// addon hosts and TMDB); stale ones are still returned when the network fails.
/// Identical GET requests that are in flight at the same time share one network call (several rows / screens asking for the same thing).
actor Inflight {
    static let shared = Inflight()
    private var tasks: [String: Task<Data?, Never>] = [:]
    func data(_ key: String, _ work: @escaping @Sendable () async -> Data?) async -> Data? {
        if let t = tasks[key] { return await t.value }
        let t = Task { await work() }
        tasks[key] = t
        let r = await t.value
        tasks[key] = nil
        return r
    }
}

actor ResponseCache {
    static let shared = ResponseCache()
    private var store: [String: (Data, Date)] = [:]
    private let dir: URL = {
        // Application Support (not Caches): the system or a container host may empty Caches, which made Home reload from scratch
        var u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("orbo-responses", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        var rv = URLResourceValues(); rv.isExcludedFromBackup = true
        try? u.setResourceValues(rv)
        return u
    }()

    private static func ttl(_ k: String) -> TimeInterval {
        if k.contains("/find/") { return 30 * 24 * 3600 }                       // imdb -> tmdb id never changes
        if k.contains("/person/") || k.contains("/images") || k.contains("introdb") { return 7 * 24 * 3600 }
        if k.contains("/external_ids") || k.contains("/content_ratings") || k.contains("/release_dates") { return 30 * 24 * 3600 }   // never / rarely change
        if k.contains("/meta/series/") || k.contains("/season/") { return 12 * 3600 }   // running shows get new episodes
        if k.contains("mdblist") { return 24 * 3600 }
        if k.contains("/meta/") || k.contains("/movie/") && k.contains("themoviedb") || k.contains("/tv/") && k.contains("themoviedb") { return 7 * 24 * 3600 }   // title details change rarely
        if k.contains("trending") || k.contains("discover") { return 6 * 3600 }
        return 3 * 3600
    }
    private func file(_ k: String) -> URL {
        var h: UInt64 = 5381
        for b in k.utf8 { h = (h << 5) &+ h &+ UInt64(b) }
        return dir.appendingPathComponent(String(h, radix: 16) + String(k.count, radix: 16))
    }
    private func load(_ k: String) -> (Data, Date)? {
        if let e = store[k] { return e }
        let f = file(k)
        guard let d = try? Data(contentsOf: f), let at = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date else { return nil }
        store[k] = (d, at)
        return (d, at)
    }
    /// Fresh data only.
    func get(_ k: String) -> Data? {
        guard let (d, at) = load(k), Date().timeIntervalSince(at) < Self.ttl(k) else { return nil }
        return d
    }
    /// Any data, however old (offline / server-down fallback).
    func stale(_ k: String) -> Data? { load(k)?.0 }
    private var writes = 0
    /// Keeps the disk cache bounded: drops the oldest files once it passes ~120 MB.
    private func prune() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var files = urls.compactMap { u -> (URL, Int, Date)? in
            guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (u, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
        }
        var total = files.reduce(0) { $0 + $1.1 }
        let limit = 120 << 20
        guard total > limit else { return }
        files.sort { $0.2 < $1.2 }
        for f in files where total > limit * 3 / 4 { try? fm.removeItem(at: f.0); total -= f.1 }
        store.removeAll()
    }
    func set(_ k: String, _ d: Data) {
        store[k] = (d, Date())
        try? d.write(to: file(k), options: .atomic)
        writes += 1
        if writes % 60 == 0 { prune() }
        if store.count > 400 || store.values.reduce(0, { $0 + $1.0.count }) > 48 << 20 { store = store.filter { _ in Bool.random() } }   // keep memory bounded (count + bytes); disk still has them
    }
    /// Memory trim: the RAM copies go, the disk copies stay.
    func trimMemory() { store.removeAll() }
    func clear() {
        store.removeAll()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

extension String {
    /// Metahub serves bigger renditions under /big/.
    var hiRes: String { replacingOccurrences(of: "/medium/", with: "/big/").replacingOccurrences(of: "/small/", with: "/big/") }
}
