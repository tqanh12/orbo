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
        var backdrop_path: String?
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
    private struct FindHit: Decodable { var id: Int }
    private struct Find: Decodable { var movie_results: [FindHit]?; var tv_results: [FindHit]? }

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
                    // the IMDb id must lead back to this same TMDB title (APP_SPEC 5.6): a wrong or shared id would open another title
                    guard let fd = await get("/find/\(imdb)", ["external_source=imdb_id"]),
                          let f = try? JSONDecoder().decode(Find.self, from: fd),
                          (kind == "tv" ? f.tv_results : f.movie_results)?.first?.id == it.id else { return (i, nil) }
                    var m = Meta(id: imdb, type: kind == "tv" ? "series" : "movie", name: it.title ?? it.name ?? "",
                                 poster: "https://image.tmdb.org/t/p/w342" + it.poster_path!)
                    // TMDB's own backdrop: brand-new titles have no metahub background yet, so the landscape thumb would stay empty
                    if let b = it.backdrop_path { m.background = "https://image.tmdb.org/t/p/w780" + b }
                    if let y = (it.release_date ?? it.first_air_date)?.prefix(4), !y.isEmpty { m.year = String(y) }
                    return (i, m)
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

    /// Kid profiles: most popular animation / family titles within the age limit (movies: US certification in the query itself;
    /// series have no certification filter in discover, the usual kid filter handles them). Same URL for every profile of the
    /// same age and language, so the answer is shared through the response cache.
    static func kidsTop(_ kind: String, maxAge: Int, lang: String) async -> [Meta] {
        var q = ["language=\(lang)", "sort_by=popularity.desc", "include_adult=false", "vote_count.gte=50"]
        if kind == "movie" {
            let cert = maxAge <= 7 ? "G" : maxAge <= 12 ? "PG" : "PG-13"
            q += ["with_genres=16%7C10751", "certification_country=US", "certification.lte=\(cert)"]
        } else {
            q += ["with_genres=16%7C10751%7C10762"]
        }
        guard let d = await get("/discover/\(kind)", q), let p = try? JSONDecoder().decode(Page.self, from: d) else { return [] }
        return await resolve(p.results.compactMap { $0.value }, defaultType: kind, limit: 20)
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

    struct Suggestion: Identifiable, Hashable {
        let id: String
        let title: String
        let year: String
        let kind: String
        let poster: String?
        var tmdbId = 0
    }

    /// Resolves a suggestion to an IMDb-based Meta so it can open its detail page directly.
    static func meta(for sg: Suggestion) async -> Meta? {
        let kind = sg.kind == "tv" ? "tv" : "movie"
        guard let d = await get("/\(kind)/\(sg.tmdbId)/external_ids", []),
              let imdb = (try? JSONDecoder().decode(Ext.self, from: d))?.imdb_id, !imdb.isEmpty else { return nil }
        return Meta(id: imdb, type: kind == "tv" ? "series" : "movie", name: sg.title, poster: sg.poster?.replacingOccurrences(of: "/w92/", with: "/w342/"))
    }

    /// Fast type-ahead: raw TMDB multi-search (titles only, no IMDb resolution), best matches by popularity.
    static func suggest(_ q: String, lang: String) async -> [Suggestion] {
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        guard let d = await get("/search/multi", ["query=\(enc)", "language=\(lang)", "include_adult=false"]),
              let p = try? JSONDecoder().decode(Page.self, from: d) else { return [] }
        var seen = Set<String>()
        var out: [Suggestion] = []
        for it in p.results.compactMap({ $0.value }) where it.media_type == "movie" || it.media_type == "tv" {
            let title = (it.title ?? it.name ?? "").trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, seen.insert(title.lowercased()).inserted else { continue }
            let y = String((it.release_date ?? it.first_air_date ?? "").prefix(4))
            out.append(Suggestion(id: "\(it.media_type ?? "")\(it.id)", title: title, year: y, kind: it.media_type ?? "",
                                  poster: it.poster_path.map { "https://image.tmdb.org/t/p/w92" + $0 }, tmdbId: it.id))
            if out.count >= 8 { break }
        }
        return out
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
