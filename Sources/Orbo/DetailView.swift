import SwiftUI

struct TrailerURL: Identifiable { let id = UUID(); let url: URL }

struct PlayRequest: Identifiable {
    let id = UUID()
    var meta: Meta
    var videoID: String
    var title: String
    var url: URL
    var start: Double
    var streams: [StreamItem] = []
    var fallback = false
    var extraSubs: [SubItem] = []
    var offline = false
    var chosen: StreamItem?
}

struct DetailView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.inDetailSheet) private var inDetailSheet
    @Environment(\.padBack) private var padBack
    @ObservedObject private var artLum = ArtLum.shared
    @Environment(\.dismiss) private var dismiss
    private let downloads = DownloadManager.shared   // not observed: progress ticks must not re-render this heavy page
    @State var meta: Meta
    @State private var season = 1
    @State private var logoSub: String?   // localized name printed under an original-language logo
    @State private var logoPatch: CGRect?   // iPad: where the logo's blur ellipse is (in "dtop"), the art blurs its own picture there
    @State private var playMenu = false   // long-press on Resume: choose a stream or forget the progress
    @State private var pickVideo: String?
    @State private var subChoice: SubChoice?
    @State private var pickTitle = ""
    @State private var streams: [StreamItem] = []
    @State private var loadingStreams = false
    @State private var play: PlayRequest?
    @State private var resolving = false
    @State private var downloadMode = false
    @State private var similar: [Meta] = []
    @State private var blocked = false
    @State private var info: TmdbInfo?
    @State private var openReview: TmdbInfo.Review?
    @State private var showAllReviews = false
    @State private var trailer: TrailerURL?
    @State private var openEps = Set<String>()

    init(meta: Meta) {
        if let c = DetailMemo.get(meta.id) {   // opened before in this session: show everything at once, refresh quietly
            _meta = State(initialValue: c.meta); _info = State(initialValue: c.info); _similar = State(initialValue: c.similar)
        } else if let c = MetaPrefetch.cached(meta.id) {   // prepared quietly while Home was showing
            _meta = State(initialValue: meta.merged(with: c))
        } else { _meta = State(initialValue: meta) }
    }

    /// Episodes shown: with "only released" on, only aired ones are hidden individually – a running season is never hidden.
    private var shownVideos: [Video] {
        let all = meta.videos ?? []
        guard app.current?.onlyReleased ?? false else { return all }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        let today = f.string(from: Date())
        return all.filter { v in
            guard let r = v.released, r.count >= 10 else { return true }
            return String(r.prefix(10)) <= today
        }
    }
    private var seasons: [Int] {
        Array(Set(shownVideos.compactMap { $0.season }.filter { $0 >= 0 })).sorted { ($0 == 0 ? 10_000 : $0) < ($1 == 0 ? 10_000 : $1) }
    }

    @State private var overviewOpen = false
    @State private var extraRatings: [(String, String)] = []
    private var overview: String {
        if meta.fromCinesense, let c = meta.description, !c.isEmpty { return c }
        return (info?.overview.isEmpty == false ? info?.overview : nil) ?? meta.description ?? ""
    }

    private func imdbBadge(_ r: String) -> some View {
        HStack(spacing: 5) {
            Text("IMDb").font(.system(size: 11, weight: .black)).foregroundColor(.black)
                .padding(.horizontal, 5).padding(.vertical, 2).background(Color(hex: 0xF5C518), in: RoundedRectangle(cornerRadius: 4))
            Text(r).font(.footnote.weight(.semibold)).foregroundColor(Theme.text)
        }.lineLimit(1).fixedSize()
    }

    private var ratingIcon: String {
        switch app.rating(meta) { case 1: return "hand.thumbsdown.fill"; case 3: return "heart.fill"; case 2: return "hand.thumbsup.fill"; default: return "hand.thumbsup.fill" }
    }

    private func rateButton(_ icon: String, _ v: Int) -> some View {
        Button { app.rate(meta, v) } label: {
            Image(systemName: icon).font(.system(size: 17))
                .foregroundColor(app.rating(meta) == v ? (v == 3 ? .pink : Theme.light) : .white.opacity(0.85))
                .frame(width: 46, height: 38)
        }
    }

    private var center: Bool { !AppState.isPad }
    private var typeLine: String {
        let g = ((meta.fromCinesense ? meta.genres : nil) ?? (info?.genres.isEmpty == false ? info?.genres : nil) ?? meta.genres) ?? []
        return ([meta.isSeries ? app.tr("Phim bộ", "TV Show") : app.tr("Phim", "Movie")] + g.prefix(2)).joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { geo in
            let artH = AppState.isPad ? min(640, geo.size.height * 0.9 - 57) : geo.size.height * 0.9 - 57
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Orbo Glass: tall art (no title text) that scrolls up at half speed and stretches when pulled down; the info sits on a frosted fade over its lower part
                    ZStack(alignment: AppState.isPad ? .bottomLeading : .bottom) {
                        DetailArt(meta: meta, width: geo.size.width, height: artH, patch: logoPatch)
                        glassInfo
                    }
                    .frame(width: geo.size.width, height: artH)
                    .coordinateSpace(name: "dtop")
                    .onPreferenceChange(LogoPatchKey.self) { logoPatch = $0 }
                    VStack(alignment: .leading, spacing: 30) {
                        if meta.isSeries, !seasons.isEmpty { episodesSection }
                        if let t = info?.trailers, !t.isEmpty {
                            rowSection(app.t("trailers")) { ForEach(trailerOrder(t)) { trailerCard($0) } }
                        }
                        if !similar.isEmpty {
                            rowSection(app.t("moreLikeThis")) { ForEach(similar) { m in MetaLink(m) { PosterCard(meta: m) } } }
                        }
                        detailsTab.padding(.horizontal, 20)
                        Color.clear.frame(height: 80)
                    }
                    .padding(.top, 8).frame(width: geo.size.width, alignment: .leading).background(Theme.bg)
                }
                .frame(width: geo.size.width)
            }
            .coordinateSpace(name: "dscroll")
        }
        .background(Theme.bg.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        // Back + Cast are our own buttons over the page, not system bar items: the system bar came back empty after a
        // cancelled swipe-down (zoom) dismiss, and its glass wrapped the cast circle in a second frame (APP_SPEC 5.1, 16.7).
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            if !inDetailSheet || AppState.isPad {   // iPad panel: same chevron + cast, the chevron goes back one page or closes the panel
                HStack {
                    Button { if inDetailSheet { padBack() } else { dismiss() } } label: {
                        Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundColor(.white).cornerCircle(44)
                    }.accessibilityLabel(app.t("back"))
                    Spacer()
                    CastCornerButton(size: 44)
                }.padding(.horizontal, 16).padding(.top, 4)
            }
        }
        .navigationDestination(for: PersonRef.self) { PersonView(ref: $0) }
        .task {
            if let p = app.current, p.kid {
                let a = await Kids.minAge(imdb: meta.imdbID, type: meta.type)
                if a == nil || a! > p.kidMaxAge { blocked = true; return }
            }
            if MetaPrefetch.cached(meta.id) == nil, let c = await MetaPrefetch.load(meta.id) { meta = meta.merged(with: c) }   // saved on disk from an earlier visit
            if let full = await AddonClient.meta(app.addons, type: meta.type, id: meta.imdbID) { meta = meta.merged(with: full) }
            if let s = seasons.first, !seasons.contains(season) { season = s }
            if let ns = nextVideo?.season, seasons.contains(ns) { season = ns }
            // warm the stream lists so Play is instant (movie / the episode that would start)
            let warmID = meta.isSeries ? firstEpisode() : meta.id
            let wp = app.current?.stream ?? StreamPrefs()
            let warmAddons = app.addons.filter { wp.allowedAddons.isEmpty || wp.allowedAddons.contains($0.id) }, warmType = meta.type, warmYear = meta.yearInt, warmName = meta.name
            Task.detached(priority: .utility) { _ = await AddonClient.collectStreams(warmAddons, type: warmType, id: warmID, wait: 20, year: warmYear, title: warmName) }
            if app.pendingDownload == meta.id {
                app.pendingDownload = nil
                startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name, download: true)
            }
            async let sim: Void = loadSimilar()
            async let inf: Void = loadInfo()
            _ = await (sim, inf)
            DetailMemo.set(meta.id, meta: meta, info: info, similar: similar)
        }
        .sheet(item: $subChoice) { c in
            DownloadSubsSheet(choice: c) { picked in
                subChoice = nil
                guard let picked else { return }
                let all = c.ext + c.own
                startDownload(c.stream, vid: c.vid, subs: all.filter { picked.contains($0.url) })
            }
        }
        .sheet(item: Binding(get: { pickVideo.map { PickID(id: $0) } }, set: { if $0 == nil { pickVideo = nil } })) { _ in
            NavigationStack { streamList }
        }
        .overlay { if blocked { ZStack { Theme.bg; Text(app.t("blockedKid")).foregroundColor(Theme.text) }.ignoresSafeArea() } }
        .overlay { if resolving { ZStack { Color.black.opacity(0.6); VStack(spacing: 10) { ProgressView(); Text(app.t("findingSources")).font(.footnote) } }.ignoresSafeArea() } }
        .onChange(of: play?.id) { _ in if let r = play { play = nil; app.playing = r } }   // shown by the root (APP_SPEC 6.12)
        .fullScreenCover(item: $trailer) { u in SafariView(url: u.url).ignoresSafeArea() }
    }


    private func loadSimilar() async {
        var r = await TmdbDetail.similar(imdb: meta.imdbID, series: meta.isSeries, lang: app.lang)
        if let p = app.current, p.kid { r = await Kids.filter(r, maxAge: p.kidMaxAge) }
        r = app.unhidden(r.filter { $0.id != meta.id })
        if !r.isEmpty { similar = r; return }
        if let g = meta.genres?.first, let cat = Addon.cinemeta.catalogs.first(where: { $0.type == meta.type }) {
            similar = app.unhidden(await AddonClient.catalog(Addon.cinemeta, cat, genre: g).filter { $0.id != meta.id })
        }
    }

    private func loadRatings() async {
        let ud = UserDefaults.standard
        let wanted = ["tomatoes", "tomatoesaudience", "metacritic", "trakt", "letterboxd", "tmdb"].filter { ud.bool(forKey: "rate_" + $0) }
        guard !wanted.isEmpty, let key = ud.string(forKey: "mdblistKey"), !key.isEmpty,
              case let urlS = "https://api.mdblist.com/imdb/\(meta.isSeries ? "show" : "movie")/\(meta.imdbID)?apikey=\(key)",
              let d = await { () -> Data? in
                  if let c = await ResponseCache.shared.get(urlS) { return c }
                  guard let n = await Inflight.shared.data(urlS, { try? await Net.data(urlS) }) else { return nil }
                  await ResponseCache.shared.set(urlS, n); return n
              }(),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let arr = j["ratings"] as? [[String: Any]] else { return }
        let names = ["tomatoes": "🍅 RT", "tomatoesaudience": "🍿", "metacritic": "MC", "trakt": "Trakt", "letterboxd": "LB", "tmdb": "TMDB"]
        var out: [(String, String)] = []
        for (k, n) in names.sorted(by: { $0.key < $1.key }) where wanted.contains(k) {
            guard let r = arr.first(where: { ($0["source"] as? String) == k }) else { continue }
            let v: Double? = (r["value"] as? Double) ?? (r["value"] as? Int).map(Double.init)
            if let v, v > 0 { out.append((n, k == "letterboxd" || k == "tmdb" ? String(format: "%.1f", v) : String(Int(v.rounded())) + (["tomatoes", "tomatoesaudience", "trakt", "metacritic"].contains(k) ? "%" : ""))) }
        }
        extraRatings = out
    }

    private func loadInfo() async {
        Task { await loadRatings() }
        info = await TmdbDetail.load(imdb: meta.imdbID, series: meta.isSeries, lang: app.lang, seasons: seasons)
        // Episodes TMDB knows but the addons don't (e.g. a season that just started) are added; addon entries win on conflicts.
        if meta.isSeries, let extra = info?.extraVideos, !extra.isEmpty {
            var vids = meta.videos ?? []
            var index: [String: Int] = [:]
            for (i, v) in vids.enumerated() { index["\(v.season ?? -1)x\(v.episode ?? -1)"] = i }
            for v in extra {
                let key = "\(v.season ?? -1)x\(v.episode ?? -1)"
                if let i = index[key] {
                    // same episode known to both: take the earlier air date (an addon may carry a wrong / placeholder future date)
                    if let t = v.released, t.count >= 10, (vids[i].released ?? "9999").prefix(10) > t.prefix(10) { vids[i].released = t }
                    if vids[i].title == nil || vids[i].title?.isEmpty == true { vids[i].title = v.title }
                } else { vids.append(v); index[key] = vids.count - 1 }
            }
            meta.videos = vids
        }
    }

    // MARK: Orbo Glass pieces

    private var nextVideo: Video? {
        guard meta.isSeries else { return nil }
        let id = firstEpisode()
        return shownVideos.first { $0.id == id }
    }

    private var glassInfo: some View {
        VStack(alignment: center ? .center : .leading, spacing: AppState.isPad ? 16 : 12) {
            LogoView(meta: meta, maxWidth: center ? 290 : (AppState.isPad ? 280 : 340), maxHeight: center ? 110 : (AppState.isPad ? 110 : 120), font: .system(size: 34, weight: .heavy), alignment: center ? .center : .leading, bgLum: AppState.isPad ? artLum.lum[meta.id] : nil, fit: AppState.isPad && !center, blurPatch: AppState.isPad && !center, onSub: { logoSub = $0 })
            // Cane 31/12: localized name under an original-language logo (shadow only, no blur)
            if let logoSub { Text(logoSub).font(.system(size: 17, weight: .bold)).foregroundColor(.white).multilineTextAlignment(center ? .center : .leading).shadow(color: .black.opacity(0.9), radius: 1.5, y: 1).shadow(color: .black.opacity(0.7), radius: 6).padding(.top, -4) }
            Text(typeLine).font(.system(size: 16)).foregroundColor(.white.opacity(0.92))
            HStack(spacing: 12) {
                GlassPlayPill(title: playLabel, wide: center)
                    .contentShape(Capsule())
                    .onTapGesture { startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name) }
                    .onLongPressGesture(minimumDuration: 0.5) { if resuming { Haptic.select(); playMenu = true } else { startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name, manual: true) } }
                    .confirmationDialog(playLabel, isPresented: $playMenu, titleVisibility: .hidden) {
                        Button(app.t("streams")) { startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name, manual: true) }
                        Button(app.tr("Xóa tiến độ xem", "Remove watch progress"), role: .destructive) { app.clearProgressFor(meta.id) }
                    }
                GlassCircleButton(icon: app.inWatchlist(meta) ? "checkmark" : "plus") { app.toggleWatchlist(meta) }
                if !meta.isSeries {   // one download icon next to +, same size and glass
                    DownloadRing(videoID: meta.id, size: 22, pad: 14) { startPick(meta.id, title: meta.name, download: true) }
                        .glassFill(Circle())
                }
            }
            if !overview.isEmpty { descBlock }
            MetaFlow(spacing: 10, lineSpacing: 6) {
                if let y = meta.yearText { Text([y, meta.runtime].compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundColor(.white.opacity(0.85)) }
                else if let r = meta.runtime { Text(r).font(.footnote).foregroundColor(.white.opacity(0.85)) }
                if let r = meta.imdbRating, UserDefaults.standard.object(forKey: "rate_imdb") as? Bool ?? true { imdbBadge(r) }
                ForEach(extraRatings, id: \.0) { r in
                    HStack(spacing: 4) { Text(r.0).font(.system(size: 11, weight: .bold)).foregroundColor(.white.opacity(0.7)); Text(r.1).font(.footnote.weight(.semibold)).foregroundColor(.white) }.lineLimit(1).fixedSize()
                }
                rateMenu
            }
            .frame(maxWidth: .infinity, alignment: center ? .center : .leading)
        }
        .padding(.leading, AppState.isPad ? 60 : 20).padding(.trailing, 20).padding(.top, 70).padding(.bottom, AppState.isPad ? 40 : 20)
        .shadow(color: .black.opacity(AppState.isPad ? 0.55 : 0), radius: 6, y: 1)   // text stays readable on bright pictures (iPad, Apple TV style)
        .frame(maxWidth: AppState.isPad ? 580 : .infinity, alignment: center ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: center ? .center : .leading)
        .background(alignment: .bottom) {
            if !AppState.isPad { ZStack {
                Rectangle().fill(.ultraThinMaterial)
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.16)))
                    .padding(.top, 62)   // the blur starts level with the logo, not 70 pt above it (Cane 22/12)
                LinearGradient(colors: [.clear, Theme.bg.opacity(0.72), Theme.bg], startPoint: .top, endPoint: .bottom)
            } }
        }
    }

    /// Two lines; THÊM (MORE) at the end of the second line opens the rest, ẨN (LESS) closes it.
    private var descBlock: some View {
        let long = overview.count > 90
        let lines = AppState.isPad ? 3 : 2
        return VStack(alignment: .trailing, spacing: 2) {
            Text(overview).font(.system(size: 16)).foregroundColor(.white.opacity(0.78)).lineLimit(overviewOpen ? nil : lines)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .bottomTrailing) {
                    if long && !overviewOpen {
                        Text(app.tr("THÊM", "MORE")).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                            .padding(.leading, 28).background(LinearGradient(colors: [.clear, Theme.bg.opacity(0.9)], startPoint: .leading, endPoint: UnitPoint(x: 0.4, y: 0.5)))
                    }
                }
            if long && overviewOpen { Text(app.tr("ẨN", "LESS")).font(.system(size: 14, weight: .bold)).foregroundColor(.white) }
        }
        .contentShape(Rectangle())
        .onTapGesture { if long { Haptic.select(); withAnimation(.spring(response: 0.4, dampingFraction: 0.88)) { overviewOpen.toggle() } } }
    }

    private var rateMenu: some View {
        Menu {
            Button { app.rate(meta, 1) } label: { Label(app.t("dislike"), systemImage: "hand.thumbsdown.fill") }
            Button { app.rate(meta, 2) } label: { Label(app.t("like"), systemImage: "hand.thumbsup.fill") }
            Button { app.rate(meta, 3) } label: { Label(app.t("love"), systemImage: "heart.fill") }
        } label: {
            Image(systemName: ratingIcon).font(.system(size: 14, weight: .semibold))
                .foregroundColor(app.rating(meta) == 3 ? .pink : .white)
                .frame(width: 38, height: 24).glassFill(Capsule())
        }
    }

    private func seasonName(_ s: Int) -> String { s == 0 ? app.t("specials") : "\(app.t("season")) \(s)" }

    private var episodesSection: some View {
        let eps = shownVideos.filter { $0.season == season }.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }
        return VStack(alignment: .leading, spacing: 12) {
            Menu {
                ForEach(seasons, id: \.self) { s in
                    Button { Haptic.select(); season = s } label: { if s == season { Label(seasonName(s), systemImage: "checkmark") } else { Text(seasonName(s)) } }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(seasonName(season)).font(.system(size: 22, weight: .bold))
                    if seasons.count > 1 { Image(systemName: "chevron.down").font(.system(size: 14, weight: .semibold)).foregroundColor(.white.opacity(0.6)) }
                }.foregroundColor(.white)
            }.disabled(seasons.count < 2).padding(.horizontal, 20)
            // one glass card per episode, all the same size; the summary grows downwards with THÊM / ẨN
            if AppState.isPad {
                // tablet: a horizontal row of boxes, one per episode (picture on top, summary under it; MORE grows the box downwards)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) { ForEach(eps) { v in episodeRow(v) } }.padding(.horizontal, 20)
                }
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(eps) { v in episodeRow(v) }
                }.padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder private func episodeMenu(_ v: Video, _ title: String) -> some View {
        Button { startPick(v.id, title: title) } label: { Label(app.t("play"), systemImage: "play.fill") }
        Button { startPick(v.id, title: title, manual: true) } label: { Label(app.t("streams"), systemImage: "list.bullet") }
        Button { startPick(v.id, title: title, download: true) } label: { Label(app.t("download"), systemImage: "arrow.down.circle") }
        if app.current?.history.contains(where: { $0.videoID == v.id && !$0.completed }) == true {
            Button(role: .destructive) { Haptic.select(); app.clearProgress(v.id) } label: { Label(app.tr("Xóa tiến độ xem", "Remove watch progress"), systemImage: "xmark.circle") }
        }
    }

    private func episodeRow(_ v: Video) -> some View {
        let epTitle = "\(meta.name) S\(v.season ?? 0)E\(v.episode ?? 0)"
        let extra = info?.episodeStills[v.season ?? 0]?[v.episode ?? 0]
        let still = extra?.still ?? v.thumbnail
        let text = (extra?.overview?.isEmpty == false ? extra?.overview : nil) ?? v.overview ?? ""
        let open = openEps.contains(v.id)
        let hi = app.current?.history.first(where: { $0.videoID == v.id })
        let done = app.current?.history.contains(where: { $0.videoID == v.id && $0.completed }) == true
        let imgW: CGFloat = AppState.isPad ? 316 : 136
        return VStack(alignment: .leading, spacing: 10) {
            AnyLayout(AppState.isPad ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))) {
                CachedImage(url: still, maxPixel: 480) { Theme.surface }
                    .frame(width: imgW, height: imgW * 0.625).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(Image(systemName: "play.circle").font(.title2).foregroundColor(.white.opacity(0.85)))
                    .overlay(alignment: .topTrailing) {
                        if done {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                                .frame(width: 22, height: 22).background(Circle().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)).padding(6)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let hi, !hi.completed, hi.progress > 0.01 {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.25))
                                    Capsule().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * hi.progress)
                                }
                            }.frame(height: 4).padding(.horizontal, 8).padding(.bottom, 8)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(app.tr("TẬP", "EPISODE")) \(v.episode ?? 0)").font(.system(size: 12, weight: .semibold)).foregroundColor(.white.opacity(0.6))
                    Text(v.title ?? "").font(.system(size: 16, weight: .semibold)).foregroundColor(.white).lineLimit(2)
                        .frame(minHeight: AppState.isPad ? UIFont.systemFont(ofSize: 16, weight: .semibold).lineHeight * 2 : 0, alignment: .topLeading)   // tablet: every box is as tall as the others, a short title leaves room for a second line
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.system(size: 10))
                        if let r = extra?.runtime { Text("\(r) \(app.t("min"))").font(.caption) }
                        Spacer(minLength: 0)
                        Button { startPick(v.id, title: epTitle, download: true) } label: { Image(systemName: "arrow.down.circle").font(.system(size: 17, weight: .regular)).foregroundColor(.white.opacity(0.9)).frame(width: 34, height: 28).contentShape(Rectangle()) }
                        Menu { episodeMenu(v, epTitle) } label: { Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundColor(.white.opacity(0.9)).frame(width: 34, height: 28).contentShape(Rectangle()) }
                    }.foregroundColor(.white.opacity(0.7))
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if !text.isEmpty {
                Text(text).font(.footnote).foregroundColor(.white.opacity(0.75)).lineLimit(open ? nil : (AppState.isPad ? 3 : 2)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: AppState.isPad && !open ? UIFont.preferredFont(forTextStyle: .footnote).lineHeight * 3 : 0, alignment: .topLeading)   // tablet: a short summary leaves room for 3 lines
                    .overlay(alignment: .bottomTrailing) {
                        if text.count > 90 {
                            Text(open ? app.tr("ẨN", "LESS") : app.tr("THÊM", "MORE")).font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                                .padding(.leading, 22).background(open ? AnyShapeStyle(Color.clear) : AnyShapeStyle(LinearGradient(colors: [.clear, Color(white: 0.1)], startPoint: .leading, endPoint: UnitPoint(x: 0.45, y: 0.5))))
                        }
                    }
            }
        }
        .padding(12)
        .frame(width: AppState.isPad ? 340 : nil, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.07)))
        .glassEdge(18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { startPick(v.id, title: epTitle) }
        .overlay(alignment: .bottomTrailing) {
            if text.count > 90 {
                Color.clear.frame(width: 64, height: 30).contentShape(Rectangle())
                    .onTapGesture { Haptic.select(); withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { if open { openEps.remove(v.id) } else { openEps.insert(v.id) } } }
            }
        }
        .contextMenu { episodeMenu(v, epTitle) }
    }

    private func rowSection<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 22, weight: .bold)).foregroundColor(.white).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) { HStack(alignment: .top, spacing: 12) { content() }.padding(.horizontal, 20) }
        }
    }

    /// Official trailers first.
    private func trailerOrder(_ l: [TmdbInfo.Trailer]) -> [TmdbInfo.Trailer] {
        func score(_ t: TmdbInfo.Trailer) -> Int { t.name.lowercased().contains("official trailer") ? 0 : (t.name.lowercased().contains("trailer") ? 1 : 2) }
        return l.enumerated().sorted { score($0.element) != score($1.element) ? score($0.element) < score($1.element) : $0.offset < $1.offset }.map { $0.element }
    }

    private func trailerCard(_ t: TmdbInfo.Trailer) -> some View {
        Button {
            if let u = URL(string: "https://www.youtube.com/watch?v=\(t.key)") { Haptic.tap(); trailer = TrailerURL(url: u) }
        } label: {
            ZStack(alignment: .bottomLeading) {
                CachedImage(url: "https://i.ytimg.com/vi/\(t.key)/hq720.jpg", maxPixel: 700, fallback: "https://i.ytimg.com/vi/\(t.key)/mqdefault.jpg") { Theme.surface }
                    .frame(width: 250, height: 172).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: UnitPoint(x: 0.5, y: 0.5), endPoint: .bottom)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    Image(systemName: "play.fill").font(.system(size: 11)).foregroundColor(.white.opacity(0.85))
                }.padding(.horizontal, 14).padding(.bottom, 12)
            }
            .frame(width: 250, height: 172).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).glassEdge(16)
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var detailsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let t = info?.tagline, !t.isEmpty { Text(t).font(.callout.italic()).foregroundColor(Theme.text.opacity(0.8)) }
            if info == nil { ProgressView().frame(maxWidth: .infinity) }
            if let cast = info?.cast, !cast.isEmpty { section(app.t("castTitle")) { personRow(cast.map { ($0.id, $0.name, $0.role, $0.photo, false) }) } }
            if let crew = info?.crew, !crew.isEmpty { section(app.t("crew")) { personRow(crew.map { ($0.id, $0.name, $0.role, $0.photo, false) }) } }
            if let co = info?.companies, !co.isEmpty {
                section(app.t("production")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(co) { c in
                                NavigationLink(value: PersonRef(id: c.id, name: c.name, company: true, photo: c.logo)) {
                                    Group {
                                        if let l = c.logo, let u = URL(string: l) {
                                            AsyncImage(url: u) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                                                .frame(width: 64, height: 26)
                                        } else { Text(c.name).font(.caption.weight(.semibold)).foregroundColor(.black).lineLimit(1) }
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 10).background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                }
            }
            if let rv = info?.reviews, !rv.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(app.t("reviews")).font(.headline).foregroundColor(Theme.text)
                        Spacer()
                        if rv.count > 1 { Button(app.tr("Xem tất cả", "See all")) { showAllReviews = true }.font(.subheadline).foregroundColor(Theme.light) }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(rv) { r in
                                Button { openReview = r } label: { reviewCard(r, lines: 4).frame(width: 260, alignment: .topLeading) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .sheet(item: $openReview) { r in
                    ScrollView { reviewCard(r, lines: nil).padding() }.background(Theme.bg.ignoresSafeArea()).presentationDetents([.medium, .large])
                }
                .sheet(isPresented: $showAllReviews) {
                    ScrollView { VStack(spacing: 10) { ForEach(rv) { r in reviewCard(r, lines: nil) } }.padding() }.background(Theme.bg.ignoresSafeArea())
                }
            }
        }
    }

    private func reviewCard(_ r: TmdbInfo.Review, lines: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(r.author).font(.footnote.bold()).foregroundColor(Theme.text); if let x = r.rating { Text("★ \(Int(x))/10").font(.caption).foregroundColor(Theme.light) } }
            Text(r.text).font(.footnote).foregroundColor(Theme.text.opacity(0.75)).lineLimit(lines)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.surface.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline).foregroundColor(Theme.text); content() }
    }

    private func personRow(_ p: [(Int, String, String, String?, Bool)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(p.enumerated()), id: \.offset) { _, x in
                    NavigationLink(value: PersonRef(id: x.0, name: x.1, company: x.4, photo: x.3)) {
                        VStack(spacing: 4) {
                            AsyncImage(url: URL(string: x.3 ?? "")) { $0.resizable().scaledToFill() } placeholder: {
                                ZStack { Theme.surface; Image(systemName: "person.fill").foregroundColor(Theme.light) }
                            }.frame(width: 72, height: 72).clipShape(Circle())
                            Text(x.1).font(.caption2.weight(.semibold)).foregroundColor(Theme.text).lineLimit(2).multilineTextAlignment(.center).frame(width: 82)
                            Text(x.2).font(.system(size: 10)).foregroundColor(Theme.text.opacity(0.55)).lineLimit(1).frame(width: 82)
                        }
                    }
                }
            }
        }
    }

    private struct PickID: Identifiable { let id: String }

    /// "Continue from 43:40" (series: "Continue S1 E2 · 43:40") when there is a half-watched entry in the history.
    private var resuming: Bool {
        let id = meta.isSeries ? firstEpisode() : meta.id
        guard let h = app.current?.history.first(where: { $0.videoID == id }) else { return false }
        return h.position > 30 && h.progress < 0.95
    }
    private var playLabel: String {
        let id = meta.isSeries ? firstEpisode() : meta.id
        guard let h = app.current?.history.first(where: { $0.videoID == id }), h.position > 30, h.progress < 0.95 else { return app.t("play") }
        let s = Int(h.position), t = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
        let parts = id.split(separator: ":")
        if meta.isSeries, parts.count >= 3 { return app.trf("Tiếp tục S%@ E%@ · %@", "Continue S%@ E%@ · %@", parts[1], parts[2], t) }
        return app.trf("Tiếp tục từ %@", "Continue from %@", t)
    }

    private func firstEpisode() -> String {
        let v = (meta.videos ?? []).filter { ($0.season ?? 0) > 0 }.sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
        // last watched episode: resume it if unfinished, else the episode after it (spec 5.1.4); no history = S1E1
        guard let h = app.current?.history.filter({ $0.imdb == meta.imdbID && $0.videoID != meta.id }).max(by: { $0.watchedAt < $1.watchedAt }) else { return v.first?.id ?? meta.id }
        guard let i = v.firstIndex(where: { $0.id == h.videoID }) else { return h.videoID }
        return h.completed && i + 1 < v.count ? v[i + 1].id : h.videoID
    }

    private func startPick(_ videoID: String, title: String, manual: Bool = false, download: Bool = false) {
        downloadMode = download
        let manual = manual || download
        let prefs = app.current?.stream ?? StreamPrefs()
        pickTitle = title
        let start = app.current?.history.first { $0.videoID == videoID }.map { $0.progress < 0.95 ? $0.position : 0 } ?? 0
        let auto = !manual && prefs.mode != "manual" && (prefs.scope == "all" || (prefs.scope == "movies" && !meta.isSeries) || (prefs.scope == "series" && meta.isSeries))
        if !manual, prefs.reuseLast, let link = app.current?.lastLinks[videoID], let u = URL(string: link) {
            play = PlayRequest(meta: meta, videoID: videoID, title: title, url: u, start: start, streams: [], fallback: prefs.fallback)
            return
        }
        let addons = app.addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
        if auto {
            resolving = true
            Task {
                let all = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: prefs.timeout, year: meta.yearInt, title: meta.name)
                resolving = false
                let ranked = StreamPicker.order(all, prefs, pick: app.seriesPick(meta))
                if let first = ranked.first, let u = first.url {
                    play = PlayRequest(meta: meta, videoID: videoID, title: title, url: u, start: start, streams: ranked, fallback: prefs.fallback, extraSubs: first.subs, chosen: first)
                } else {
                    streams = all; loadingStreams = false; pickVideo = videoID
                }
            }
        } else if download {
            // Download: one playable source starts at once; several open the list to choose from.
            resolving = true
            Task {
                let all = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: 25, year: meta.yearInt, title: meta.name)
                resolving = false
                let ok = all.filter { $0.playable }
                if ok.count == 1, let only = ok.first { beginDownload(only, vid: videoID) }
                else { streams = all; loadingStreams = false; pickVideo = videoID }
            }
        } else {
            pickVideo = videoID; streams = []; loadingStreams = true
            Task {
                streams = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: 25, year: meta.yearInt, title: meta.name)
                loadingStreams = false
            }
        }
    }

    private func beginDownload(_ s: StreamItem, vid: String) {
        guard s.url != nil else { return }
        if UserDefaults.standard.bool(forKey: "askDownloadSubs") { Task { await offerSubs(s, vid: vid) } }
        else { startDownload(s, vid: vid, subs: nil) }
    }

    /// Opens the subtitle picker: external subtitle addons first, then subtitles shipped with the stream's own addon; only the languages from the subtitle settings, in that order.
    private func offerSubs(_ s: StreamItem, vid: String) async {
        let prefs = app.current?.subPriority ?? []
        func rank(_ l: String) -> Int? { prefs.firstIndex { Langs.matches(l, $0) } }
        let m = meta
        let net = await AddonClient.subtitles(app.addons, type: m.type, id: vid)
        let ext = net.filter { rank($0.lang) != nil }.sorted { (rank($0.lang) ?? 99) < (rank($1.lang) ?? 99) }
        let own = s.subs.filter { rank($0.lang) != nil }.sorted { (rank($0.lang) ?? 99) < (rank($1.lang) ?? 99) }
        if ext.isEmpty && own.isEmpty { startDownload(s, vid: vid, subs: []); return }
        var picked = Set<String>(), seen = Set<Int>()
        for x in ext + own { if let r = rank(x.lang), seen.insert(r).inserted { picked.insert(x.url) } }
        try? await Task.sleep(nanoseconds: 700_000_000)
        subChoice = SubChoice(stream: s, vid: vid, ext: ext, own: own, picked: picked)
    }

    private func startDownload(_ s: StreamItem, vid: String, subs: [SubItem]?) {
        guard let u = s.url else { return }
        let m = meta, title = pickTitle
        app.showToast(app.tr("Đã thêm vào tải xuống", "Added to downloads"))
        Task {
            var chosen: [SubItem]
            if let subs { chosen = subs } else {
                let net = await AddonClient.subtitles(app.addons, type: m.type, id: vid)
                chosen = s.subs
                for code in Array((app.current?.subPriority ?? []).prefix(2)) {
                    if let b = net.first(where: { Langs.matches($0.lang, code) }) { chosen.append(b) }
                }
            }
            var link = u
            if u.scheme == Debrid.scheme {   // debrid entry: turn it into the real https link first
                guard let real = await Debrid.resolve(u, videoID: vid) else { app.showToast(app.tr("Nguồn debrid không khả dụng", "Debrid source not available")); return }
                link = real
            }
            downloads.start(title: title, url: link, meta: m, videoID: vid, subs: chosen)
        }
    }

    private var streamList: some View {
        List {
            if loadingStreams { ProgressView() }
            if !loadingStreams && streams.filter({ $0.playable }).isEmpty {
                Text(app.t(app.addons.contains { $0.has("stream") } ? "noSource" : "noStreams")).foregroundColor(.secondary)
            }
            ForEach(StreamPicker.pickFirst(streams.filter { $0.playable }, app.seriesPick(meta))) { s in
                HStack {
                    Button {
                        let vid = pickVideo ?? meta.id
                        if downloadMode {
                            pickVideo = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { beginDownload(s, vid: vid) }
                            return
                        }
                        let start = app.current?.history.first { $0.videoID == vid }.map { $0.progress < 0.95 ? $0.position : 0 } ?? 0
                        pickVideo = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            let ranked = StreamPicker.order(streams, StreamPrefs(), pick: app.seriesPick(meta))
                            play = PlayRequest(meta: meta, videoID: vid, title: pickTitle, url: s.url!, start: start, streams: ranked,
                                               fallback: app.current?.stream.fallback ?? false, extraSubs: s.subs, chosen: s)
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(s.name).bold()
                            let l = s.info.label
                            if !l.isEmpty { Text(l).font(.caption.bold()).foregroundColor(Theme.accent) }
                            Text(s.detail).font(.caption).foregroundColor(.secondary).lineLimit(3)
                        }
                    }
                    Spacer()
                    if downloadMode { Image(systemName: "arrow.down.circle") }
                }
                .contextMenu {
                    if let u = s.url {
                        Button { UIPasteboard.general.string = u.absoluteString; Haptic.success(); app.showToast(app.tr("Đã sao chép link luồng", "Stream link copied")) } label: { Label(app.tr("Sao chép link luồng", "Copy stream link"), systemImage: "doc.on.doc") }
                    }
                }
            }
        }
        .navigationTitle(app.t("streams"))
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { pickVideo = nil } } }
    }
}


/// Titles an actor / crew member / production company is known for.
struct PersonView: View {
    @EnvironmentObject var app: AppState
    let ref: PersonRef
    @State private var info = PersonInfo()
    @State private var items: [KnownItem] = []
    @State private var loading = true
    @State private var bioOpen = false

    private func infoRow(_ icon: String, _ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundColor(Theme.text.opacity(0.5)).frame(width: 22)
            Text(k).foregroundColor(Theme.text.opacity(0.55)).frame(width: 82, alignment: .leading)
            Text(v).foregroundColor(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.subheadline)
    }

    private func born() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        guard let d = f.date(from: info.birthday) else { return info.birthday }
        let out = DateFormatter(); out.dateStyle = .long; out.locale = Locale(identifier: app.lang)
        let age = Calendar.current.dateComponents([.year], from: d, to: Date()).year ?? 0
        return "\(out.string(from: d)) (\(age))"
    }

    private var photoURL: URL? { URL(string: info.photo ?? ref.photo ?? "") }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .bottom, spacing: 16) {
                        if ref.company {
                            // company logos are wide: show them whole (fit) on a light card, never cropped to a poster
                            AsyncImage(url: photoURL) { $0.resizable().scaledToFit().padding(14) } placeholder: {
                                Image(systemName: "building.2").foregroundColor(.black.opacity(0.4))
                            }.frame(width: 150, height: 96).background(Color.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 14))
                        } else {
                            AsyncImage(url: photoURL) { $0.resizable().scaledToFill() } placeholder: {
                                ZStack { Theme.surface; Image(systemName: "person.fill").foregroundColor(Theme.light) }
                            }.frame(width: 118, height: 160).clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(ref.name).font(.largeTitle.bold()).foregroundColor(Theme.text).minimumScaleFactor(0.6).lineLimit(2)
                            if !info.department.isEmpty { Text(info.department).foregroundColor(Theme.text.opacity(0.7)) }
                            if info.movies + info.shows > 0 {
                                Text("\(info.movies) \(app.t("films"))   \(info.shows) \(app.t("series"))").font(.subheadline).foregroundColor(Theme.text.opacity(0.6))
                            }
                        }
                    }.padding(.top, 70)

                    if !info.birthday.isEmpty || !info.place.isEmpty || info.movies + info.shows > 0 {
                        VStack(alignment: .leading, spacing: 12) {
                            if !info.birthday.isEmpty { infoRow("calendar", app.t("born"), born()) }
                            if !info.place.isEmpty { infoRow("mappin.and.ellipse", app.t("birthplace"), info.place) }
                            if info.movies + info.shows > 0 { infoRow("film", app.t("credits"), "\(info.movies + info.shows)" + (info.since.isEmpty ? "" : " · " + app.t("since") + " " + info.since)) }
                        }.padding(16).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                    }
                    if !info.bio.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(app.t("biography")).font(.title3.bold()).foregroundColor(Theme.text)
                            Text(info.bio).font(.subheadline).foregroundColor(Theme.text.opacity(0.75)).lineLimit(bioOpen ? nil : 4)
                            if info.bio.count > 220 {
                                Button { withAnimation { bioOpen.toggle() } } label: {
                                    Label(bioOpen ? app.t("showLess") : app.t("showMore"), systemImage: bioOpen ? "chevron.up" : "chevron.down")
                                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                                        .background(Color.white.opacity(0.1), in: Capsule())
                                }.buttonStyle(.plain).foregroundColor(Theme.text)
                            }
                        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                    }
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    else if items.isEmpty { Text(app.t("noResults")).foregroundColor(Theme.text.opacity(0.6)) }
                    if !items.isEmpty {
                        Text(app.t("knownFor")).font(.title2.bold()).foregroundColor(Theme.text)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(items.prefix(10)) { k in
                                    MetaLink(k.meta) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            PosterCard(meta: k.meta)
                                            Text(k.meta.name).font(.subheadline.weight(.semibold)).foregroundColor(Theme.text).lineLimit(1)
                                            if !k.role.isEmpty { Text(k.role).font(.caption).foregroundColor(Theme.text.opacity(0.6)).lineLimit(1) }
                                            HStack(spacing: 6) {
                                                if !k.year.isEmpty { Text(k.year) }
                                                if let r = k.rating { Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(Color(hex: 0xF5C518)); Text(String(format: "%.1f", r)) }
                                            }.font(.caption).foregroundColor(Theme.text.opacity(0.6))
                                        }.frame(width: 130, alignment: .leading)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        if items.count > 10 {
                            Text(app.t("allTitles")).font(.title3.bold()).foregroundColor(Theme.text).padding(.top, 6)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 12) {
                                ForEach(items.dropFirst(10)) { k in MetaLink(k.meta) { PosterCard(meta: k.meta) } }
                            }
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 110)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if ref.company {
                var r = await TmdbDetail.known(for: ref, lang: app.lang)
                if let p = app.current, p.kid { r = await Kids.filter(r, maxAge: p.kidMaxAge) }
                items = app.unhidden(r).map { KnownItem(meta: $0, role: "", year: "", rating: nil) }
            } else {
                let (i, its) = await TmdbDetail.person(ref, lang: app.lang)
                info = i
                var metas = its.map { $0.meta }
                if let p = app.current, p.kid { metas = await Kids.filter(metas, maxAge: p.kidMaxAge) }
                let keep = Set(app.unhidden(metas).map { $0.id })
                items = its.filter { keep.contains($0.id) }
            }
            loading = false
        }
    }
}


/// Wraps its children onto new lines instead of squeezing them (year, runtime and rating badges never break inside).
struct MetaFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? .infinity, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(bounds.width, subviews)
        for (i, p) in r.points.enumerated() {
            let h = subviews[i].sizeThatFits(.unspecified).height
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y + (r.rowHeights[i] - h) / 2), proposal: .unspecified)   // centred in its line
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint], rowHeights: [CGFloat]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0
        var pts: [CGPoint] = []
        var rowStart = 0
        var heights = [CGFloat](repeating: 0, count: subviews.count)
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width {
                for j in rowStart..<i { heights[j] = rowH }
                rowStart = i; x = 0; y += rowH + lineSpacing; rowH = 0
            }
            pts.append(CGPoint(x: x, y: y))
            x += s.width + spacing; rowH = max(rowH, s.height); maxW = max(maxW, x - spacing)
        }
        for j in rowStart..<subviews.count { heights[j] = rowH }
        return (CGSize(width: maxW, height: y + rowH), pts, heights)
    }
}


struct SubChoice: Identifiable {
    let id = UUID()
    let stream: StreamItem
    let vid: String
    var ext: [SubItem]
    var own: [SubItem]
    var picked: Set<String>
}

/// Which subtitles to save with a download: external subtitle addons first, then the stream addon's own.
struct DownloadSubsSheet: View {
    @EnvironmentObject var app: AppState
    let choice: SubChoice
    let done: (Set<String>?) -> Void
    @State private var picked: Set<String>

    init(choice: SubChoice, done: @escaping (Set<String>?) -> Void) {
        self.choice = choice; self.done = done
        _picked = State(initialValue: choice.picked)
    }

    private func name(_ l: String) -> String { Langs.all.first { Langs.matches(l, $0.code) }?.name ?? l.uppercased() }

    private func row(_ x: SubItem) -> some View {
        Button {
            if picked.contains(x.url) { picked.remove(x.url) } else { picked.insert(x.url) }
            Haptic.select()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name(x.lang)).foregroundColor(Theme.text)
                    Text(x.addon).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: picked.contains(x.url) ? "checkmark.circle.fill" : "circle").foregroundColor(picked.contains(x.url) ? Theme.accent : .secondary)
            }
        }.buttonStyle(.plain)
    }

    var body: some View {
        NavigationStack {
            List {
                if !choice.ext.isEmpty { Section(app.tr("Phụ đề rời", "External subtitles")) { ForEach(choice.ext) { row($0) } } }
                if !choice.own.isEmpty { Section(app.tr("Phụ đề từ addon của luồng", "From the stream's addon")) { ForEach(choice.own) { row($0) } } }
                Section {
                    Button(app.tr("Tải xuống (\(picked.count) phụ đề)", "Download (\(picked.count) subtitles)")) { done(picked) }.bold()
                    Button(app.tr("Tải xuống không kèm phụ đề", "Download without subtitles")) { done([]) }
                }
            }
            .navigationTitle(app.tr("Phụ đề cho bản tải", "Subtitles for this download"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { done(nil) } } }
        }
        .presentationDetents([.medium, .large])
    }
}
