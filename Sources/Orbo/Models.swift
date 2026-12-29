import Foundation

struct Video: Decodable, Hashable, Identifiable {
    var id: String
    var season: Int?
    var episode: Int?
    var title: String?
    var released: String?
    var thumbnail: String?
    var overview: String?
    enum K: String, CodingKey { case id, season, episode, title, name, released, thumbnail, overview, description }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        guard let i = c.lenientString(.id) else { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "id") }
        id = i
        season = c.lenientInt(.season)
        episode = c.lenientInt(.episode)
        title = c.lenientString(.title) ?? c.lenientString(.name)
        released = c.lenientString(.released)
        thumbnail = c.lenientString(.thumbnail)
        overview = c.lenientString(.overview) ?? c.lenientString(.description)
    }
}

extension Video {
    init(id: String, season: Int?, episode: Int?, title: String?, released: String?, thumbnail: String?, overview: String?) {
        self.id = id; self.season = season; self.episode = episode; self.title = title
        self.released = released; self.thumbnail = thumbnail; self.overview = overview
    }
}

struct Meta: Decodable, Hashable, Identifiable {
    var id: String
    var type: String
    var name: String
    var poster: String?
    var background: String?
    var logo: String?
    var description: String?
    var releaseInfo: String?
    var imdbRating: String?
    var runtime: String?
    var year: String?
    var originalName: String?   // untranslated title when the addon provides it (used to rank search results)
    var genres: [String]?
    var cast: [String]?
    var videos: [Video]?
    /// Set when the localized fields came from the Cinesense addon (it follows the profile language).
    var fromCinesense = false
    /// Which poster instance was tapped (the same title can sit in two rows): the zoom transition must start from that one.
    var zoomID: String?

    enum K: String, CodingKey { case id, type, name, poster, background, logo, description, releaseInfo, imdbRating, runtime, year, genres, cast, videos, originalName }

    init(id: String, type: String, name: String, poster: String? = nil) {
        self.id = id; self.type = type; self.name = name; self.poster = poster
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        guard let i = c.lenientString(.id) else { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "id") }
        id = i
        type = c.lenientString(.type) ?? "movie"
        name = c.lenientString(.name) ?? ""
        poster = c.lenientString(.poster)
        background = c.lenientString(.background)
        logo = c.lenientString(.logo)
        description = c.lenientString(.description)
        releaseInfo = c.lenientString(.releaseInfo)
        imdbRating = c.lenientString(.imdbRating)
        runtime = c.lenientString(.runtime)
        year = c.lenientString(.year)
        originalName = c.lenientString(.originalName)
        genres = try? c.decode([String].self, forKey: .genres)
        cast = try? c.decode([String].self, forKey: .cast)
        videos = (try? c.decode([Lossy<Video>].self, forKey: .videos))?.compactMap { $0.value }
    }

    static func == (a: Meta, b: Meta) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var imdbID: String { String(id.split(separator: ":").first ?? Substring(id)) }
    var isSeries: Bool { type == "series" }
    var yearText: String? { year ?? releaseInfo }
    /// First 4-digit year of `yearText` (for the stream filter; movies only).
    var yearInt: Int? { yearText.flatMap { t in t.range(of: "(19|20)\\d{2}", options: .regularExpression).flatMap { Int(t[$0]) } } }

    /// Fill gaps with data from other addons' metadata for the same title.
    func merged(with o: Meta) -> Meta {
        var m = self
        func empty(_ s: String?) -> Bool { s?.isEmpty ?? true }
        if o.fromCinesense {   // Cinesense is localized to the profile language: its text and logo win
            if !empty(o.logo) { m.logo = o.logo }
            if !empty(o.description) { m.description = o.description }
            if let g = o.genres, !g.isEmpty { m.genres = g }
            if !o.name.isEmpty { m.name = o.name }
            if !empty(o.background) { m.background = o.background }   // TMDB's main backdrop, same on every platform (metahub /big/ can be a cast shot with faces cut)
            m.fromCinesense = true
        }
        if empty(m.poster) { m.poster = o.poster }
        if empty(m.background) { m.background = o.background }
        if empty(m.logo) { m.logo = o.logo }
        if (m.description ?? "").isEmpty { m.description = o.description }
        m.releaseInfo = m.releaseInfo ?? o.releaseInfo
        m.imdbRating = m.imdbRating ?? o.imdbRating
        m.runtime = m.runtime ?? o.runtime
        m.year = m.year ?? o.year
        m.genres = m.genres ?? o.genres
        m.cast = m.cast ?? o.cast
        // union of episode lists (by id): one addon may lack new seasons / specials another one knows
        if let ov = o.videos, !ov.isEmpty {
            var seen = Set((m.videos ?? []).map { $0.id })
            var all = m.videos ?? []
            for v in ov where seen.insert(v.id).inserted { all.append(v) }
            m.videos = all
        }
        return m
    }
}

struct CatalogDef: Codable, Hashable {
    var type: String
    var id: String
    var name: String?
    var searchable: Bool
    var searchOnly: Bool
    var requiresExtra: Bool
}

struct Addon: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var base: String
    var catalogs: [CatalogDef]
    var provides: [String]
    var builtin: Bool = false
    var disabled: Bool? = nil
    var about: String? = nil
    var logo: String? = nil

    func has(_ r: String) -> Bool { provides.contains(r) }

    init(id: String, name: String, base: String, catalogs: [CatalogDef], provides: [String], builtin: Bool = false, disabled: Bool? = nil, about: String? = nil, logo: String? = nil) {
        self.id = id; self.name = name; self.base = base; self.catalogs = catalogs; self.provides = provides
        self.builtin = builtin; self.disabled = disabled; self.about = about; self.logo = logo
    }

    /// Saved links keep working after the Cinesense host moved: only the host is rewritten on load.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        base = Cinesense.host(try c.decode(String.self, forKey: .base))
        catalogs = try c.decode([CatalogDef].self, forKey: .catalogs); provides = try c.decode([String].self, forKey: .provides)
        builtin = try c.decodeIfPresent(Bool.self, forKey: .builtin) ?? false
        disabled = try c.decodeIfPresent(Bool.self, forKey: .disabled); about = try c.decodeIfPresent(String.self, forKey: .about); logo = try c.decodeIfPresent(String.self, forKey: .logo)
    }

    enum CodingKeys: String, CodingKey { case id, name, base, catalogs, provides, builtin, disabled, about, logo }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(Cinesense.legacy(base), forKey: .base)
        try c.encode(catalogs, forKey: .catalogs); try c.encode(provides, forKey: .provides); try c.encode(builtin, forKey: .builtin)
        try c.encodeIfPresent(disabled, forKey: .disabled); try c.encodeIfPresent(about, forKey: .about); try c.encodeIfPresent(logo, forKey: .logo)
    }

    static let openSubtitles = Addon(id: "org.stremio.opensubtitlesv3", name: "OpenSubtitles", base: "https://opensubtitles-v3.strem.io", catalogs: [], provides: ["subtitles"], builtin: true)
    static let cinemeta = Addon(
        id: "com.linvo.cinemeta", name: "Cinemeta", base: "https://v3-cinemeta.strem.io",
        catalogs: [
            CatalogDef(type: "movie", id: "top", name: "Popular movies", searchable: true, searchOnly: false, requiresExtra: false),
            CatalogDef(type: "series", id: "top", name: "Popular series", searchable: true, searchOnly: false, requiresExtra: false),
        ],
        provides: ["catalog", "meta"], builtin: true)
}

struct StreamItem: Identifiable {
    let id = UUID()
    var addon: String
    var name: String
    var detail: String
    var url: URL?
    var infoHash: String?
    var nzbUrl: String?   // Stremio Usenet stream (nzbUrl); only playable through TorBox
    var subs: [SubItem] = []
    var filename: String?
    var videoSize: Int64?
    var videoHash: String?
    var headers: [String: String]?

    var playable: Bool { url.map { ["http", "https", Debrid.scheme].contains($0.scheme?.lowercased() ?? "") } ?? false }
}

struct SubItem: Identifiable, Hashable {
    let id: String
    var url: String
    var lang: String
    var addon: String
    var matched = false  // external sub whose file name equals the playing stream's file name
    var headers: [String: String]? = nil
    var stream = false   // delivered by the stream addon itself -> shown as "Unknown", always first
    var bitmap = false   // picture subtitle muxed in the file (PGS / VobSub)
    var ass = false      // ASS/SSA track muxed in the file: mpv (libass) draws it with its own styles, fonts and positions
    var forced = false   // forced-narrative track muxed in the file
}

// MARK: - Per-profile data

struct Saved: Codable, Hashable, Identifiable {
    var id: String
    var type: String
    var name: String
    var poster: String?
    var meta: Meta { Meta(id: id, type: type, name: name, poster: poster) }
}

struct HistItem: Codable, Hashable {
    var videoID: String   // tt123 or tt123:1:2
    var imdb: String
    var type: String
    var name: String
    var poster: String?
    var watchedAt: Double // ms
    var position: Double  // seconds
    var duration: Double
    var completed: Bool
    var favorite: Bool? = nil
    var rating: Int? = nil   // 1 dislike, 2 like, 3 love, 0 cleared
    /// Watch-time log (APP_SPEC "Watch-time log"): seconds really played since the last event, local day / hour of the viewing.
    /// Only set on queued (pending) events; Cinesense adds them up per day and title.
    var secs: Double? = nil
    var day: String? = nil
    var hour: Int? = nil
    var progress: Double { duration > 0 ? min(1, position / duration) : 0 }
}

struct HomeRow: Codable, Hashable, Identifiable {
    var key: String
    var on: Bool
    var id: String { key }

    static let defaults: [HomeRow] = [
        HomeRow(key: "continue", on: true),
        HomeRow(key: "topMovies", on: true), HomeRow(key: "topSeries", on: true),
        HomeRow(key: "prov:337", on: false), HomeRow(key: "prov:9", on: false), HomeRow(key: "prov:1899", on: false), HomeRow(key: "prov:350", on: false),
        HomeRow(key: "netflixMovies", on: false), HomeRow(key: "netflixSeries", on: false),
    ]
    /// Keep the user's order and add rows introduced by newer versions.
    static func merged(_ saved: [HomeRow]) -> [HomeRow] {
        var out = saved.filter { s in s.key.hasPrefix("cat:") || defaults.contains { $0.key == s.key } }
        for d in defaults where !out.contains(where: { $0.key == d.key }) { out.append(d) }
        return out
    }
}

extension Profile {
    /// Watches more series than films (last 60 titles): decides which Top 10 row comes first in the default order.
    var seriesFirst: Bool { let h = history.prefix(60); return h.filter { $0.type == "series" }.count * 2 > h.count }
    /// Subtitle language priority, best first (older profiles fall back to their former main/second language).
    var subPriority: [String] {
        let l = preferredSubs.isEmpty ? [primarySub, secondarySub].compactMap { $0 } : preferredSubs
        var seen = Set<String>(); return l.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// Source chosen for a series (APP_SPEC "Same source for the next episode"): later episodes prefer a stream from the same addon,
/// release group and quality, and the subtitle language picked by hand. Keyed by the series' IMDb id in Profile.seriesPicks.
struct SeriesPick: Codable, Hashable {
    var addon = ""
    var group = ""      // release group, lower case ("ntb", "flux"...), empty when unknown
    var res = 0
    var hdr = false
    var dv = false
    var codec = ""
    var debrid = false
    var sub: String? = nil   // subtitle language picked by hand for this series ("off" = turned off); nil = profile priority
    var at = 0.0             // ms

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        addon = (try? c.decodeIfPresent(String.self, forKey: .addon)) ?? ""
        group = (try? c.decodeIfPresent(String.self, forKey: .group)) ?? ""
        res = (try? c.decodeIfPresent(Int.self, forKey: .res)) ?? 0
        hdr = (try? c.decodeIfPresent(Bool.self, forKey: .hdr)) ?? false
        dv = (try? c.decodeIfPresent(Bool.self, forKey: .dv)) ?? false
        codec = (try? c.decodeIfPresent(String.self, forKey: .codec)) ?? ""
        debrid = (try? c.decodeIfPresent(Bool.self, forKey: .debrid)) ?? false
        sub = try? c.decodeIfPresent(String.self, forKey: .sub)
        at = (try? c.decodeIfPresent(Double.self, forKey: .at)) ?? 0
    }
}

struct TrackerSecret: Codable, Hashable {
    var token: String
    var refresh: String?
    var user: String?
}

struct Profile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var language: String
    var primarySub: String
    var secondarySub: String?
    var preferredSubs: [String] = []
    var cinesenseToken: String?
    var appKey: String?
    var cinesenseNote: String?
    var addons: [Addon] = []
    var stream = StreamPrefs()
    var lastLinks: [String: String] = [:]
    var seriesPicks: [String: SeriesPick] = [:]
    var watchlist: [Saved] = []
    var favorites: [Saved] = []
    var history: [HistItem] = []
    /// Titles removed from the watch history (videoID -> ms), so a device with an older copy does not bring them back (APP_SPEC 9.12).
    var histDel: [String: Double] = [:]
    var pending: [HistItem] = []
    var hue: Double = Double.random(in: 0.55...0.8)
    var kid = false
    var kidMaxAge = 12
    var homeRows: [HomeRow] = HomeRow.defaults
    var homeRowsV = 3
    var subOffsets: [String: Double] = [:]
    var avatar = 0
    var pin: String?
    var showTypeSuffix = false
    var onlyReleased = false
    var onlySourced = false   // legacy, feature removed
    var hidden: [Saved] = []
    var heroKeys: [String] = []
    var ratings: [String: Int] = [:]
    var libSort = "added"
    var posterScale = 1.2
    var onlyPreferredSubs = false
    var continuePortrait = true
    var autoSubs = true
    var preferLooseSubs = true
    var searchRows: [HomeRow] = []
    var linkedServices: [String] = []
    /// Tracker logins (trakt / simkl / mdblist) shared through the account so every device and platform uses the same link.
    var trackerSecrets: [String: TrackerSecret] = [:]
    /// Debrid API keys ("torbox", "rd"): one per account, kept identical in every profile of the account.
    var debridKeys: [String: String] = [:]
    /// Creation time (ms since 1970). Profiles are listed by it everywhere (APP_SPEC 3.8); 0 = made before the field existed.
    var createdAt: Double = 0
    /// Settings that used to live only on the device (player, subtitle look, …) now follow the profile to every device
    /// and platform (Cane 19/12, APP_SPEC 9.11). Same keys as the local stores; see `SettingsSync`.
    var prefs: [String: PrefVal] = [:]

    /// Sort key for "order of creation": `created`, or for older profiles the earliest thing they ever did (oldest watch),
    /// or a fixed point just before the field shipped when they never did anything.
    var createdKey: Double {
        if createdAt > 0 { return createdAt }
        return history.map(\.watchedAt).filter { $0 > 0 }.min() ?? Profile.legacyCreated
    }
    static let legacyCreated: Double = 1_797_000_000_000   // 2026-12-13

    enum K: String, CodingKey {
        case id, name, language, primarySub, secondarySub, preferredSubs, cinesenseToken, appKey, cinesenseNote, addons, stream
        case lastLinks, seriesPicks, watchlist, favorites, history, pending, hue, kid, kidMaxAge, homeRows, homeRowsV, subOffsets
        case avatar, pin, showTypeSuffix, onlyReleased, onlySourced, heroKeys, ratings, libSort, posterScale, onlyPreferredSubs, continuePortrait, autoSubs, searchRows, linkedServices, trackerSecrets, debridKeys, preferLooseSubs, hidden, createdAt, prefs, histDel
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Profile"
        language = (try? c.decode(String.self, forKey: .language)) ?? "en"
        primarySub = (try? c.decode(String.self, forKey: .primarySub)) ?? language
        secondarySub = try? c.decodeIfPresent(String.self, forKey: .secondarySub)
        preferredSubs = (try? c.decode([String].self, forKey: .preferredSubs)) ?? []
        cinesenseToken = try? c.decodeIfPresent(String.self, forKey: .cinesenseToken)
        appKey = try? c.decodeIfPresent(String.self, forKey: .appKey)
        cinesenseNote = try? c.decodeIfPresent(String.self, forKey: .cinesenseNote)
        addons = (try? c.decode([Addon].self, forKey: .addons)) ?? [Addon.openSubtitles]
        stream = (try? c.decode(StreamPrefs.self, forKey: .stream)) ?? StreamPrefs()
        lastLinks = (try? c.decode([String: String].self, forKey: .lastLinks)) ?? [:]
        seriesPicks = (try? c.decode([String: SeriesPick].self, forKey: .seriesPicks)) ?? [:]
        watchlist = (try? c.decode([Saved].self, forKey: .watchlist)) ?? []
        favorites = (try? c.decode([Saved].self, forKey: .favorites)) ?? []
        history = (try? c.decode([HistItem].self, forKey: .history)) ?? []
        histDel = (try? c.decode([String: Double].self, forKey: .histDel)) ?? [:]
        pending = (try? c.decode([HistItem].self, forKey: .pending)) ?? []
        hue = (try? c.decode(Double.self, forKey: .hue)) ?? 0.65
        kid = (try? c.decode(Bool.self, forKey: .kid)) ?? false
        kidMaxAge = (try? c.decode(Int.self, forKey: .kidMaxAge)) ?? 12
        subOffsets = (try? c.decode([String: Double].self, forKey: .subOffsets)) ?? [:]
        avatar = (try? c.decode(Int.self, forKey: .avatar)) ?? Int.random(in: 12..<28)
        pin = try? c.decodeIfPresent(String.self, forKey: .pin)
        showTypeSuffix = (try? c.decode(Bool.self, forKey: .showTypeSuffix)) ?? false
        onlyReleased = (try? c.decode(Bool.self, forKey: .onlyReleased)) ?? false
        onlySourced = (try? c.decode(Bool.self, forKey: .onlySourced)) ?? false
        heroKeys = (try? c.decode([String].self, forKey: .heroKeys)) ?? []
        ratings = (try? c.decode([String: Int].self, forKey: .ratings)) ?? [:]
        libSort = (try? c.decode(String.self, forKey: .libSort)) ?? "added"
        posterScale = max(1.05, (try? c.decode(Double.self, forKey: .posterScale)) ?? 1.2)   // the old XS size (0.9) is gone
        onlyPreferredSubs = (try? c.decode(Bool.self, forKey: .onlyPreferredSubs)) ?? false
        continuePortrait = (try? c.decode(Bool.self, forKey: .continuePortrait)) ?? true
        autoSubs = (try? c.decode(Bool.self, forKey: .autoSubs)) ?? true
        hidden = (try? c.decode([Saved].self, forKey: .hidden)) ?? []
        preferLooseSubs = (try? c.decode(Bool.self, forKey: .preferLooseSubs)) ?? true
        linkedServices = (try? c.decode([String].self, forKey: .linkedServices)) ?? []
        trackerSecrets = (try? c.decode([String: TrackerSecret].self, forKey: .trackerSecrets)) ?? [:]
        debridKeys = (try? c.decode([String: String].self, forKey: .debridKeys)) ?? [:]
        searchRows = (try? c.decode([HomeRow].self, forKey: .searchRows)) ?? []
        createdAt = (try? c.decode(Double.self, forKey: .createdAt)) ?? 0
        prefs = (try? c.decode([String: PrefVal].self, forKey: .prefs)) ?? [:]
        let ver = (try? c.decode(Int.self, forKey: .homeRowsV)) ?? 1
        homeRows = ver < 3 ? HomeRow.defaults : HomeRow.merged((try? c.decode([HomeRow].self, forKey: .homeRows)) ?? [])
    }

    init(name: String, language: String) {
        self.name = name
        self.language = language
        // No subtitle language by default (APP_SPEC 3.8): an empty priority lists every language in the player
        self.primarySub = ""
        self.secondarySub = nil
        self.preferredSubs = []
        self.addons = [Addon.openSubtitles]
        self.avatar = Mascot.defaultPick
        self.createdAt = Date().timeIntervalSince1970 * 1000
    }
}

/// One synced setting value: a switch, a number or a text (JSON true / 1.5 / "x").
enum PrefVal: Codable, Hashable {
    case b(Bool), n(Double), s(String)
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let x = try? c.decode(Bool.self) { self = .b(x) }
        else if let x = try? c.decode(Double.self) { self = .n(x) }
        else { self = .s(try c.decode(String.self)) }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self { case .b(let x): try c.encode(x); case .n(let x): try c.encode(x); case .s(let x): try c.encode(x) }
    }
}

/// Watch history sync (APP_SPEC 9.12, same rule on iOS, Android and web). The profile is still uploaded whole, so a device with an
/// older copy could wipe what another device just watched ("Continue watching" differed between iPhone and Android). Every pull
/// merges this device's history with the account's: per videoID the newer `watchedAt` wins (same time: the finished one, else the
/// account's), titles deleted after their last watch are dropped, newest first, at most 200. If that differs from the account, upload.
enum HistSync {
    static let cap = 200, delCap = 100
    static func mergeDel(_ a: [String: Double], _ b: [String: Double]) -> [String: Double] {
        let all = a.merging(b, uniquingKeysWith: max)
        guard all.count > delCap else { return all }
        return Dictionary(uniqueKeysWithValues: all.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(delCap).map { ($0.key, $0.value) })
    }
    static func merge(local: [HistItem], remote: [HistItem], deleted: [String: Double]) -> [HistItem] {
        var by: [String: HistItem] = [:]
        for r in remote where by[r.videoID] == nil { by[r.videoID] = r }
        for l in local {
            guard let r = by[l.videoID] else { by[l.videoID] = l; continue }
            if l.watchedAt > r.watchedAt || (l.watchedAt == r.watchedAt && l.completed && !r.completed) { by[l.videoID] = l }
        }
        return by.values.filter { h in (deleted[h.videoID]).map { $0 < h.watchedAt } ?? true }
            .sorted { $0.watchedAt != $1.watchedAt ? $0.watchedAt > $1.watchedAt : $0.videoID < $1.videoID }
            .prefix(cap).map { $0 }
    }
}

extension Array where Element == Profile {
    /// Profiles in the order they were created (same rule on iOS, tvOS, Android and web).
    func byCreation() -> [Profile] {
        enumerated().sorted { a, b in
            let x = a.element.createdKey, y = b.element.createdKey
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
    }
}
