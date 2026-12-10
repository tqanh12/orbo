import SwiftUI

private struct ScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct RowDef: Identifiable {
    let addon: Addon
    let cat: CatalogDef
    var id: String { addon.id + cat.type + cat.id }
}

struct HomeView: View {
    @EnvironmentObject var app: AppState
    @State private var showPills = true
    @State private var offsetY: CGFloat = 0
    @State private var lastY: CGFloat = 0
    @State private var filter: String?
    @State private var hero: Meta?
    @State private var showDownloads = false
    @State private var showNotifs = false

    private var rows: [RowDef] {
        var out: [RowDef] = []
        let all = app.addons.filter { $0.has("catalog") }
        let hasCine = all.contains { !$0.builtin || $0.base.hasPrefix(Cinesense.base) }
        for a in all {
            if a.base == Addon.cinemeta.base && hasCine { continue }
            for c in a.catalogs where !c.searchOnly && !c.requiresExtra { out.append(RowDef(addon: a, cat: c)) }
        }
        if let f = filter { out = out.filter { $0.cat.type == f } }
        return Array(out.prefix(16))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    Theme.bg.ignoresSafeArea()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            HeroView(meta: hero, size: geo.size)
                            ForEach(app.current?.homeRows.filter { $0.on } ?? []) { r in homeRow(r) }
                            Color.clear.frame(height: 30)
                        }
                        }
                        .background(GeometryReader { g in
                            Color.clear.preference(key: ScrollKey.self, value: g.frame(in: .named("scroll")).minY)
                        })
                    }
                    .coordinateSpace(name: "scroll")
                    .ignoresSafeArea(edges: .top)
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
            .sheet(isPresented: $showNotifs) {
                NavigationStack {
                    Text(app.t("noNotifications")).foregroundColor(Theme.text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg)
                        .navigationTitle(app.t("notifications"))
                }
            }
        }
        .task(id: app.currentID) { await loadHero() }
    }

    @ViewBuilder private func homeRow(_ r: HomeRow) -> some View {
        let lang = app.lang
        let hasKey = !Config.tmdbKey.isEmpty
        switch r.key {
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
        case "addonRows": ForEach(rows) { r in CatalogRow(def: r) }
        default:
            if r.key.hasPrefix("prov:"), hasKey, let id = Int(r.key.dropFirst(5)), let p = Tmdb.providers.first(where: { $0.id == id }) {
                Top10Row(title: String(format: app.t("topOn"), p.name)) { await Tmdb.topOn(provider: id, lang: lang) }
            }
        }
    }

    private func loadHero() async {
        let first = app.addons.first { $0.has("catalog") && $0.catalogs.contains { !$0.searchOnly && !$0.requiresExtra } && ($0.base != Addon.cinemeta.base) } ?? Addon.cinemeta
        guard let c = first.catalogs.first(where: { !$0.searchOnly && !$0.requiresExtra }) else { return }
        let items = await AddonClient.catalog(first, c)
        var pool = Array(items.prefix(12))
        if let p = app.current, p.kid { pool = await Kids.filter(pool, maxAge: p.kidMaxAge) }
        guard let pick = pool.prefix(6).randomElement() else { return }
        hero = pick
        if let full = await AddonClient.meta(app.addons, type: pick.type, id: pick.id) { hero = pick.merged(with: full) }
    }

    private var barOpacity: Double { min(1, max(0, Double(-offsetY) / 120)) }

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
        .padding(.top, 6).padding(.bottom, 10)
        .animation(.easeInOut(duration: 0.25), value: showPills)
        // Netflix-style: transparent over the hero, turning into blurred dark glass as content scrolls under it.
        .background(
            ZStack {
                LinearGradient(colors: [Theme.bg.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom).opacity(1 - barOpacity)
                Rectangle().fill(.ultraThinMaterial).opacity(barOpacity)
                Theme.bg.opacity(0.55 * barOpacity)
            }.ignoresSafeArea(edges: .top)
        )
    }

    private func pill(_ title: String, _ type: String) -> some View {
        Button { filter = filter == type ? nil : type } label: {
            Text(title).font(.footnote).foregroundColor(.white)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Capsule().fill(filter == type ? Theme.accent : Color.clear))
                .overlay(Capsule().stroke(Color.white.opacity(0.5)))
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
                AsyncImage(url: URL(string: ((landscape ? (m.background ?? m.poster) : (m.poster ?? m.background)) ?? "").hiRes)) { img in
                    img.resizable().scaledToFill()
                } placeholder: { Color.clear }
                .frame(width: size.width, height: h).clipped()
            }
            LinearGradient(colors: [.clear, Theme.bg.opacity(0.6), Theme.bg], startPoint: .center, endPoint: .bottom)
            if let m = meta {
                VStack(alignment: .leading, spacing: 10) {
                    if let l = m.logo, let u = URL(string: l) {
                        AsyncImage(url: u) { img in img.resizable().scaledToFit() } placeholder: { Color.clear }
                            .frame(maxWidth: 260, maxHeight: 90, alignment: .leading)
                    } else {
                        Text(m.name).font(.system(size: 30, weight: .heavy)).foregroundColor(.white)
                    }
                    Text([m.yearText, m.imdbRating.map { "★ \($0)" }, (m.genres ?? []).prefix(3).joined(separator: " · ")]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  •  "))
                        .font(.footnote).foregroundColor(.white.opacity(0.85))
                    if let d = m.description, !d.isEmpty {
                        Text(d).font(.footnote).foregroundColor(.white.opacity(0.8)).lineLimit(3).frame(maxWidth: 520, alignment: .leading)
                    }
                    HStack(spacing: 10) {
                        NavigationLink(value: m) {
                            Label(app.t("play"), systemImage: "play.fill").font(.subheadline.bold())
                                .padding(.horizontal, 24).padding(.vertical, 10)
                                .background(Color.white).foregroundColor(.black).cornerRadius(8)
                        }
                        Button { app.toggleFavorite(m) } label: {
                            Image(systemName: app.isFavorite(m) ? "heart.fill" : "heart").font(.subheadline)
                                .padding(.horizontal, 14).padding(.vertical, 10).background(Color.white.opacity(0.22))
                                .foregroundColor(app.isFavorite(m) ? .pink : .white).cornerRadius(8)
                        }
                        Button { app.toggleWatchlist(m) } label: {
                            Label(app.t("myList"), systemImage: app.inWatchlist(m) ? "checkmark" : "plus").font(.subheadline)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .background(Color.white.opacity(0.22)).foregroundColor(.white).cornerRadius(8)
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 18)
            }
        }
        .frame(width: size.width, height: h)
    }
}

private struct CatalogRow: View {
    @EnvironmentObject var app: AppState
    let def: RowDef
    @State private var items: [Meta] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !items.isEmpty {
                Text(def.cat.name ?? def.cat.id).font(.headline).foregroundColor(Theme.text).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(items) { m in
                            NavigationLink(value: m) { PosterCard(meta: m) }
                        }
                    }.padding(.horizontal)
                }
            }
        }
        .task {
            let all = await AddonClient.catalog(def.addon, def.cat)
            if let p = app.current, p.kid { items = await Kids.filter(all, maxAge: p.kidMaxAge) } else { items = all }
        }
    }
}
