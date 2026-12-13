import Foundation

/// Last-seen list of titles saved on disk, so Home can show it the moment the app opens (the fresh list replaces it later).
struct MetaSnap: Codable {
    var id: String, type: String, name: String
    var poster, background, logo, description, releaseInfo, imdbRating, runtime, year, originalName: String?
    var genres, cast: [String]?
    var fromCinesense: Bool

    init(_ m: Meta) {
        id = m.id; type = m.type; name = m.name; poster = m.poster; background = m.background; logo = m.logo
        description = m.description; releaseInfo = m.releaseInfo; imdbRating = m.imdbRating; runtime = m.runtime; year = m.year; originalName = m.originalName
        genres = m.genres; cast = m.cast; fromCinesense = m.fromCinesense
    }
    var meta: Meta {
        var m = Meta(id: id, type: type, name: name, poster: poster)
        m.background = background; m.logo = logo; m.description = description; m.releaseInfo = releaseInfo
        m.imdbRating = imdbRating; m.runtime = runtime; m.year = year; m.originalName = originalName; m.genres = genres; m.cast = cast; m.fromCinesense = fromCinesense
        return m
    }
}

enum Snap {
    static func save(_ key: String, _ metas: [Meta]) async {
        guard !metas.isEmpty, let d = try? JSONEncoder().encode(metas.map(MetaSnap.init)) else { return }
        await ResponseCache.shared.set("snap:" + key, d)
    }
    static func load(_ key: String) async -> [Meta] {
        guard let d = await ResponseCache.shared.stale("snap:" + key), let a = try? JSONDecoder().decode([MetaSnap].self, from: d) else { return [] }
        return a.map { $0.meta }
    }
}
