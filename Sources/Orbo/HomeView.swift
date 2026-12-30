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

/// Scroll position of the page (the top bar turns to glass as rows pass under it; the hero stretches). No pull-to-refresh (Cane 21/12): the page just bounces natively.
@MainActor
final class ScrollState: ObservableObject {
    @Published var y: CGFloat = 0
    func update(_ ny: CGFloat, _ tracking: Bool) { if abs(ny - y) > 0.5 { y = ny } }
}

struct HomeTopBar: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var scroll: ScrollState
    let onDownloads: () -> Void
    let onNotifs: () -> Void
    @AppStorage("updateBuild") private var updateBuild = 0

    private var barOpacity: Double { min(1, max(0, Double(scroll.y - 200) / 120)) }

    var body: some View {
        HStack(spacing: 12) {
            Text("ORBO").font(.custom("SFProDisplay-Ultralight", size: UIDevice.current.userInterfaceIdiom == .pad ? 32 : 22)).tracking(UIDevice.current.userInterfaceIdiom == .pad ? 6 : 4).foregroundColor(Theme.text)
            Spacer()
            Button(action: onDownloads) { Image(systemName: "arrow.down.to.line").font(.system(size: 17, weight: .semibold)).foregroundColor(.white).frame(width: 40, height: 40).contentShape(Circle()).glassFill(Circle()) }.buttonStyle(.plain)
            Button(action: onNotifs) { Image(systemName: updateBuild > 0 ? "bell.badge" : "bell").symbolRenderingMode(updateBuild > 0 ? .multicolor : .monochrome).font(.system(size: 17, weight: .semibold)).foregroundColor(.white).frame(width: 40, height: 40).contentShape(Circle()).glassFill(Circle()) }.buttonStyle(.plain)
        }
        .padding(.horizontal).padding(.top, 6).padding(.bottom, 8)
        // Transparent over the hero, turning into frosted glass once the rows scroll under it.
        .background(
            ZStack {
                Rectangle().fill(.regularMaterial).opacity(barOpacity)
                Theme.bg.opacity(0.35 * barOpacity)
            }.ignoresSafeArea(edges: .top)
        )
    }
}

struct HomeView: View {
    @Namespace private var zoomNS
    @EnvironmentObject var app: AppState
    @StateObject private var scroll = ScrollState()
    @State private var heroes: [Meta] = []
    @State private var rowsOpen = false
    @State private var heroProfile: UUID?
    @State private var heroLang = ""
    @State private var heroSig = ""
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
                let heroH = (geo.size.width > geo.size.height ? geo.size.height * 0.8 : geo.size.height * 0.78 - 57 + geo.safeAreaInsets.top)
                ZStack(alignment: .top) {
                    Theme.bg.ignoresSafeArea()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            GlassHeroPager(scroll: scroll, heroes: heroes, size: geo.size, height: heroH)
                            VStack(alignment: .leading, spacing: 0) {
                                LazyVStack(alignment: .leading, spacing: 0) {   // rows below the fold load only when they come near the screen
                                    // the hero loads first: rows start only once its first picture is in (or after 4 s at most)
                                    // a row is never 0 pt high: with several empty rows on top (new profile) the lazy stack built nothing at all
                                    if rowsOpen { ForEach(rowKeys, id: \.self) { k in VStack(spacing: 0) { homeRow(k) }.frame(minHeight: 1, alignment: .top) } }
                                }.padding(.top, 8)
                                .id(app.currentID)   // another profile: rows and their positions start over
                                Color.clear.frame(height: 110)
                            }
                            // solid black below the hero. Top-aligned: while the first rows are known to be empty the stack is short, and centred it sat below the
                            // screen, where a lazy stack never builds its rows, so Home stayed black (new profile, 25/12)
                            .frame(minHeight: geo.size.height, alignment: .top).background(Theme.bg)
                        }
                        .background(ScrollObserver { y, t in scroll.update(y, t) })
                    }
                    .ignoresSafeArea(edges: .top)
                    HomeTopBar(scroll: scroll, onDownloads: { showDownloads = true }, onNotifs: { showNotifs = true })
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
            app.syncCatalogRows()
            let sig = app.current?.heroKey(app.lang) ?? ""
            if heroProfile != app.currentID || heroLang != app.lang || heroSig != sig { heroes = []; heroProfile = app.currentID; heroLang = app.lang; heroSig = sig }
            // show the hero of the last visit at once; the fresh pick is saved for next time
            if heroes.isEmpty, let p = app.current, !p.kid {
                let old = await Snap.load(p.heroKey(app.lang))
                if !old.isEmpty { heroes = old }
            }
            await loadHero(replace: heroes.isEmpty)
            // Home is up: quietly prepare the top of the detail pages (low priority, never delays Home)
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { await MetaPrefetch.run(app, heroes: heroes) }
        }
        .task { try? await Task.sleep(nanoseconds: 4_000_000_000); rowsOpen = true }
        .task(id: heroes.first?.id) {
            guard !rowsOpen, let m = heroes.first else { return }
            if GlassArt.portraitDevice, let u = await GlassArt.url(m) { _ = await ImageLoader.load(u, maxPixel: 1400) }
            rowsOpen = true
        }
        .onChange(of: app.current?.addons) { _ in app.syncCatalogRows() }
        .onChange(of: app.langTick) { _ in   // language switch done (new language saved, caches dropped): rebuild the hero in the new language
            heroLang = app.lang; heroes = []
            Task { await loadHero() }
        }
    }

    @ViewBuilder private func homeRow(_ key: String) -> some View {
        let lang = app.lang
        let hasKey = !Config.tmdbKey.isEmpty
        let bearer = app.backend.accessToken
        let isKid = app.current?.kid == true   // kid profiles: no general trending / Netflix / platform tops, only the kids Top 10
        switch key {
        case "continue": ContinueRow()
        case "topMovies":
            if let kp = app.current, kp.kid {
                    Top10Row(title: app.tr("Top 10 phim cho bé", "Top 10 movies for kids"), shared: true, widgetSeries: false) { await SharedTop10.load(series: false, kidMaxAge: kp.kidMaxAge, onlyReleased: kp.onlyReleased, lang: lang, bearer: bearer) }
            } else if !isKid {
                    Top10Row(title: app.t("top10MoviesToday"), shared: true, widgetSeries: false) { await SharedTop10.load(series: false, kidMaxAge: nil, onlyReleased: app.current?.onlyReleased ?? false, lang: lang, bearer: bearer) }
            }
        case "topSeries":
            if let kp = app.current, kp.kid {
                    Top10Row(title: app.tr("Top 10 series cho bé", "Top 10 series for kids"), shared: true, widgetSeries: true) { await SharedTop10.load(series: true, kidMaxAge: kp.kidMaxAge, onlyReleased: kp.onlyReleased, lang: lang, bearer: bearer) }
            } else if !isKid {
                    Top10Row(title: app.t("top10SeriesToday"), shared: true, widgetSeries: true) { await SharedTop10.load(series: true, kidMaxAge: nil, onlyReleased: app.current?.onlyReleased ?? false, lang: lang, bearer: bearer) }
            }
        case "netflixMovies": if !isKid { Top10Row(series: false) }
        case "netflixSeries": if !isKid { Top10Row(series: true) }
        default:
            if key.hasPrefix("cat:"), let c = app.catalogRows.first(where: { $0.key == key }) {
                let label = ((c.cat.name ?? "") + " " + c.cat.id).lowercased()
                let isTop = ["top", "rank", "hạng", "netflix", "trending", "popular", "thịnh hành", "phổ biến"].contains { label.contains($0) }
                if !(isKid && isTop) { CatalogRow(addon: c.addon, cat: c.cat) }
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
        // same list the Top 10 row shows: shared snapshot, kid lists for kid profiles, date filter only when "only released" is on (both lists at once)
        let (kidAge, onlyRel, lang) = (p.kid ? p.kidMaxAge : nil, p.onlyReleased, app.lang)
        let tops: [(Int, [Meta])] = await withTaskGroup(of: (Int, [Meta]).self) { g in
            for (i, k) in wantTops.enumerated() {
                g.addTask { (i, Array((await SharedTop10.load(series: k == "topSeries", kidMaxAge: kidAge, onlyReleased: onlyRel, lang: lang, bearer: bearer)).prefix(10))) }
            }
            var o: [(Int, [Meta])] = []
            for await x in g { o.append(x) }
            return o
        }
        for t in tops.sorted(by: { $0.0 < $1.0 }) { pool += t.1 }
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
        if heroes.isEmpty { heroes = picks }   // show the hero right away with the list data; the full details replace it below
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
        if replace || heroes.isEmpty { heroes = full }
    }
}

struct IMDbBadge: View {
    let rating: String
    @AppStorage("rate_imdb") private var shown = true   // Settings > Appearance > Ratings shown
    var body: some View {
        if shown { badge }
    }
    private var badge: some View {
        HStack(spacing: 4) {
            Text("IMDb").font(.system(size: 10, weight: .black)).foregroundColor(.black)
                .padding(.horizontal, 4).padding(.vertical, 1.5).background(Color(hex: 0xF5C518), in: RoundedRectangle(cornerRadius: 3))
            Text(rating).font(.footnote.weight(.semibold)).foregroundColor(.white)
        }
    }
}

/// "Continue watching" – Netflix-style landscape cards with an (i) and a (…) menu.
struct ContinueRow: View {
    @EnvironmentObject var app: AppState
    private var items: [HistItem] {
        var seen = Set<String>(); let hid = app.hiddenIDs
        return (app.current?.history ?? []).filter { !$0.completed && $0.position > 30 && $0.progress < 0.95 && !hid.contains($0.imdb) && seen.insert($0.imdb).inserted }.prefix(15).map { $0 }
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
        guard h.duration > 0 else { return nil }   // films and episodes alike (Cane 22/12)
        // same format as the web: "1g 11p còn lại" / "1h 11m left" (minutes rounded, at least 1)
        let m = max(1, Int(((h.duration - h.position) / 60).rounded()))
        let hours = m >= 60 ? "\(m / 60)" + app.tr("g ", "h ") : ""
        return "\(hours)\(m % 60)" + app.tr("p còn lại", "m left")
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
        let portrait = false   // Glass (21/12): Continue watching is always the wide card with a round ⋯ button
        let w: CGFloat = min(270, UIScreen.main.bounds.width * 0.62)   // smaller than the first Glass cut (Cane 21/12)
        VStack(spacing: 0) {
            Button { launch(m) } label: {
                ZStack(alignment: .bottom) {
                    if portrait {
                        PosterCard(meta: m, width: w, hideTitle: true, menu: false)
                        // the poster already carries the title logo: nothing is drawn over it
                    } else {
                        Theme.surface
                        FocusImage(url: URL(string: epVideo?.thumbnail ?? ""), fallbacks: [m.bgURL, m.poster], targetY: 0.4)
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 2) {
                            if let e = epLabel { Text(e).font(.system(size: 11, weight: .bold)).foregroundColor(.white.opacity(0.85)) }
                            Text(h.name).font(.system(size: 17, weight: .bold)).foregroundColor(.white).lineLimit(1)
                            if let t = epVideo?.title, isEpisode { Text(t).font(.system(size: 12, weight: .medium)).foregroundColor(.white.opacity(0.7)).lineLimit(1) }
                            bar.frame(width: w - 24).padding(.top, 4)   // as long as the card's picture (padding 12 each side)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(12)
                        if let l = leftText {
                            Text(l).font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.black.opacity(0.55)))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 14).padding(.trailing, 48).padding(.leading, 8)   // left of the round ⋯ button (32 pt + 8 + 8), never under it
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
            .contextMenu { actionItems(m) }
            .overlay(alignment: .topTrailing) {
                Menu { actionItems(m) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundColor(.white).frame(width: 32, height: 32).contentShape(Circle()).glassFill(Circle())
                }.padding(8)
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

    @ViewBuilder private func actionItems(_ m: Meta) -> some View {
                Button { if AppState.isPad { app.padDetail = m } else { goDetail = true } } label: { Label(app.t("details"), systemImage: "info.circle") }
                Button { app.toggleWatchlist(m) } label: { Label(app.inWatchlist(m) ? app.t("removeFromList") : app.t("addToList"), systemImage: app.inWatchlist(m) ? "checkmark" : "plus") }
                Button { app.markWatched(m) } label: { Label(app.t("markWatched"), systemImage: "eye") }
        Menu {
                    Button { app.rate(m, 1) } label: { Label(app.t("dislike"), systemImage: "hand.thumbsdown") }
                    Button { app.rate(m, 2) } label: { Label(app.t("like"), systemImage: "hand.thumbsup") }
                    Button { app.rate(m, 3) } label: { Label(app.t("love"), systemImage: "heart") }
                } label: { Label(app.t("rate"), systemImage: "star") }
                Button { Haptic.select(); app.clearProgressFor(h.imdb) } label: { Label(app.tr("Xóa tiến độ xem", "Remove watch progress"), systemImage: "arrow.counterclockwise") }
                Button { app.removeFromContinue(h.imdb) } label: { Label(app.t("removeRow"), systemImage: "xmark.circle") }
                Button(role: .destructive) { app.hide(m) } label: { Label(app.t("hideTitle"), systemImage: "eye.slash") }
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
            row("arrow.counterclockwise", app.tr("Xóa tiến độ xem", "Remove watch progress")) { app.clearProgressFor(h.imdb); sheet = false }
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
            if let r = await Resume.request(h, base: base, app: app) {
                if AppState.isPad { app.padDetail = base } else { goDetail = true }   // the detail page sits under the player: leaving the player lands on it (Cane 30/12)
                play = r
            }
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
        let all = await AddonClient.collectStreams(list, type: base.type, id: vid, wait: prefs.timeout, year: meta.yearInt, title: meta.name)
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
