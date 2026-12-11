import Foundation

/// "Only released titles" (TMDB release dates, cached) and "only titles with a playable source" (lazy, cached).
enum Released {
    private static let ud = UserDefaults.standard
    private static let key = "releaseDates"
    private static var cache: [String: String] = (UserDefaults.standard.dictionary(forKey: "releaseDates") as? [String: String]) ?? [:]

    private struct Find: Decodable {
        struct R: Decodable { var release_date: String?; var first_air_date: String? }
        var movie_results: [R]?
        var tv_results: [R]?
    }

    /// yyyy-MM-dd or "" when unknown.
    static func date(imdb: String) async -> String {
        if let c = cache[imdb] { return c }
        guard let d = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]), let f = try? JSONDecoder().decode(Find.self, from: d) else { return "" }
        let v = f.movie_results?.first?.release_date ?? f.tv_results?.first?.first_air_date ?? ""
        cache[imdb] = v
        ud.set(cache, forKey: key)
        return v
    }

    static func filter(_ items: [Meta]) async -> [Meta] {
        let now = Calendar.current.component(.year, from: Date())
        let today = { () -> String in let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: Date()) }()
        let hasKey = !Config.tmdbKey.isEmpty
        return await withTaskGroup(of: (Int, Bool).self) { g in
            for (i, m) in items.enumerated() {
                g.addTask {
                    let y = m.yearText.flatMap { Int($0.prefix(4)) }
                    if let y, y < now { return (i, true) }
                    if let y, y > now { return (i, false) }
                    guard hasKey, m.id.hasPrefix("tt") else { return (i, true) }
                    let d = await date(imdb: m.imdbID)
                    return (i, d.isEmpty || d <= today)
                }
            }
            var keep = Set<Int>()
            for await (i, ok) in g where ok { keep.insert(i) }
            return items.enumerated().filter { keep.contains($0.offset) }.map { $0.element }
        }
    }
}

actor SourceCache {
    static let shared = SourceCache()
    private var store: [String: Bool] = [:]
    func get(_ k: String) -> Bool? { store[k] }
    func set(_ k: String, _ v: Bool) { store[k] = v }
}

enum Sourced {
    /// Checks only the first `limit` items (movies) for a playable http stream; series are kept (checking an episode is too costly).
    static func filter(_ items: [Meta], addons: [Addon], limit: Int = 14) async -> [Meta] {
        let streamAddons = addons.filter { $0.has("stream") }
        guard !streamAddons.isEmpty else { return items }
        let head = Array(items.prefix(limit))
        let ok: Set<String> = await withTaskGroup(of: (String, Bool).self) { g in
            for m in head {
                g.addTask {
                    if m.isSeries { return (m.id, true) }
                    if let c = await SourceCache.shared.get(m.id) { return (m.id, c) }
                    let s = await AddonClient.streams(streamAddons, type: m.type, id: m.id)
                    let v = s.contains { $0.playable }
                    await SourceCache.shared.set(m.id, v)
                    return (m.id, v)
                }
            }
            var set = Set<String>()
            for await (id, v) in g where v { set.insert(id) }
            return set
        }
        return head.filter { ok.contains($0.id) }
    }
}
