import Foundation

/// "Only released titles" (TMDB release dates, cached) and "only titles with a playable source" (lazy, cached).
enum Released {
    private static let ud = UserDefaults.standard
    private static let key = "releaseDates2"
    private static var cache: [String: String] = (UserDefaults.standard.dictionary(forKey: "releaseDates2") as? [String: String]) ?? [:]

    private struct Find: Decodable {
        struct R: Decodable { var id: Int?; var release_date: String?; var first_air_date: String? }
        var movie_results: [R]?
        var tv_results: [R]?
    }

    /// yyyy-MM-dd or "" when unknown.
    static func date(imdb: String) async -> String {
        if let c = cache[imdb] { return c }
        guard let d = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]), let f = try? JSONDecoder().decode(Find.self, from: d) else { return "" }
        var v = f.movie_results?.first?.release_date ?? f.tv_results?.first?.first_air_date ?? ""
        // films: the SAME date as the Top 10 (Cinesense): US theatrical release, else Germany's (TMDB's plain release_date is the earliest
        // screening anywhere, which let unreleased titles such as Dune: Part Three through)
        if let m = f.movie_results?.first, let tid = m.id, let rd = await theatrical(tid) { v = rd }
        if cache.count > 3000 { cache.removeAll() }   // the whole dictionary lives in RAM and is rewritten on every save: keep it bounded
        cache[imdb] = v
        ud.set(cache, forKey: key)
        return v
    }

    private struct RD: Decodable {
        struct C: Decodable { struct D: Decodable { var type: Int?; var release_date: String? }; var iso_3166_1: String?; var release_dates: [D]? }
        var results: [C]?
    }
    /// yyyy-MM-dd of the US theatrical release (type 3), else the German one; nil when TMDB has neither.
    private static func theatrical(_ tmdbID: Int) async -> String? {
        guard let d = await Tmdb.get("/movie/\(tmdbID)/release_dates", []), let r = try? JSONDecoder().decode(RD.self, from: d) else { return nil }
        for cc in ["US", "DE"] {
            let ds = (r.results?.first { $0.iso_3166_1 == cc }?.release_dates ?? []).filter { $0.type == 3 }.compactMap { $0.release_date.map { String($0.prefix(10)) } }
            if let m = ds.min() { return m }
        }
        return nil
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
