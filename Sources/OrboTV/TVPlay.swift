import SwiftUI
import AVKit
import Libmpv

// Playback for Apple TV: source choice (same rules as the phone: StreamPicker, same source for the next episode, reuse last link),
// AVPlayer for MP4 / HLS and mpv (MPVKit) for MKV and for external subtitles. Progress goes to history -> Cinesense / Trakt / Simkl.

struct TVPlayCtx: Identifiable {
    let id = UUID()
    var meta: Meta
    var videoID: String
    var stream: StreamItem
    var url: URL
    var headers: [String: String]?
    var start: Double
    var subs: [SubItem]
    var chosenSub: SubItem?
    var videos: [Video]
    var useMPV: Bool
}

struct TVSeg: Equatable { var kind: String; var start: Double; var end: Double }

@MainActor
extension TVState {
    func isMKV(_ s: StreamItem) -> Bool {
        let ext = s.url?.pathExtension.lowercased() ?? ""
        return ["mkv", "avi", "ts", "webm", "flv", "wmv", "mpg", "mpeg"].contains(ext) || (s.filename?.lowercased().hasSuffix(".mkv") ?? false)
    }

    /// Subtitle for this stream by the profile's language priority (APP_SPEC 3.8): matched file first, then ones the stream addon ships, then the rest.
    func chooseSub(_ subs: [SubItem], _ p: Profile) -> SubItem? {
        guard p.autoSubs, !subs.isEmpty else { return nil }
        for lang in p.subPriority {
            let c = subs.filter { Langs.matches($0.lang, lang) && !$0.bitmap }
            if let m = c.first(where: { $0.matched }) ?? (p.preferLooseSubs ? c.first(where: { $0.stream }) : nil) ?? c.first { return m }
        }
        return nil
    }

    /// Picks the source and subtitle and starts the player. Returns an error text, or nil when it started.
    func play(meta m: Meta, videos: [Video], videoID: String, fromStart: Bool = false, source: StreamItem? = nil, forceMPV: Bool = false, startAt: Double? = nil) async -> String? {
        guard let p = current else { return nil }
        var chosen = source
        var all: [StreamItem] = []
        if chosen == nil {
            if p.stream.reuseLast, let l = p.lastLinks[videoID], let u = URL(string: l) {
                chosen = StreamItem(addon: "", name: "", detail: "", url: u)
            } else {
                all = await AddonClient.collectStreams(addons, type: m.type, id: videoID, wait: max(4, p.stream.timeout))
                let ordered = StreamPicker.order(all, p.stream, pick: p.seriesPicks[m.imdbID])
                chosen = ordered.first
            }
        }
        guard let s = chosen, let url = s.url else { return tr("Không có nguồn phát.", "No playable source.") }
        var subs = s.subs
        for x in await AddonClient.subtitles(addons, type: m.type, id: videoID) where !subs.contains(where: { $0.url == x.url }) { subs.append(x) }
        let sub = chooseSub(subs, p)
        let h = p.history.filter { $0.videoID == videoID && !$0.completed && $0.progress < 0.95 }.max { $0.watchedAt < $1.watchedAt }
        let start = startAt ?? (fromStart ? 0 : (h?.position ?? 0))
        rememberLink(videoID, url); rememberPick(m, stream: s)
        playCtx = TVPlayCtx(meta: m, videoID: videoID, stream: s, url: url, headers: s.headers, start: (startAt != nil ? start > 1 : start > 30) ? start : 0, subs: subs, chosenSub: sub, videos: videos,
                            useMPV: forceMPV || isMKV(s) || sub != nil)
        TVTrailers.shared.stop()
        if stack.last != .player { stack.append(.player) }
        return nil
    }

    func nextVideoID(after videoID: String, in videos: [Video]) -> String? {
        let eps = videos.filter { ($0.season ?? 0) > 0 && $0.episode != nil }.sorted { ($0.season!, $0.episode!) < ($1.season!, $1.episode!) }
        guard let i = eps.firstIndex(where: { $0.id == videoID }), i + 1 < eps.count else { return nil }
        return eps[i + 1].id
    }

    /// Called by the player: save where it stopped (history -> Cinesense, Trakt, Simkl).
    func saveProgress(_ ctx: TVPlayCtx, position: Double, duration: Double, watched: Double) {
        guard duration > 60, position > 5 else { return }
        record(meta: ctx.meta, videoID: ctx.videoID, position: position, duration: duration, watched: watched)
    }

    /// IntroDB segments (recap / intro / outro) of an episode.
    func loadSegments(_ videoID: String) async -> [TVSeg] {
        let parts = videoID.split(separator: ":").map(String.init)
        guard parts.count == 3, let sn = Int(parts[1]), let ep = Int(parts[2]), parts[0].hasPrefix("tt") else { return [] }
        let urlS = "https://api.introdb.app/segments?imdb_id=\(parts[0])&season=\(sn)&episode=\(ep)"
        var raw = await ResponseCache.shared.get(urlS)
        if raw == nil, let d = await Inflight.shared.data(urlS, { try? await Net.data(urlS) }) { await ResponseCache.shared.set(urlS, d); raw = d }
        guard let d = raw, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        var out: [TVSeg] = []
        for k in ["recap", "intro", "outro"] { if let o = j[k] as? [String: Any], let a = o["start_sec"] as? Double, let b = o["end_sec"] as? Double, b > a { out.append(TVSeg(kind: k, start: a, end: b)) } }
        return out
    }

    var autoNext: Bool { UserDefaults.standard.bool(forKey: "autoNext") }
    var autoSkipIntro: Bool { UserDefaults.standard.bool(forKey: "autoSkipIntro") }
}

struct AudioTrack: Identifiable { let id: String; let title: String; var selected: Bool; var lang: String = "" }

// MARK: Player host: picks the engine, falls back to the other one when it fails

struct TVPlayerHost: View {
    @EnvironmentObject var tv: TVState
    @State private var forceOther = false
    var body: some View {
        if let ctx = tv.playCtx {
            let mpv = ctx.useMPV != forceOther
            Group {
                if mpv { TVMPVPlayer(ctx: ctx, onFailed: { forceOther.toggle() }) } else { TVAVPlayer(ctx: ctx, onFailed: { forceOther.toggle() }) }
            }.id("\(ctx.id)|\(mpv)").background(Color.black.ignoresSafeArea())
        } else { Color.black.ignoresSafeArea() }
    }
}

// MARK: AVPlayer (MP4 / HLS): system controls, speed menu 0.25x-4x

struct TVAVPlayer: UIViewControllerRepresentable {
    @EnvironmentObject var tv: TVState
    let ctx: TVPlayCtx
    let onFailed: () -> Void
    func makeCoordinator() -> Coord { Coord(tv: tv, ctx: ctx, onFailed: onFailed) }
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        var opts: [String: Any] = [:]
        if let h = ctx.headers, !h.isEmpty { opts["AVURLAssetHTTPHeaderFieldsKey"] = h }
        let item = AVPlayerItem(asset: AVURLAsset(url: ctx.url, options: opts))
        let player = AVPlayer(playerItem: item)
        vc.player = player
        vc.speeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4].map { AVPlaybackSpeed(rate: Float($0), localizedName: ($0 == 1 ? "1" : String(format: "%g", $0)) + "×") }
        context.coordinator.attach(player, item)
        if ctx.start > 0 { player.seek(to: CMTime(seconds: ctx.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in player.play() } } else { player.play() }
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Coord) { coordinator.finish(); vc.player?.pause() }

    @MainActor final class Coord: NSObject, TVRemoteHook {
        var rPosition: Double { player?.currentTime().seconds ?? 0 }
        var rPlaying: Bool { player?.timeControlStatus == .playing }
        var rTitle: String { ctx.meta.name }
        func rToggle() { if rPlaying { player?.pause() } else { player?.play() } }
        func rSeek(_ by: Double) { if let p = player { p.seek(to: CMTime(seconds: max(0, p.currentTime().seconds + by), preferredTimescale: 600)) } }
        let tv: TVState; let ctx: TVPlayCtx; let onFailed: () -> Void
        weak var player: AVPlayer?
        var obs: Any?; var statusObs: NSKeyValueObservation?; var endObs: NSObjectProtocol?
        var lastSave = 0.0, watched = 0.0, lastTick: Date?, finished = false, started = false
        init(tv: TVState, ctx: TVPlayCtx, onFailed: @escaping () -> Void) { self.tv = tv; self.ctx = ctx; self.onFailed = onFailed }
        func attach(_ p: AVPlayer, _ item: AVPlayerItem) {
            player = p
            TVLan.shared.hook = self
            obs = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] t in
                MainActor.assumeIsolated {
                    guard let self, let p = self.player else { return }
                    let now = Date()
                    if p.timeControlStatus == .playing, let l = self.lastTick { self.watched += min(max(0, now.timeIntervalSince(l)), 1.5) }
                    self.lastTick = now
                    let dur = p.currentItem?.duration.seconds ?? 0
                    if t.seconds > 1 { self.started = true }
                    if dur.isFinite, t.seconds - self.lastSave > 20 { self.lastSave = t.seconds; self.save() }
                }
            }
            statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
                if it.status == .failed { Task { @MainActor in if let s = self, !s.started { s.onFailed() } } }
            }
            endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in guard let s = self else { return }; s.finish(ended: true) }
            }
        }
        func save() {
            guard let p = player, let d = p.currentItem?.duration.seconds, d.isFinite else { return }
            tv.saveProgress(ctx, position: p.currentTime().seconds, duration: d, watched: watched); watched = 0
        }
        func finish(ended: Bool = false) {
            guard !finished else { return }
            finished = true
            if TVLan.shared.hook === self { TVLan.shared.hook = nil }
            if ended, let p = player, let d = p.currentItem?.duration.seconds, d.isFinite { tv.saveProgress(ctx, position: d, duration: d, watched: watched) } else { save() }
            if let o = obs { player?.removeTimeObserver(o); obs = nil }
            if let e = endObs { NotificationCenter.default.removeObserver(e) }
            Task { await tv.flushHistory() }
            if ended { tv.playerEnded(ctx) }
        }
    }
}

@MainActor
extension TVState {
    /// The film / episode finished: next episode when "autoplay next" is on, else back to the page.
    func playerEnded(_ ctx: TVPlayCtx) {
        if autoNext, ctx.meta.isSeries, let nid = nextVideoID(after: ctx.videoID, in: ctx.videos) {
            Task { if let e = await play(meta: ctx.meta, videos: ctx.videos, videoID: nid) { error = e; if stack.last == .player { stack.removeLast() } } }
        } else if stack.last == .player { stack.removeLast() }
    }
}

// MARK: mpv (MKV, external subtitles): own transport (controls hidden until a key is pressed)

@MainActor
final class TVMPVModel: ObservableObject, TVRemoteHook {
    var title = ""
    var rPosition: Double { pos }
    var rPlaying: Bool { !paused }
    var rTitle: String { title }
    func rToggle() { toggle() }
    func rSeek(_ by: Double) { seekBy(by) }
    let host = MPVHostView()
    @Published var pos = 0.0
    @Published var dur = 0.0
    @Published var paused = false
    @Published var started = false
    @Published var audio: [AudioTrack] = []
    @Published var subTracks: [MPVHostView.SubTrack] = []
    @Published var subID: String?        // embedded track id; "ext" = external file
    @Published var speed = 1.0
    @Published var segments: [TVSeg] = []
    var watched = 0.0; var lastTick: Date?; var lastSave = 0.0; var finished = false; var ended = false
    var onFailed: () -> Void = {}
    var onProgress: (Double, Double, Double) -> Void = { _, _, _ in }
    var onEnd: () -> Void = {}
    var skipped = Set<Double>()

    func start(_ ctx: TVPlayCtx) {
        Self.configureAudioSession()
        title = ctx.meta.name; TVLan.shared.hook = self
        host.onTime = { [weak self] t in
            guard let self else { return }
            let now = Date()
            if !self.paused, let l = self.lastTick { self.watched += min(max(0, now.timeIntervalSince(l)), 1.5) }
            self.lastTick = now
            self.pos = t
            if t - self.lastSave > 20, self.dur > 0 { self.lastSave = t; self.onProgress(t, self.dur, self.watched); self.watched = 0 }
            if self.dur > 60, t >= self.dur - 1, !self.ended { self.ended = true; self.onEnd() }
        }
        host.onDuration = { [weak self] d in self?.dur = d }
        host.onPause = { [weak self] p in self?.paused = p }
        host.onStarted = { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            self.matchDisplay()
            Task { try? await Task.sleep(nanoseconds: 700_000_000); self.audio = self.host.audioTracks(); self.subTracks = self.host.subTracks() }
        }
        host.onFailed = { [weak self] _ in guard let self, !self.started else { return }; self.onFailed() }
        host.load(ctx.url, start: ctx.start, headers: ctx.headers)
        if let s = ctx.chosenSub, let u = URL(string: s.url) { Task { try? await Task.sleep(nanoseconds: 1_500_000_000); self.host.addSub(u.absoluteString); self.subID = "ext" } }
    }
    /// Multichannel output to the AV receiver (5.1 / 7.1 PCM instead of a stereo downmix).
    static func configureAudioSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback)
        try? s.setSupportsMultichannelContent(true)
        try? s.setPreferredOutputNumberOfChannels(s.maximumOutputNumberOfChannels)
        try? s.setActive(true)
    }
    /// Match frame rate: the TV switches to the film's rate (24p etc.) once mpv knows it. AVPlayer matches range + rate by itself.
    func matchDisplay() {
        guard let (fps, _) = host.videoInfo(), fps > 1 else { return }
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        var fd: CMFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_H264, width: 1920, height: 1080, extensions: nil, formatDescriptionOut: &fd)
        if let fd { w?.avDisplayManager.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: Float(fps), formatDescription: fd) }
    }
    func resetDisplay() {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first?.avDisplayManager.preferredDisplayCriteria = nil
    }
    func toggle() { host.setPaused(!paused) }
    func seekBy(_ d: Double) { host.seek(to: max(0, min(dur > 0 ? dur - 1 : .infinity, pos + d))); pos = max(0, pos + d) }
    func pickAudio(_ a: AudioTrack) { host.setAudio(a.id); audio = host.audioTracks() }
    func pickSub(_ t: MPVHostView.SubTrack?) { host.setSub(t?.id, bitmap: true); subID = t?.id }
    func setSpeed(_ s: Double) { speed = s; host.setSpeed(s) }
    func stop() { resetDisplay(); host.stop(); if TVLan.shared.hook === self { TVLan.shared.hook = nil } }
}

struct TVMPVPlayer: View {
    @EnvironmentObject var tv: TVState
    let ctx: TVPlayCtx
    let onFailed: () -> Void
    @StateObject private var m = TVMPVModel()
    private enum F: Hashable { case root, audio, subs, speed, skip, item(String) }
    @FocusState private var focus: F?
    @State private var show = false
    @State private var panel: String?
    @State private var hideTask: Task<Void, Never>?
    @State private var finishing = false

    private var activeSeg: TVSeg? { m.segments.first { m.pos >= $0.start - 1 && m.pos < $0.end - 1 } }

    var body: some View {
        ZStack {
            MPVRepresentable(host: m.host).ignoresSafeArea()
            if !m.started { ProgressView().scaleEffect(2) }
            Color.clear.contentShape(Rectangle()).focusable().focused($focus, equals: .root)
                .onTapGesture { m.toggle(); flash() }
                .onPlayPauseCommand { m.toggle(); flash() }
                .onMoveCommand { d in
                    switch d {
                    case .left: m.seekBy(-10); flash()
                    case .right: m.seekBy(10); flash()
                    case .up: show = true; focus = .audio; scheduleHide()
                    case .down: flash()
                    default: break
                    }
                }
            if show { controls }
            if let seg = activeSeg, seg.kind != "outro", !show {
                VStack { Spacer(); HStack { Spacer(); Button(tv.tr("Bỏ qua intro", "Skip intro")) { m.host.seek(to: seg.end) }.buttonStyle(TVPillStyle(primary: true)).focused($focus, equals: .skip) }.padding(60 * U) }
            }
            if let pn = panel { panelView(pn) }
        }
        .defaultFocus($focus, .root)
        .onAppear { focus = .root }
        .onExitCommand { exit() }
        .task {
            m.onFailed = onFailed
            m.onProgress = { p, d, w in tv.saveProgress(ctx, position: p, duration: d, watched: w) }
            m.onEnd = { finish(ended: true) }
            m.start(ctx)
            m.segments = ctx.meta.isSeries ? await tv.loadSegments(ctx.videoID) : []
        }
        .onChange(of: m.pos) { _, t in
            if tv.autoSkipIntro, let s = activeSeg, s.kind != "outro", !m.skipped.contains(s.start) { m.skipped.insert(s.start); m.host.seek(to: s.end) }
        }
    }

    private func flash() { show = true; scheduleHide() }
    private func scheduleHide() { hideTask?.cancel(); hideTask = Task { try? await Task.sleep(nanoseconds: 4_500_000_000); if !Task.isCancelled, panel == nil { show = false; focus = .root } } }
    private func exit() {
        if panel != nil { panel = nil; focus = .audio; return }
        if show { show = false; focus = .root; return }
        finish(ended: false)
    }
    private func finish(ended: Bool) {
        guard !finishing else { return }
        finishing = true
        if m.dur > 0 { tv.saveProgress(ctx, position: ended ? m.dur : m.pos, duration: m.dur, watched: m.watched) }
        m.stop()
        Task { await tv.flushHistory() }
        if ended { tv.playerEnded(ctx) } else if tv.stack.last == .player { tv.stack.removeLast() }
    }

    private func fmt(_ s: Double) -> String { let t = Int(max(0, s)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }

    private var controls: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 14 * U) {
                HStack(spacing: 12 * U) {
                    Button { panel = "audio" } label: { Label(tv.tr("Âm thanh", "Audio"), systemImage: "speaker.wave.2") }.buttonStyle(TVPillStyle()).focused($focus, equals: .audio)
                    Button { panel = "subs" } label: { Label(tv.tr("Phụ đề", "Subtitles"), systemImage: "captions.bubble") }.buttonStyle(TVPillStyle()).focused($focus, equals: .subs)
                    Button { panel = "speed" } label: { Label(String(format: "%g×", m.speed), systemImage: "speedometer") }.buttonStyle(TVPillStyle()).focused($focus, equals: .speed)
                    Spacer()
                    Text(ctx.meta.name).font(.system(size: 18 * U, weight: .semibold)).lineLimit(1)
                }.focusSection()
                HStack(spacing: 12 * U) {
                    Text(fmt(m.pos)).font(.system(size: 16 * U)).monospacedDigit()
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.25))
                            Capsule().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * CGFloat(m.dur > 0 ? min(1, m.pos / m.dur) : 0))
                        }
                    }.frame(height: 6 * U)
                    Text(fmt(m.dur)).font(.system(size: 16 * U)).monospacedDigit()
                }
            }.padding(40 * U).background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        }
    }

    @ViewBuilder private func panelView(_ pn: String) -> some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.5).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 6 * U) {
                    if pn == "audio" {
                        ForEach(m.audio) { a in Button { m.pickAudio(a); panel = nil; focus = .audio } label: { HStack { Text(a.title); Spacer(); if a.selected { Image(systemName: "checkmark") } } }.buttonStyle(TVRowStyle()).focused($focus, equals: .item(a.id)) }
                    } else if pn == "subs" {
                        Button { m.pickSub(nil); panel = nil; focus = .subs } label: { HStack { Text(tv.t("none")); Spacer(); if m.subID == nil { Image(systemName: "checkmark") } } }.buttonStyle(TVRowStyle()).focused($focus, equals: .item("off"))
                        ForEach(m.subTracks, id: \.id) { t in
                            Button { m.pickSub(t); panel = nil; focus = .subs } label: { HStack { Text([t.lang.uppercased(), t.title].filter { !$0.isEmpty }.joined(separator: " · ")); Spacer(); if m.subID == t.id { Image(systemName: "checkmark") } } }.buttonStyle(TVRowStyle()).focused($focus, equals: .item(t.id))
                        }
                        ForEach(ctx.subs.filter { !$0.bitmap }.prefix(30), id: \.id) { s in
                            Button { m.host.addSub(s.url); m.subID = "ext"; panel = nil; focus = .subs } label: { HStack { Text("\(Langs.name(s.lang)) · \(s.addon)"); Spacer() } }.buttonStyle(TVRowStyle()).focused($focus, equals: .item("x" + s.id))
                        }
                    } else {
                        ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], id: \.self) { s in
                            Button { m.setSpeed(s); panel = nil; focus = .speed } label: { HStack { Text(String(format: "%g×", s)); Spacer(); if m.speed == s { Image(systemName: "checkmark") } } }.buttonStyle(TVRowStyle()).focused($focus, equals: .item("s\(s)"))
                        }
                    }
                }.padding(30 * U).frame(width: 420 * U)
            }.frame(width: 480 * U).background(Color(red: 0.1, green: 0.1, blue: 0.13)).focusSection()
        }
        .onAppear { hideTask?.cancel(); focus = pn == "speed" ? .item("s1.0") : (pn == "audio" ? m.audio.first.map { .item($0.id) } : .item("off")) ?? .root }
    }
}
