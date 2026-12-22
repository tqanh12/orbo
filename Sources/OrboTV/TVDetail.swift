import SwiftUI
import AVKit

/// Title pages and the player sit on top of the main screen (which stays alive underneath, so its focus can be restored).
struct TVStackHost: View {
    @EnvironmentObject var tv: TVState
    var body: some View {
        ZStack {
            if let i = tv.stack.lastIndex(where: { if case .detail = $0 { return true }; return false }), case .detail(let m, let auto) = tv.stack[i] {
                TVDetail(meta: m, autoPlay: auto).id("\(i)|\(m.id)")   // stays alive behind the player
            }
        }
        .fullScreenCover(isPresented: Binding(get: { if case .player = tv.stack.last { return true }; return false },
                                              set: { if !$0, case .player = tv.stack.last { tv.stack.removeLast() } })) {
            if case .player(let url, let title) = tv.stack.last { TVPlayer(url: url, title: title).ignoresSafeArea() }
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
    private enum F: Hashable { case play, restart, sources, list, ep(String), season(Int) }
    @FocusState private var focus: F?
    private var m: Meta { full ?? meta }
    private var inList: Bool { tv.current?.watchlist.contains { $0.id == meta.imdbID } ?? false }
    private var videos: [Video] { (m.videos ?? []).filter { $0.season != nil && $0.episode != nil }.sorted { ($0.season!, $0.episode!) < ($1.season!, $1.episode!) } }
    private var history: HistItem? { tv.current?.history.filter { $0.imdb == meta.imdbID && !$0.completed && $0.progress < 0.95 }.max { $0.watchedAt < $1.watchedAt } }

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
                    if let d = m.description, !d.isEmpty { Text(d).font(.system(size: 16 * U)).lineSpacing(4 * U).foregroundColor(.white.opacity(0.9)).lineLimit(4).frame(maxWidth: 560 * U, alignment: .leading) }
                    HStack(spacing: 12 * U) {
                        Button { start(nil) } label: { HStack(spacing: 8 * U) { Image(systemName: "play.fill"); Text(busy ? "…" : (history != nil ? tv.tr("Tiếp tục", "Resume") : tv.t("play"))) } }
                            .buttonStyle(TVPillStyle(primary: true)).focused($focus, equals: .play)
                        if history != nil { Button { start(nil, fromStart: true) } label: { Text(tv.tr("Xem từ đầu", "Start over")) }.buttonStyle(TVPillStyle()).focused($focus, equals: .restart) }
                        Button { pickSource() } label: { Text(tv.tr("Nguồn", "Sources")) }.buttonStyle(TVPillStyle()).focused($focus, equals: .sources)
                        Button { toggleList() } label: { HStack(spacing: 8 * U) { Image(systemName: inList ? "checkmark" : "plus"); Text(tv.t("myList")) } }.buttonStyle(TVPillStyle()).focused($focus, equals: .list)
                    }.padding(.top, 6 * U).focusSection()
                    if let msg { Text(msg).font(.system(size: 16 * U)).foregroundColor(Color(red: 1, green: 0.78, blue: 0.4)) }
                    if m.isSeries { episodes }
                    if !similar.isEmpty { similarRow }
                    Spacer().frame(height: 80 * U)
                }.padding(.horizontal, ROW_PAD)
            }
        }
        .sheet(isPresented: $showSources) { TVSources(streams: sources) { s in showSources = false; if let u = s.url { play(u, videoID: nil) } } }
        .task {
            full = await tv.fullMeta(meta)
            logo = await tv.logo(meta)
            if let s = videos.first(where: { ($0.season ?? 0) > 0 })?.season { season = history.flatMap { Int($0.videoID.split(separator: ":").dropFirst().first ?? "") } ?? s }
            similar = tv.unhidden(await TmdbDetail.similar(imdb: meta.imdbID, series: meta.isSeries, lang: tv.lang)).filter { $0.poster != nil }
        }
        .onAppear { focus = .play; if autoPlay { Task { try? await Task.sleep(nanoseconds: 200_000_000); start(nil) } } }
        .onChange(of: tv.stack.count) { _, _ in focus = focus ?? .play }
        .onExitCommand { if !busy { tv.stack.removeLast() } }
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

    private func toggleList() {
        guard var p = tv.current else { return }
        if inList { p.watchlist.removeAll { $0.id == meta.imdbID } } else { p.watchlist.insert(Saved(id: meta.imdbID, type: meta.type, name: m.name, poster: m.poster ?? meta.poster), at: 0) }
        tv.current = p
        if let i = tv.profiles.firstIndex(where: { $0.id == p.id }) { tv.profiles[i] = p }
        Task { try? await tv.backend.save(p) }
    }

    private func targetVideoID(_ explicit: String?) -> String {
        if let e = explicit { return e }
        guard m.isSeries else { return meta.imdbID }
        if let h = history { return h.videoID }
        return videos.first { ($0.season ?? 0) > 0 }?.id ?? videos.first?.id ?? meta.imdbID
    }

    private func collect(_ id: String) async -> [StreamItem] { await AddonClient.collectStreams(tv.addons, type: meta.type, id: id, wait: 4) }

    private func pickSource() {
        let id = targetVideoID(nil); busy = true; msg = nil
        Task { sources = await collect(id).filter { $0.playable }; busy = false; if sources?.isEmpty == true { msg = tv.tr("Không có nguồn phát.", "No playable source.") } else { showSources = true } }
    }

    private func start(_ videoID: String?, fromStart: Bool = false) {
        guard !busy else { return }
        busy = true; msg = nil
        let id = targetVideoID(videoID)
        Task {
            let all = await collect(id)
            let p = tv.current
            let ordered = StreamPicker.order(all, p?.stream ?? StreamPrefs(), pick: p?.seriesPicks[meta.imdbID])
            // AVPlayer plays MP4 / HLS; MKV needs the mpv engine, which is not on Apple TV yet -> first stream that is not MKV
            let isMKV: (StreamItem) -> Bool = { ($0.url?.pathExtension.lowercased() == "mkv") || ($0.filename?.lowercased().hasSuffix(".mkv") ?? false) }
            let pick = ordered.first { !isMKV($0) }
            busy = false
            guard let s = pick, let u = s.url else {
                msg = ordered.isEmpty ? tv.tr("Không có nguồn phát.", "No playable source.") : tv.tr("Chỉ có nguồn MKV; Apple TV chưa phát được MKV.", "Only MKV sources found; Apple TV can't play MKV yet.")
                return
            }
            play(u, videoID: id, fromStart: fromStart)
        }
    }

    private func play(_ url: URL, videoID: String?, fromStart: Bool = false) {
        let start = (fromStart ? 0 : history.flatMap { h in (videoID == nil || h.videoID == videoID) ? h.position : nil }) ?? 0
        TVPlayerStart.position = start > 30 ? start : 0
        tv.stack.append(.player(url, title: m.name))
    }
}

enum TVPlayerStart { static var position: Double = 0 }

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

/// AVPlayer: Play goes straight to the film, controls stay hidden until a key is pressed (APP_SPEC 6.12). Speed menu 0.25x-4x.
struct TVPlayer: UIViewControllerRepresentable {
    let url: URL
    let title: String
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        let player = AVPlayer(url: url)
        vc.player = player
        vc.speeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4].map { AVPlaybackSpeed(rate: Float($0), localizedName: ($0 == 1 ? "1" : String(format: "%g", $0)) + "×") }
        let start = TVPlayerStart.position; TVPlayerStart.position = 0
        if start > 0 { player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in player.play() } } else { player.play() }
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}
