import TVServices

/// Apple TV Top Shelf (the row of big pictures above the app when Orbo sits on the top row of the Home Screen):
/// today's TMDB trending titles as a carousel; select opens the title in Orbo (`orbo://detail?...`).
/// It reads only public TMDB data (no account, no profile): an app extension cannot read the app's login without a shared App Group.
class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
        Task {
            let items = await Self.load()
            completionHandler(items.isEmpty ? nil : TVTopShelfCarouselContent(style: .actions, items: items))
        }
    }

    private static func get(_ path: String) async -> [String: Any]? {
        let key = Config.tmdbKey
        guard !key.isEmpty, let u = URL(string: "https://api.themoviedb.org/3\(path)\(path.contains("?") ? "&" : "?")api_key=\(key)"),
              let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    private static func load() async -> [TVTopShelfCarouselItem] {
        guard let page = await get("/trending/all/day"), let results = page["results"] as? [[String: Any]] else { return [] }
        let top = results.filter { ($0["backdrop_path"] as? String) != nil && ["movie", "tv"].contains($0["media_type"] as? String ?? "") }.prefix(8)
        var out: [(Int, TVTopShelfCarouselItem)] = []
        await withTaskGroup(of: (Int, TVTopShelfCarouselItem?).self) { g in
            for (i, r) in top.enumerated() {
                g.addTask {
                    guard let id = r["id"] as? Int, let kind = r["media_type"] as? String, let back = r["backdrop_path"] as? String,
                          let ext = await get("/\(kind)/\(id)/external_ids"), let imdb = ext["imdb_id"] as? String, imdb.hasPrefix("tt") else { return (i, nil) }
                    let title = (r["title"] as? String) ?? (r["name"] as? String) ?? ""
                    let type = kind == "tv" ? "series" : "movie"
                    var c = URLComponents(string: "orbo://detail")!
                    c.queryItems = [URLQueryItem(name: "id", value: imdb), URLQueryItem(name: "type", value: type), URLQueryItem(name: "name", value: title),
                                    URLQueryItem(name: "poster", value: (r["poster_path"] as? String).map { "https://image.tmdb.org/t/p/w342" + $0 } ?? "")]
                    let item = TVTopShelfCarouselItem(identifier: imdb)
                    item.title = title
                    item.summary = r["overview"] as? String
                    item.setImageURL(URL(string: "https://image.tmdb.org/t/p/w1280" + back), for: .screenScale1x)
                    item.setImageURL(URL(string: "https://image.tmdb.org/t/p/original" + back), for: .screenScale2x)
                    if let u = c.url { item.displayAction = TVTopShelfAction(url: u); item.playAction = TVTopShelfAction(url: u) }
                    return (i, item)
                }
            }
            for await (i, it) in g { if let it { out.append((i, it)) } }
        }
        return out.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}
