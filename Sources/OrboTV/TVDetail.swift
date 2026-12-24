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
                    TVDetail(meta: m, autoPlay: auto).id("\(i)|\(m.id)").opacity(i == top ? 1 : 0).disabled(i != top)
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
    @State private var full: Meta?
    @State private var logo: String?
    @State private var season = 1
    @State private var busy = false
    @State private var msg: String?
    @State private var sources: [StreamItem]?
    @State private var showSources = false
    @State private var similar: [Meta] = []
    @State private var rateOpen = false
    @State private var trailerURL: URL?
    @State private var trailerOpen = false
    private enum F: Hashable { case play, restart, trailer, list, rate, rateOpt(Int), ep(String), season(Int) }
    @FocusState private var focus: F?
    @State private var lastFocus: F?
    private var m: Meta { full ?? meta }
    private var inList: Bool { tv.inWatchlist(meta) }
    private var videos: [Video] { (m.videos ?? []).filter { $0.season != nil && $0.episode != nil }.sorted { ($0.season!, $0.episode!) < ($1.season!, $1.episode!) } }
    private var history: HistItem? { guard m.isSeries else { return tv.current?.history.filter { $0.imdb == meta.imdbID && !$0.completed && $0.progress < 0.95 }.max { $0.watchedAt < $1.watchedAt } }; let id = targetVideoID(nil); return tv.current?.history.first { $0.videoID == id && !$0.completed && $0.progress < 0.95 } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            GeometryReader { g in
                TVRemoteImage(url: (m.background ?? meta.background)?.tvHQ).frame(width: g.size.width, height: g.size.height).clipped().opacity(0.9)
            }.ignoresSafeArea()
            LinearGradient(stops: [.init(color: .black.opacity(0.9), location: 0), .init(color: .black.opacity(0.45), location: 0.5), .init(color: .clear, location: 0.8)], startPoint: .leading, endPoint: .trailing).ignoresSafeArea()
            LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14 * U) {
                    Spacer().frame(height: m.isSeries ? 60 * U : 150 * U)
                    TVLogo(meta: m, logo: logo, width: 420 * U, height: 140 * U, fontSize: 40 * U)
                    TVInfoLine(meta: m)
                    if let c = m.cast, !c.isEmpty { Text(tv.tr("Diễn viên: ", "Cast: ") + c.prefix(4).joined(separator: ", ")).font(.system(size: 15 * U)).foregroundColor(.white.opacity(0.7)).lineLimit(1).frame(maxWidth: 560 * U, alignment: .leading) }
                    if let d = m.description, !d.isEmpty { Text(d).font(.system(size: 16 * U)).lineSpacing(4 * U).foregroundColor(.white.opacity(0.9)).lineLimit(4).frame(maxWidth: 560 * U, alignment: .leading) }
                    HStack(spacing: 12 * U) {
                        Button { start(nil) } label: { HStack(spacing: 8 * U) { Image(systemName: "play.fill"); Text(history != nil ? tv.tr("Tiếp tục", "Resume") : tv.t("play")) } }
                            .buttonStyle(TVPillStyle(primary: true)).focused($focus, equals: .play)
                        if history != nil { Button { start(nil, fromStart: true) } label: { Text(tv.tr("Xem từ đầu", "Start over")) }.buttonStyle(TVPillStyle()).focused($focus, equals: .restart) }
                        if trailerURL != nil { Button { TVTrailers.shared.stop(); trailerOpen = true } label: { HStack(spacing: 8 * U) { Image(systemName: "film"); Text("Trailer") } }.buttonStyle(TVPillStyle()).focused($focus, equals: .trailer) }
                        Button { toggleList() } label: { HStack(spacing: 8 * U) { Image(systemName: inList ? "checkmark" : "plus"); Text(tv.t("myList")) } }.buttonStyle(TVPillStyle()).focused($focus, equals: .list)
                        if rateOpen {
                            ForEach([(1, "hand.thumbsdown", tv.tr("Không hợp", "Not for me")), (2, "hand.thumbsup", tv.tr("Thích", "Like")), (3, "heart.fill", tv.tr("Rất thích", "Love"))], id: \.0) { r in
                                Button { tv.rate(meta, r.0); rateOpen = false; focus = .rate } label: { HStack(spacing: 6 * U) { Image(systemName: r.1); Text(r.2) } }
                                    .buttonStyle(TVPillStyle(selected: tv.rating(meta) == r.0)).focused($focus, equals: .rateOpt(r.0))
                            }
                        } else {
                            Button { rateOpen = true; Task { try? await Task.sleep(nanoseconds: 100_000_000); focus = .rateOpt(tv.rating(meta) == 0 ? 2 : tv.rating(meta)) } } label: {
                                Image(systemName: tv.rating(meta) == 1 ? "hand.thumbsdown.fill" : (tv.rating(meta) == 3 ? "heart.fill" : (tv.rating(meta) == 2 ? "hand.thumbsup.fill" : "hand.thumbsup")))
                            }.buttonStyle(TVPillStyle()).focused($focus, equals: .rate)
                        }
                    }.padding(.top, 6 * U).focusSection()
                    if let msg { Text(msg).font(.system(size: 16 * U)).foregroundColor(Color(red: 1, green: 0.78, blue: 0.4)) }
                    if m.isSeries { episodes }
                    if !similar.isEmpty { similarRow }
                    Spacer().frame(height: 80 * U)
                }.padding(.horizontal, ROW_PAD)
            }
        }
        .fullScreenCover(isPresented: $trailerOpen) { if let u = trailerURL { TVTrailerFull(url: u).ignoresSafeArea() } }
        .sheet(isPresented: $showSources) { TVSources(streams: sources) { s in showSources = false; play(s) } }
        .task {
            full = await tv.fullMeta(meta)
            if meta.imdbID.hasPrefix("tt") { trailerURL = await TVTrailers.url(for: meta) }
            logo = await tv.logo(meta)
            if let s = videos.first(where: { ($0.season ?? 0) > 0 })?.season { season = history.flatMap { Int($0.videoID.split(separator: ":").dropFirst().first ?? "") } ?? s }
            similar = tv.unhidden(await TmdbDetail.similar(imdb: meta.imdbID, series: meta.isSeries, lang: tv.lang)).filter { $0.poster != nil }
        }
        .onAppear { focus = .play; if autoPlay { Task { try? await Task.sleep(nanoseconds: 200_000_000); start(nil) } } }
        .onChange(of: focus) { _, f in if let f, !rateOpen { lastFocus = f } }
        // back from the player: the episode / button that started it, not always Play
        .onChange(of: tv.stack.count) { _, _ in Task { try? await Task.sleep(nanoseconds: 150_000_000); if focus == nil { focus = lastFocus ?? .play } } }
        .onExitCommand { if rateOpen { rateOpen = false; focus = .rate } else if !busy { tv.stack.removeLast() } }
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 10 * U) {
            let seasons = Array(Set(videos.compactMap { $0.season })).sorted()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8 * U) { ForEach(seasons, id: \.self) { s in
                    Button { season = s } label: { Text(s == 0 ? tv.tr("Đặc biệt", "Specials") : "\(tv.tr("Mùa", "Season")) \(s)") }.buttonStyle(TVPillStyle(selected: season == s)).focused($focus, equals: .season(s))
                } }.padding(.vertical, 6 * U)
            }.scrollClipDisabled().focusSection()
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14 * U) {
                    ForEach(videos.filter { $0.season == season }) { v in
                        Button { start(v.id) } label: {
                            VStack(alignment: .leading, spacing: 6 * U) {
                                ZStack { Theme.surface; TVRemoteImage(url: v.thumbnail ?? m.background) }.frame(width: 240 * U, height: 135 * U).clipShape(RoundedRectangle(cornerRadius: 8 * U))
                                Text("\(v.episode ?? 0). \(v.title ?? "")").font(.system(size: 14 * U, weight: .semibold)).lineLimit(1).frame(width: 240 * U, alignment: .leading)
                            }
                        }.buttonStyle(TVTileStyle()).focused($focus, equals: .ep(v.id))
                    }
                }.padding(.vertical, 14 * U)
            }.scrollClipDisabled().focusSection()
        }
    }

    private var similarRow: some View {
        VStack(alignment: .leading, spacing: 6 * U) {
            Text(tv.tr("Tương tự", "More like this")).font(.system(size: 19 * U, weight: .semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12 * U) {
                    ForEach(similar) { s in
                        Button { tv.open(s, from: nil) } label: { TVRemoteImage(url: s.poster).frame(width: 120 * U, height: 180 * U) }.buttonStyle(TVTileStyle())
                    }
                }.padding(.vertical, 14 * U)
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

    private func pickSource() {
        let id = targetVideoID(nil); busy = true; msg = nil
        Task {
            sources = await AddonClient.collectStreams(tv.addons, type: meta.type, id: id, wait: 4).filter { $0.playable }
            busy = false
            if sources?.isEmpty == true { msg = tv.tr("Không có nguồn phát.", "No playable source.") } else { showSources = true }
        }
    }

    private func start(_ videoID: String?, fromStart: Bool = false) {
        guard !busy else { return }
        // Settings > Playback: "pick the best source" off = Play opens the source list
        if tv.current?.stream.mode == "manual" { pickSource(); return }
        busy = true; msg = nil
        let id = targetVideoID(videoID)
        Task { msg = await tv.play(meta: m, videos: videos, videoID: id, fromStart: fromStart); busy = false }
    }

    private func play(_ s: StreamItem) {
        busy = true; msg = nil
        let id = targetVideoID(nil)
        Task { msg = await tv.play(meta: m, videos: videos, videoID: id, source: s); busy = false }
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
                            Text([st.info.label, mkv ? "MKV: not playable on Apple TV yet" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundColor(.secondary)
                            Text(st.detail).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                        }
                    }
                }.navigationTitle("Sources")
            } else { ProgressView() }
        }
    }
}

