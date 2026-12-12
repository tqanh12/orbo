import Foundation

/// TMDB (free key, injected by CI). Trending worldwide + popularity per streaming provider.
enum Tmdb {
    static let providers: [(id: Int, name: String)] = [(337, "Disney+"), (9, "Prime Video"), (1899, "Max"), (350, "Apple TV+")]

    private static var region: String { Locale.current.region?.identifier ?? "US" }

    struct Page: Decodable { var results: [Lossy<Item>] }
    struct Item: Decodable {
        var id: Int
        var media_type: String?
        var title: String?
        var name: String?
        var poster_path: String?
        var popularity: Double?
        var genre_ids: [Int]?
        var character: String?
        var release_date: String?
        var first_air_date: String?
        var vote_average: Double?
        var episode_count: Int?
        var vote_count: Int?
    }
    private struct Ext: Decodable { var imdb_id: String? }

    static func get(_ path: String, _ query: [String]) async -> Data? {
        let key = Config.tmdbKey
        guard !key.isEmpty else { return nil }
        var q = query
        var headers: [String: String] = [:]
        if key.hasPrefix("eyJ") { headers["Authorization"] = "Bearer " + key } else { q.append("api_key=" + key) }
        let url = "https://api.themoviedb.org/3" + path + "?" + q.joined(separator: "&")
        if let d = await ResponseCache.shared.get(url) { return d }
        let h = headers
        let d = await Inflight.shared.data(url) { try? await Net.data(url, headers: h, timeout: 20) }
        guard let d else { return await ResponseCache.shared.stale(url) }
        await ResponseCache.shared.set(url, d)
        return d
    }

    static func resolve(_ items: [Item], defaultType: String?, limit: Int = 10) async -> [Meta] {
        let top = items.filter { $0.poster_path != nil && ($0.media_type ?? defaultType) != "person" }.prefix(limit + 4)
        let found: [Meta] = await withTaskGroup(of: (Int, Meta?).self) { g in
            for (i, it) in top.enumerated() {
                g.addTask {
                    let kind = it.media_type ?? defaultType ?? "movie"
                    guard let d = await get("/\(kind)/\(it.id)/external_ids", []),
                          let imdb = (try? JSONDecoder().decode(Ext.self, from: d))?.imdb_id, !imdb.isEmpty else { return (i, nil) }
                    return (i, Meta(id: imdb, type: kind == "tv" ? "series" : "movie", name: it.title ?? it.name ?? "",
                                    poster: "https://image.tmdb.org/t/p/w342" + it.poster_path!))
                }
            }
            var out: [(Int, Meta)] = []
            for await (i, m) in g { if let m { out.append((i, m)) } }
            return out.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        return Array(found.prefix(limit))
    }

    /// Worldwide daily trending across all platforms; kind is "movie" or "tv".
    static func trendingKind(_ kind: String, lang: String) async -> [Meta] {
        var items: [Item] = []
        for page in 1...2 {
            guard let d = await get("/trending/\(kind)/day", ["language=\(lang)", "page=\(page)"]),
                  let p = try? JSONDecoder().decode(Page.self, from: d) else { continue }
            items += p.results.compactMap { $0.value }
        }
        return await resolve(items, defaultType: kind, limit: 20)   // spare titles so 10 remain after filtering
    }

    static func trending(lang: String) async -> [Meta] {
        guard let d = await get("/trending/all/day", ["language=\(lang)"]),
              let p = try? JSONDecoder().decode(Page.self, from: d) else { return [] }
        return await resolve(p.results.compactMap { $0.value }, defaultType: nil)
    }

    /// Most popular titles (movies + series merged) available on a streaming provider in the device region.
    static func topOn(provider: Int, lang: String) async -> [Meta] {
        var all: [Item] = []
        for kind in ["movie", "tv"] {
            guard let d = await get("/discover/\(kind)", ["language=\(lang)", "sort_by=popularity.desc", "watch_region=\(region)",
                                                         "with_watch_providers=\(provider)", "with_watch_monetization_types=flatrate"]),
                  let p = try? JSONDecoder().decode(Page.self, from: d) else { continue }
            all += p.results.compactMap { $0.value }.prefix(10).map { var x = $0; x.media_type = kind; return x }
        }
        return await resolve(all.sorted { ($0.popularity ?? 0) > ($1.popularity ?? 0) }, defaultType: nil)
    }

    /// Search ranked by TMDB popularity (hot / new titles first), resolved to IMDb ids.
    static func search(_ q: String, lang: String) async -> [Meta] {
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        guard let d = await get("/search/multi", ["query=\(enc)", "language=\(lang)", "include_adult=false"]),
              let p = try? JSONDecoder().decode(Page.self, from: d) else { return [] }
        let items = p.results.compactMap { $0.value }.filter { $0.media_type == "movie" || $0.media_type == "tv" }
        return await resolve(items, defaultType: nil, limit: 14)
    }
}
