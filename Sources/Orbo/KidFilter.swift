import Foundation

actor KidCache {
    static let shared = KidCache()
    private var ages: [String: Int] = [:]
    func get(_ k: String) -> Int? { ages[k] }
    func set(_ k: String, _ v: Int) { ages[k] = v }
}

/// Age filtering for kid profiles via TMDB certifications (US ratings). Unknown rating = hidden.
enum Kids {
    private static func movieAge(_ c: String) -> Int? {
        switch c.uppercased() {
        case "G", "0": return 0
        case "PG": return 8
        case "PG-13": return 13
        case "R": return 17
        case "NC-17", "18": return 18
        case "6": return 6
        case "12": return 12
        case "16": return 16
        default: return nil
        }
    }
    private static func tvAge(_ c: String) -> Int? {
        switch c.uppercased() {
        case "TV-Y", "TV-G": return 0
        case "TV-Y7", "TV-Y7-FV": return 7
        case "TV-PG": return 10
        case "TV-14": return 14
        case "TV-MA": return 17
        default: return movieAge(c)
        }
    }

    static func minAge(imdb: String, type: String) async -> Int? {
        if let a = await KidCache.shared.get(imdb) { return a }
        guard !Config.tmdbKey.isEmpty,
              let fd = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]),
              let fo = try? JSONSerialization.jsonObject(with: fd) as? [String: Any] else { return nil }
        var age: Int?
        if type == "series", let r = (fo["tv_results"] as? [[String: Any]])?.first, let id = r["id"] as? Int,
           let d = await Tmdb.get("/tv/\(id)/content_ratings", []),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            let res = (o["results"] as? [[String: Any]]) ?? []
            let us = res.first { ($0["iso_3166_1"] as? String) == "US" }?["rating"] as? String
            age = us.flatMap { tvAge($0) }
        } else if let r = (fo["movie_results"] as? [[String: Any]])?.first, let id = r["id"] as? Int,
                  let d = await Tmdb.get("/movie/\(id)/release_dates", []),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            let res = (o["results"] as? [[String: Any]]) ?? []
            let rel = (res.first { ($0["iso_3166_1"] as? String) == "US" }?["release_dates"] as? [[String: Any]]) ?? []
            let cert = rel.compactMap { $0["certification"] as? String }.first { !$0.isEmpty }
            age = cert.flatMap { movieAge($0) }
        }
        if let a = age { await KidCache.shared.set(imdb, a) }
        return age
    }

    static func filter(_ metas: [Meta], maxAge: Int) async -> [Meta] {
        let list = Array(metas.prefix(40))
        return await withTaskGroup(of: (Int, Meta?).self) { g in
            for (i, m) in list.enumerated() {
                g.addTask {
                    guard let a = await minAge(imdb: m.imdbID, type: m.type), a <= maxAge else { return (i, nil) }
                    return (i, m)
                }
            }
            var out: [(Int, Meta)] = []
            for await (i, m) in g { if let m { out.append((i, m)) } }
            return out.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }
}
