import SwiftUI

// What is selected on the main screen, and what every key does (APP_SPEC 16.13, 18.1). Same rules as the Samsung / LG app: `tv-common/src/shell.ts`,
// `home.ts`, `cinema.ts`, `search.ts`, `mylist.ts`. The views only draw this state. Pages are kept while the profile is open, so coming back to one,
// from another tab, a title page or the player, shows it exactly as it was left.

enum TVTab: String, CaseIterable {
    case search, home, movie, series, list, settings
    var icon: String { switch self { case .search: return "magnifyingglass"; case .home: return "house"; case .movie: return "movieclapper"; case .series: return "tv"; case .list: return "bookmark"; case .settings: return "gearshape" } }
    var label: String { switch self { case .search: return "search"; case .home: return "home"; case .movie: return "films"; case .series: return "series"; case .list: return "myList"; case .settings: return "settings" } }
}

@MainActor protocol TVPage: AnyObject {
    /// false = the page has nothing to do with this key (◀ / ▲ at its edge, Back): the menu gets it.
    func key(_ k: TVKey, held: Bool) -> Bool
    /// `on`: the remote is in the page (its item looks selected), not only previewing it from the menu. `covered`: a title page or the player is on top, so nothing plays.
    func setLive(_ on: Bool, covered: Bool)
    /// Shown (again): pick up what changed in the profile meanwhile, without moving.
    func shown()
    var spoken: String { get }
    var place: String { get }
}

@MainActor final class TVNav: ObservableObject {
    enum Zone { case menu, page, avatar }
    let tv: TVState
    let cine: Bool
    let tabs: [TVTab]
    @Published private(set) var zone = Zone.page
    @Published private(set) var tab = TVTab.home
    /// Item under the remote in the menu; nil = the avatar.
    @Published private(set) var at: TVTab? = .home
    @Published private(set) var avatarRow = 0
    /// Title page or player on top.
    @Published private(set) var covered = false
    let home: TVHomeModel, movies: TVHomeModel, series: TVHomeModel
    let search: TVSearchModel, list: TVListModel
    private var rest: Task<Void, Never>?

    init(_ tv: TVState) {
        self.tv = tv
        cine = tv.ui == "cine"
        tabs = cine ? [.search, .home, .movie, .series, .list, .settings] : [.search, .home, .series, .movie, .list, .settings]
        home = TVHomeModel(tv, nil, cine: cine); movies = TVHomeModel(tv, "movie", cine: cine); series = TVHomeModel(tv, "series", cine: cine)
        search = TVSearchModel(tv, cine: cine); list = TVListModel(tv, cine: cine)
        if tv.keepSettings != nil { tab = .settings; at = .settings } else { home.shown(); home.setLive(true, covered: false) }
    }

    var homePage: TVHomeModel? { switch tab { case .home: return home; case .movie: return movies; case .series: return series; default: return nil } }
    var page: TVPage? { homePage ?? (tab == .search ? search : tab == .list ? list : nil) }
    /// Settings uses the normal tvOS focus.
    let settings = TVSettingsPlace()
    var settingsActive: Bool { zone == .page && tab == .settings && !covered }
    var remoteActive: Bool { !covered && !settingsActive }

    var spoken: String {
        switch zone {
        case .avatar: return avatarRow == 0 ? tv.t("switchProfile") : tv.t("signOut")
        case .menu: return at.map { tv.t($0.label) } ?? (tv.current?.name ?? "")
        case .page: return page?.spoken ?? tv.t("settings")
        }
    }
    var place: String {
        switch zone {
        case .avatar: return "avatar|\(avatarRow)"
        case .menu: return "menu|\(at?.rawValue ?? "avatar")|\(tab.rawValue)"
        case .page: return "\(tab.rawValue)|\(page?.place ?? "")"
        }
    }

    func key(_ k: TVKey, held: Bool) {
        guard remoteActive, tv.stack.isEmpty else { return }
        switch zone {
        case .avatar:
            switch k {
            case .up: avatarRow = 0
            case .down: avatarRow = 1
            case .ok, .play: if avatarRow == 0 { tv.switchProfile() } else { Task { await tv.signOut() } }
            case .left, .right, .back: zone = .menu
            }
        case .menu: menuKey(k)
        case .page:
            if page?.key(k, held: held) == true { return }
            // holding ◀ / ▲ stops at the edge of the page, a new press goes on to the menu
            if k == .back || (!held && k == (cine ? .left : .up)) { toMenu() }
        }
    }

    private func menuKey(_ k: TVKey) {
        let (prev, next, into): (TVKey, TVKey, TVKey) = cine ? (.up, .down, .right) : (.left, .right, .down)
        let all: [TVTab?] = [nil] + tabs.map { Optional($0) }
        let i = all.firstIndex { $0 == at } ?? 0
        if k == prev { if i > 0 { point(all[i - 1]) } }
        else if k == next { if i + 1 < all.count { point(all[i + 1]) } }
        else if k == .ok || k == into {
            guard let t = at else { if k == .ok || cine { avatarRow = 0; zone = .avatar } else { go(tab) }; return }
            go(t)
        }
        // Back on the menu does nothing: the app is only left with the TV button
    }

    /// Resting 0.3 s on an item shows its page behind the menu; the remote stays in the menu.
    private func point(_ t: TVTab?) {
        at = t; rest?.cancel()
        guard let t, t != tab else { return }
        rest = Task { try? await Task.sleep(nanoseconds: 300_000_000); if !Task.isCancelled, zone == .menu, at == t { open(t) } }
    }
    private func go(_ t: TVTab) { rest?.cancel(); open(t); at = t; zone = .page; live() }
    private func open(_ t: TVTab) { guard t != tab else { return }; page?.setLive(false, covered: false); tab = t; page?.shown() }
    func toMenu() { rest?.cancel(); at = tab; zone = .menu; live() }
    private func live() { page?.setLive(zone == .page, covered: covered) }

    func cover(_ on: Bool) { guard covered != on else { return }; covered = on; if !on { page?.shown() }; live() }
    /// Rows, language, add-ons or hidden titles changed.
    func profileChanged() { for h in [home, movies, series] where h.started { h.shown() }; search.profileChanged(); list.shown() }
}

// MARK: Home / Films / Series (both layouts)

struct TVHomeRow: Identifiable {
    let key: String, title: String, ranked: Bool
    var items: [Meta]
    var progress: [String: Double] = [:]
    var badge: [String: String] = [:]
    var idx = 0
    var id: String { key }
}

@MainActor final class TVHomeModel: ObservableObject, TVPage {
    let tv: TVState
    let filter: String?
    let cine: Bool
    @Published private(set) var rows: [TVHomeRow] = []
    /// -1 = the big title on top, else the row under the remote; it stays when the remote goes to the menu.
    @Published private(set) var r = -1
    @Published private(set) var btn = 0                 // Play, More info
    @Published private(set) var hero: Meta?
    /// Title under the remote with everything known about it; `logo` nil until it is looked up.
    @Published private(set) var now: Meta?
    @Published private(set) var logo: String?
    @Published private(set) var ready = false           // full data of `now` has arrived (no logo then = its name as text)
    @Published private(set) var heroNow: Meta?
    @Published private(set) var heroLogo: String?
    @Published private(set) var heroReady = false
    /// Orbo Cinema: the text under a row waits until the page has stopped moving.
    @Published private(set) var settled = true
    @Published private(set) var live = false
    @Published private(set) var failed = false
    private(set) var started = false
    private var specs: [TVRowSpec] = [], next = 0, filling = false, made = "", born = Date.distantPast, gen = 0
    private var details: Task<Void, Never>?, settle: Task<Void, Never>?, build: Task<Void, Never>?

    init(_ tv: TVState, _ filter: String?, cine: Bool) { self.tv = tv; self.filter = filter; self.cine = cine }

    var row: TVHomeRow? { rows.indices.contains(r) ? rows[r] : nil }
    var spoken: String { if r < 0 { return (btn == 0 ? tv.t("play") : tv.tr("Thông tin", "More info")) + ", " + (hero?.name ?? "") }; return row.map { $0.items[$0.idx].name + ", " + $0.title } ?? "" }
    var place: String { r < 0 ? (rows.isEmpty && hero == nil ? "loading" : "hero|\(btn)") : "\(r)|\(row!.idx)|\(row!.items[row!.idx].name)" }

    // MARK: keys

    func key(_ k: TVKey, held: Bool) -> Bool {
        if rows.isEmpty && hero == nil {
            if k == .ok, failed { failed = false; made = ""; shown() }
            return k == .ok || k == .play || k == .down || k == .right
        }
        if r < 0 {
            switch k {
            case .left: if btn == 1 { btn = 0; return true }; return !cine
            case .right: btn = 1; return true
            case .up: return cine
            case .down: if !rows.isEmpty { go(0) }; return true
            case .ok: if let h = hero { tv.open(h, autoPlay: btn == 0) }; return true
            case .play: if let h = hero { tv.open(h, autoPlay: true) }; return true
            case .back: return false
            }
        }
        let i = rows[r].idx
        switch k {
        case .left: guard i > 0 else { return !cine }; rows[r].idx = i - 1; changed(); return true
        case .right: if i + 1 < rows[r].items.count { rows[r].idx = i + 1; changed() }; return true
        case .up:
            if r > 0 { go(r - 1); return true }
            guard hero != nil else { return cine }
            btn = 0; go(-1); return true
        case .down: if r + 1 < rows.count { go(r + 1) }; more(); return true
        case .ok, .play: let row = rows[r]; tv.open(row.items[i], autoPlay: k == .play || row.key == "continue"); return true
        case .back: return false
        }
    }
    private func go(_ n: Int) { r = n; settled = false; changed(); more() }
    private func more() { Task { await fill(max(0, r) + 5) } }

    private var covered = false
    func setLive(_ on: Bool, covered c: Bool) { if live != on { live = on }; covered = c; trailer() }
    private func trailer() { if live, !covered { TVTrailers.shared.focus(r < 0 ? hero : row.map { $0.items[$0.idx] }) } else { TVTrailers.shared.stop() } }

    /// Another title is under the remote: its text at once, then (when the remote rests) details, logo and trailer.
    private func changed() {
        details?.cancel(); settle?.cancel()
        trailer()
        settle = Task { try? await Task.sleep(nanoseconds: 300_000_000); if !Task.isCancelled { settled = true } }
        guard let row else { now = nil; return }
        let m = row.items[row.idx]
        if let f = TVMemo.meta[m.id] { now = f; logo = TVMemo.logos["\(m.id)|\(tv.lang)"] ?? f.logo; ready = logo != nil } else { now = m; logo = m.logo; ready = false }
        if ready { return }
        details = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let f = await tv.fullMeta(m); if Task.isCancelled { return }
            now = f
            let l = await tv.logo(f); if Task.isCancelled { return }
            logo = l; ready = true
        }
    }

    // MARK: data

    /// Everything the page is built from. Another value = other rows.
    private var signature: String {
        guard let p = tv.current else { return "" }
        return ([p.language, "\(p.kid)", "\(p.kidMaxAge)", "\(p.onlyReleased)", "\(tv.reloadTick)"] + tv.hidden.sorted() + tv.rowSpecs(filter: filter).filter { $0.key != "continue" }.map { $0.key + $0.title }).joined(separator: "\n")
    }
    func shown() {
        let sig = signature
        if started, sig == made, Date().timeIntervalSince(born) < 30 * 60 { refreshContinue(); return }
        let first = !started
        started = true; made = sig; born = Date(); gen += 1; build?.cancel()
        let g = gen
        build = Task { if first { await start(g) } else { await rebuild(g) } }
    }
    private func start(_ g: Int) async {
        specs = tv.rowSpecs(filter: filter); next = 0
        async let h: Void = loadHero(g)
        await fill(4)
        await h
        guard g == gen else { return }
        if hero == nil, let m = rows.first?.items.first { hero = m; heroNow = m; heroReady = true; if r < 0 { trailer() } }
        failed = rows.isEmpty && hero == nil
    }
    private func loadHero(_ g: Int) async {
        guard let h = await tv.heroMeta(filter: filter), g == gen else { return }
        let changed = hero?.id != h.id
        hero = h; heroNow = h; heroLogo = nil; heroReady = false
        if changed, r < 0 { trailer() }
        let l = await tv.logo(h); guard g == gen else { return }
        heroLogo = l; heroReady = true
    }
    /// New rows are collected first and swapped in at once, on the row and title the page is on: nothing jumps and nothing goes back to the top.
    private func rebuild(_ g: Int) async {
        while filling { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard g == gen else { return }
        let sp = tv.rowSpecs(filter: filter), key = row?.key
        var got: [TVHomeRow] = [], n = 0
        while n < sp.count, got.count < max(4, r + 3) || (key != nil && sp.contains { $0.key == key } && !got.contains { $0.key == key }) {
            let part = Array(sp[n..<min(n + 3, sp.count)]); n += part.count
            got += await load(part)
            guard g == gen else { return }
        }
        await loadHero(g)
        guard g == gen, !got.isEmpty else { if g == gen { made = "" }; return }   // no network: the old page stays, the next visit tries again
        for i in got.indices {   // every row keeps its own place
            guard let old = rows.first(where: { $0.key == got[i].key }) else { continue }
            got[i].idx = got[i].items.firstIndex { $0.id == old.items[old.idx].id } ?? min(old.idx, got[i].items.count - 1)
        }
        specs = sp; next = n
        still {
            rows = got
            if r >= 0 { r = key.flatMap { k in got.firstIndex { $0.key == k } } ?? min(r, got.count - 1) }
        }
        if r >= 0 { changed() }
    }
    /// Loads rows in order until `n` are there, three at a time; short catalogs are left out.
    private func fill(_ n: Int) async {
        guard !filling else { return }
        filling = true; defer { filling = false }
        let g = gen
        while rows.count < n, next < specs.count {
            let part = Array(specs[next..<min(next + 3, specs.count)])
            let got = await load(part)
            guard g == gen else { return }
            next += part.count; rows += got
        }
    }
    private func load(_ part: [TVRowSpec]) async -> [TVHomeRow] {
        let jobs = part.map { s in Task { await tv.loadRow(s.key) } }
        var out: [TVHomeRow] = []
        for (s, j) in zip(part, jobs) {
            var seen = Set<String>()
            let l = await j.value.filter { seen.insert($0.id).inserted }
            if l.count >= (s.ranked || s.key == "continue" ? 1 : 5) { out.append(s.key == "continue" ? continueRow(s) : TVHomeRow(key: s.key, title: s.title, ranked: s.ranked, items: l)) }
        }
        return out.filter { !$0.items.isEmpty }   // the watch history can have been emptied while the row loaded
    }
    private func continueRow(_ s: TVRowSpec) -> TVHomeRow {
        var row = TVHomeRow(key: s.key, title: s.title, ranked: false, items: [])
        for h in tv.continueItems() {
            row.items.append(Meta(id: h.imdb, type: h.type, name: h.name, poster: h.poster)); row.progress[h.imdb] = h.progress
            let p = h.videoID.split(separator: ":"); if p.count >= 3 { row.badge[h.imdb] = "S\(p[p.count - 2]) E\(p[p.count - 1])" }
        }
        return row
    }
    /// Changes the rows around the selected one without any sliding.
    private func still(_ f: () -> Void) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t, f) }
    /// After a film: Continue watching follows without touching anything else.
    private func refreshContinue() {
        guard filter == nil, !rows.isEmpty else { return }
        let order = tv.rowSpecs(filter: nil), i = rows.firstIndex { $0.key == "continue" }
        guard let s = order.first(where: { $0.key == "continue" }) else {
            guard let i else { return }
            let was = r
            still { if r >= i { r = r > i ? r - 1 : min(r, rows.count - 2) }; rows.remove(at: i) }
            if was == i { changed() }
            return
        }
        var row = continueRow(s); guard !row.items.isEmpty else { return }
        if let i {
            let id = rows[i].items[rows[i].idx].id
            row.idx = row.items.firstIndex { $0.id == id } ?? 0; rows[i] = row
            if r == i, row.items[row.idx].id != id { changed() }
        } else {
            let before = Set(order.prefix { $0.key != "continue" }.map { $0.key }), at = rows.lastIndex { before.contains($0.key) }.map { $0 + 1 } ?? 0
            still { rows.insert(row, at: at); if r >= at { r += 1 } }
        }
    }
}

// MARK: a grid of posters

/// Sizes of a poster grid and the Android TV list rule: the selected row is brought to 30 % of the height, as far as the list can scroll.
struct TVGridSize {
    var cols: Int, w: CGFloat, h: CGFloat, gapX: CGFloat, gapY: CGFloat, left: CGFloat, top: CGFloat, height: CGFloat
    func scroll(_ i: Int, _ count: Int) -> CGFloat {
        let rows = (count + cols - 1) / cols, y = top + CGFloat(i / cols) * (h + gapY), full = top + CGFloat(rows) * (h + gapY) + 60
        return max(0, min(full - height, y - height * 0.3))
    }
    /// nil = at the edge in that direction.
    func move(_ k: TVKey, _ i: Int, _ count: Int) -> Int? {
        switch k {
        case .left: return i % cols > 0 ? i - 1 : nil
        case .right: return i % cols < cols - 1 && i + 1 < count ? i + 1 : nil
        case .up: return i >= cols ? i - cols : nil
        case .down: return i / cols < (count - 1) / cols ? min(count - 1, i + cols) : nil
        default: return nil
        }
    }
}

@MainActor final class TVListModel: ObservableObject, TVPage {
    let tv: TVState
    let grid: TVGridSize
    @Published private(set) var items: [Meta] = []
    @Published private(set) var i = 0
    @Published private(set) var live = false
    init(_ tv: TVState, cine: Bool) {
        self.tv = tv
        grid = cine ? TVGridSize(cols: 6, w: 206, h: 309, gapX: 32, gapY: 36, left: 96, top: 44, height: 1080) : TVGridSize(cols: 5, w: 300, h: 450, gapX: 52, gapY: 36, left: 96, top: 44, height: 952)
    }
    var spoken: String { items.indices.contains(i) ? items[i].name : tv.tr("Chưa có gì.", "Nothing yet.") }
    var place: String { items.indices.contains(i) ? "\(i)|\(items[i].name)" : "empty" }
    func setLive(_ on: Bool, covered: Bool) { live = on }
    func shown() {
        let hid = tv.hidden, id = items.indices.contains(i) ? items[i].id : nil
        items = (tv.current?.watchlist ?? []).filter { !hid.contains($0.id) }.map { $0.meta }
        i = items.firstIndex { $0.id == id } ?? max(0, min(i, items.count - 1))
    }
    func key(_ k: TVKey, held: Bool) -> Bool {
        guard !items.isEmpty else { return k != .left && k != .up && k != .back }
        switch k {
        case .ok, .play: tv.open(items[i], autoPlay: k == .play); return true
        case .back: return false
        default:
            if let n = grid.move(k, i, items.count) { i = n; return true }
            return k == .right || k == .down
        }
    }
}

// MARK: Search

@MainActor final class TVSearchModel: ObservableObject, TVPage {
    enum Area { case keys, words, grid }
    static let genres: [(id: String, vi: String, en: String)] = [("Action", "Hành động", "Action"), ("Comedy", "Hài", "Comedies"), ("Drama", "Chính kịch", "Drama"),
        ("Thriller", "Giật gân", "Thrillers"), ("Horror", "Kinh dị", "Horror"), ("Romance", "Lãng mạn", "Romance"), ("Sci-Fi", "Khoa học viễn tưởng", "Sci-Fi"),
        ("Fantasy", "Giả tưởng", "Fantasy"), ("Crime", "Hình sự", "Crime"), ("Mystery", "Bí ẩn", "Mystery"), ("Adventure", "Phiêu lưu", "Adventure"),
        ("Animation", "Hoạt hình", "Animation"), ("Family", "Gia đình", "Kids & Family"), ("Documentary", "Tài liệu", "Documentaries")]
    /// 0 = space, 1 = delete (half a row each), then six keys a row.
    static let keys: [String] = ["space", "delete.left"] + "abcdefghijklmnopqrstuvwxyz1234567890".map { String($0) }
    let tv: TVState
    let grid: TVGridSize
    let wordsH: CGFloat
    @Published private(set) var area = Area.keys
    @Published private(set) var q = ""
    @Published private(set) var genre: Int?
    @Published private(set) var busy = false
    @Published private(set) var none = false
    @Published private(set) var posters: [Meta] = []
    @Published private(set) var k = 0                    // key used last
    @Published private(set) var w = 0
    @Published private(set) var g = 0
    @Published private(set) var live = false
    private var from = Area.keys, found: [Meta] = [], rec: [Meta] = [], job: Task<Void, Never>?, loaded = false

    init(_ tv: TVState, cine: Bool) {
        self.tv = tv
        grid = cine ? TVGridSize(cols: 4, w: 206, h: 309, gapX: 32, gapY: 32, left: 16, top: 28, height: 964) : TVGridSize(cols: 4, w: 252, h: 378, gapX: 28, gapY: 32, left: 16, top: 20, height: 836)
        wordsH = cine ? 440 : 312
    }
    var typing: Bool { !q.trimmingCharacters(in: .whitespaces).isEmpty }
    var words: [String] {
        if !typing { return Self.genres.map { tv.tr($0.vi, $0.en) } }
        var seen = Set<String>(); return Array(found.map { $0.name }.filter { seen.insert($0.lowercased()).inserted }.prefix(8))
    }
    var selectedWord: Int? { typing ? words.firstIndex { $0.lowercased() == q.trimmingCharacters(in: .whitespaces).lowercased() } : genre }
    var title: String { typing ? q : genre.map { tv.tr(Self.genres[$0].vi, Self.genres[$0].en) } ?? tv.tr("Đề xuất cho bạn", "Search suggestions for you") }
    static let wordH: CGFloat = 80
    var wordScroll: CGFloat { max(0, min(CGFloat(words.count) * Self.wordH + 40 - wordsH, CGFloat(w) * Self.wordH - wordsH * 0.3)) }
    var spoken: String {
        switch area { case .keys: return k == 0 ? tv.tr("Cách", "Space") : k == 1 ? tv.tr("Xoá", "Delete") : Self.keys[k]; case .words: return words.indices.contains(w) ? words[w] : ""; case .grid: return posters.indices.contains(g) ? posters[g].name : "" }
    }
    var place: String { switch area { case .keys: return "key|\(k)|\(q)"; case .words: return "word|\(w)"; case .grid: return "grid|\(g)|\(posters.indices.contains(g) ? posters[g].name : "")" } }

    func setLive(_ on: Bool, covered: Bool) { live = on }
    func shown() {
        guard !loaded else { return }; loaded = true
        Task {
            let a = await tv.top10(series: false), b = await tv.top10(series: true)
            rec = tv.unhidden((0..<max(a.count, b.count)).flatMap { i in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap { $0 } })
            if rec.isEmpty { loaded = false }
            if !typing, genre == nil { show(rec) }
        }
    }
    func profileChanged() { loaded = false; if !typing, genre == nil { shown() } }
    private func show(_ l: [Meta]) { var seen = Set<String>(); posters = l.filter { seen.insert($0.id).inserted }; g = 0; if area == .grid, posters.isEmpty { area = .keys } }

    func key(_ key: TVKey, held: Bool) -> Bool {
        if key == .back { return false }
        switch area {
        case .keys:
            let row = k < 2 ? 0 : (k - 2) / 6 + 1, col = k < 2 ? k * 3 : (k - 2) % 6
            func at(_ r: Int, _ c: Int) -> Int { r == 0 ? (c < 3 ? 0 : 1) : 2 + (r - 1) * 6 + c }
            switch key {
            case .left: if row == 0 ? k == 0 : col == 0 { return false }; k -= 1
            case .right: if row == 0 ? k == 1 : col == 5 { toGrid() } else { k += 1 }
            case .up: if row == 0 { return false }; k = at(row - 1, col)
            case .down: if row < 6 { k = at(row + 1, col) } else if !words.isEmpty { w = min(selectedWord ?? w, words.count - 1); area = .words }
            default: press()
            }
        case .words:
            switch key {
            case .left: return false
            case .right: toGrid()
            case .up: if w > 0 { w -= 1 } else { area = .keys }
            case .down: if w + 1 < words.count { w += 1 }
            default: pickWord()
            }
        case .grid:
            guard posters.indices.contains(g) else { area = .keys; return true }
            if key == .ok || key == .play { tv.open(posters[g], autoPlay: key == .play); return true }
            if let n = grid.move(key, g, posters.count) { g = n; return true }
            if key == .left { area = from == .words && !words.isEmpty ? .words : .keys; w = min(w, max(0, words.count - 1)); return true }   // back to where the remote came from
            return key != .up
        }
        return true
    }
    private func toGrid() { guard !posters.isEmpty else { return }; from = area; area = .grid }
    private func press() {
        switch k {
        case 0: q += " "
        case 1: guard !q.isEmpty else { return }; q.removeLast()
        default: q += Self.keys[k]
        }
        genre = nil; w = 0; changed()
    }
    private func pickWord() {
        guard words.indices.contains(w) else { return }
        if typing { q = words[w]; area = .keys; w = 0; changed(); return }
        genre = w; none = false; busy = true; show([]); job?.cancel()
        let id = Self.genres[w].id
        job = Task {
            var lists: [[Meta]] = []
            for c in Addon.cinemeta.catalogs { lists.append(await AddonClient.catalog(Addon.cinemeta, c, genre: id).filter { $0.poster != nil }) }
            var all = (0..<(lists.map { $0.count }.max() ?? 0)).flatMap { i in lists.compactMap { i < $0.count ? $0[i] : nil } }
            if let p = tv.current, p.kid { all = await Kids.filter(all, maxAge: p.kidMaxAge) }
            if Task.isCancelled { return }
            busy = false; show(tv.unhidden(all)); none = posters.isEmpty
        }
    }
    private func changed() {
        job?.cancel(); none = false
        let term = q.trimmingCharacters(in: .whitespaces)
        if term.isEmpty { found = []; busy = false; show(rec); return }
        if term.count < 2 { found = []; busy = false; show([]); return }
        busy = true
        job = Task {
            try? await Task.sleep(nanoseconds: 450_000_000); if Task.isCancelled { return }
            let l = await find(term); if Task.isCancelled { return }
            found = l; busy = false; show(l); none = l.isEmpty
        }
    }
    /// Same routing as the phone (APP_SPEC 7.2): plain ASCII -> Cinemeta only; diacritics / non-Latin -> Cinesense only (lang=vi for Vietnamese letters).
    private func find(_ term: String) async -> [Meta] {
        guard let p = tv.current else { return [] }
        let plain = term.unicodeScalars.allSatisfy { $0.value < 128 }
        let cine = tv.addons.filter { $0.base.hasPrefix(Cinesense.base) }
        var jobs: [(Addon, CatalogDef)] = []
        if plain || cine.isEmpty { jobs = Addon.cinemeta.catalogs.filter { $0.searchable }.map { (Addon.cinemeta, $0) } }
        else { for a in cine { for c in a.catalogs where c.searchable { jobs.append((a, c)) } } }
        let vi = term.unicodeScalars.contains { (0x1EA0...0x1EF9).contains($0.value) || "đĐơƠưƯăĂ".unicodeScalars.contains($0) }
        var res: [[Meta]] = Array(repeating: [], count: jobs.count)
        await withTaskGroup(of: (Int, [Meta]).self) { g in
            for (i, j) in jobs.enumerated() { g.addTask { (i, await AddonClient.searchCatalog(AddonClient.searchPath(j.0, j.1, term: term, lang: vi ? "vi" : nil)).metas.filter { $0.poster != nil }) } }
            for await (i, r) in g { res[i] = r }
        }
        var seen = Set<String>()
        var all = res.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        if p.kid { all = await Kids.filter(all, maxAge: p.kidMaxAge) }
        return tv.unhidden(all)
    }
}
