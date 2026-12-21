import SwiftUI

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
    @Environment(\.dismiss) private var dismiss
    private let downloads = DownloadManager.shared   // not observed: progress ticks must not re-render this heavy page
    @State var meta: Meta
    @State private var season = 1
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
    @State private var tab = ""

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

    private var tabs: [(id: String, title: String)] {
        var t: [(String, String)] = []
        if meta.isSeries, !seasons.isEmpty { t.append(("episodes", app.t("episodes"))) }
        t.append(("details", app.t("detailsTab")))
        if !(info?.trailers.isEmpty ?? true) { t.append(("trailers", app.t("trailers"))) }
        if !similar.isEmpty { t.append(("similar", app.t("moreLikeThis"))) }
        return t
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
        switch app.rating(meta) { case 1: return "hand.thumbsdown.fill"; case 3: return "heart.fill"; case 2: return "hand.thumbsup.fill"; default: return "hand.thumbsup" }
    }

    private func rateButton(_ icon: String, _ v: Int) -> some View {
        Button { app.rate(meta, v) } label: {
            Image(systemName: icon).font(.system(size: 17))
                .foregroundColor(app.rating(meta) == v ? (v == 3 ? .pink : Theme.light) : .white.opacity(0.85))
                .frame(width: 46, height: 38)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // art from the very top, as originally (Cane 18/12: the lowered art + strip above looked unnatural); no pull-down past the top
                Theme.deep.frame(height: 360).frame(maxWidth: .infinity)
                    .overlay {
                        CachedImage(url: (meta.background ?? meta.poster ?? "").hiRes, maxPixel: 1500) { Color.clear }
                    }
                    .clipped()
                    .overlay { LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom) }
                    .overlay(alignment: .bottomLeading) {
                        Group {
                            LogoView(meta: meta, maxWidth: 240, maxHeight: 80, font: .title.bold())
                        }.padding(.horizontal, 16).padding(.bottom, 8)
                    }
                VStack(alignment: .leading, spacing: 14) {
                    MetaFlow(spacing: 10, lineSpacing: 6) {
                        if let y = meta.yearText { Text(y).font(.footnote).foregroundColor(Theme.text.opacity(0.8)) }
                        if let r = meta.runtime { Text(r).font(.footnote).foregroundColor(Theme.text.opacity(0.8)) }
                        if let r = meta.imdbRating, UserDefaults.standard.object(forKey: "rate_imdb") as? Bool ?? true { imdbBadge(r) }
                        ForEach(extraRatings, id: \.0) { r in
                            HStack(spacing: 4) { Text(r.0).font(.system(size: 11, weight: .bold)).foregroundColor(Theme.text.opacity(0.7)); Text(r.1).font(.footnote.weight(.semibold)).foregroundColor(Theme.text) }.lineLimit(1).fixedSize()
                        }
                    }
                    if let g = ((meta.fromCinesense ? meta.genres : nil) ?? (info?.genres.isEmpty == false ? info?.genres : nil) ?? meta.genres), !g.isEmpty { Text(g.joined(separator: " · ")).font(.footnote).foregroundColor(Theme.light) }
                    (AppState.isPad ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 8))) {
                    Label(playLabel, systemImage: "play.fill").frame(maxWidth: .infinity).capsuleStyle(filled: true)
                        .contentShape(Capsule())
                        .onTapGesture { startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name) }
                        .onLongPressGesture(minimumDuration: 0.5) { startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name, manual: true) }
                    if !meta.isSeries {
                        HStack(spacing: 6) {
                            DownloadRing(videoID: meta.id, size: 20, pad: 0) { startPick(meta.id, title: meta.name, download: true) }
                                .allowsHitTesting(false)
                            Text(app.t("download"))
                        }.frame(maxWidth: .infinity).capsuleStyle()
                        .contentShape(Capsule())
                        .onTapGesture {
                            if let it = DownloadManager.shared.item(videoID: meta.id) { if !it.done { DownloadManager.shared.toggle(it.id) } }
                            else { startPick(meta.id, title: meta.name, download: true) }
                        }
                    }
                    }
                    if !overview.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(overview).font(.subheadline).foregroundColor(Theme.text.opacity(0.9)).lineLimit(overviewOpen ? nil : 3).fixedSize(horizontal: false, vertical: true)
                            if overview.count > 150 {
                                Button(overviewOpen ? app.t("showLess") : app.t("showMore")) { withAnimation { overviewOpen.toggle() } }
                                    .font(.subheadline.weight(.semibold)).foregroundColor(Theme.light)
                            }
                        }
                    }
                    if let c = meta.cast, !c.isEmpty {
                        Text("\(app.t("cast")): \(c.prefix(6).joined(separator: ", "))").font(.footnote).foregroundColor(Theme.text.opacity(0.6))
                    }
                    HStack(spacing: 22) {
                        Button { app.toggleWatchlist(meta) } label: {
                            VStack(spacing: 4) {
                                Image(systemName: app.inWatchlist(meta) ? "checkmark" : "plus").font(.system(size: 20))
                                Text(app.t("myList")).font(.caption2)
                            }.foregroundColor(.white)
                        }
                        Menu {
                            Button { app.rate(meta, 1) } label: { Label(app.t("dislike"), systemImage: "hand.thumbsdown") }
                            Button { app.rate(meta, 2) } label: { Label(app.t("like"), systemImage: "hand.thumbsup") }
                            Button { app.rate(meta, 3) } label: { Label(app.t("love"), systemImage: "heart") }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: ratingIcon).font(.system(size: 20)).foregroundColor(app.rating(meta) == 3 ? .pink : .white)
                                Text(app.t("rate")).font(.caption2).foregroundColor(.white)
                            }
                        }
                        Spacer()
                    }
                    tabStrip
                    tabContent
                    Color.clear.frame(height: 100)
                }.padding(.horizontal)
            }
            .frame(maxWidth: .infinity)
            .background(NoTopBounce())   // no pull-down past the top (it showed an empty black area above the art)
        }
        .background(Theme.bg.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        // Back + Cast are our own buttons over the page, not system bar items: the system bar came back empty after a
        // cancelled swipe-down (zoom) dismiss, and its glass wrapped the cast circle in a second frame (APP_SPEC 5.1, 16.7).
        .toolbar(inDetailSheet ? .automatic : .hidden, for: .navigationBar)
        .overlay(alignment: .top) {
            if !inDetailSheet {
                HStack {
                    Button { dismiss() } label: {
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
            // warm the stream lists so Play is instant (movie / the episode that would start)
            let warmID = meta.isSeries ? firstEpisode() : meta.id
            let wp = app.current?.stream ?? StreamPrefs()
            let warmAddons = app.addons.filter { wp.allowedAddons.isEmpty || wp.allowedAddons.contains($0.id) }, warmType = meta.type
            Task.detached(priority: .utility) { _ = await AddonClient.collectStreams(warmAddons, type: warmType, id: warmID, wait: 20) }
            if app.pendingDownload == meta.id {
                app.pendingDownload = nil
                startPick(meta.isSeries ? firstEpisode() : meta.id, title: meta.name, download: true)
            }
            if tab.isEmpty { tab = tabs.first?.id ?? "details" }
            async let sim: Void = loadSimilar()
            async let inf: Void = loadInfo()
            _ = await (sim, inf)
            if !tabs.contains(where: { $0.id == tab }) { tab = tabs.first?.id ?? "details" }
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

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(tabs, id: \.id) { t in
                    Button { tab = t.id } label: {
                        VStack(spacing: 6) {
                            Text(t.title).font(.subheadline.weight(.semibold)).foregroundColor(tab == t.id ? .white : .white.opacity(0.55))
                            Rectangle().fill(tab == t.id ? Color.white : Color.clear).frame(height: 3).cornerRadius(1.5)
                        }
                    }
                }
            }
        }.padding(.top, 6)
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case "episodes": episodesList
        case "similar":
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                ForEach(similar) { m in MetaLink(m) { PosterCard(meta: m, width: AppState.isPad ? nil : 100) } }
            }
        case "trailers":
            VStack(spacing: 12) {
                ForEach(info?.trailers ?? []) { t in
                    if let u = URL(string: "https://www.youtube.com/watch?v=\(t.key)") {
                        Link(destination: u) {
                            HStack(spacing: 12) {
                                AsyncImage(url: URL(string: "https://img.youtube.com/vi/\(t.key)/hqdefault.jpg")) { $0.resizable().scaledToFill() } placeholder: { Theme.surface }
                                    .frame(width: 140, height: 79).clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(Image(systemName: "play.circle.fill").font(.title).foregroundColor(.white.opacity(0.9)))
                                Text(t.name).font(.subheadline).foregroundColor(Theme.text).multilineTextAlignment(.leading)
                                Spacer()
                            }
                        }
                    }
                }
            }
        default: detailsTab
        }
    }

    private var episodesList: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            Picker(app.t("season"), selection: $season) {
                ForEach(seasons, id: \.self) { Text($0 == 0 ? app.t("specials") : "\(app.t("season")) \($0)").tag($0) }
            }.pickerStyle(.menu).tint(.white).padding(.horizontal, 12).padding(.vertical, 2).background(.ultraThinMaterial, in: Capsule())
            ForEach(shownVideos.filter { $0.season == season }.sorted { ($0.episode ?? 0) < ($1.episode ?? 0) }) { v in
                let epTitle = "\(meta.name) S\(v.season ?? 0)E\(v.episode ?? 0)"
                let extra = info?.episodeStills[v.season ?? 0]?[v.episode ?? 0]
                let still = extra?.still ?? v.thumbnail
                let text = (extra?.overview?.isEmpty == false ? extra?.overview : nil) ?? v.overview ?? ""
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        AsyncImage(url: URL(string: still ?? "")) { $0.resizable().scaledToFill() } placeholder: { Theme.surface }
                            .frame(width: 134, height: 76).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(Image(systemName: "play.circle").font(.title2).foregroundColor(.white.opacity(0.85)))
                            .overlay(alignment: .bottom) {
                                if let hi = app.current?.history.first(where: { $0.videoID == v.id }), !hi.completed, hi.progress > 0.01 {
                                    GeometryReader { g in
                                        ZStack(alignment: .leading) {
                                            Rectangle().fill(Color.black.opacity(0.55))
                                            Rectangle().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * hi.progress)
                                        }
                                    }.frame(height: 4)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if app.current?.history.contains(where: { $0.videoID == v.id && $0.completed }) == true {
                                    Image(systemName: "checkmark.circle.fill").font(.callout).foregroundColor(Theme.onAccent).background(Circle().fill(Theme.accent)).padding(5)
                                }
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(v.episode ?? 0). \(v.title ?? "")").font(.subheadline.weight(.semibold)).foregroundColor(Theme.text).lineLimit(2)
                            if let r = extra?.runtime { Text("\(r) \(app.t("min"))").font(.caption).foregroundColor(Theme.text.opacity(0.55)) }
                        }
                        Spacer(minLength: 0)
                        DownloadRing(videoID: v.id, size: 26) { startPick(v.id, title: epTitle, download: true) }
                    }
                    if !text.isEmpty { Text(text).font(.footnote).foregroundColor(Theme.text.opacity(0.7)).lineLimit(4) }
                }
                .contentShape(Rectangle())
                .onTapGesture { startPick(v.id, title: epTitle) }
                .onLongPressGesture(minimumDuration: 0.5) { startPick(v.id, title: epTitle, manual: true) }
            }
        }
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
        if let h = app.current?.history.first(where: { $0.imdb == meta.imdbID }) { return h.videoID }
        return v.first?.id ?? meta.id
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
                let all = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: prefs.timeout)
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
                let all = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: 25)
                resolving = false
                let ok = all.filter { $0.playable }
                if ok.count == 1, let only = ok.first { beginDownload(only, vid: videoID) }
                else { streams = all; loadingStreams = false; pickVideo = videoID }
            }
        } else {
            pickVideo = videoID; streams = []; loadingStreams = true
            Task {
                streams = await AddonClient.collectStreams(addons, type: meta.type, id: videoID, wait: 25)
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
                Text(app.t("noStreams")).foregroundColor(.secondary)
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
                        AsyncImage(url: photoURL) { $0.resizable().scaledToFill() } placeholder: {
                            ZStack { Theme.surface; Image(systemName: ref.company ? "building.2" : "person.fill").foregroundColor(Theme.light) }
                        }.frame(width: 118, height: 160).clipShape(RoundedRectangle(cornerRadius: 14))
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
                                            PosterCard(meta: k.meta, width: 130)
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
                                ForEach(items.dropFirst(10)) { k in MetaLink(k.meta) { PosterCard(meta: k.meta, width: 100) } }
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
        for (i, p) in r.points.enumerated() { subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0
        var pts: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowH + lineSpacing; rowH = 0 }
            pts.append(CGPoint(x: x, y: y))
            x += s.width + spacing; rowH = max(rowH, s.height); maxW = max(maxW, x - spacing)
        }
        return (CGSize(width: maxW, height: y + rowH), pts)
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


/// Stops the enclosing scroll view from being pulled down past its top (the bottom keeps its bounce).
struct NoTopBounce: UIViewRepresentable {
    func makeUIView(context: Context) -> V { V() }
    func updateUIView(_ v: V, context: Context) {}
    final class V: UIView {
        private var obs: NSKeyValueObservation?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { obs = nil; return }
            var v: UIView? = superview
            while let s = v, !(s is UIScrollView) { v = s.superview }
            guard let sv = v as? UIScrollView else { return }
            sv.alwaysBounceVertical = false
            obs = sv.observe(\.contentOffset, options: [.new]) { s, _ in
                let top = -s.adjustedContentInset.top
                if s.contentOffset.y < top { s.contentOffset.y = top }
            }
        }
    }
}
