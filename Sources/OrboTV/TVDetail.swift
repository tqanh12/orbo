import SwiftUI
import AVKit

/// Title pages and the player sit on top of the main screen (which stays alive underneath, so its focus can be restored).
struct TVStackHost: View {
    @EnvironmentObject var tv: TVState
    var body: some View {
        ZStack {
            // every title page stays alive under the one on top (and under the player), so Back from "More like this" returns to the page as it was
            let top = tv.stack.lastIndex(where: { if case .detail = $0 { return true }; return false })
            ForEach(Array(tv.stack.enumerated()), id: \.offset) { i, r in
                if case .detail(let m, let auto) = r {
                    TVDetail(meta: m, autoPlay: auto, top: i == top && tv.stack.last != .player).id("\(i)|\(m.id)").opacity(i == top ? 1 : 0).disabled(i != top)
                }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { if case .player = tv.stack.last { return true }; return false },
                                              set: { if !$0, case .player = tv.stack.last { tv.stack.removeLast() } })) {
            TVPlayerHost().ignoresSafeArea()
        }
    }
}

struct TVDetail: View {
    @EnvironmentObject var tv: TVState
    let meta: Meta
    let autoPlay: Bool
    /// The page the remote is on (not under another title page or the player).
    let top: Bool
    @State private var full: Meta?
    @State private var logo: String?
    @State private var logoSub: String?   // localized name under an original-language logo
    @State private var season = 1
    @State private var busy = false
    @State private var msg: String?
    @State private var sources: [StreamItem]?
    @State private var showSources = false
    @State private var similar: [Meta] = []
    @State private var rateOpen = false
    @State private var inRates = false
    @State private var trailerURL: URL?
    @State private var trailerOpen = false
    @State private var descOpen = false
    private enum F: Hashable { case play, restart, trailer, list, rate, rateOpt(Int), ep(String), season(Int), sim(String), desc, descClose }
    @FocusState private var focus: F?
    @State private var lastFocus: F?
    @State private var work: Task<Void, Never>?
    private var onButtons: Bool { switch focus { case .play?, .restart?, .trailer?, .list?, .rate?, .rateOpt?, .desc?: return true; default: return false } }
    private var m: Meta { full ?? meta }
    private var inList: Bool { tv.inWatchlist(meta) }
    private var videos: [Video] { (m.videos ?? []).filter { $0.season != nil && $0.episode != nil }.sorted { ($0.season!, $0.episode!) < ($1.season!, $1.episode!) } }
    private var history: HistItem? { guard m.isSeries else { return tv.current?.history.filter { $0.imdb == meta.imdbID && !$0.completed && $0.position > 30 && $0.progress < 0.95 }.max { $0.watchedAt < $1.watchedAt } }; let id = targetVideoID(nil); return tv.current?.history.first { $0.videoID == id && !$0.completed && $0.position > 30 && $0.progress < 0.95 } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            TVFadeImage(url: (m.background ?? meta.background)?.tvHQ, wait: full == nil).frame(width: 1920, height: 1080, alignment: .top).clipped()
            LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.75), location: 0.66), .init(color: .black, location: 0.96)], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: .black.opacity(0.88), location: 0), .init(color: .black.opacity(0.6), location: 0.38), .init(color: .clear, location: 0.72)], startPoint: .leading, endPoint: .trailing)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        head.frame(minHeight: 654, alignment: .bottomLeading).id("head")
                            .overlay(alignment: .topTrailing) { if let u = (m.poster ?? meta.poster) { AsyncImage(url: URL(string: u)) { $0.resizable().scaledToFill() } placeholder: { Color(white: 0.11) }.frame(width: 240, height: 360).clipShape(RoundedRectangle(cornerRadius: 16)).padding(.top, 60).padding(.trailing, 120) } }
                        if m.isSeries, !videos.isEmpty { episodes }
                        if !similar.isEmpty { similarRow }
                        Color.clear.frame(height: 120)
                    }.frame(width: 1920, alignment: .leading)
                }
                // on the buttons the page is at its top: logo, facts and text in full
                .onChange(of: onButtons) { _, on in if on { withAnimation(TV_ROWS) { proxy.scrollTo("head", anchor: .top) } } }
            }
        }
        .overlay { if descOpen { descPanel } }
        .frame(width: 1920, height: 1080).clipped()
        .fullScreenCover(isPresented: $trailerOpen) { if let u = trailerURL { TVTrailerFull(url: u).ignoresSafeArea() } }
        .sheet(isPresented: $showSources) { TVSources(streams: sources) { s in showSources = false; play(s) } }
        .task {
            full = await tv.fullMeta(meta)
            if let s = videos.first(where: { ($0.season ?? 0) > 0 })?.season { season = Int(targetVideoID(nil).split(separator: ":").dropFirst().first ?? "") ?? s }
            if autoPlay, top, !started { start(nil) }   // only now is the right episode known
            logo = await tv.logo(meta); logoReady = true
            logoSub = await tv.logoSub(meta)
            if meta.imdbID.hasPrefix("tt") { trailerURL = await TVTrailers.url(for: meta) }
            var l = tv.unhidden(await TmdbDetail.similar(imdb: meta.imdbID, series: meta.isSeries, lang: tv.lang)).filter { $0.poster != nil }
            if let p = tv.current, p.kid { l = await Kids.filter(l, maxAge: p.kidMaxAge) }
            similar = Array(l.prefix(20))
        }
        .defaultFocus($focus, .play)
        .onAppear { focus = .play }
        .onChange(of: focus) { _, f in
            if let f, !rateOpen { lastFocus = f }
            if case .season(let n)? = f, n != season { season = n }   // resting on a season shows its episodes
            // leaving the three answers closes them; before the focus is there (the button they replace had it) it is not leaving
            if rateOpen, let f { if case .rateOpt = f { inRates = true } else if inRates { rateOpen = false; lastFocus = f } }
        }
        // back from the player or from "More like this": the episode / button / poster that was left, not always Play
        .onChange(of: top) { _, on in if on { restore() } }
        .onExitCommand { if descOpen { descOpen = false; refocus(.desc) } else if rateOpen { rateOpen = false; refocus(.rate) } else { work?.cancel(); if case .detail? = tv.stack.last { tv.stack.removeLast() } } }
    }
    @State private var logoReady = false
    @State private var started = false
    private func restore() { let f = lastFocus ?? .play; Task { try? await Task.sleep(nanoseconds: 60_000_000); focus = f; try? await Task.sleep(nanoseconds: 250_000_000); if top, focus == nil { focus = .play } } }
    private func refocus(_ f: F) { Task { try? await Task.sleep(nanoseconds: 60_000_000); focus = f } }

    private var head: some View {
        VStack(alignment: .leading, spacing: 28) {
            TVLogo(meta: m, logo: logo, width: 840, height: 260, fontSize: 80, pending: !logoReady).frame(minHeight: 120, alignment: .bottomLeading)
            if let logoSub, logo != nil { Text(logoSub).font(.system(size: 34, weight: .bold)).foregroundColor(.white).shadow(color: .black.opacity(0.9), radius: 2, y: 1).shadow(color: .black.opacity(0.7), radius: 8).padding(.top, -12) }
            HStack(spacing: 24) {
                if let y = m.yearText { Text(y) }
                if let r = m.runtime, !r.isEmpty { Text(r) }
                if let r = m.imdbRating, !r.isEmpty { TVImdb(rating: r, size: 28) }
                let n = Set(videos.compactMap { $0.season }.filter { $0 > 0 }).count
                if n > 0 { Text("\(n) \(tv.t("season").lowercased())") }
                if let g = m.genres, !g.isEmpty { Text(g.prefix(3).joined(separator: " · ")) }
            }.font(.system(size: 34)).foregroundColor(.white.opacity(0.65))
            if let d = m.description, !d.isEmpty {
                // two lines; OK opens the whole text + cast (Cane 25/12, layout 4)
                Button { descOpen = true } label: {
                    (Text(d) + Text(d.count > 150 ? "  " + tv.tr("Xem thêm", "More") : "").bold()).font(.system(size: 34)).lineSpacing(5).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 1280, alignment: .leading)
                }.buttonStyle(TVDescStyle()).focused($focus, equals: .desc)
            }
            if let h = history {
                ZStack(alignment: .leading) { Capsule().fill(Color.white.opacity(0.3)); Capsule().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: 520 * min(1, max(0.01, h.progress))) }.frame(width: 520, height: 8)
            }
            buttons
            if let msg { Text(msg).font(.system(size: 32)).foregroundColor(Color(red: 1, green: 0.78, blue: 0.4)) }
        }.padding(.horizontal, 120).padding(.top, 120).padding(.bottom, 12)
    }

    private var descPanel: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.6)
            VStack(alignment: .leading, spacing: 24) {
                Text(m.name).font(.system(size: 52, weight: .bold))
                Text(([m.yearText, m.runtime].compactMap { $0 } + (m.genres ?? []).prefix(4)).joined(separator: "  ·  ")).font(.system(size: 30)).foregroundColor(.white.opacity(0.65))
                ScrollView { Text(m.description ?? "").font(.system(size: 34)).lineSpacing(8).foregroundColor(.white.opacity(0.92)).frame(maxWidth: .infinity, alignment: .leading) }
                if let c = m.cast, !c.isEmpty { Text(tv.tr("Diễn viên", "Cast")).font(.system(size: 28)).foregroundColor(.white.opacity(0.55)); Text(c.joined(separator: ", ")).font(.system(size: 30)) }
                Button { descOpen = false; refocus(.desc) } label: { Text(tv.tr("Đóng", "Close")) }.buttonStyle(TVPageButtonStyle()).focused($focus, equals: .descClose)
            }.padding(60).frame(width: 1000, height: 1080, alignment: .topLeading).background(Color(white: 0.06, opacity: 0.95))
        }
        .focusSection().onAppear { refocus(.descClose) }
    }

    private var playLabel: String {
        if busy { return tv.t("findingSources") }
        let e = videos.first { $0.id == targetVideoID(nil) }
        let tag = e.map { "S\($0.season ?? 0) E\($0.episode ?? 0)" }
        if let h = history { let t = Int(h.position); return tv.tr("Tiếp tục", "Resume") + " " + (m.isSeries ? tag ?? "" : "· " + (t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60))) }
        if m.isSeries, let e, let tag, e.season != 1 || e.episode != 1 { return tv.t("play") + " " + tag }
        return tv.t("play")
    }
    private var buttons: some View {
        HStack(spacing: 24) {
            Button { start(nil) } label: { HStack(spacing: 16) { if busy { ProgressView() } else { Image(systemName: "play.fill") }; Text(playLabel) } }
                .buttonStyle(TVPageButtonStyle()).focused($focus, equals: .play).accessibilityIdentifier("detail.play")
            if history != nil { Button { start(nil, fromStart: true) } label: { HStack(spacing: 16) { Image(systemName: "arrow.counterclockwise"); Text(tv.tr("Xem từ đầu", "From the start")) } }.buttonStyle(TVPageButtonStyle()).focused($focus, equals: .restart).accessibilityIdentifier("detail.restart") }
            if trailerURL != nil { Button { TVTrailers.shared.stop(); trailerOpen = true } label: { HStack(spacing: 16) { Image(systemName: "film"); Text("Trailer") } }.buttonStyle(TVPageButtonStyle()).focused($focus, equals: .trailer).accessibilityIdentifier("detail.trailer") }
            Button { toggleList() } label: { HStack(spacing: 16) { Image(systemName: inList ? "checkmark" : "plus"); Text(tv.t("myList")) } }.buttonStyle(TVPageButtonStyle()).focused($focus, equals: .list).accessibilityIdentifier("detail.list")
            if rateOpen {
                HStack(spacing: 12) {
                    ForEach([(1, "hand.thumbsdown.fill", tv.tr("Không hợp", "Not for me")), (2, "hand.thumbsup.fill", tv.tr("Thích", "I like this")), (3, "heart.fill", tv.tr("Rất thích", "I love this"))], id: \.0) { r in
                        Button { tv.rate(meta, r.0); rateOpen = false; refocus(.rate) } label: { HStack(spacing: 14) { Image(systemName: r.1); Text(r.2) } }
                            .buttonStyle(TVPageButtonStyle(selected: tv.rating(meta) == r.0)).focused($focus, equals: .rateOpt(r.0))
                    }
                }
            } else {
                Button { inRates = false; rateOpen = true; refocus(.rateOpt(tv.rating(meta) == 0 ? 2 : tv.rating(meta))) } label: {
                    Image(systemName: tv.rating(meta) == 1 ? "hand.thumbsdown.fill" : (tv.rating(meta) == 3 ? "heart.fill" : (tv.rating(meta) == 2 ? "hand.thumbsup.fill" : "hand.thumbsup")))
                }.buttonStyle(TVPageButtonStyle(round: true)).focused($focus, equals: .rate).accessibilityIdentifier("detail.rate")
            }
        }.focusSection().defaultFocus($focus, .play, priority: .userInitiated)   // ▲ from the seasons or the posters: always Play, not the button above by chance
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 0) {
            let seasons = Array(Set(videos.compactMap { $0.season })).sorted { ($0 == 0 ? Int.max : $0) < ($1 == 0 ? Int.max : $1) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) { ForEach(seasons, id: \.self) { s in
                    Button { season = s } label: { Text(s == 0 ? tv.t("specials") : "\(tv.t("season")) \(s)") }.buttonStyle(TVChipStyle(selected: season == s)).focused($focus, equals: .season(s))
                } }.padding(.vertical, 12).padding(.horizontal, 120)
            }.scrollClipDisabled().focusSection().defaultFocus($focus, .season(season), priority: .userInitiated)   // the open season, not the chip that happens to be nearest
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 32) {
                        ForEach(videos.filter { $0.season == season }) { v in
                            Button { start(v.id) } label: { episode(v) }.buttonStyle(TVCardTapStyle()).focused($focus, equals: .ep(v.id)).id(v.id)
                        }
                    }.padding(.top, 28).padding(.bottom, 24).padding(.horizontal, 120)
                }
                .scrollClipDisabled().focusSection().defaultFocus($focus, .ep(entryEpisode), priority: .userInitiated)
                .onAppear { proxy.scrollTo(entryEpisode, anchor: .center) }
                .onChange(of: season) { _, _ in proxy.scrollTo(entryEpisode, anchor: .center) }
            }
        }
    }
    /// ▼ from the seasons goes to the episode that is next to watch, else to the first.
    private var entryEpisode: String {
        if case .ep(let id)? = lastFocus, videos.first(where: { $0.id == id })?.season == season { return id }
        let t = targetVideoID(nil), l = videos.filter { $0.season == season }
        return l.contains { $0.id == t } ? t : l.first?.id ?? ""
    }
    private func episode(_ v: Video) -> some View {
        let h = tv.current?.history.first { $0.videoID == v.id }
        return VStack(alignment: .leading, spacing: 12) {
            TVEpisodeThumb(url: v.thumbnail ?? m.background, progress: h.map { $0.completed ? 1 : $0.progress })
            Text("\(v.episode ?? 0). \(v.title ?? "")").font(.system(size: 30, weight: .semibold)).foregroundColor(.white).lineLimit(1)
            Text(v.overview ?? "").font(.system(size: 26)).foregroundColor(.white.opacity(0.6)).lineLimit(2).multilineTextAlignment(.leading).frame(height: 70, alignment: .topLeading)
        }.frame(width: 520, alignment: .leading)
    }

    private var similarRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tv.t("moreLikeThis")).font(.system(size: 38, weight: .semibold)).padding(.horizontal, 120).padding(.top, 32)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 28) {
                    ForEach(similar) { s in
                        Button { tv.open(s) } label: { TVPosterFace(m: s, w: 256, h: 384, radius: 16, on: false) }.buttonStyle(TVTileStyle(radius: 16)).focused($focus, equals: .sim(s.id))
                    }
                }.padding(.vertical, 28).padding(.horizontal, 120)
            }.scrollClipDisabled().focusSection()
        }
    }

    private func toggleList() { tv.toggleWatchlist(meta) }

    private func targetVideoID(_ explicit: String?) -> String {
        if let e = explicit { return e }
        guard m.isSeries else { return meta.imdbID }
        // last watched episode: resume it if unfinished, else the episode after it (spec 5.1.4); no history = S1E1
        let mains = videos.filter { ($0.season ?? 0) > 0 }
        guard let h = tv.current?.history.filter({ $0.imdb == meta.imdbID && $0.videoID != meta.imdbID }).max(by: { $0.watchedAt < $1.watchedAt }) else { return mains.first?.id ?? videos.first?.id ?? meta.imdbID }
        guard let i = mains.firstIndex(where: { $0.id == h.videoID }) else { return h.videoID }
        return h.completed && i + 1 < mains.count ? mains[i + 1].id : h.videoID
    }

    /// "Pick the best source" is off: the list of sources of `picking`.
    @State private var picking: String?
    private func pickSource(_ videoID: String?) {
        let id = targetVideoID(videoID); picking = id; busy = true; msg = nil
        Task {
            sources = await AddonClient.collectStreams(tv.addons, type: meta.type, id: id, wait: 4).filter { $0.playable }
            busy = false
            guard top else { return }
            if sources?.isEmpty == true { msg = tv.tr("Không có nguồn phát.", "No playable source.") } else { showSources = true }
        }
    }

    private func start(_ videoID: String?, fromStart: Bool = false) {
        guard !busy else { return }
        started = true
        // Settings > Playback: "pick the best source" off = Play opens the source list
        if tv.current?.stream.mode == "manual" { pickSource(videoID); return }
        busy = true; msg = nil
        let id = targetVideoID(videoID)
        work = Task { msg = await tv.play(meta: m, videos: videos, videoID: id, fromStart: fromStart); busy = false }
    }

    private func play(_ s: StreamItem) {
        busy = true; msg = nil
        let id = picking ?? targetVideoID(nil)
        work = Task { msg = await tv.play(meta: m, videos: videos, videoID: id, source: s); busy = false }
    }
}

/// Buttons of a title page: grey plates, the one under the remote white.
/// The two-line summary on a title page: plain text that gets a soft frame when the remote rests on it.
struct TVDescStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label) }
    struct Body<L: View>: View {
        let label: L
        @Environment(\.isFocused) private var f
        var body: some View { label.foregroundColor(.white.opacity(0.85)).padding(.horizontal, 24).padding(.vertical, 12).background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(f ? 0.2 : 0))).overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white, lineWidth: f ? 4 : 0)).padding(.horizontal, -24).animation(TV_ZOOM, value: f) }
    }
}

struct TVPageButtonStyle: ButtonStyle {
    var selected = false
    var round = false
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, selected: selected, round: round) }
    struct Body<L: View>: View {
        let label: L; let selected: Bool, round: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.font(.system(size: 34, weight: .semibold)).lineLimit(1).fixedSize().foregroundColor(f ? .black : .white).padding(.horizontal, round ? 0 : 44).frame(minWidth: 92).frame(height: 92)
                .background(Capsule().fill(Color.white.opacity(f ? 1 : selected ? 0.35 : 0.16))).scaleEffect(f ? 1.06 : 1).animation(TV_ZOOM, value: f)
        }
    }
}
struct TVChipStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, selected: selected) }
    struct Body<L: View>: View {
        let label: L; let selected: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.font(.system(size: 32, weight: f || selected ? .bold : .medium)).fixedSize().foregroundColor(f ? .black : .white).padding(.horizontal, 32).frame(height: 72)
                .background(Capsule().fill(Color.white.opacity(f ? 1 : selected ? 0.2 : 0))).scaleEffect(f ? 1.04 : 1).animation(TV_ZOOM, value: f)
        }
    }
}
/// The style wrapper that draws nothing itself: the label shows the focus.
struct TVCardTapStyle: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label } }
struct TVEpisodeThumb: View {
    let url: String?
    let progress: Double?
    var w: CGFloat = 520, h: CGFloat = 292
    @Environment(\.isFocused) private var f
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.11, green: 0.11, blue: 0.125)
            TVRemoteImage(url: url).frame(width: w, height: h).clipped()
            TVCardMarks(progress: progress, badge: nil, w: w, h: h)
        }
        .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white, lineWidth: 6).opacity(f ? 1 : 0))
        .scaleEffect(f ? 1.06 : 1).animation(TV_ZOOM, value: f)
    }
}

struct TVSources: View {
    let streams: [StreamItem]?
    let onPick: (StreamItem) -> Void
    var body: some View {
        NavigationStack {
            if let s = streams {
                List(s.sorted { $0.info.res > $1.info.res }) { st in
                    Button { onPick(st) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(st.name).font(.headline)
                            let mkv = st.url?.pathExtension.lowercased() == "mkv"
                            Text([st.info.label, mkv ? "MKV" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundColor(.secondary)
                            Text(st.detail).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                        }
                    }
                }.navigationTitle("Sources")
            } else { ProgressView() }
        }
    }
}

