import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// Fixed colours (Cane 18/12, APP_SPEC 1.2): the UI is white/black; the app icon, the intro and the toggles keep the original Orbo purple-blue.
/// The app colour option (6 presets) was removed again; a later theme feature can bring presets back by turning these into vars.
enum Theme {
    static let bg = Color(hex: 0x000000)
    static let deep = Color(hex: 0x0E0E10)
    static let surface = Color(hex: 0x1C1C20)
    static let accent = Color(hex: 0xF2F2F2)
    static let light = Color(hex: 0xD9D9D9)
    static let text = Color(hex: 0xF5F5F5)
    static let second = Color(hex: 0x9A9A9A)
    /// text / icons drawn on an accent-filled (white) background
    static let onAccent = Color.black
    /// Orbo purple: toggles (switch "on" track)
    static let brand = Color(hex: 0x4658F0)
    /// Continue-watching progress bar keeps the original blue -> violet gradient ("heritage", Cane 17/12).
    static let heritageBar = [Color(hex: 0x4658F0), Color(hex: 0x8A4DFF)]
    /// Intro: the original purple-blue orb on a dark-blue centre that fades to black at the screen edges
    enum Intro {
        static let bg = Color(hex: 0x02030D)
        static let deep = Color(hex: 0x0B0F35)
        static let orbCore = Color(hex: 0x05061A)
        static let orbMid = Color(hex: 0x10165A)
        static let orbEdge = Color(hex: 0x4658F0)
        static let glow = Color(hex: 0x6A7BFF)
        static let rim = Color(hex: 0xCFE0FF)
        static let light = Color(hex: 0x8FA6FF)
        static let text = Color(hex: 0xDFE6FF)
    }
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
