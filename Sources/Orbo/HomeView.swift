import SwiftUI

struct CapsuleButtonStyle: ViewModifier {
    var filled = false
    func body(content: Content) -> some View {
        content.font(.subheadline.bold()).padding(.horizontal, 22).padding(.vertical, 11)
            .background(filled ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.white.opacity(0.2)), in: Capsule())
            .foregroundColor(filled ? .black : .white)
    }
}
extension View { func capsuleStyle(filled: Bool = false) -> some View { modifier(CapsuleButtonStyle(filled: filled)) } }

/// Reads the enclosing UIScrollView's offset (reliable on iOS 16+, unlike preference-key tricks).
struct ScrollObserver: UIViewRepresentable {
    let onUpdate: (CGFloat, Bool) -> Void
    func makeUIView(context: Context) -> ObserverView { let v = ObserverView(); v.onUpdate = onUpdate; return v }
    func updateUIView(_ v: ObserverView, context: Context) { v.onUpdate = onUpdate }
    final class ObserverView: UIView {
        var onUpdate: ((CGFloat, Bool) -> Void)?
        private var obs: NSKeyValueObservation?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { obs = nil; return }
            var v: UIView? = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            guard let sv = v as? UIScrollView else { return }
            obs = sv.observe(\.contentOffset, options: [.new]) { [weak self] s, _ in
                let y = s.contentOffset.y + s.adjustedContentInset.top
                let tracking = s.isTracking
                DispatchQueue.main.async { self?.onUpdate?(y, tracking) }
            }
        }
    }
}

/// Scroll position, header state and pull-to-refresh. Only the header/indicator observe it, so rows are not re-rendered per frame.
@MainActor
final class ScrollState: ObservableObject {
    @Published var y: CGFloat = 0
    @Published var showPills = true
    @Published var pull: CGFloat = 0
    @Published var refreshing = false
    var onRefresh: (() async -> Void)?
    static let threshold: CGFloat = 80
    private var lastY: CGFloat = 0
    private var wasTracking = false
    private var past = false

    func update(_ ny: CGFloat, _ tracking: Bool) {
        let delta = ny - lastY
        lastY = ny
        if ny <= 10 { if !showPills { showPills = true } }
        else if delta > 6, showPills { showPills = false }
        else if delta < -6, !showPills { showPills = true }
        if abs(ny - y) > 0.5 { y = ny }
        let over = max(0, -ny)
        if abs(over - pull) > 0.5 { pull = over }
        if tracking { wasTracking = true; past = over >= Self.threshold }
        else if wasTracking {
            wasTracking = false
            if past && !refreshing { start() }
            past = false
        }
    }

    private func start() {
        refreshing = true
        Task { await onRefresh?(); refreshing = false }
    }
}

/// A "↓" arrow that bends into the circular reload arrow as `t` goes 0 → 1. Every point is interpolated between a straight
/// vertical line and a circular arc centred on the shape's own centre, so the final arrow is exactly concentric with its circle.
struct MorphArrow: Shape {
    var t: CGFloat
    var animatableData: CGFloat { get { t } set { t = newValue } }
    func path(in rect: CGRect) -> Path {
        let t = min(1, max(0, t))
        let n = 40
        let r: CGFloat = 0.34, len: CGFloat = 0.78
        let a0 = 40.0 * CGFloat.pi / 180, sweep = 280.0 * CGFloat.pi / 180
        var pts: [CGPoint] = []
        for i in 0...n {
            let u = CGFloat(i) / CGFloat(n)
            let line = CGPoint(x: 0, y: -len / 2 + u * len)
            let ang = a0 + u * sweep
            let arc = CGPoint(x: cos(ang) * r, y: sin(ang) * r)
            pts.append(CGPoint(x: line.x * (1 - t) + arc.x * t, y: line.y * (1 - t) + arc.y * t))
        }
        let end = pts[n], prev = pts[n - 3]
        let heading = atan2(end.y - prev.y, end.x - prev.x)
        let head: CGFloat = 0.2
        let h1 = CGPoint(x: end.x + cos(heading + 2.5) * head, y: end.y + sin(heading + 2.5) * head)
        let h2 = CGPoint(x: end.x + cos(heading - 2.5) * head, y: end.y + sin(heading - 2.5) * head)
        let k = min(rect.width, rect.height)
        func map(_ q: CGPoint) -> CGPoint { CGPoint(x: rect.midX + q.x * k, y: rect.midY + q.y * k) }
        var path = Path()
        path.move(to: map(pts[0]))
        for q in pts.dropFirst() { path.addLine(to: map(q)) }
        path.move(to: map(h1)); path.addLine(to: map(end)); path.addLine(to: map(h2))
        return path
    }
}

struct PullIndicator: View {
    @ObservedObject var scroll: ScrollState
    let finalY: CGFloat     // resting y of the circle's top (screen coordinates)
    @State private var spin = false
    var body: some View {
        let t = min(1, scroll.pull / ScrollState.threshold)
        let ready = scroll.refreshing || t >= 1
        let size: CGFloat = 44
        // Comes in from above the screen, follows the drag downwards; at full pull the arrow turns into the reload glyph.
        let y = scroll.refreshing ? finalY : -size - 10 + min(1, scroll.pull / ScrollState.threshold) * (finalY + size + 10)
        // Safari-like: spokes light up one by one while pulling; only when all are lit (pull is enough) does it spin.
        SpokeSpinner(progress: t, spinning: ready)
            .frame(width: size, height: size)
            .offset(y: y)
            .opacity(scroll.refreshing ? 1 : min(1, scroll.pull / 40))
            .onChange(of: t >= 1) { full in if full && !scroll.refreshing { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
        .allowsHitTesting(false)
    }
}

/// Ring of spokes like UIRefreshControl: `progress` lights them one at a time, `spinning` turns the ring.
/// The tick only runs while spinning (it used to fire 12x a second for the whole session, even with Home idle).
struct SpokeSpinner: View {
    let progress: CGFloat
    let spinning: Bool
    private let n = 12
    var body: some View {
        if spinning {
            TimelineView(.periodic(from: .now, by: 0.083)) { ctx in ring(step: Int(ctx.date.timeIntervalSinceReferenceDate / 0.083) % n) }
        } else { ring(step: 0) }
    }
    private func ring(step: Int) -> some View {
        let lit = spinning ? n : Int(progress * CGFloat(n))
        return ZStack {
            ForEach(0..<n, id: \.self) { i in
                let on = i < lit
                // while spinning: a bright head with a fading tail, moving one spoke per tick
                let k = spinning ? ((i - step) % n + n) % n : 0
                let alpha: Double = spinning ? max(0.2, 1 - Double(n - 1 - k) * 0.07) : (on ? 1 : 0.25)
                Capsule().fill(Color.white.opacity(alpha))
                    .frame(width: 2.6, height: 8)
                    .offset(y: -11)
                    .rotationEffect(.degrees(Double(i) * 360 / Double(n)))
            }
        }
    }
}

/// Pushes the page down while it reloads, leaving room for the spinner (like Safari does).
struct RefreshGap: View {
    @ObservedObject var scroll: ScrollState
    let height: CGFloat
    var body: some View {
        Color.clear.frame(height: scroll.refreshing ? height : 0).animation(.easeInOut(duration: 0.25), value: scroll.refreshing)
    }
}

struct HomeTopBar: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var scroll: ScrollState
    @Binding var filter: String?
    let onDownloads: () -> Void
    let onNotifs: () -> Void
    @AppStorage("updateBuild") private var updateBuild = 0

    private var barOpacity: Double { min(1, max(0, Double(scroll.y) / 120)) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Text("ORBO").font(.system(size: UIDevice.current.userInterfaceIdiom == .pad ? 32 : 22, weight: .ultraLight)).tracking(UIDevice.current.userInterfaceIdiom == .pad ? 6 : 4).foregroundColor(Theme.text)
                Spacer()
                Button(action: onDownloads) { Image(systemName: "arrow.down.to.line") }
                Button(action: onNotifs) { Image(systemName: updateBuild > 0 ? "bell.badge" : "bell").symbolRenderingMode(updateBuild > 0 ? .multicolor : .monochrome) }
            }.foregroundColor(.white).padding(.horizontal)
            if scroll.showPills {
                HStack(spacing: 8) {
                    pill(app.t("series"), "series")
                    pill(app.t("films"), "movie")
                    Spacer()
                }.padding(.horizontal)
                .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .topLeading)).combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, 6).padding(.bottom, 12)
        .animation(.easeInOut(duration: 0.25), value: scroll.showPills)
        // Transparent over the hero, turning into frosted glass as the content scrolls under it.
        .background(
            ZStack {
                Rectangle().fill(.regularMaterial).opacity(barOpacity)
                Theme.bg.opacity(0.35 * barOpacity)
            }.ignoresSafeArea(edges: .top)
        )
    }

    private func pill(_ title: String, _ type: String) -> some View {
        Button { filter = filter == type ? nil : type } label: {
            Text(title).font(.footnote.weight(.medium)).foregroundColor(filter == type ? Theme.onAccent : .white)
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background(filter == type ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.35)))
        }
    }
}

struct HomeView: View {
    @Namespace private var zoomNS
    @EnvironmentObject var app: AppState
    @StateObject private var scroll = ScrollState()
    @State private var filter: String?
    @State private var heroes: [Meta] = []
    @State private var heroProfile: UUID?
    @State private var heroLang = ""
    @State private var heroSig = ""
    @State private var pageIndex = 1   // 0 and heroes.count + 1 are loop clones of the last / first hero
    private var heroIndex: Int { heroes.isEmpty ? 0 : (((pageIndex - 1) % heroes.count) + heroes.count) % heroes.count }
    @State private var showDownloads = false
    @State private var showNotifs = false
    @ObservedObject private var nav = Nav.shared

    /// Enabled rows. While the two Top 10 rows are still adjacent (the default), they are split apart: the one matching what the
    /// profile watches most goes to about the 4th slot, the other to about the 10th, so they never sit side by side.
    private var rowKeys: [String] {
        guard let p = app.current else { return [] }
        return app.arrangedKeys(p, keys: p.homeRows.filter { $0.on }.map { $0.key })
    }

    var body: some View {
        NavigationStack(path: $nav.homePath) {
            GeometryReader { geo in
                let heroH = (geo.size.width > geo.size.height ? geo.size.height * 0.8 : geo.size.height * 0.78)
                ZStack(alignment: .top) {
                    Theme.bg.ignoresSafeArea()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            RefreshGap(scroll: scroll, height: geo.safeAreaInsets.top + 126)
                            heroPager(size: geo.size, height: heroH)
                            VStack(alignment: .leading, spacing: 0) {
                                LazyVStack(alignment: .leading, spacing: 0) {   // rows below the fold load only when they come near the screen
                                    ForEach(rowKeys, id: \.self) { k in homeRow(k) }
                                }.padding(.top, 8)
                                Color.clear.frame(height: 110)
                            }
                            .frame(minHeight: geo.size.height).background(Theme.bg)   // solid black below the hero
                        }
                        .background(ScrollObserver { y, t in scroll.update(y, t) })
                    }
                    .ignoresSafeArea(edges: .top)
                    HomeTopBar(scroll: scroll, filter: $filter, onDownloads: { showDownloads = true }, onNotifs: { showNotifs = true })
                    PullIndicator(scroll: scroll, finalY: geo.safeAreaInsets.top + 74)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .ignoresSafeArea()
                        .zIndex(10)
                }
            }
            .environment(\.zoomNS, zoomNS)
            .navigationDestination(for: Meta.self) { DetailView(meta: $0).zoomDest($0.zoomID ?? $0.id, zoomNS) }
            .toolbar(.hidden, for: .navigationBar)
            .task { await UpdateCheck.refresh() }
            .sheet(isPresented: $showDownloads) { NavigationStack { DownloadsView() }.presentationDragIndicator(.visible) }
            .sheet(isPresented: $showNotifs) { NavigationStack { NotificationsSheet() } }
            .onChange(of: nav.openDownloads) { v in if v { nav.openDownloads = false; showDownloads = true } }   // app-icon shortcut / Live Activity
            .onAppear { if nav.openDownloads { nav.openDownloads = false; showDownloads = true } }
        }
        .task(id: (app.currentID?.uuidString ?? "") + (app.current?.heroKey(app.lang) ?? "")) {
            scroll.onRefresh = { await ResponseCache.shared.clear(); app.reloadTick += 1; await loadHero() }
            app.syncCatalogRows()
            let sig = app.current?.heroKey(app.lang) ?? ""
            if heroProfile != app.currentID || heroLang != app.lang || heroSig != sig { heroes = []; heroProfile = app.currentID; heroLang = app.lang; heroSig = sig }
            // show the hero of the last visit at once; the fresh pick is saved for next time (pull to refresh swaps it in)
            if heroes.isEmpty, let p = app.current, !p.kid {
                let old = await Snap.load(p.heroKey(app.lang))
                if !old.isEmpty { heroes = old; pageIndex = 1 }
            }
            await loadHero(replace: heroes.isEmpty)
            // Home is up: quietly prepare the top of the detail pages (low priority, never delays Home)
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { await MetaPrefetch.run(app, heroes: heroes) }
        }
        .onChange(of: app.current?.addons) { _ in app.syncCatalogRows() }
        .onChange(of: app.langTick) { _ in   // language switch done (new language saved, caches dropped): rebuild the hero in the new language
            heroLang = app.lang; heroes = []
            Task { await loadHero() }
        }
        .task(id: heroes.count) {   // auto-advance
            guard heroes.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                if Task.isCancelled { return }
                withAnimation(.easeInOut(duration: 0.4)) { pageIndex += 1 }
            }
        }
    }

    private func heroPager(size: CGSize, height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            if heroes.isEmpty { HeroView(meta: nil, size: size) }
            else {
                let ext: [Meta] = heroes.count > 1 ? [heroes[heroes.count - 1]] + heroes + [heroes[0]] : heroes
                TabView(selection: $pageIndex) {
                    ForEach(Array(ext.enumerated()), id: \.offset) { i, m in HeroView(meta: m, size: size).tag(heroes.count > 1 ? i : 1) }
                }.tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: pageIndex) { p in   // endless loop: jump (without animation) from a clone to the real page
                    guard heroes.count > 1 else { return }
                    if p == 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { pageIndex = heroes.count } } }
                    else if p == heroes.count + 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { pageIndex = 1 } } }
                }
                if heroes.count > 1 {
                    HStack(spacing: 5) {
                        ForEach(0..<heroes.count, id: \.self) { i in
                            Capsule().fill(i == heroIndex ? Color.white : Color.white.opacity(0.3)).frame(width: i == heroIndex ? 26 : 12, height: 3)
                        }
                    }.padding(.bottom, 6).animation(.easeInOut(duration: 0.25), value: heroIndex).allowsHitTesting(false)
                }
            }
        }.frame(width: size.width, height: height)
    }

    @ViewBuilder private func homeRow(_ key: String) -> some View {
        let lang = app.lang
        let hasKey = !Config.tmdbKey.isEmpty
        let bearer = app.backend.accessToken
        let isKid = app.current?.kid == true   // kid profiles: no general trending / Netflix / platform tops, only the kids Top 10
        switch key {
        case "continue": ContinueRow()
        case "topMovies":
            if filter != "series" {
                if let kp = app.current, kp.kid {
                    Top10Row(title: app.tr("Top 10 phim cho bé", "Top 10 movies for kids"), shared: true, widgetSeries: false) { await SharedTop10.load(series: false, kidMaxAge: kp.kidMaxAge, onlyReleased: kp.onlyReleased, lang: lang, bearer: bearer) }
                } else if !isKid {
                    Top10Row(title: app.t("top10MoviesToday"), shared: true, widgetSeries: false) { await SharedTop10.load(series: false, kidMaxAge: nil, onlyReleased: app.current?.onlyReleased ?? false, lang: lang, bearer: bearer) }
                }
            }
        case "topSeries":
            if filter != "movie" {
                if let kp = app.current, kp.kid {
                    Top10Row(title: app.tr("Top 10 series cho bé", "Top 10 series for kids"), shared: true, widgetSeries: true) { await SharedTop10.load(series: true, kidMaxAge: kp.kidMaxAge, onlyReleased: kp.onlyReleased, lang: lang, bearer: bearer) }
                } else if !isKid {
                    Top10Row(title: app.t("top10SeriesToday"), shared: true, widgetSeries: true) { await SharedTop10.load(series: true, kidMaxAge: nil, onlyReleased: app.current?.onlyReleased ?? false, lang: lang, bearer: bearer) }
                }
            }
        case "netflixMovies": if filter != "series", !isKid { Top10Row(series: false) }
        case "netflixSeries": if filter != "movie", !isKid { Top10Row(series: true) }
        default:
            if key.hasPrefix("cat:"), let c = app.catalogRows.first(where: { $0.key == key }) {
                let label = ((c.cat.name ?? "") + " " + c.cat.id).lowercased()
                let isTop = ["top", "rank", "hạng", "netflix", "trending", "popular", "thịnh hành", "phổ biến"].contains { label.contains($0) }
                if (filter == nil || filter == c.cat.type), !(isKid && isTop) { CatalogRow(addon: c.addon, cat: c.cat) }
            } else if key.hasPrefix("prov:"), hasKey, !isKid, let id = Int(key.dropFirst(5)), let p = Tmdb.providers.first(where: { $0.id == id }) {
                Top10Row(title: String(format: app.t("topOn"), p.name)) { await Tmdb.topOn(provider: id, lang: lang) }
            }
        }
    }

    /// Hero pool = the ★ rows (Settings → Catalogs: catalogs and the two Top 10 rows), default = both Top 10 rows; falls back to the first two enabled catalogs, TMDB trending, Cinemeta.
    private func loadHero(replace: Bool = true) async {
        guard let p = app.current else { return }
        let cats = app.catalogRows
        // default (no ★): the two Top 10 rows (Films + Series Today); ★ can also pick catalogs and/or either Top 10 row
        let wantTops = p.heroKeys.isEmpty ? ["topMovies", "topSeries"] : p.heroKeys.filter { $0 == "topMovies" || $0 == "topSeries" }
        var chosen = cats.filter { p.heroKeys.contains($0.key) }
        var pool: [Meta] = []
        let bearer = app.backend.accessToken
        for k in wantTops {
            // same list the Top 10 row shows: shared snapshot, kid lists for kid profiles, date filter only when "only released" is on
            pool += (await SharedTop10.load(series: k == "topSeries", kidMaxAge: p.kid ? p.kidMaxAge : nil, onlyReleased: p.onlyReleased, lang: app.lang, bearer: bearer)).prefix(10)
        }
        if pool.isEmpty && chosen.isEmpty {
            let on = Set(p.homeRows.filter { $0.on }.map { $0.key }); chosen = Array(cats.filter { on.contains($0.key) }.prefix(2))
            if chosen.isEmpty { chosen = Array(cats.prefix(2)) }
        }
        for c in chosen { pool += (await AddonClient.catalog(c.addon, c.cat)).prefix(10) }
        if pool.isEmpty { pool = Array((await Tmdb.trending(lang: app.lang)).prefix(10)) }
        if pool.isEmpty { pool = Array((await AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0])).prefix(10)) }
        if p.kid { pool = await Kids.filter(pool, maxAge: p.kidMaxAge) }
        if p.onlyReleased { pool = await Released.filter(pool) }
        pool = app.unhidden(pool)
        var seen = Set<String>()
        let picks = Array(pool.shuffled().filter { seen.insert($0.id).inserted }.prefix(8))
        let addons = app.addons
        let full: [Meta] = await withTaskGroup(of: (Int, Meta).self) { g in
            for (i, m) in picks.enumerated() {
                g.addTask { if let f = await AddonClient.meta(addons, type: m.type, id: m.id) { return (i, m.merged(with: f)) }; return (i, m) }
            }
            var out: [(Int, Meta)] = []
            for await x in g { out.append(x) }
            return out.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        await Snap.save(p.heroKey(app.lang), full)
        if replace || heroes.isEmpty { heroes = full; pageIndex = 1 }
    }
}

struct IMDbBadge: View {
    let rating: String
    var body: some View {
        HStack(spacing: 4) {
            Text("IMDb").font(.system(size: 10, weight: .black)).foregroundColor(.black)
                .padding(.horizontal, 4).padding(.vertical, 1.5).background(Color(hex: 0xF5C518), in: RoundedRectangle(cornerRadius: 3))
            Text(rating).font(.footnote.weight(.semibold)).foregroundColor(.white)
        }
    }
}

struct HeroView: View {
    @EnvironmentObject var app: AppState
    let meta: Meta?
    let size: CGSize

    var body: some View {
        let landscape = size.width > size.height
        let h = landscape ? size.height * 0.8 : size.height * 0.78
        ZStack(alignment: .bottomLeading) {
            Theme.deep
            if let m = meta {
                FocusImage(url: URL(string: m.bgURL ?? ""), targetY: 0.38)
                    .frame(width: size.width, height: h).clipped()
            }
            LinearGradient(colors: [.clear, Theme.bg.opacity(0.65), Theme.bg], startPoint: UnitPoint(x: 0.5, y: 0.45), endPoint: .bottom)
            LinearGradient(stops: [.init(color: Theme.bg, location: 0), .init(color: Theme.bg.opacity(0.6), location: 0.1), .init(color: .clear, location: 0.32)], startPoint: .top, endPoint: .bottom)
            if let m = meta {
                MetaLink(m) { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 10) {
                    LogoView(meta: m)
                    HStack(spacing: 10) {
                        if let y = m.yearText { Text(y).font(.footnote).foregroundColor(.white.opacity(0.9)) }
                        if let r = m.runtime { Text(r).font(.footnote).foregroundColor(.white.opacity(0.9)) }
                        if let r = m.imdbRating { IMDbBadge(rating: r) }
                    }
                    if let g = m.genres, !g.isEmpty { Text(g.prefix(3).joined(separator: " · ")).font(.footnote).foregroundColor(Theme.light) }
                    if let d = m.description, !d.isEmpty {
                        Text(d).font(.footnote).foregroundColor(.white.opacity(0.8)).lineLimit(3).frame(maxWidth: 520, alignment: .leading)
                    }
                    HStack(spacing: 10) {
                        MetaLink(m) {
                            Label(app.t("play"), systemImage: "play.fill").capsuleStyle(filled: true)
                        }
                        Button { app.toggleWatchlist(m) } label: {
                            Label(app.t("myList"), systemImage: app.inWatchlist(m) ? "checkmark" : "plus").capsuleStyle()
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 18)
            }
        }
        .frame(width: size.width, height: h)
    }
}

/// "Continue watching" – Netflix-style landscape cards with an (i) and a (…) menu.
struct ContinueRow: View {
    @EnvironmentObject var app: AppState
    private var items: [HistItem] {
        var seen = Set<String>(); let hid = app.hiddenIDs
        return (app.current?.history ?? []).filter { !$0.completed && $0.progress > 0.02 && $0.progress < 0.95 && !hid.contains($0.imdb) && seen.insert($0.imdb).inserted }.prefix(15).map { $0 }
    }
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(app.t("history")).font(.headline).foregroundColor(Theme.text).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items, id: \.videoID) { h in card(h) }
                    }.padding(.horizontal)
                }
            }.padding(.bottom, 22)
        }
    }

    private func card(_ h: HistItem) -> some View { ContinueCard(h: h) }
}

/// Netflix-style: portrait poster with a big play button and title logo, progress bar under it, then (i) | (…).
/// Tapping the card plays straight away with the source last used (else the best-ranked one).
struct ContinueCard: View {
    @EnvironmentObject var app: AppState
    @AppStorage("showTitles") private var showTitles = false
    let h: HistItem
    @State private var goDetail = false
    @State private var sheet = false
    @State private var play: PlayRequest?
    @State private var resolving = false
    @State private var epVideo: Video?

    private static var epCache: [String: Video] = [:]
    private var isEpisode: Bool { h.type == "series" && h.videoID.split(separator: ":").count >= 3 }
    private var epLabel: String? {
        let c = h.videoID.split(separator: ":")
        guard h.type == "series", c.count >= 3 else { return nil }
        return "S\(c[1]) E\(c[2])"
    }
    private var leftText: String? {
        guard !isEpisode, h.duration > 0 else { return nil }
        let secs = Int(max(0, h.duration - h.position)); let hr = secs / 3600, mn = (secs % 3600) / 60
        return hr > 0 ? "\(hr)h \(mn)m " + app.tr("còn lại", "left") : "\(max(mn, 1))m " + app.tr("còn lại", "left")
    }

    private var bar: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.25))
                Rectangle().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * h.progress)
            }
        }.frame(height: 3)
    }

    var body: some View {
        let m = Meta(id: h.imdb, type: h.type, name: h.name, poster: h.poster)
        let portrait = app.current?.continuePortrait ?? true
        let w: CGFloat = portrait ? 100 * app.posterScale : 270
        VStack(spacing: 0) {
            Button { launch(m) } label: {
                ZStack(alignment: .bottom) {
                    if portrait {
                        PosterCard(meta: m, width: w, hideTitle: true, menu: false)
                        // the poster already carries the title logo: nothing is drawn over it
                    } else {
                        Theme.surface
                        FocusImage(url: URL(string: epVideo?.thumbnail ?? m.bgURL ?? ""), targetY: 0.4)
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 2) {
                            if let e = epLabel { Text(e).font(.system(size: 11, weight: .bold)).foregroundColor(.white.opacity(0.85)) }
                            Text(h.name).font(.system(size: 17, weight: .bold)).foregroundColor(.white).lineLimit(1)
                            if let t = epVideo?.title, isEpisode { Text(t).font(.system(size: 12, weight: .medium)).foregroundColor(.white.opacity(0.7)).lineLimit(1) }
                            bar.frame(width: w * 0.28).padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(12)
                        if let l = leftText {
                            Text(l).font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.black.opacity(0.55)))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(8)
                        }
                    }
                    if portrait || resolving { Group {
                        if resolving { ProgressView().tint(.white) }
                        else { Image(systemName: "play.fill").font(.system(size: 20)).foregroundColor(.white) }
                    }
                    .frame(width: 46, height: 46).background(Circle().fill(Color.black.opacity(0.45))).overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: w, height: portrait ? w * 1.5 : w * 9 / 16).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
            .contextMenu {
                Button { if AppState.isPad { app.padDetail = m } else { goDetail = true } } label: { Label(app.t("details"), systemImage: "info.circle") }
                Button { app.toggleWatchlist(m) } label: { Label(app.inWatchlist(m) ? app.t("removeFromList") : app.t("addToList"), systemImage: app.inWatchlist(m) ? "checkmark" : "plus") }
                Button { app.markWatched(m) } label: { Label(app.t("markWatched"), systemImage: "eye") }
                Menu {
                    Button { app.rate(m, 1) } label: { Label(app.t("dislike"), systemImage: "hand.thumbsdown") }
                    Button { app.rate(m, 2) } label: { Label(app.t("like"), systemImage: "hand.thumbsup") }
                    Button { app.rate(m, 3) } label: { Label(app.t("love"), systemImage: "heart") }
                } label: { Label(app.t("rate"), systemImage: "star") }
                Button { app.removeFromContinue(h.imdb) } label: { Label(app.t("removeRow"), systemImage: "xmark.circle") }
                Button(role: .destructive) { app.hide(m) } label: { Label(app.t("hideTitle"), systemImage: "eye.slash") }
            }
            if portrait {
                bar.frame(width: w)
                // portrait only: the button row stays (details | options); the landscape card has none
                HStack(spacing: 0) {
                    MetaLink(m) { Image(systemName: "info.circle").font(.system(size: 19)).frame(maxWidth: .infinity, minHeight: 36) }
                    Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: 20)
                    Button { sheet = true } label: { Image(systemName: "ellipsis").font(.system(size: 19)).frame(maxWidth: .infinity, minHeight: 36) }
                }.foregroundColor(.white.opacity(0.9)).frame(width: w)
                .background(Color(hex: 0x1A1D2E).opacity(0.9)).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            if showTitles { Text(h.name).font(.footnote).foregroundColor(Theme.text.opacity(0.85)).lineLimit(1).frame(width: w, alignment: .leading).padding(.top, 5) }
        }
        .background(NavigationLink(destination: DetailView(meta: m), isActive: $goDetail) { EmptyView() }.opacity(0))
        .sheet(isPresented: $sheet) { optionsSheet(m).presentationDetents([.height(400)]) }
        .onChange(of: play?.id) { _ in if let r = play { play = nil; app.playing = r } }   // shown by the root (APP_SPEC 6.12)
        .task { await loadEpisode(m) }
    }

    private func loadEpisode(_ m: Meta) async {
        guard isEpisode else { return }
        if let v = Self.epCache[h.videoID] { epVideo = v; return }
        guard let full = await AddonClient.meta(app.addons, type: "series", id: m.imdbID), let v = full.videos?.first(where: { $0.id == h.videoID }) else { return }
        if Self.epCache.count > 200 { Self.epCache.removeAll() }
        Self.epCache[h.videoID] = v; epVideo = v
    }

    private func optionsSheet(_ m: Meta) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(h.name).font(.headline).foregroundColor(.white).lineLimit(1)
                Spacer()
                Button { sheet = false } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.white).padding(8).background(Circle().fill(Color.white.opacity(0.15))) }
            }.padding(.horizontal, 20).padding(.vertical, 16)
            row("info.circle", app.t("details")) { sheet = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if AppState.isPad { app.padDetail = m } else { goDetail = true } } }
            row("arrow.down.to.line", app.t("download")) { app.pendingDownload = m.id; sheet = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if AppState.isPad { app.padDetail = m } else { goDetail = true } } }
            row("hand.thumbsdown", app.t("dislike")) { app.rate(m, 1); sheet = false }
            row("hand.thumbsup", app.t("like")) { app.rate(m, 2); sheet = false }
            row("heart", app.t("love")) { app.rate(m, 3); sheet = false }
            row("xmark.circle", app.t("removeRow")) { app.removeFromContinue(h.imdb); sheet = false }
            Spacer()
        }.background(Color(hex: 0x14172A).ignoresSafeArea())
    }

    private func row(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) { Image(systemName: icon).frame(width: 26); Text(title); Spacer() }
                .font(.body).foregroundColor(.white).padding(.horizontal, 22).padding(.vertical, 13)
        }
    }

    /// Resume with the link used last time (else rank the addons' streams), keeping the saved position.
    private func launch(_ base: Meta) {
        guard !resolving else { return }
        resolving = true
        Task {
            defer { resolving = false }
            if let r = await Resume.request(h, base: base, app: app) { play = r }
            else if AppState.isPad { app.padDetail = base } else { goDetail = true }
        }
    }
}

/// Builds the player request for a Continue-watching entry (the card, the Home-screen widget and the app-icon shortcut use it).
/// nil = no playable source: the caller opens the detail page instead.
enum Resume {
    @MainActor static func request(_ h: HistItem, base: Meta, app: AppState) async -> PlayRequest? {
        var meta = base
        let addons = app.addons
        async let full = AddonClient.meta(addons, type: base.type, id: base.imdbID)   // episodes list for next-episode / panels
        let vid = h.videoID
        let start = h.progress < 0.95 ? h.position : 0
        if let f = await full { meta = meta.merged(with: f) }
        if let link = app.current?.lastLinks[vid], let u = URL(string: link) {
            return PlayRequest(meta: meta, videoID: vid, title: base.name, url: u, start: start, streams: [], fallback: true)
        }
        let prefs = app.current?.stream ?? StreamPrefs()
        let list = addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
        let all = await AddonClient.collectStreams(list, type: base.type, id: vid, wait: prefs.timeout)
        let ranked = StreamPicker.order(all, prefs, pick: app.seriesPick(base))   // same source as last episode (APP_SPEC)
        guard let first = ranked.first, let u = first.url else { return nil }
        return PlayRequest(meta: meta, videoID: vid, title: base.name, url: u, start: start, streams: ranked, fallback: prefs.fallback, extraSubs: first.subs, chosen: first)
    }
}

/// What each catalog row showed last time, so a row that scrolls back into view (the lazy stack rebuilds it) never flashes its loading
/// placeholder again, and a row that ended up empty / too short stays hidden instead of blinking. Cleared when the profile changes.
enum CatalogMemo {
    private static var rows: [String: [Meta]] = [:]
    static func get(_ k: String) -> [Meta]? { rows[k] }
    static func set(_ k: String, _ v: [Meta]) { rows[k] = v }
    static func reset() { rows.removeAll() }
}

private struct CatalogRow: View {
    @EnvironmentObject var app: AppState
    let addon: Addon
    let cat: CatalogDef
    private var memoKey: String { addon.id + "|" + cat.type + "|" + cat.id }
    init(addon: Addon, cat: CatalogDef) {
        self.addon = addon; self.cat = cat
        let m = CatalogMemo.get(addon.id + "|" + cat.type + "|" + cat.id)
        _items = State(initialValue: m ?? [])
        // a row that was empty (< 5 titles) last time stays hidden from the first frame: no loading boxes that vanish again
        let lastCount = UserDefaults.standard.object(forKey: "rowCount|" + addon.id + "|" + cat.type + "|" + cat.id) as? Int
        _loaded = State(initialValue: m != nil || (lastCount ?? 99) < 5)
    }
    @State private var items: [Meta] = []
    @State private var loaded = false
    @State private var rawCount = 0
    @State private var pages = 1
    @State private var loadingMore = false
    @State private var exhausted = false
    @State private var rowLang = ""

    /// Infinite scroll: fetches the next page (skip=) when the last poster appears; stops after 5 pages or an empty page.
    private func loadMore() async {
        guard !loadingMore, !exhausted, pages < 5, rawCount >= 5, let p = app.current else { return }
        loadingMore = true; defer { loadingMore = false }
        var more = await AddonClient.catalog(addon, cat, skip: rawCount)
        let known = Set(items.map { $0.id })
        more = more.filter { !known.contains($0.id) }
        if more.isEmpty { exhausted = true; return }
        rawCount += more.count; pages += 1
        if p.kid { more = await Kids.filter(more, maxAge: p.kidMaxAge) }
        if !addon.base.hasPrefix(Cinesense.base) {
            if p.onlyReleased { more = await Released.filter(more) }
        }
        items += app.unhidden(more)
    }

    private var taskID: String {
        let p = app.current
        return "\(addon.id)\(cat.type)\(cat.id)\(p?.onlyReleased ?? false)\(p?.currentIDForTask ?? "")\(app.reloadTick)\(app.lang)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if items.count >= 5 || !loaded {   // rows with fewer than 5 titles stay hidden
                Text(app.catalogLabel(addon, cat, suffix: app.current?.showTypeSuffix ?? false)).font(.headline).foregroundColor(Theme.text).padding(.horizontal)
                if items.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)).frame(width: 100 * app.posterScale, height: 150 * app.posterScale) }
                    }.padding(.horizontal).pulse()
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(items) { m in
                            MetaLink(m) { PosterCard(meta: m) }
                                .onAppear { if m.id == items.last?.id { Task { await loadMore() } } }
                        }
                    }.padding(.horizontal)
                }
            }
        }
        .padding(.bottom, items.isEmpty && loaded ? 0 : 22)
        .task(id: taskID) {
            if rowLang != app.lang { if !rowLang.isEmpty { items = []; loaded = false }; rowLang = app.lang }   // never keep the old language
            // stale-while-revalidate: show the last saved list right away (not for kid profiles, whose filter needs the network)
            if items.isEmpty, app.current?.kid != true {
                let old = await AddonClient.cachedCatalog(addon, cat)
                if !old.isEmpty { items = app.unhidden(old); loaded = true }
            }
            var all = await AddonClient.catalog(addon, cat)
            if all.isEmpty { try? await Task.sleep(nanoseconds: 1_500_000_000); all = await AddonClient.catalog(addon, cat) }   // cold start of the addon server
            if Task.isCancelled { return }   // scrolled away mid-request: an aborted (empty) result must not be remembered
            rawCount = all.count; pages = 1; exhausted = false
            guard let p = app.current else { items = all; loaded = true; CatalogMemo.set(memoKey, items); return }
            if p.kid { all = await Kids.filter(all, maxAge: p.kidMaxAge) }
            if !addon.base.hasPrefix(Cinesense.base) {   // Cinesense filters server-side
                if p.onlyReleased { all = await Released.filter(all) }
            }
            all = app.unhidden(all)
            if items.map({ $0.id }) != all.map({ $0.id }) { items = all }   // an unchanged list is not re-rendered
            loaded = true
            CatalogMemo.set(memoKey, items)
            UserDefaults.standard.set(items.count, forKey: "rowCount|" + memoKey)
            // Quietly warm the posters just past the visible part of the row (one at a time, low priority), so swiping shows them at once.
            let pw = 100 * app.posterScale * 3
            let urls = all.prefix(16).compactMap { $0.poster }
            Task.detached(priority: .background) { for u in urls { _ = await ImageLoader.load(u, maxPixel: pw) } }
            // Fill the row: a catalog should hold at least ~24 titles so it covers an iPad's width and can be swiped.
            var guardLoops = 0
            while items.count < 24, !exhausted, pages < 5, guardLoops < 5, !Task.isCancelled {
                let before = items.count
                await loadMore()
                guardLoops += 1
                if items.count == before && exhausted { break }
            }
        }
    }
}

extension Profile {
    var currentIDForTask: String { id.uuidString }
    /// Key of the saved hero: changes with profile, language, the "Only released" switch and the ★ list, so a stale hero is never shown after those change.
    func heroKey(_ lang: String) -> String { "hero-\(id.uuidString)-\(lang)-\(onlyReleased ? 1 : 0)-\(heroKeys.sorted().joined(separator: ","))" }
}
