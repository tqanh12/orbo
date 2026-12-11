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

struct PullIndicator: View {
    @ObservedObject var scroll: ScrollState
    var body: some View {
        let show = scroll.pull > 6 || scroll.refreshing
        ZStack {
            Circle().fill(.ultraThinMaterial).frame(width: 38, height: 38)
            if scroll.refreshing || scroll.pull >= ScrollState.threshold { ProgressView().tint(.white) }
            else { Image(systemName: "arrow.down").font(.system(size: 16, weight: .semibold)).foregroundColor(.white) }
        }
        .opacity(show ? min(1, Double(scroll.pull) / 40 + (scroll.refreshing ? 1 : 0)) : 0)
        .offset(y: scroll.refreshing ? 62 : min(scroll.pull, ScrollState.threshold) * 0.8 + 6)
        .animation(.easeOut(duration: 0.15), value: scroll.refreshing)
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
    @State private var heroIndex = 0
    @State private var showDownloads = false
    @State private var showNotifs = false

    private var rowKeys: [String] { app.current?.homeRows.filter { $0.on }.map { $0.key } ?? [] }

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
                    PullIndicator(scroll: scroll).padding(.top, 46)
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
                withAnimation(.easeInOut(duration: 0.4)) { heroIndex = (heroIndex + 1) % heroes.count }
            }
        }
    }

    private func heroPager(size: CGSize, height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            if heroes.isEmpty { HeroView(meta: nil, size: size) }
            else {
                TabView(selection: $heroIndex) {
                    ForEach(Array(heroes.enumerated()), id: \.element.id) { i, m in HeroView(meta: m, size: size).tag(i) }
                }.tabViewStyle(.page(indexDisplayMode: .never))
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
        let picks = Array(pool.shuffled().filter { seen.insert($0.id).inserted }.prefix(5))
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
        heroIndex = 0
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

/// "Continue watching" – first row, like Nuvio.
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
                    LazyHStack(spacing: 10) {
                        ForEach(items, id: \.videoID) { h in
                            let m = Meta(id: h.imdb, type: h.type, name: h.name, poster: h.poster)
                            NavigationLink(value: m) {
                                ZStack(alignment: .bottom) {
                                    PosterCard(meta: m, width: 100)
                                    GeometryReader { g in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.white.opacity(0.3))
                                            Capsule().fill(Theme.accent).frame(width: g.size.width * h.progress)
                                        }.frame(height: 3)
                                    }.frame(width: 84, height: 3).padding(.bottom, 8)
                                }
                            }
                        }
                    }.padding(.horizontal)
                }
            }.padding(.bottom, 22)
        }
    }
}

private struct CatalogRow: View {
    @EnvironmentObject var app: AppState
    let addon: Addon
    let cat: CatalogDef
    @State private var items: [Meta] = []
    @State private var loaded = false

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
                        }
                    }.padding(.horizontal)
                }
            }
        }
        .padding(.bottom, items.isEmpty && loaded ? 0 : 22)
        .task(id: taskID) {
            var all = await AddonClient.catalog(addon, cat)
            if all.isEmpty { try? await Task.sleep(nanoseconds: 1_500_000_000); all = await AddonClient.catalog(addon, cat) }   // cold start of the addon server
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
