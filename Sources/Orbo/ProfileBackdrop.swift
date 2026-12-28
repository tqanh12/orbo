import SwiftUI

/// Netflix-style backdrop for the login / profile screens: a few trending titles, textless art if TMDB has it
/// (portrait poster on iPhone, landscape backdrop on iPad), always slowly zooming around the detected subject (faces are never
/// cut), cross-fading into the next one without ever showing an empty frame; the art's foot fades into pure black (no blur), black below it,
/// with the current title's logo at the bottom centre.
struct ProfileBackdrop: View {
    var showTitle = true
    /// Height of whatever sits over the bottom of the screen (the profile sheet): the title always stays fully above it.
    var bottomInset: CGFloat = 0
    @EnvironmentObject var app: AppState
    @State private var slides: [Slide] = []
    @State private var failed = false
    @State private var t0 = Date()

    struct Slide: Identifiable {
        let id = UUID()
        var image: UIImage; var focal: CGPoint
        var logoImage: UIImage?; var subtitle: String
        /// a black / near-black logo would vanish on the dark backdrop: it is drawn white (same rule as LogoView)
        var logoDark = false
        /// shown as plain text when TMDB has no logo for the title
        var name = ""
        /// ids used to leave out titles hidden on any profile ("tt…" and "tmdb:…")
        var ids: [String] = []
        init(image: UIImage, focal: CGPoint, logoImage: UIImage?, subtitle: String, name: String = "", ids: [String] = []) {
            self.ids = ids; self.name = name; self.image = image; self.focal = focal; self.logoImage = logoImage; self.subtitle = subtitle
            if let cg = logoImage?.cgImage { logoDark = LogoTone.isDark(cg: cg) }
        }
    }
    private static var cached: [Slide] = []
    /** per-profile sets already in memory (APP_SPEC 3.6) */
    private static var cachedFor: [String: [Slide]] = [:]
    private static let base = Color.black
    private let period = 9.0, fade = 1.4, maxZoom = 0.16

    private struct Trend: Decodable {
        struct I: Decodable { var id: Int; var media_type: String?; var title: String?; var name: String?; var release_date: String?; var first_air_date: String?; var genre_ids: [Int]? }
        var results: [I]
    }
    private struct Imgs: Decodable {
        struct L: Decodable { var file_path: String?; var iso_639_1: String?; var vote_average: Double? }
        var posters: [L]?; var backdrops: [L]?; var logos: [L]?
    }
    private struct Detail: Decodable {
        struct X: Decodable { var imdb_id: String? }
        var imdb_id: String?; var images: Imgs?; var external_ids: X?
        var title: String?; var name: String?; var release_date: String?; var first_air_date: String?
    }
    @State private var hiddenIDs: Set<String> = []
    /// slides without titles hidden on any profile of the account (APP_SPEC 6.6)
    private var shown: [Slide] { hiddenIDs.isEmpty ? slides : slides.filter { s in !s.ids.contains { hiddenIDs.contains($0) } } }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            let ty: CGFloat = wide ? 0.38 : 0.34
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            let artH = g.size.height * (pad ? 0.80 : 0.82)
            ZStack(alignment: .bottom) {
                Self.base
                if shown.isEmpty && !failed {
                    // waiting for the pictures: the same grey shimmering page the web shows (not plain black, which looks broken)
                    ZStack {
                        Color(hex: 0x202024); Shimmer()
                        LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black, location: 0.92)], startPoint: .top, endPoint: .bottom)
                    }.frame(width: g.size.width, height: g.size.height)
                }
                if failed { PosterWall() }
                if !shown.isEmpty {
                    TimelineView(.animation) { tl in
                        let t = tl.date.timeIntervalSince(t0)
                        let n = shown.count
                        let cycle = period * Double(n)
                        ZStack {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { i, s in
                                let local = (t - Double(i) * period).truncatingRemainder(dividingBy: cycle)
                                let l = local < 0 ? local + cycle : local
                                // newer slide fades in on top of the older one, which stays fully opaque underneath: no dark frame
                                let firstRound = t < cycle && i == 0
                                let notYet = t < cycle && t < Double(i) * period   // first round: a later slide has not started yet (it used to show as the 'old' slide at t = 0)
                                let visible = (l < period + fade || (n == 1)) && !notYet
                                if visible {
                                    let z = 1 + maxZoom * min(1, (firstRound ? t : l) / (period + fade))
                                    let art = FocusLayout(image: s.image, focal: s.focal, targetY: ty)
                                        .frame(width: g.size.width, height: artH)
                                        .scaleEffect(z, anchor: UnitPoint(x: 0.5, y: ty))
                                        .clipped()
                                    // no blurred / mirrored strip (Cane 18/12): the art itself fades to 100 % black before it ends,
                                    // so its edge never shows, and everything below it is plain black
                                    art.mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.62), .init(color: .clear, location: 0.97)], startPoint: .top, endPoint: .bottom))
                                        .frame(width: g.size.width, height: g.size.height, alignment: .top)
                                        .opacity(firstRound || n == 1 ? 1 : min(1, l / fade))
                                        .zIndex(-l)
                                }
                            }
                        }
                    }
                    // black fade: phone starts ~62 %, iPad a little higher (~56 %), same numbers as the web
                    LinearGradient(stops: pad
                        ? [.init(color: .black.opacity(0.4), location: 0), .init(color: .clear, location: 0.14), .init(color: .clear, location: 0.56), .init(color: .black.opacity(0.8), location: 0.84), .init(color: .black, location: 0.96)]
                        : [.init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.18), .init(color: .clear, location: 0.62), .init(color: .black.opacity(0.8), location: 0.86), .init(color: .black, location: 0.97)],
                        startPoint: .top, endPoint: .bottom)
                    if showTitle {
                        // logo + subtitle ride the SAME clock as the pictures (Cane 18/12: they must never disagree): the new title fades in
                        // exactly while its picture fades in, and the old title fades out over the same seconds
                        TimelineView(.animation) { tl in
                            let t = tl.date.timeIntervalSince(t0)
                            let n = shown.count
                            let cycle = period * Double(n)
                            ZStack {
                                ForEach(Array(shown.enumerated()), id: \.element.id) { i, s in
                                    let local = (t - Double(i) * period).truncatingRemainder(dividingBy: cycle)
                                    let l = local < 0 ? local + cycle : local
                                    let firstRound = t < cycle && i == 0
                                    // one title at a time: the old one is gone in the first half of the picture cross-fade, the new one comes in during the second half (never two titles on top of each other)
                                    let h = fade / 2
                                    let a: Double = n == 1 ? 1 : (l < fade ? (firstRound ? 1 : max(0, (l - h) / h)) : (l < period ? 1 : (l < period + h ? 1 - (l - period) / h : 0)))
                                    if a > 0, !(t < cycle && t < Double(i) * period) { titleBlock(s, height: g.size.height).opacity(a) }
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
        }
        .ignoresSafeArea(.all)
        .ignoresSafeArea(.keyboard)
        .allowsHitTesting(false)
        .task { hiddenIDs = app.hiddenAnyProfile; await load() }
        .onChange(of: app.profiles.map { $0.hidden.count }) { _ in hiddenIDs = app.hiddenAnyProfile }
    }

    private func titleBlock(_ p: Slide, height: CGFloat) -> some View {
        VStack(spacing: 10) {
            if p.logoImage == nil, !p.name.isEmpty {
                Text(p.name).font(.system(size: 30, weight: .heavy)).foregroundColor(.white).multilineTextAlignment(.center).lineLimit(2).shadow(radius: 4).frame(maxWidth: 300)
            }
            if let l = p.logoImage {
                Group {
                    if p.logoDark { Image(uiImage: l).renderingMode(.template).resizable().scaledToFit().foregroundColor(.white) }
                    else { Image(uiImage: l).resizable().scaledToFit() }
                }.frame(maxWidth: 260, maxHeight: 84)
            }
            Text(p.subtitle).font(.subheadline).foregroundColor(.white.opacity(0.9))
        }
        .padding(.bottom, max(height * 0.30, bottomInset + 20))
    }

    private func load() async {
        let lang = app.lang
        // first picture + logo go on screen the moment they are ready, the rest follow in the background (Cane 22/12)
        let progress: @MainActor (Slide) -> Void = { s in
            if slides.isEmpty { t0 = Date() }
            slides.append(s)
        }
        // the profile last used on this device gets its own set: what it watched lately / My List + related titles (Cane 18/12)
        if let pid = UserDefaults.standard.string(forKey: "lastProfileID"), let p = app.profiles.first(where: { $0.id.uuidString == pid }) {
            let plang = p.language.isEmpty ? lang : p.language   // the profile's own language (Cane 18/12)
            let key = "orbo-backdrop-" + pid
            if let mem = Self.cachedFor[pid + plang], !mem.isEmpty { slides = mem; t0 = Date(); return }
            let disk = Self.loadDisk(lang: plang, name: key)
            if let disk, !disk.isEmpty { Self.cachedFor[pid + plang] = disk; slides = disk; t0 = Date() }
            else if let g = Self.cached.isEmpty ? Self.loadDisk(lang: lang) : Self.cached, !g.isEmpty {
                // this profile has no saved set yet: show the generic saved pictures at once (never a black wait); its own set is built below for the next visit
                Self.cached = g; slides = g; t0 = Date()
            }
            if disk == nil || Self.age(key) > 12 * 3600 {
                let sl = app.t("series"), fl = app.t("films")
                let mine = await Self.buildFor(p, lang: plang, seriesLabel: sl, filmLabel: fl, progress: slides.isEmpty ? progress : nil)
                if !mine.isEmpty {
                    Self.saveDisk(mine, lang: plang, name: key)
                    Self.cachedFor[pid + plang] = mine
                    if slides.isEmpty { slides = mine; t0 = Date() }
                }
            }
            if !slides.isEmpty { return }
        }
        if !Self.cached.isEmpty { slides = Self.cached; t0 = Date(); return }
        // the picture set prepared during the last visit appears at once; a new one is prepared now for the next visit
        if let disk = Self.loadDisk(lang: lang), !disk.isEmpty {
            Self.cached = disk; slides = disk; t0 = Date()
            let sl = app.t("series"), fl = app.t("films")
            Task { let next = await Self.buildSet(lang: lang, seriesLabel: sl, filmLabel: fl); Self.saveDisk(next, lang: lang) }
            return
        }
        var list = await Self.buildSet(lang: lang, seriesLabel: app.t("series"), filmLabel: app.t("films"), progress: slides.isEmpty ? progress : nil)
        if list.isEmpty { if slides.isEmpty { failed = true }; return }
        // thin result (flaky network): try again a few times instead of sitting on one picture
        var tries = 0
        while list.count < 3 && tries < 3 {
            tries += 1
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            let more = await Self.buildSet(lang: lang, seriesLabel: app.t("series"), filmLabel: app.t("films"))
            if more.count > list.count { list = more; slides = more; t0 = Date() }
        }
        Self.cached = list
        if slides.isEmpty { slides = list; t0 = Date() }
        Self.saveDisk(list, lang: lang)
    }

    /// Builds the slides: the first one alone (it gets the whole connection, so it appears as early as possible), then the others together.
    /// `progress` is called for every slide as soon as it is ready; a slow one is dropped after 8 s once at least 2 are ready.
    private static func collect(_ jobs: [@Sendable () async -> Slide?], accept: (Slide) -> Bool = { _ in true },
                                progress: (@MainActor (Slide) -> Void)?) async -> [Slide] {
        var out: [Int: Slide] = [:]
        var start = 0
        while start < jobs.count && out.isEmpty {
            if let s = await jobs[start](), accept(s) { out[start] = s; if let progress { await progress(s) } }
            start += 1
        }
        if start < jobs.count {
            await withTaskGroup(of: (Int, Slide?).self) { g in
                for i in start..<jobs.count { let j = jobs[i]; g.addTask { (i, await j()) } }
                g.addTask { try? await Task.sleep(nanoseconds: 8_000_000_000); return (-1, nil) }
                var late = false
                for await (i, s) in g {
                    if i == -1 { late = true } else if let s, accept(s) { out[i] = s; if let progress { await progress(s) } }
                    if late && out.count >= 2 { g.cancelAll(); break }
                }
            }
        }
        return out.keys.sorted().compactMap { out[$0] }
    }

    /// Picks a few trending titles and fetches every slide (image decoded + subject found + logo) so a cross-fade never meets an unloaded image.
    private static func buildSet(lang: String, seriesLabel: String, filmLabel: String, progress: (@MainActor (Slide) -> Void)? = nil) async -> [Slide] {
        guard let d = await Tmdb.get("/trending/all/week", ["language=\(lang)"]),
              let t = try? JSONDecoder().decode(Trend.self, from: d) else { return [] }
        // never horror in the generic set (genre 27; Cane 18/12)
        let items = Array(t.results.filter { ($0.media_type == "movie" || $0.media_type == "tv") && !($0.genre_ids ?? []).contains(27) }.prefix(12).shuffled().prefix(6))   // 6: one spare for titles hidden on a profile
        let wide = UIDevice.current.userInterfaceIdiom == .pad
        let jobs: [@Sendable () async -> Slide?] = items.map { it in
            { await Self.makeSlide(it.id, name: it.title ?? it.name ?? "", it.media_type ?? "movie", lang: lang, wide: wide,
                                   year: String((it.release_date ?? it.first_air_date ?? "").prefix(4)), tv: it.media_type == "tv",
                                   seriesLabel: seriesLabel, filmLabel: filmLabel) }
        }
        return await collect(jobs, progress: progress)
    }

    private struct Found: Decodable { struct R: Decodable { var id: Int }; var movie_results: [R]?; var tv_results: [R]? }

    /// Per-profile set (APP_SPEC 3.6): up to 4 titles it watched lately / saved in My List + TMDB recommendations of the 2 most recent.
    /// Fewer than 3 usable titles -> the generic set. TMDB only (no Orbo server); saved per profile, rebuilt after 12 h.
    private static func buildFor(_ p: Profile, lang: String, seriesLabel: String, filmLabel: String, progress: (@MainActor (Slide) -> Void)? = nil) async -> [Slide] {
        let hid = Set(p.hidden.map(\.id))
        var seen = Set<String>()
        let seeds = (p.history.sorted { $0.watchedAt > $1.watchedAt }.map(\.imdb) + p.watchlist.map(\.id))
            .filter { $0.hasPrefix("tt") && !hid.contains($0) && seen.insert($0).inserted }.prefix(6)
        var found: [(String, Int)] = []
        for tt in seeds {
            guard let d = await Tmdb.get("/find/\(tt)", ["external_source=imdb_id"]), let f = try? JSONDecoder().decode(Found.self, from: d) else { continue }
            if let m = f.movie_results?.first { found.append(("movie", m.id)) } else if let t = f.tv_results?.first { found.append(("tv", t.id)) }
        }
        var related: [(String, Int)] = []
        for (k, id) in found.prefix(2) {
            guard let d = await Tmdb.get("/\(k)/\(id)/recommendations", ["language=\(lang)"]), let t = try? JSONDecoder().decode(Trend.self, from: d) else { continue }
            related += t.results.filter { !($0.genre_ids ?? []).contains(27) }.prefix(4).map { (k, $0.id) }
        }
        var ids = Set<Int>(); var pool: [(String, Int)] = []
        for x in Array(found.prefix(4)) + Array(related.filter { r in !found.contains { $0.1 == r.1 } }.prefix(4)) where ids.insert(x.1).inserted { pool.append(x) }
        if pool.count < 3 { return await buildSet(lang: lang, seriesLabel: seriesLabel, filmLabel: filmLabel, progress: progress) }
        let wide = UIDevice.current.userInterfaceIdiom == .pad
        let jobs: [@Sendable () async -> Slide?] = pool.shuffled().map { x in
            { await Self.makeSlide(x.1, name: "", x.0, lang: lang, wide: wide, year: "", tv: x.0 == "tv", seriesLabel: seriesLabel, filmLabel: filmLabel) }
        }
        let list = await collect(jobs, accept: { s in !s.ids.contains(where: { hid.contains($0) }) }, progress: progress)
        return list.isEmpty ? await buildSet(lang: lang, seriesLabel: seriesLabel, filmLabel: filmLabel, progress: progress) : list
    }

    // MARK: saved set (Application Support)
    private struct Manifest: Codable {
        struct S: Codable { var img: String; var logo: String?; var fx: Double; var fy: Double; var subtitle: String; var name: String?; var ids: [String]? }
        var lang: String; var wide: Bool; var slides: [S]
    }
    private static var dir: URL { dir("orbo-backdrop") }
    private static func dir(_ name: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
    }
    /// seconds since the saved set was written (infinite when none)
    private static func age(_ name: String) -> TimeInterval {
        let d = (try? FileManager.default.attributesOfItem(atPath: dir(name).appendingPathComponent("manifest.json").path))?[.modificationDate] as? Date
        return d.map { Date().timeIntervalSince($0) } ?? .infinity
    }
    /// Loads the saved picture set into memory ahead of time (called during the intro).
    /// Language switch: the saved/in-memory sets are in the old language; they are dropped so the next picker visit rebuilds them.
    static func resetForLanguage() {
        cached = []; cachedFor = [:]
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: dir("orbo-backdrop").deletingLastPathComponent(), includingPropertiesForKeys: nil) {
            for u in items where u.lastPathComponent.hasPrefix("orbo-backdrop") { try? fm.removeItem(at: u) }
        }
    }
    static func prewarm(lang: String) async {
        guard cached.isEmpty, let d = loadDisk(lang: lang) else { return }
        cached = d
    }
    private static func saveDisk(_ list: [Slide], lang: String, name: String = "orbo-backdrop") {
        guard list.count >= 3 else { return }   // a thin set (flaky network) would be shown for 12 h
        let dir = dir(name)
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var m = Manifest(lang: lang, wide: UIDevice.current.userInterfaceIdiom == .pad, slides: [])
        for (i, s) in list.enumerated() {
            guard let jpg = s.image.jpegData(compressionQuality: 0.85) else { continue }
            try? jpg.write(to: dir.appendingPathComponent("s\(i).jpg"))
            var logoName: String?
            if let l = s.logoImage, let png = l.pngData() { try? png.write(to: dir.appendingPathComponent("l\(i).png")); logoName = "l\(i).png" }
            m.slides.append(.init(img: "s\(i).jpg", logo: logoName, fx: Double(s.focal.x), fy: Double(s.focal.y), subtitle: s.subtitle, name: s.name, ids: s.ids))
        }
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: dir.appendingPathComponent("manifest.json")) }
    }
    private static func loadDisk(lang: String, name: String = "orbo-backdrop") -> [Slide]? {
        let dir = dir(name)
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")), let m = try? JSONDecoder().decode(Manifest.self, from: d),
              m.lang == lang, m.wide == (UIDevice.current.userInterfaceIdiom == .pad),
              m.slides.allSatisfy({ $0.name != nil && $0.ids != nil }) else { return nil }   // a set saved before titles were stored (no logo fallback text) is rebuilt at once
        let out = m.slides.compactMap { s -> Slide? in
            guard let img = UIImage(contentsOfFile: dir.appendingPathComponent(s.img).path) else { return nil }
            let logo = s.logo.flatMap { UIImage(contentsOfFile: dir.appendingPathComponent($0).path) }
            return Slide(image: img, focal: CGPoint(x: s.fx, y: s.fy), logoImage: logo, subtitle: s.subtitle, name: s.name ?? "", ids: s.ids ?? [])
        }
        return out.count < 3 ? nil : out
    }

    private static func makeSlide(_ id: Int, name: String, _ kind: String, lang: String, wide: Bool, year: String, tv: Bool, seriesLabel: String, filmLabel: String) async -> Slide? {
        // one request: images + the IMDb id (to leave out hidden titles)
        guard let d = await Tmdb.get("/\(kind)/\(id)", ["append_to_response=images,external_ids", "include_image_language=\(String(lang.prefix(2))),en,null"]),
              let det = try? JSONDecoder().decode(Detail.self, from: d), let im = det.images else { return nil }
        let name = name.isEmpty ? (det.title ?? det.name ?? "") : name
        let year = year.isEmpty ? String((det.release_date ?? det.first_air_date ?? "").prefix(4)) : year
        let ids = ["tmdb:\(id)", "tmdb:\(kind):\(id)"] + [det.imdb_id ?? det.external_ids?.imdb_id].compactMap { $0 }.filter { !$0.isEmpty }
        func best(_ l: [Imgs.L]?, _ code: String??) -> String? {
            (l ?? []).filter { $0.file_path != nil && (code == nil || $0.iso_639_1 == code!) }
                .sorted { ($0.vote_average ?? 0) > ($1.vote_average ?? 0) }.first?.file_path
        }
        let base = "https://image.tmdb.org/t/p/"
        // textless art first (language == null), otherwise whatever TMDB ranks best
        let poster = best(im.posters, .some(nil)) ?? best(im.posters, nil)
        let back = best(im.backdrops, .some(nil)) ?? best(im.backdrops, nil)
        // profile language, then English, then language-less, then any logo at all: tried in this order until one really loads (a failed download used to leave plain text)
        var logoCands: [String] = []
        for c in [best(im.logos, .some(String(lang.prefix(2)))), best(im.logos, .some("en")), best(im.logos, .some(nil)), best(im.logos, nil)] {
            if let c, !logoCands.contains(c) { logoCands.append(c) }
        }
        let posterURL: String? = poster.map { base + "w780" + $0 }
        let backURL: String? = back.map { base + "w1280" + $0 }
        let pick: String? = wide ? (backURL ?? posterURL) : (posterURL ?? backURL)
        guard let u = pick.flatMap({ URL(string: $0) }), let (img, focal) = await FocusStore.shared.load(u) else { return nil }
        let type = tv ? seriesLabel : filmLabel
        var logoImg: UIImage?
        for _ in 0..<2 where logoImg == nil { for l in logoCands { if let i = await LogoTone.image(base + "w500" + l) { logoImg = i; break } } }
        if logoImg == nil && !logoCands.isEmpty { return nil }   // the title has a logo but it would not download: drop the slide (plain text and a one-slide set stayed for 12 h, Cane 22/12)
        return Slide(image: img, focal: focal, logoImage: logoImg, subtitle: year.isEmpty ? type : "\(type)  •  \(year)", name: name, ids: ids)
    }
}

/// Avatar choices of the iOS pickers, one titled block per group.
struct AvatarGrid: View {
    let selected: Int
    let email: String?
    let lang: String
    let onPick: (Int) -> Void
    @ObservedObject private var store = AvatarStore.shared
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
            ForEach(Mascot.groups(email: email, lang: lang)) { g in
                Section {
                    ForEach(g.items, id: \.self) { i in
                        Button { onPick(i) } label: {
                            MascotView(index: i, size: 74).overlay(Circle().stroke(Color.white, lineWidth: Mascot.shown(selected) == i ? 3 : 0))
                        }.buttonStyle(.plain)
                    }
                } header: {
                    if let t = g.title { Text(t).font(.headline).foregroundColor(Theme.text).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6) }
                }
            }
        }.padding()
    }
}

/// Rounded-square avatar tile like Netflix's profile picker.
struct MascotTile: View {
    let index: Int
    var size: CGFloat = 96
    var body: some View {
        AvatarImage(index: index)
            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))
    }
}
