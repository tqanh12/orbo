import SwiftUI

private struct ScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct CapsuleButtonStyle: ViewModifier {
    var filled = false
    func body(content: Content) -> some View {
        content.font(.subheadline.bold()).padding(.horizontal, 22).padding(.vertical, 11)
            .background(filled ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.white.opacity(0.2)), in: Capsule())
            .foregroundColor(filled ? .black : .white)
    }
}
extension View { func capsuleStyle(filled: Bool = false) -> some View { modifier(CapsuleButtonStyle(filled: filled)) } }

struct HomeView: View {
    @EnvironmentObject var app: AppState
    @State private var showPills = true
    @State private var offsetY: CGFloat = 0
    @State private var lastY: CGFloat = 0
    @State private var filter: String?
    @State private var hero: Meta?
    @State private var showDownloads = false
    @State private var showNotifs = false

    private var rowKeys: [String] { app.current?.homeRows.filter { $0.on }.map { $0.key } ?? [] }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    Theme.bg.ignoresSafeArea()
                    if let hm = hero {   // visible when overscrolling at the top: blurred poster colours instead of black
                        AsyncImage(url: URL(string: hm.bgURL ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                            .frame(width: geo.size.width, height: geo.size.height * 0.5).clipped().blur(radius: 40).opacity(0.85)
                            .frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea()
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: 0).background(GeometryReader { g in
                                Color.clear.preference(key: ScrollKey.self, value: g.frame(in: .global).minY)
                            })
                            HeroView(meta: hero, size: geo.size)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(rowKeys, id: \.self) { k in homeRow(k) }
                            }.padding(.top, 8)
                            Text("rows \(rowKeys.count) · catalogs \(app.catalogRows.count) · addons \(app.addons.count) · v\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")")
                                .font(.system(size: 9)).foregroundColor(.white.opacity(0.25)).padding(.horizontal)
                            Color.clear.frame(height: 110)
                        }
                    }
                    .ignoresSafeArea(edges: .top)
                    .refreshable {
                        await ResponseCache.shared.clear()
                        app.reloadTick += 1
                        await loadHero()
                    }
                    .onPreferenceChange(ScrollKey.self) { y in
                        let delta = y - lastY
                        offsetY = y
                        if y > -40 { showPills = true }
                        else if delta < -4 { showPills = false }
                        else if delta > 4 { showPills = true }
                        lastY = y
                    }
                    topBar
                }
            }
            .navigationDestination(for: Meta.self) { DetailView(meta: $0) }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showDownloads) { NavigationStack { DownloadsView() } }
            .sheet(isPresented: $showNotifs) { NavigationStack { NotificationsSheet() } }
        }
        .task(id: app.currentID) { app.syncCatalogRows(); await loadHero() }
        .onChange(of: app.current?.addons) { _ in app.syncCatalogRows() }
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
        guard let pick = pool.shuffled().first else { return }
        hero = pick
        if let full = await AddonClient.meta(app.addons, type: pick.type, id: pick.id) { hero = pick.merged(with: full) }
    }

    private var barOpacity: Double { min(1, max(0, Double(-offsetY) / 140)) }

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                Text("ORBO").font(.system(size: 22, weight: .ultraLight)).tracking(4).foregroundColor(Theme.text)
                Spacer()
                Button { showDownloads = true } label: { Image(systemName: "arrow.down.to.line") }
                Button { showNotifs = true } label: { Image(systemName: "bell") }
            }.foregroundColor(.white).padding(.horizontal)
            if showPills {
                HStack(spacing: 8) {
                    pill(app.t("series"), "series")
                    pill(app.t("films"), "movie")
                    Spacer()
                }.padding(.horizontal).transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.top, 6).padding(.bottom, 12)
        .animation(.easeInOut(duration: 0.25), value: showPills)
        // Transparent over the hero, turning into frosted glass as the content scrolls under it.
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                    .mask(LinearGradient(colors: [.black, .black.opacity(0.0)], startPoint: .top, endPoint: .bottom))
                    .opacity(0.5 * (1 - barOpacity))
                LinearGradient(colors: [Theme.bg.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom).opacity(1 - barOpacity)
                Rectangle().fill(.ultraThinMaterial).opacity(barOpacity)
                Theme.bg.opacity(0.5 * barOpacity)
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
