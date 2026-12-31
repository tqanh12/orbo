import SwiftUI

/// Same snapshot as the iPhone / web / Android (APP_SPEC 4.5): Cinesense /api/app/top10, 6 h cache, local filters, first 10.
enum TVTop10 {
    struct Item: Decodable { var imdb: String?; var type: String?; var title: String?; var poster: String?; var backdrop: String?; var date: String?; var age: Int?; var adult: Bool? }
    struct KidSets: Decodable { var movieG: [Item]?; var moviePG: [Item]?; var moviePG13: [Item]? ; var tv: [Item]? }
    struct Snapshot: Decodable { var generatedAt: Double?; var movie: [Item]?; var tv: [Item]?; var kids: KidSets? }

    private static func snapshot(lang: String, bearer: String?) async -> Snapshot? {
        let key = "top10shared2-" + lang, tsKey = "top10shared2At-" + lang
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

    static func load(series: Bool, kidMaxAge: Int?, onlyReleased: Bool, lang: String, bearer: String?) async -> [Meta] {
        guard let s = await snapshot(lang: lang, bearer: bearer) else { return [] }
        var items: [Item]
        if let a = kidMaxAge {
            let pick: [Item]? = series ? s.kids?.tv : (a <= 7 ? s.kids?.movieG : (a <= 12 ? s.kids?.moviePG : s.kids?.moviePG13))
            items = pick ?? []
        } else { items = (series ? s.tv : s.movie) ?? [] }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date())
        return items.compactMap { it in
            guard let imdb = it.imdb, !imdb.isEmpty, let poster = it.poster else { return nil }
            if onlyReleased { guard let date = it.date, !date.isEmpty, date <= today else { return nil } }
            if let a = kidMaxAge, it.adult == true || it.age == nil || it.age! > a { return nil }
            var m = Meta(id: imdb, type: series ? "series" : "movie", name: it.title ?? "", poster: "https://image.tmdb.org/t/p/w342" + poster)
            if let b = it.backdrop, !b.isEmpty { m.background = "https://image.tmdb.org/t/p/w1280" + b }
            return m
        }
    }
}

struct TVRowSpec: Identifiable, Hashable { let key: String; let title: String; let ranked: Bool; var id: String { key } }

/// Fully loaded main-screen pieces kept in memory so tabs and pages come back at once.
enum TVMemo {
    static var rows: [String: [Meta]] = [:]
    static var meta: [String: Meta] = [:]
    static var logos: [String: String] = [:]
    static var hero: [String: Meta] = [:]
    static func reset() { rows = [:]; meta = [:]; logos = [:]; hero = [:] }
}

@MainActor
extension TVState {
    static func catKey(_ a: Addon, _ c: CatalogDef) -> String { "cat:\(a.id)|\(c.type)|\(c.id)" }
    /// Cinesense's own rank/chart catalogs are never shown or requested: Orbo draws its own Top 10 rows (Cane 14/12).
    static func isCineRank(_ c: CatalogDef) -> Bool { let id = c.id.lowercased(); return ["top10", "rank", "netflix"].contains { id.contains($0) } }

    var catalogRows: [(key: String, addon: Addon, cat: CatalogDef)] {
        let all = addons.filter { $0.has("catalog") }
        let hasCine = all.contains { !$0.builtin || $0.base.hasPrefix(Cinesense.base) }
        var out: [(String, Addon, CatalogDef)] = []
        for a in all {
            if a.base == Addon.cinemeta.base && hasCine { continue }
            for c in a.catalogs where !c.searchOnly && !c.requiresExtra {
                if a.base.hasPrefix(Cinesense.base), Self.isCineRank(c) { continue }
                out.append((Self.catKey(a, c), a, c))
            }
        }
        return out
    }

    /// The order of the enabled rows. A list that nobody has touched gets the default order (`defaultOrder`); a list changed by hand is shown exactly as saved:
    /// `rowsCustom` says so, and in lists from before that flag it is told by the order itself, which is then not a default one (APP_SPEC 4.5).
    func arrangedKeys(_ p: Profile, keys: [String]) -> [String] { rowsUntouched(p, keys) ? defaultOrder(rawOrder(keys), seriesFirst: p.seriesFirst) : keys }
    func rowsUntouched(_ p: Profile, _ keys: [String]) -> Bool {
        if p.rowsCustom { return false }
        let raw = rawOrder(keys)
        return raw == keys || defaultOrder(raw, seriesFirst: false) == keys || defaultOrder(raw, seriesFirst: true) == keys
    }
    private func rawOrder(_ keys: [String]) -> [String] { let on = Set(keys); return (HomeRow.defaults.map { $0.key } + catalogRows.map { $0.key }).filter { on.contains($0) } }
    /// Films/series catalogs interleaved, the two Top 10 rows split apart.
    private func defaultOrder(_ raw: [String], seriesFirst: Bool) -> [String] {
        var keys = raw
        let types = Dictionary(catalogRows.map { ($0.key, $0.cat.type) }, uniquingKeysWith: { a, _ in a })
        let slots = keys.indices.filter { keys[$0].hasPrefix("cat:") }
        let tlist = slots.map { types[keys[$0]] ?? "" }
        let switches = zip(tlist, tlist.dropFirst()).filter { $0 != $1 }.count
        if Set(tlist).count > 1, switches == 1 {
            var q: [String: [String]] = [:]
            for i in slots { q[types[keys[i]] ?? "", default: []].append(keys[i]) }
            var lists = q.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { $0.value }
            var merged: [String] = []
            while lists.contains(where: { !$0.isEmpty }) { for i in lists.indices where !lists[i].isEmpty { merged.append(lists[i].removeFirst()) } }
            for (n, i) in slots.enumerated() { keys[i] = merged[n] }
        }
        if let a = keys.firstIndex(of: "topMovies"), let b = keys.firstIndex(of: "topSeries"), abs(a - b) == 1 {
            keys.removeAll { $0 == "topMovies" || $0 == "topSeries" }
            let (first, second) = seriesFirst ? ("topSeries", "topMovies") : ("topMovies", "topSeries")
            let lead = keys.first == "continue" ? 1 : 0
            keys.insert(first, at: min(keys.count, lead + 3))
            keys.insert(second, at: min(keys.count, lead + 10))
        }
        return keys
    }

    /// The rows of a page (filter nil = Home, "series" / "movie" = those tabs), in the order the phone shows them.
    func rowSpecs(filter: String?) -> [TVRowSpec] {
        guard let p = current else { return [] }
        let cats = catalogRows
        let keySet = Set(cats.map { $0.key })
        var rows = p.homeRows.filter { !$0.key.hasPrefix("cat:") || keySet.contains($0.key) }
        let untouched = rowsUntouched(p, rows.filter { $0.on }.map { $0.key })
        for c in cats where !rows.contains(where: { $0.key == c.key }) { rows.append(HomeRow(key: c.key, on: true)) }
        let on = rows.filter { $0.on }.map { $0.key }
        let keys = untouched ? defaultOrder(rawOrder(on), seriesFirst: p.seriesFirst) : on
        let kid = p.kid
        var out: [TVRowSpec] = []
        for k in keys {
            switch k {
            case "continue": if filter == nil, !continueItems().isEmpty { out.append(TVRowSpec(key: k, title: t("history"), ranked: false)) }
            case "topMovies": if filter != "series" { out.append(TVRowSpec(key: k, title: kid ? tr("Top 10 phim cho bé", "Top 10 movies for kids") : t("top10MoviesToday"), ranked: true)) }
            case "topSeries": if filter != "movie" { out.append(TVRowSpec(key: k, title: kid ? tr("Top 10 series cho bé", "Top 10 series for kids") : t("top10SeriesToday"), ranked: true)) }
            case "netflixMovies": if !kid && filter != "series" { out.append(TVRowSpec(key: k, title: t("top10Movies") + " (Netflix)", ranked: true)) }
            case "netflixSeries": if !kid && filter != "movie" { out.append(TVRowSpec(key: k, title: t("top10Series") + " (Netflix)", ranked: true)) }
            default:
                if k.hasPrefix("cat:"), let c = cats.first(where: { $0.key == k }) {
                    let label = ((c.cat.name ?? "") + " " + c.cat.id).lowercased()
                    let isTop = ["top", "rank", "hạng", "netflix", "trending", "popular", "thịnh hành", "phổ biến"].contains { label.contains($0) }
                    if (filter == nil || filter == c.cat.type) && !(kid && isTop) {
                        let n = c.cat.name ?? c.cat.id
                        out.append(TVRowSpec(key: k, title: p.showTypeSuffix ? n + " – " + t(c.cat.type == "series" ? "series" : "films") : n, ranked: false))
                    }
                }
            }
        }
        return out
    }

    func continueItems() -> [HistItem] {
        guard let p = current else { return [] }
        let hid = hidden; var seen = Set<String>()
        return Array(p.history.sorted { $0.watchedAt > $1.watchedAt }.filter { !$0.completed && $0.position > 30 && $0.progress < 0.95 && !hid.contains($0.imdb) && seen.insert($0.imdb).inserted }.prefix(15))
    }

    func top10(series: Bool) async -> [Meta] {
        guard let p = current else { return [] }
        return await TVTop10.load(series: series, kidMaxAge: p.kid ? p.kidMaxAge : nil, onlyReleased: p.onlyReleased, lang: lang, bearer: backend.accessToken)
    }

    /// The items of one row (hidden titles removed, Top 10 cut to 10, kid / released filters like the phone).
    func loadRow(_ key: String) async -> [Meta] {
        guard let p = current else { return [] }
        let memo = "\(p.id)|\(lang)|\(key)"
        var list: [Meta] = []
        switch key {
        case "topMovies": list = Array(unhidden(await top10(series: false)).prefix(10))
        case "topSeries": list = Array(unhidden(await top10(series: true)).prefix(10))
        case "netflixMovies": list = Array(unhidden(await TVNetflix.load(series: false)).prefix(10))
        case "netflixSeries": list = Array(unhidden(await TVNetflix.load(series: true)).prefix(10))
        case "continue": list = continueItems().map { Meta(id: $0.imdb, type: $0.type, name: $0.name, poster: $0.poster) }
        default:
            guard let c = catalogRows.first(where: { $0.key == key }) else { return [] }
            var all = await AddonClient.catalog(c.addon, c.cat)
            if all.count > 0 && all.count < 24 {
                let more = await AddonClient.catalog(c.addon, c.cat, skip: all.count)
                all += more.filter { n in !all.contains { $0.id == n.id } }
            }
            if p.kid { all = await Kids.filter(all, maxAge: p.kidMaxAge) }
            if !c.addon.base.hasPrefix(Cinesense.base) && p.onlyReleased { all = await Released.filter(all) }
            list = unhidden(all)
        }
        if !list.isEmpty { TVMemo.rows[memo] = list }
        return list
    }
    func memoRow(_ key: String) -> [Meta]? { TVMemo.rows["\(current?.id.uuidString ?? "")|\(lang)|\(key)"] }

    /// Full meta (description, genres, logo) of a title, cached in memory; ~1 request per title.
    func fullMeta(_ m: Meta) async -> Meta {
        if let c = TVMemo.meta[m.id] { return c }
        guard let f = await AddonClient.meta(addons, type: m.type, id: m.imdbID) else { return m }
        let merged = m.merged(with: f)
        if TVMemo.meta.count > 300 { TVMemo.meta = [:] }
        TVMemo.meta[m.id] = merged
        return merged
    }
    func logo(_ m: Meta) async -> String? {
        guard m.id.hasPrefix("tt") else { return m.logo }
        if let l = TVMemo.logos["\(m.id)|\(lang)"] { return l }
        let l = await TmdbDetail.logo(imdb: m.imdbID, series: m.isSeries, lang: lang) ?? m.logo
        if let l { TVMemo.logos["\(m.id)|\(lang)"] = l }
        return l
    }

    /// Cane 31/12: localized name to print under the title logo when the logo is not in the profile language (same rule as iOS LogoView).
    func logoSub(_ m: Meta) async -> String? {
        guard lang != "en", m.id.hasPrefix("tt"), !m.name.isEmpty else { return nil }
        let t = await TmdbDetail.logoSet(imdb: m.imdbID, series: m.isSeries, lang: lang)
        guard let first = t.logos.first, first.iso != lang else { return nil }
        func plain(_ x: String) -> String { String(x.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().replacingOccurrences(of: "đ", with: "d").filter { $0.isASCII && ($0.isLetter || $0.isNumber) }) }
        let n = plain(m.name); guard !n.isEmpty, !t.names.contains(where: { plain($0) == n }) else { return nil }
        return m.name
    }

    /// The Home hero: a title of the profile's own Cinesense recommendations (not already watched or hidden), else Top 10; Series / Films tabs = their Top 10.
    func heroMeta(filter: String?) async -> Meta? {
        guard let p = current else { return nil }
        let memo = "\(p.id)|\(lang)|\(filter ?? "home")"
        if let h = TVMemo.hero[memo] { return h }
        var pool: [Meta] = []
        if filter == nil {
            let seen = Set(p.history.map { $0.imdb })
            for c in catalogRows where c.addon.base.hasPrefix(Cinesense.base) {
                pool += await AddonClient.cachedCatalog(c.addon, c.cat).prefix(12)
            }
            pool = unhidden(pool).filter { !seen.contains($0.imdbID) }
        }
        if pool.isEmpty {
            switch filter {
            case "movie": pool = await top10(series: false)
            case "series": pool = await top10(series: true)
            default: pool = Array(await top10(series: false).prefix(6)) + Array(await top10(series: true).prefix(6))
            }
            pool = unhidden(pool)
        }
        guard let pick = pool.randomElement() else { return nil }
        var h = await fullMeta(pick)
        if h.background == nil { h.background = pick.background }
        TVMemo.hero[memo] = h
        return h
    }
}

/// QR hand-over through Cinesense /api/tv (APP_SPEC 16.2): start a code, show it as a QR, poll until the phone answers.
enum TVPair {
    struct Session { let code: String; let secret: String; let url: String }
    static func start(kind: String, meta: [String: String] = [:]) async -> Session? {
        guard let (c, d) = try? await Net.post(Cinesense.base + "/api/tv/start", json: ["kind": kind, "device": "Apple TV"].merging(meta) { a, _ in a }, timeout: 20), c == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let code = o["code"] as? String, let secret = o["secret"] as? String, let url = o["url"] as? String else { return nil }
        return Session(code: code, secret: secret, url: url)
    }
    /// nil = still waiting; throws when the code expired.
    static func poll(_ s: Session) async throws -> [String: Any]? {
        let (c, d) = try await Net.post(Cinesense.base + "/api/tv/\(s.code)/poll", json: ["secret": s.secret], timeout: 20)
        if c == 404 { throw URLError(.timedOut) }
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["status"] as? String == "done" else { return nil }
        return (o["payload"] as? [String: Any]) ?? [:]
    }
    static func pretty(_ code: String) -> String { code.count == 8 ? String(code.prefix(4)) + "-" + String(code.suffix(4)) : code }
}

import CoreImage.CIFilterBuiltins
func tvQR(_ text: String) -> UIImage? {
    let f = CIFilter.qrCodeGenerator(); f.message = Data(text.utf8); f.correctionLevel = "M"
    guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)), let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
    return UIImage(cgImage: cg)
}


/// Netflix weekly global Top 10 (official TSV), resolved to Cinemeta posters; same logic as iOS `Top10.load` (optional row, off by default).
enum TVNetflix {
    private static let urls = ["https://www.netflix.com/tudum/top10/data/all-weeks-global.tsv", "https://top10.netflix.com/data/all-weeks-global.tsv"]
    private static func clean(_ t: String) -> String {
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
            let views = iv.flatMap { Double(r[$0]) } ?? 0, hours = ih.flatMap { Double(r[$0]) } ?? 0, rank = ir.flatMap { Double(r[$0]) } ?? 0
            return (r[it], r[ic].hasPrefix("TV"), views > 0 ? views : (hours > 0 ? hours : 1000 - rank))
        }
    }
    static func load(series: Bool) async -> [Meta] {
        let top = await raw().filter { $0.series == series }.sorted { $0.views > $1.views }.prefix(14)
        let type = series ? "series" : "movie"
        let cat = series ? Addon.cinemeta.catalogs[1] : Addon.cinemeta.catalogs[0]
        return await withTaskGroup(of: (Int, Meta?).self) { g in
            for (i, t) in top.enumerated() {
                g.addTask {
                    let q = clean(t.title)
                    let res = await AddonClient.catalog(Addon.cinemeta, cat, search: q)
                    return (i, res.first { $0.name.caseInsensitiveCompare(q) == .orderedSame && $0.type == type } ?? res.first)
                }
            }
            var out: [(Int, Meta)] = []
            for await (i, m) in g { if let m { out.append((i, m)) } }
            return out.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }
}
