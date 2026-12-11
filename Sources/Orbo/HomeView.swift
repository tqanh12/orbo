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
        ZStack {
            Circle().fill(.regularMaterial)
            Circle().stroke(Color.white.opacity(0.3))
            Image(systemName: "arrow.down").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                .opacity(ready ? 0 : 1).scaleEffect(ready ? 0.5 : 1).rotationEffect(.degrees(ready ? 90 : 0))
            Image(systemName: "arrow.clockwise").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                .frame(width: 24, height: 24)
                .rotationEffect(.degrees(scroll.refreshing && spin ? 360 : 0))
                .opacity(ready ? 1 : 0).scaleEffect(ready ? 1 : 0.5)
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: ready)
        .offset(y: y)
        .opacity(scroll.pull > 1 || scroll.refreshing ? 1 : 0)
        .onChange(of: scroll.refreshing) { r in
            if r { spin = false; withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true } }
            else { withAnimation(.none) { spin = false } }
        }
        .allowsHitTesting(false)
    }
}

struct HomeTopBar: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var scroll: ScrollState
    @Binding var filter: String?
    let onDownloads: () -> Void
    let onNotifs: () -> Void

    private var barOpacity: Double { min(1, max(0, Double(scroll.y) / 120)) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Text("ORBO").font(.system(size: 22, weight: .ultraLight)).tracking(4).foregroundColor(Theme.text)
                Spacer()
                Button(action: onDownloads) { Image(systemName: "arrow.down.to.line") }
                Button(action: onNotifs) { Image(systemName: "bell") }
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
                LinearGradient(colors: [Theme.bg.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom).opacity(1 - barOpacity)
                Rectangle().fill(.regularMaterial).opacity(barOpacity)
                Theme.bg.opacity(0.35 * barOpacity)
            }.ignoresSafeArea(edges: .top)
        )
    }

    private func pill(_ title: String, _ type: String) -> some View {
        Button { filter = filter == type ? nil : type } label: {
            Text(title).font(.footnote.weight(.medium)).foregroundColor(.white)
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background(filter == type ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.35)))
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var scroll = ScrollState()
    @State private var filter: String?
    @State private var heroes: [Meta] = []
    @State private var pageIndex = 1   // 0 and heroes.count + 1 are loop clones of the last / first hero
    private var heroIndex: Int { heroes.isEmpty ? 0 : (((pageIndex - 1) % heroes.count) + heroes.count) % heroes.count }
    @State private var showDownloads = false
    @State private var showNotifs = false

    /// Enabled rows. While the two Top 10 rows are still adjacent (the default), they are split apart: the one matching what the
    /// profile watches most goes to about the 4th slot, the other to about the 10th, so they never sit side by side.
    private var rowKeys: [String] {
        guard let p = app.current else { return [] }
        var keys = p.homeRows.filter { $0.on }.map { $0.key }
        // Catalogs grouped by type (all films, then all series) are interleaved so the page alternates.
        let types = Dictionary(app.catalogRows.map { ($0.key, $0.cat.type) }, uniquingKeysWith: { a, _ in a })
        let slots = keys.indices.filter { keys[$0].hasPrefix("cat:") }
        let tlist = slots.map { types[keys[$0]] ?? "" }
        let switches = zip(tlist, tlist.dropFirst()).filter { $0 != $1 }.count
        if Set(tlist).count > 1, switches == 1 {
            var q: [String: [String]] = [:]
            for i in slots { q[types[keys[i]] ?? "", default: []].append(keys[i]) }
            var lists = Array(q.values).sorted { $0.count > $1.count }
            var merged: [String] = []
            while lists.contains(where: { !$0.isEmpty }) {
                for i in lists.indices where !lists[i].isEmpty { merged.append(lists[i].removeFirst()) }
            }
            for (n, i) in slots.enumerated() { keys[i] = merged[n] }
        }
        if let a = keys.firstIndex(of: "topMovies"), let b = keys.firstIndex(of: "topSeries"), abs(a - b) == 1 {
            let recent = p.history.prefix(60)
            let seriesFirst = recent.filter { $0.type == "series" }.count > recent.filter { $0.type != "series" }.count
            keys.removeAll { $0 == "topMovies" || $0 == "topSeries" }
            let (first, second) = seriesFirst ? ("topSeries", "topMovies") : ("topMovies", "topSeries")
            let lead = keys.first == "continue" ? 1 : 0
            keys.insert(first, at: min(keys.count, lead + 3))
            keys.insert(second, at: min(keys.count, lead + 10))
        }
        return keys
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let heroH = (geo.size.width > geo.size.height ? geo.size.height * 0.8 : geo.size.height * 0.78)
                ZStack(alignment: .top) {
                    Theme.bg.ignoresSafeArea()
                    if let hm = heroes.indices.contains(heroIndex) ? heroes[heroIndex] : heroes.first {   // overscroll area: blurred poster colours
                        AsyncImage(url: URL(string: hm.bgURL ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                            .frame(width: geo.size.width, height: geo.size.height * 0.5).clipped().blur(radius: 40).opacity(0.85)
                            .frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea()
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            heroPager(size: geo.size, height: heroH)
                            VStack(alignment: .leading, spacing: 0) {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(rowKeys, id: \.self) { k in homeRow(k) }
                                }.padding(.top, 8)
                                Text("rows \(rowKeys.count) · catalogs \(app.catalogRows.count) · v\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                                    .font(.system(size: 9)).foregroundColor(.white.opacity(0.2)).padding(.horizontal)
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
            .navigationDestination(for: Meta.self) { DetailView(meta: $0) }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showDownloads) { NavigationStack { DownloadsView() } }
            .sheet(isPresented: $showNotifs) { NavigationStack { NotificationsSheet() } }
        }
        .task(id: app.currentID) {
            scroll.onRefresh = { await ResponseCache.shared.clear(); app.reloadTick += 1; await loadHero() }
            app.syncCatalogRows(); await loadHero()
        }
        .onChange(of: app.current?.addons) { _ in app.syncCatalogRows() }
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
        switch key {
        case "continue": ContinueRow()
        case "topMovies":
            if filter != "series" {
                Top10Row(title: app.t("top10MoviesToday")) { hasKey ? await Tmdb.trendingKind("movie", lang: lang) : await Top10.load(series: false) }
            }
        case "topSeries":
            if filter != "movie" {
                Top10Row(title: app.t("top10SeriesToday")) { hasKey ? await Tmdb.trendingKind("tv", lang: lang) : await Top10.load(series: true) }
            }
        case "netflixMovies": if filter != "series" { Top10Row(series: false) }
        case "netflixSeries": if filter != "movie" { Top10Row(series: true) }
        default:
            if key.hasPrefix("cat:"), let c = app.catalogRows.first(where: { $0.key == key }) {
                if filter == nil || filter == c.cat.type { CatalogRow(addon: c.addon, cat: c.cat) }
            } else if key.hasPrefix("prov:"), hasKey, let id = Int(key.dropFirst(5)), let p = Tmdb.providers.first(where: { $0.id == id }) {
                Top10Row(title: String(format: app.t("topOn"), p.name)) { await Tmdb.topOn(provider: id, lang: lang) }
            }
        }
    }

    /// Hero pool = the ★ catalogs (Settings → Catalogs), else the first two enabled catalogs; falls back to TMDB trending / Cinemeta.
    private func loadHero() async {
        guard let p = app.current else { return }
        let cats = app.catalogRows
        var chosen = cats.filter { p.heroKeys.contains($0.key) }
        if chosen.isEmpty { let on = Set(p.homeRows.filter { $0.on }.map { $0.key }); chosen = Array(cats.filter { on.contains($0.key) }.prefix(2)) }
        if chosen.isEmpty { chosen = Array(cats.prefix(2)) }
        var pool: [Meta] = []
        for c in chosen { pool += (await AddonClient.catalog(c.addon, c.cat)).prefix(10) }
        if pool.isEmpty { pool = Array((await Tmdb.trending(lang: app.lang)).prefix(10)) }
        if pool.isEmpty { pool = Array((await AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0])).prefix(10)) }
        if p.kid { pool = await Kids.filter(pool, maxAge: p.kidMaxAge) }
        if p.onlyReleased { pool = await Released.filter(pool) }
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
        heroes = full
        pageIndex = 1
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
            if let m = meta {
                NavigationLink(value: m) { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain)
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
                        NavigationLink(value: m) {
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
        var seen = Set<String>()
        return (app.current?.history ?? []).filter { !$0.completed && $0.progress > 0.02 && $0.progress < 0.95 && seen.insert($0.imdb).inserted }.prefix(15).map { $0 }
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
    let h: HistItem
    @State private var sheet = false
    @State private var goDetail = false
    @State private var play: PlayRequest?
    @State private var resolving = false

    private var bar: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.25))
                Rectangle().fill(LinearGradient(colors: [Theme.accent, Color(hex: 0x8A4DFF)], startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * h.progress)
            }
        }.frame(height: 3)
    }

    var body: some View {
        let m = Meta(id: h.imdb, type: h.type, name: h.name, poster: h.poster)
        let portrait = app.current?.continuePortrait ?? true
        let w: CGFloat = portrait ? 100 * (app.current?.posterScale ?? 1.2) : 200
        VStack(spacing: 0) {
            Button { launch(m) } label: {
                ZStack(alignment: .bottom) {
                    if portrait {
                        PosterCard(meta: m, width: w)
                        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: .bottom)
                        LogoView(meta: m, maxWidth: w * 0.7, maxHeight: 28, font: .system(size: 12, weight: .heavy)).padding(.bottom, 8)
                    } else {
                        Theme.surface
                        FocusImage(url: URL(string: m.bgURL ?? ""), targetY: 0.4)
                        LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    }
                    Group {
                        if resolving { ProgressView().tint(.white) }
                        else { Image(systemName: "play.fill").font(.system(size: 20)).foregroundColor(.white) }
                    }
                    .frame(width: 46, height: 46).background(Circle().fill(Color.black.opacity(0.45))).overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                    .frame(maxHeight: .infinity)
                }
                .frame(width: w, height: portrait ? w * 1.5 : w * 9 / 16).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
            bar.frame(width: w)
            HStack(spacing: 0) {
                NavigationLink(value: m) { Image(systemName: "info.circle").font(.system(size: 19)).frame(maxWidth: .infinity, minHeight: 36) }
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: 20)
                Button { sheet = true } label: { Image(systemName: "ellipsis").font(.system(size: 19)).frame(maxWidth: .infinity, minHeight: 36) }
            }.foregroundColor(.white.opacity(0.9)).frame(width: w)
            .background(Color(hex: 0x1A1D2E).opacity(0.9)).clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .background(NavigationLink(destination: DetailView(meta: m), isActive: $goDetail) { EmptyView() }.opacity(0))
        .sheet(isPresented: $sheet) { optionsSheet(m).presentationDetents([.height(400)]) }
        .fullScreenCover(item: $play) { PlayerScreen(request: $0) }
    }

    /// Resume with the link used last time (else rank the addons' streams), keeping the saved position.
    private func launch(_ base: Meta) {
        guard !resolving else { return }
        resolving = true
        Task {
            defer { resolving = false }
            var meta = base
            let addons = app.addons
            async let full = AddonClient.meta(addons, type: base.type, id: base.imdbID)   // episodes list for next-episode / panels
            let vid = h.videoID
            let start = h.progress < 0.95 ? h.position : 0
            if let f = await full { meta = meta.merged(with: f) }
            if let link = app.current?.lastLinks[vid], let u = URL(string: link) {
                play = PlayRequest(meta: meta, videoID: vid, title: base.name, url: u, start: start, streams: [], fallback: true)
                return
            }
            let prefs = app.current?.stream ?? StreamPrefs()
            let list = addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
            let all = await AddonClient.collectStreams(list, type: base.type, id: vid, wait: prefs.timeout)
            let ranked = StreamPicker.order(all, prefs)
            if let first = ranked.first, let u = first.url {
                play = PlayRequest(meta: meta, videoID: vid, title: base.name, url: u, start: start, streams: ranked, fallback: prefs.fallback, extraSubs: first.subs, chosen: first)
            } else { goDetail = true }
        }
    }

    private func optionsSheet(_ m: Meta) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(h.name).font(.headline).foregroundColor(.white).lineLimit(1)
                Spacer()
                Button { sheet = false } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.white).padding(8).background(Circle().fill(Color.white.opacity(0.15))) }
            }.padding(.horizontal, 20).padding(.vertical, 16)
            row("info.circle", app.t("details")) { sheet = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { goDetail = true } }
            row("arrow.down.to.line", app.t("download")) { app.pendingDownload = m.id; sheet = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { goDetail = true } }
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
}

private struct CatalogRow: View {
    @EnvironmentObject var app: AppState
    let addon: Addon
    let cat: CatalogDef
    @State private var items: [Meta] = []
    @State private var loaded = false
    @State private var rawCount = 0
    @State private var pages = 1
    @State private var loadingMore = false
    @State private var exhausted = false

    /// Infinite scroll: fetches the next page (skip=) when the last poster appears; stops after 5 pages or an empty page.
    private func loadMore() async {
        guard !loadingMore, !exhausted, pages < 5, rawCount >= 10, let p = app.current else { return }
        loadingMore = true; defer { loadingMore = false }
        var more = await AddonClient.catalog(addon, cat, skip: rawCount)
        let known = Set(items.map { $0.id })
        more = more.filter { !known.contains($0.id) }
        if more.isEmpty { exhausted = true; return }
        rawCount += more.count; pages += 1
        if p.kid { more = await Kids.filter(more, maxAge: p.kidMaxAge) }
        if !addon.base.hasPrefix(Cinesense.base) {
            if p.onlyReleased { more = await Released.filter(more) }
            if p.onlySourced { more = await Sourced.filter(more, addons: app.addons) }
        }
        items += more
    }

    private var taskID: String {
        let p = app.current
        return "\(addon.id)\(cat.type)\(cat.id)\(p?.onlyReleased ?? true)\(p?.onlySourced ?? false)\(p?.currentIDForTask ?? "")\(app.reloadTick)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !items.isEmpty || !loaded {
                Text(app.catalogLabel(addon, cat, suffix: app.current?.showTypeSuffix ?? false)).font(.headline).foregroundColor(Theme.text).padding(.horizontal)
                if items.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)).frame(width: 100 * (app.current?.posterScale ?? 1.2), height: 150 * (app.current?.posterScale ?? 1.2)) }
                    }.padding(.horizontal)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(items) { m in
                            NavigationLink(value: m) { PosterCard(meta: m) }
                                .onAppear { if m.id == items.last?.id { Task { await loadMore() } } }
                        }
                    }.padding(.horizontal)
                }
            }
        }
        .padding(.bottom, items.isEmpty && loaded ? 0 : 22)
        .task(id: taskID) {
            var all = await AddonClient.catalog(addon, cat)
            if all.isEmpty { try? await Task.sleep(nanoseconds: 1_500_000_000); all = await AddonClient.catalog(addon, cat) }   // cold start of the addon server
            rawCount = all.count; pages = 1; exhausted = false
            guard let p = app.current else { items = all; loaded = true; return }
            if p.kid { all = await Kids.filter(all, maxAge: p.kidMaxAge) }
            if !addon.base.hasPrefix(Cinesense.base) {   // Cinesense filters server-side
                if p.onlyReleased { all = await Released.filter(all) }
                if p.onlySourced { all = await Sourced.filter(all, addons: app.addons) }
            }
            items = all; loaded = true
        }
    }
}

extension Profile { var currentIDForTask: String { id.uuidString } }
