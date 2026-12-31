import Foundation

struct PersonRef: Hashable { var id: Int; var name: String; var company: Bool; var photo: String? }

struct TmdbInfo {
    struct Cast: Identifiable { var id: Int; var name: String; var role: String; var photo: String? }
    struct Company: Identifiable { var id: Int; var name: String; var logo: String? }
    struct Trailer: Identifiable { var id: String; var name: String; var key: String }
    struct Review: Identifiable { var id: String; var author: String; var text: String; var rating: Double? }
    var overview = ""
    var tagline = ""
    var genres: [String] = []
    var cast: [Cast] = []
    var crew: [Cast] = []
    var companies: [Company] = []
    var trailers: [Trailer] = []
    var reviews: [Review] = []
    var extraVideos: [Video] = []   // episode list built from TMDB (new seasons / specials the addons lack)
    var episodeStills: [Int: [Int: (still: String?, overview: String?, runtime: Int?)]] = [:]   // season -> episode
}

struct PersonInfo {
    var name = "", bio = "", birthday = "", place = "", department = "", photo: String?
    var movies = 0, shows = 0, since = ""
}
struct KnownItem: Identifiable { var meta: Meta; var role: String; var year: String; var rating: Double?; var id: String { meta.id } }

enum TmdbDetail {
    private struct Find: Decodable {
        struct R: Decodable { var id: Int; var original_language: String?; var title: String?; var original_title: String?; var name: String?; var original_name: String? }
        var movie_results: [R]?
        var tv_results: [R]?
    }
    private struct D: Decodable {
        struct Cr: Decodable {
            struct C: Decodable { var id: Int; var name: String?; var character: String?; var job: String?; var profile_path: String? }
            var cast: [C]?; var crew: [C]?
        }
        struct Co: Decodable { var id: Int; var name: String?; var logo_path: String? }
        struct V: Decodable { var results: [VV]? }
        struct VV: Decodable { var id: String?; var name: String?; var key: String?; var site: String?; var type: String? }
        struct Rv: Decodable { var results: [RR]? }
        struct RR: Decodable {
            struct A: Decodable { var rating: Double? }
            var id: String?; var author: String?; var content: String?; var author_details: A?
        }
        struct G: Decodable { var name: String? }
        var genres: [G]?
        var overview: String?
        var tagline: String?
        var credits: Cr?
        var production_companies: [Co]?
        var videos: V?
        var reviews: Rv?
        struct S: Decodable { var season_number: Int? }
        var seasons: [S]?
    }
    private struct Season: Decodable {
        struct E: Decodable { var episode_number: Int?; var still_path: String?; var overview: String?; var runtime: Int?; var name: String?; var air_date: String? }
        var episodes: [E]?
    }

    static func load(imdb: String, series: Bool, lang: String, seasons: [Int]) async -> TmdbInfo? {
        guard !Config.tmdbKey.isEmpty, let fd = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]),
              let f = try? JSONDecoder().decode(Find.self, from: fd),
              let tid = (series ? f.tv_results : f.movie_results)?.first?.id ?? (series ? f.movie_results : f.tv_results)?.first?.id else { return nil }
        let kind = series ? "tv" : "movie"
        guard let dd = await Tmdb.get("/\(kind)/\(tid)", ["language=\(lang)", "append_to_response=credits,videos,reviews", "include_video_language=\(lang),en,null"]),
              let d = try? JSONDecoder().decode(D.self, from: dd) else { return nil }
        var info = TmdbInfo()
        info.overview = d.overview ?? ""
        info.tagline = d.tagline ?? ""
        info.genres = (d.genres ?? []).compactMap { $0.name }
        let img = "https://image.tmdb.org/t/p/"
        info.cast = (d.credits?.cast ?? []).prefix(24).map { .init(id: $0.id, name: $0.name ?? "", role: $0.character ?? "", photo: $0.profile_path.map { img + "w185" + $0 }) }
        info.crew = (d.credits?.crew ?? []).filter { ["Director", "Writer", "Screenplay", "Creator"].contains($0.job ?? "") }.prefix(8)
            .map { .init(id: $0.id, name: $0.name ?? "", role: $0.job ?? "", photo: $0.profile_path.map { img + "w185" + $0 }) }
        info.companies = (d.production_companies ?? []).map { .init(id: $0.id, name: $0.name ?? "", logo: $0.logo_path.map { img + "w185" + $0 }) }
        info.trailers = (d.videos?.results ?? []).filter { $0.site == "YouTube" && $0.key != nil }
            .sorted { ($0.type == "Trailer" ? 0 : 1) < ($1.type == "Trailer" ? 0 : 1) }
            .prefix(10).map { .init(id: $0.id ?? $0.key!, name: $0.name ?? "Trailer", key: $0.key!) }
        info.reviews = (d.reviews?.results ?? []).prefix(8).map { .init(id: $0.id ?? UUID().uuidString, author: $0.author ?? "", text: $0.content ?? "", rating: $0.author_details?.rating) }
        if series {
            let tmdbSeasons = (d.seasons ?? []).compactMap { $0.season_number }
            let list = Array(Set(seasons + tmdbSeasons)).sorted()
            for s in list.prefix(16) {
                guard let sd = await Tmdb.get("/tv/\(tid)/season/\(s)", ["language=\(lang)"]), let sv = try? JSONDecoder().decode(Season.self, from: sd) else { continue }
                var m: [Int: (still: String?, overview: String?, runtime: Int?)] = [:]
                for e in sv.episodes ?? [] {
                    guard let n = e.episode_number else { continue }
                    m[n] = (e.still_path.map { img + "w300" + $0 }, e.overview, e.runtime)
                    info.extraVideos.append(Video(id: "\(imdb):\(s):\(n)", season: s, episode: n, title: e.name, released: e.air_date,
                                                  thumbnail: e.still_path.map { img + "w300" + $0 }, overview: e.overview))
                }
                info.episodeStills[s] = m
            }
        }
        return info
    }

    static func similar(imdb: String, series: Bool, lang: String) async -> [Meta] {
        guard !Config.tmdbKey.isEmpty, let fd = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]),
              let f = try? JSONDecoder().decode(Find.self, from: fd),
              let tid = (series ? f.tv_results : f.movie_results)?.first?.id else { return [] }
        let kind = series ? "tv" : "movie"
        guard let d = await Tmdb.get("/\(kind)/\(tid)/recommendations", ["language=\(lang)"]),
              let p = try? JSONDecoder().decode(Tmdb.Page.self, from: d) else { return [] }
        return await Tmdb.resolve(p.results.compactMap { $0.value }.map { var x = $0; x.media_type = kind; return x }, defaultType: kind, limit: 16)
    }

    /// Original spoken language of a title (TMDB), e.g. "ko" for a Korean film.
    static func originalLanguage(imdb: String, series: Bool) async -> String? {
        guard !Config.tmdbKey.isEmpty, let fd = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]),
              let f = try? JSONDecoder().decode(Find.self, from: fd),
              let r = (series ? f.tv_results : f.movie_results)?.first ?? (series ? f.movie_results : f.tv_results)?.first,
              var l = r.original_language else { return nil }
        if l == "cn" { l = "zh" }
        return l
    }

    private struct PersonD: Decodable {
        var name: String?; var biography: String?; var birthday: String?; var place_of_birth: String?
        var known_for_department: String?; var profile_path: String?
    }

    /// Actor page: details + real acting credits (no talk shows), most popular first.
    static func person(_ ref: PersonRef, lang: String) async -> (PersonInfo, [KnownItem]) {
        var info = PersonInfo(name: ref.name, photo: ref.photo)
        if let d = await Tmdb.get("/person/\(ref.id)", ["language=\(lang)"]), let p = try? JSONDecoder().decode(PersonD.self, from: d) {
            info.bio = p.biography ?? ""; info.birthday = p.birthday ?? ""; info.place = p.place_of_birth ?? ""
            info.department = p.known_for_department ?? ""
            if let pp = p.profile_path { info.photo = "https://image.tmdb.org/t/p/w500" + pp }
        }
        if info.bio.isEmpty, lang != "en", let d = await Tmdb.get("/person/\(ref.id)", ["language=en"]), let p = try? JSONDecoder().decode(PersonD.self, from: d) { info.bio = p.biography ?? "" }
        guard let d = await Tmdb.get("/person/\(ref.id)/combined_credits", ["language=\(lang)"]),
              let page = try? JSONDecoder().decode(Tmdb.Page.self, from: d, key: "cast") else { return (info, []) }
        let all = page.results.compactMap { $0.value }
        info.movies = all.filter { $0.media_type == "movie" }.count
        info.shows = all.filter { $0.media_type == "tv" }.count
        info.since = all.compactMap { ($0.release_date ?? $0.first_air_date).flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }.min() ?? ""
        let blocked: Set<Int> = [10767, 10763, 10764]
        let selfRole = try! NSRegularExpression(pattern: "\\b(self|himself|herself|themselves|host|presenter|narrator|guest)\\b", options: .caseInsensitive)
        let real = all.filter { it in
            if (it.genre_ids ?? []).contains(where: { blocked.contains($0) }) { return false }
            let ch = it.character ?? ""
            if !ch.isEmpty, selfRole.firstMatch(in: ch, range: NSRange(ch.startIndex..., in: ch)) != nil { return false }
            return (it.vote_count ?? 1) >= 5
        }.sorted { ($0.popularity ?? 0) > ($1.popularity ?? 0) }
        let metas = await Tmdb.resolve(real, defaultType: nil, limit: 40)
        var byPoster: [String: Tmdb.Item] = [:]
        for it in real { if let pp = it.poster_path { byPoster["https://image.tmdb.org/t/p/w342" + pp] = it } }
        let items = metas.map { m -> KnownItem in
            let it = m.poster.flatMap { byPoster[$0] }
            let y = (it?.release_date ?? it?.first_air_date).map { String($0.prefix(4)) } ?? ""
            return KnownItem(meta: m, role: it?.character ?? "", year: y, rating: (it?.vote_average).flatMap { $0 > 0 ? $0 : nil })
        }
        return (info, items)
    }

    /// Titles an actor / crew member / company is known for (resolved to IMDb ids so they open like any other title).
    static func known(for ref: PersonRef, lang: String) async -> [Meta] {
        if ref.company {
            var items: [Tmdb.Item] = []
            for kind in ["movie", "tv"] {
                guard let d = await Tmdb.get("/discover/\(kind)", ["language=\(lang)", "with_companies=\(ref.id)", "sort_by=popularity.desc"]),
                      let p = try? JSONDecoder().decode(Tmdb.Page.self, from: d) else { continue }
                items += p.results.compactMap { $0.value }.prefix(12).map { var x = $0; x.media_type = kind; return x }
            }
            return await Tmdb.resolve(items.sorted { ($0.popularity ?? 0) > ($1.popularity ?? 0) }, defaultType: nil, limit: 24)
        }
        guard let d = await Tmdb.get("/person/\(ref.id)/combined_credits", ["language=\(lang)"]),
              let p = try? JSONDecoder().decode(Tmdb.Page.self, from: d, key: "cast") else { return [] }
        // real acting roles only: no talk shows / news / awards / "Self" appearances
        let blockedGenres: Set<Int> = [10767, 10763, 10764]
        let selfRole = try! NSRegularExpression(pattern: "\\b(self|himself|herself|themselves|host|presenter|narrator|guest)\\b", options: .caseInsensitive)
        let real = p.results.compactMap { $0.value }.filter { it in
            if (it.genre_ids ?? []).contains(where: { blockedGenres.contains($0) }) { return false }
            let ch = it.character ?? ""
            if !ch.isEmpty, selfRole.firstMatch(in: ch, range: NSRange(ch.startIndex..., in: ch)) != nil { return false }
            if (it.vote_count ?? 1) < 5 { return false }
            return true
        }
        return await Tmdb.resolve(real.sorted { ($0.popularity ?? 0) > ($1.popularity ?? 0) }, defaultType: nil, limit: 30)
    }
}

private extension JSONDecoder {
    /// Decode `{ "<key>": [...] }` as the `results` of a Tmdb.Page.
    func decode(_ t: Tmdb.Page.Type, from data: Data, key: String) throws -> Tmdb.Page {
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any], let arr = o[key] else { throw URLError(.cannotParseResponse) }
        let d = try JSONSerialization.data(withJSONObject: ["results": arr])
        return try decode(Tmdb.Page.self, from: d)
    }
}

extension TmdbDetail {
    private struct Imgs: Decodable {
        struct L: Decodable { var file_path: String?; var iso_639_1: String?; var vote_average: Double?; var width: Int? }
        var logos: [L]?
        var posters: [L]?
        var backdrops: [L]?
    }
    /// Title logos from TMDB, best first: the profile's language, then English, then language-less. Other languages are dropped.
    static func logos(imdb: String, series: Bool, lang: String) async -> [String] { await logoSet(imdb: imdb, series: series, lang: lang).logos.map { $0.url } }
    /// Same list with each logo's language code (nil = none) and the title's TMDB names (Cane 31/12: the localized name is printed under a logo that is not in the profile language, unless it equals one of these).
    static func logoSet(imdb: String, series: Bool, lang: String) async -> (logos: [(url: String, iso: String?)], names: [String]) {
        guard !Config.tmdbKey.isEmpty, let fd = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]),
              let f = try? JSONDecoder().decode(Find.self, from: fd),
              let hit = (series ? f.tv_results : f.movie_results)?.first ?? (series ? f.movie_results : f.tv_results)?.first else { return ([], []) }
        let tid = hit.id
        let kind = (series ? f.tv_results : f.movie_results)?.first != nil ? (series ? "tv" : "movie") : (series ? "movie" : "tv")
        guard let d = await Tmdb.get("/\(kind)/\(tid)/images", ["include_image_language=\(lang),en,null"]),
              let r = try? JSONDecoder().decode(Imgs.self, from: d), let logos = r.logos else { return ([], []) }
        func all(_ code: String?) -> [(url: String, iso: String?)] {
            logos.filter { $0.iso_639_1 == code && $0.file_path != nil }.sorted { ($0.vote_average ?? 0) > ($1.vote_average ?? 0) }.compactMap { $0.file_path }.map { ("https://image.tmdb.org/t/p/w500" + $0, code) }
        }
        return (all(lang) + all("en") + all(nil), [hit.title, hit.original_title, hit.name, hit.original_name].compactMap { $0 })
    }

    /// Best landscape backdrop without any text (language-less), so a title logo drawn over it is not doubled. nil when TMDB has none.
    static func textlessBackdrop(imdb: String, series: Bool) async -> String? {
        guard !Config.tmdbKey.isEmpty, let fd = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]),
              let f = try? JSONDecoder().decode(Find.self, from: fd),
              let tid = (series ? f.tv_results : f.movie_results)?.first?.id ?? (series ? f.movie_results : f.tv_results)?.first?.id else { return nil }
        let kind = (series ? f.tv_results : f.movie_results)?.first != nil ? (series ? "tv" : "movie") : (series ? "movie" : "tv")
        guard let d = await Tmdb.get("/\(kind)/\(tid)/images", ["include_image_language=null"]),
              let r = try? JSONDecoder().decode(Imgs.self, from: d) else { return nil }
        let best = (r.backdrops ?? []).filter { $0.iso_639_1 == nil && $0.file_path != nil }
            .sorted { ($0.vote_average ?? 0) != ($1.vote_average ?? 0) ? ($0.vote_average ?? 0) > ($1.vote_average ?? 0) : ($0.width ?? 0) > ($1.width ?? 0) }.first
        return best?.file_path.map { "https://image.tmdb.org/t/p/w1280" + $0 }
    }

    /// Best portrait poster without any text (language-less), for the Glass hero and detail art. nil when TMDB has none.
    static func textlessPoster(imdb: String, series: Bool) async -> String? {
        guard !Config.tmdbKey.isEmpty, let fd = await Tmdb.get("/find/\(imdb)", ["external_source=imdb_id"]),
              let f = try? JSONDecoder().decode(Find.self, from: fd),
              let tid = (series ? f.tv_results : f.movie_results)?.first?.id ?? (series ? f.movie_results : f.tv_results)?.first?.id else { return nil }
        let kind = (series ? f.tv_results : f.movie_results)?.first != nil ? (series ? "tv" : "movie") : (series ? "movie" : "tv")
        guard let d = await Tmdb.get("/\(kind)/\(tid)/images", ["include_image_language=null"]),
              let r = try? JSONDecoder().decode(Imgs.self, from: d) else { return nil }
        let best = (r.posters ?? []).filter { $0.iso_639_1 == nil && $0.file_path != nil }
            .sorted { ($0.vote_average ?? 0) != ($1.vote_average ?? 0) ? ($0.vote_average ?? 0) > ($1.vote_average ?? 0) : ($0.width ?? 0) > ($1.width ?? 0) }.first
        return best?.file_path.map { "https://image.tmdb.org/t/p/w780" + $0 }
    }

    static func logo(imdb: String, series: Bool, lang: String) async -> String? {
        await logos(imdb: imdb, series: series, lang: lang).first
    }
}
