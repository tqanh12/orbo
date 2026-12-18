import SwiftUI

/// Netflix weekly global Top 10 (official TSV, same source family as Cinesense but worldwide).
/// Titles are resolved to clean posters through Cinemeta search, so Orbo draws the rank itself.
enum Top10 {
    private static let urls = [
        "https://www.netflix.com/tudum/top10/data/all-weeks-global.tsv",
        "https://top10.netflix.com/data/all-weeks-global.tsv",
    ]

    private static func cleanTitle(_ t: String) -> String {
        var s = t.components(separatedBy: " // ").first ?? t
        s = s.replacingOccurrences(of: ":\\s*(Season|Limited Series|Part|Volume|Chapter)\\b.*$", with: "", options: [.regularExpression, .caseInsensitive])
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func raw() async -> [(title: String, series: Bool, views: Double)] {
        var data: Data?
        for u in urls {
            if let d = await ResponseCache.shared.get(u) { data = d; break }
            if let d = try? await Net.data(u, timeout: 40) { await ResponseCache.shared.set(u, d); data = d; break }
        }
        guard let d = data, let text = String(data: d, encoding: .utf8) else { return [] }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        guard !lines.isEmpty else { return [] }
        let head = lines.removeFirst().map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let iw = head.firstIndex(of: "week"), let it = head.firstIndex(of: "show_title"), let ic = head.firstIndex(of: "category") else { return [] }
        let iv = head.firstIndex(of: "weekly_views"), ih = head.firstIndex(of: "weekly_hours_viewed"), ir = head.firstIndex(of: "weekly_rank")
        let n = head.count
        let rows = lines.filter { $0.count >= n - 1 }
        let latest = rows.map { $0[iw] }.max() ?? ""
        return rows.filter { $0[iw] == latest }.map { r in
            let views = iv.flatMap { Double(r[$0]) } ?? 0
            let hours = ih.flatMap { Double(r[$0]) } ?? 0
            let rank = ir.flatMap { Double(r[$0]) } ?? 0
            let score = views > 0 ? views : (hours > 0 ? hours : 1000 - rank)
            return (r[it], r[ic].hasPrefix("TV"), score)
        }
    }

    /// Top 10 for movies or series, resolved to Cinemeta metas (clean posters), in rank order.
    static func load(series: Bool) async -> [Meta] {
        let top = await raw().filter { $0.series == series }.sorted { $0.views > $1.views }.prefix(14)   // spare titles: the row cuts back to 10 after filtering
        let type = series ? "series" : "movie"
        let cat = series ? Addon.cinemeta.catalogs[1] : Addon.cinemeta.catalogs[0]
        return await withTaskGroup(of: (Int, Meta?).self) { g in
            for (i, t) in top.enumerated() {
                g.addTask {
                    let q = cleanTitle(t.title)
                    let res = await AddonClient.catalog(Addon.cinemeta, cat, search: q)
                    let hit = res.first { $0.name.caseInsensitiveCompare(q) == .orderedSame && $0.type == type } ?? res.first
                    return (i, hit)
                }
            }
            var out: [(Int, Meta)] = []
            for await (i, m) in g { if let m { out.append((i, m)) } }
            return out.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }
}

private struct OutlinedNumber: View {
    let n: Int
    let size: CGFloat
    var body: some View {
        let t = Text("\(n)").font(.custom("SFProDisplay-Bold", size: size)).tracking(n >= 10 ? -size * 0.09 : 0).fixedSize()
        ZStack {
            ForEach(Array([(-2, 0), (2, 0), (0, -2), (0, 2), (-1.5, -1.5), (1.5, 1.5), (-1.5, 1.5), (1.5, -1.5)].enumerated()), id: \.offset) { _, o in
                t.foregroundColor(.white).offset(x: CGFloat(o.0), y: CGFloat(o.1))
            }
            t.foregroundColor(Theme.bg)
        }
    }
}

/// Shared Top 10 snapshot built once a day by Cinesense (GET /api/app/top10), so every device shows the same list.
/// Client keeps the server order, then filters locally: not yet released out, kid age limit, first 10 (the row also drops hidden titles).
enum SharedTop10 {
    struct Item: Decodable {
        var imdb: String?
        var type: String?
        var title: String?
        var poster: String?
        var backdrop: String?
        var date: String?
        var age: Int?
        var adult: Bool?
    }
    struct KidSets: Decodable { var movieG: [Item]?; var moviePG: [Item]?; var moviePG13: [Item]?; var tv: [Item]? }
    struct Snapshot: Decodable { var generatedAt: Double?; var movie: [Item]?; var tv: [Item]?; var kids: KidSets? }

    /// Cached per language; refetched after ~6 h, the cached copy is used when the network fails.
    private static func snapshot(lang: String, bearer: String?) async -> Snapshot? {
        let key = "top10shared2-" + lang   // v2: the server now sends the main (US, then DE) release date; old cached snapshots are not reused
        let tsKey = "top10shared2At-" + lang
        var cached: Snapshot?
        if let d = await ResponseCache.shared.stale("snap:" + key) { cached = try? JSONDecoder().decode(Snapshot.self, from: d) }
        let age = Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: tsKey)
        if let cached, age < 6 * 3600 { return cached }
        guard let bearer else { return cached }
        let url = Cinesense.base + "/api/app/top10?lang=" + lang
        let d = await Inflight.shared.data(url) { try? await Net.data(url, headers: ["Authorization": "Bearer " + bearer], timeout: 25, fresh: true) }
        guard let d, let s = try? JSONDecoder().decode(Snapshot.self, from: d), s.movie != nil || s.tv != nil else { return cached }
        await ResponseCache.shared.set("snap:" + key, d)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: tsKey)
        return s
    }

    /// kidMaxAge != nil -> kid profile: kids.* lists (movies G / PG / PG-13 by age limit, series kids.tv) and the age filter.
    static func load(series: Bool, kidMaxAge: Int?, onlyReleased: Bool, lang: String, bearer: String?) async -> [Meta] {
        guard let s = await snapshot(lang: lang, bearer: bearer) else { return [] }
        var items: [Item]
        if let a = kidMaxAge {
            let pick: [Item]? = series ? s.kids?.tv : (a <= 7 ? s.kids?.movieG : (a <= 12 ? s.kids?.moviePG : s.kids?.moviePG13))
            items = pick ?? []
        } else {
            items = (series ? s.tv : s.movie) ?? []
        }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date())
        return items.compactMap { it in
            guard let imdb = it.imdb, !imdb.isEmpty, let poster = it.poster else { return nil }
            // the "only released titles" switch decides: on = date must exist and be today or earlier; off = everything stays
            if onlyReleased { guard let date = it.date, !date.isEmpty, date <= today else { return nil } }
            if let a = kidMaxAge, it.adult == true || it.age == nil || it.age! > a { return nil }
            var m = Meta(id: imdb, type: series ? "series" : "movie", name: it.title ?? "", poster: "https://image.tmdb.org/t/p/w342" + poster)
            // hero art: the snapshot's own TMDB backdrop at w1280, the same image and size Cinesense catalogs give (spec 4.8)
            if let b = it.backdrop, !b.isEmpty { m.background = "https://image.tmdb.org/t/p/w1280" + b }
            return m
        }
    }
}

struct Top10Row: View {
    @EnvironmentObject var app: AppState
    @AppStorage("showTitles") private var showTitles = false
    let title: String
    let load: () async -> [Meta]
    /// Rows from the shared snapshot are already filtered (released, kid age), so no per-title lookups here.
    var shared = false
    /// Set on the two shared Top 10 rows: what they show also feeds the Home-screen widget (APP_SPEC 17.1).
    var widgetSeries: Bool?
    @State private var items: [Meta] = []
    @State private var loaded = false
    @State private var rowLang = ""

    init(series: Bool) {
        self.init(title: Strings.t(series ? "top10Series" : "top10Movies", UserDefaults.standard.string(forKey: "lastLang") ?? Langs.deviceDefault())) { await Top10.load(series: series) }
    }
    init(title: String, shared: Bool = false, widgetSeries: Bool? = nil, load: @escaping () async -> [Meta]) { self.title = title; self.shared = shared; self.widgetSeries = widgetSeries; self.load = load }

    var body: some View {
        // Netflix proportions: numeral height ~66% of the poster, tucked ~12% of the poster width under it,
        // and a clear gap (~18% of the poster width) before the next numeral.
        let w = 100 * app.posterScale
        let size = w * 1.45
        VStack(alignment: .leading, spacing: 8) {
            if !items.isEmpty || !loaded {
                Text(title).font(.headline).foregroundColor(Theme.text).padding(.horizontal)
                if items.isEmpty { skeleton(w) }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .bottom, spacing: w * 0.1) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                            MetaLink(m, noPressFX: true) {
                                HStack(alignment: .bottom, spacing: -w * (i >= 9 ? 0.52 : 0.27)) {
                                    OutlinedNumber(n: i + 1, size: size).frame(height: w * 1.5, alignment: .bottom).offset(y: showTitles ? 0 : size * 0.17)
                                    PosterCard(meta: m, width: w)
                                }
                            }
                        }
                    }.padding(.horizontal)
                }
            }
        }
        .padding(.bottom, items.isEmpty && loaded ? 0 : 22)
        .task(id: title + "\(app.current?.onlyReleased ?? false)\(app.reloadTick)\(app.lang)") {
            if rowLang != app.lang { if !rowLang.isEmpty { items = []; loaded = false }; rowLang = app.lang }
            let snapKey = "top3-\(app.current?.id.uuidString ?? "")-\(app.lang)-\(title)"
            if items.isEmpty, app.current?.kid != true {
                let old = await Snap.load(snapKey)
                if !old.isEmpty { items = old; loaded = true }
            }
            var r = await load()
            if let p = app.current, !shared {
                if p.kid { r = await Kids.filter(r, maxAge: p.kidMaxAge) }
                if p.onlyReleased { r = await Released.filter(r) }
            }
            items = Array(app.unhidden(r).prefix(10)); loaded = true
            if let s = widgetSeries { WidgetFeed.top(series: s, items) }
            if app.current?.kid != true { await Snap.save(snapKey, items) }
        }
    }
}

private func skeleton(_ w: CGFloat) -> some View {
    HStack(spacing: 14) {
        ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)).frame(width: w, height: w * 1.5) }
    }.padding(.horizontal).pulse()
}
