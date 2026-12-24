import SwiftUI
import AVKit
import Libmpv
import MediaPlayer

// Apple TV player: ONE control UI (Android TV layout: title, episode, purple progress bar, icon row, side panels) on top of either engine,
// AVPlayer (MP4 / HLS, display + audio matching by the system) or mpv (MKV, external subtitles).

struct TVSubOpt: Identifiable, Hashable {
    let id: String
    let lang: String
    let label: String
    var unknown = false
}

@MainActor
protocol TVEngine: ObservableObject, TVRemoteHook {
    var pos: Double { get }
    var dur: Double { get }
    var paused: Bool { get }
    var started: Bool { get }
    var audio: [AudioTrack] { get }
    var subOpts: [TVSubOpt] { get }
    var subID: String? { get }
    var speed: Double { get }
    var segments: [TVSeg] { get set }
    var watched: Double { get }
    var surfaceView: AnyView { get }
    var onFailed: () -> Void { get set }
    var onProgress: (Double, Double, Double) -> Void { get set }
    var onEnd: () -> Void { get set }
    func begin(_ ctx: TVPlayCtx)
    func toggle()
    func seek(to t: Double)
    func setSpeed(_ s: Double)
    func pickAudio(_ a: AudioTrack)
    func pickSub(_ o: TVSubOpt?)
    func subStyleChanged()
    /// Only mpv draws the subtitles itself (size, position, delay); AVPlayer's own system captions have none of these.
    var canStyle: Bool { get }
    /// Bilingual pair: mpv hands both texts to the app, which draws them (primary above, second below, like Android TV).
    var canBilingual: Bool { get }
    var secondID: String? { get }
    var subText: String { get }
    var sub2Text: String { get }
    func pickSecond(_ o: TVSubOpt?)
    func setOwnSubs(_ on: Bool)
    func setSubDelay(_ d: Double)
    func stop()
}
extension TVEngine {
    func subStyleChanged() {}; var canStyle: Bool { false }; func setSubDelay(_ d: Double) {}
    var canBilingual: Bool { false }; var secondID: String? { nil }; var subText: String { "" }; var sub2Text: String { "" }
    func pickSecond(_ o: TVSubOpt?) {}; func setOwnSubs(_ on: Bool) {}
}

// MARK: Host: picks the engine, falls back to the other one when it fails

struct TVPlayerHost: View {
    @EnvironmentObject var tv: TVState
    @State private var forceOther = false
    var body: some View {
        if let ctx = tv.playCtx {
            let mpv = ctx.useMPV != forceOther
            Group {
                if mpv { TVPlayerView(ctx: ctx, onFailed: { forceOther.toggle() }, make: TVMPVModel()) }
                else { TVPlayerView(ctx: ctx, onFailed: { forceOther.toggle() }, make: TVAVModel()) }
            }.id("\(ctx.id)|\(mpv)").background(Color.black.ignoresSafeArea())
        } else { Color.black.ignoresSafeArea() }
    }
}

// MARK: AVPlayer engine

/// Video surface only: the controls are ours, but AVPlayerViewController keeps the system's HDR / Dolby Vision / frame-rate matching.
struct TVAVSurface: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let v = AVPlayerViewController()
        v.player = player
        v.showsPlaybackControls = false
        v.view.isUserInteractionEnabled = false
        return v
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: ()) { vc.player?.pause(); vc.player = nil }
}

@MainActor
final class TVAVModel: NSObject, TVEngine {
    let player = AVPlayer()
    var ctx: TVPlayCtx?
    @Published var pos = 0.0
    @Published var dur = 0.0
    @Published var paused = false
    @Published var started = false
    @Published var speed = 1.0
    @Published var audio: [AudioTrack] = []
    @Published var subOpts: [TVSubOpt] = []
    @Published var subID: String?
    @Published var segments: [TVSeg] = []
    var watched = 0.0
    var onFailed: () -> Void = {}
    var onProgress: (Double, Double, Double) -> Void = { _, _, _ in }
    var onEnd: () -> Void = {}
    var rPosition: Double { pos }
    var rPlaying: Bool { !paused }
    var rTitle: String { ctx?.meta.name ?? "" }
    func rToggle() { toggle() }
    func rSeek(_ by: Double) { seek(to: pos + by) }
    var surfaceView: AnyView { AnyView(TVAVSurface(player: player).ignoresSafeArea()) }

    private var obs: Any?
    private var kv: [NSKeyValueObservation] = []
    private var endObs: NSObjectProtocol?
    private var lastTick: Date?
    private var lastSave = 0.0
    private var audioGroup: AVMediaSelectionGroup?
    private var subGroup: AVMediaSelectionGroup?
    private var audioMap: [String: AVMediaSelectionOption] = [:]
    private var subMap: [String: AVMediaSelectionOption] = [:]
    private var ended = false
    private var stopped = false

    func begin(_ c: TVPlayCtx) {
        guard !stopped else { return }
        ctx = c
        TVMPVModel.configureAudioSession()
        TVLan.shared.hook = self
        var opts: [String: Any] = [:]
        if let h = c.headers, !h.isEmpty { opts["AVURLAssetHTTPHeaderFieldsKey"] = h }
        let item = AVPlayerItem(asset: AVURLAsset(url: c.url, options: opts))
        if !c.url.isFileURL { item.preferredForwardBufferDuration = 120 }   // same long read-ahead as iPhone (APP_SPEC 6.10)
        player.replaceCurrentItem(with: item)
        obs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        kv.append(item.observe(\.status, options: [.new]) { [weak self] it, _ in
            if it.status == .failed { Task { @MainActor in if let s = self, !s.started { s.onFailed() } } }
        })
        kv.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            Task { @MainActor in
                guard let s = self else { return }
                s.paused = p.timeControlStatus == .paused
                if p.timeControlStatus == .playing, !s.started { s.started = true; s.loadTracks() }
            }
        })
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in guard let s = self, !s.ended else { return }; s.ended = true; s.onEnd() }
        }
        if c.start > 0 { player.seek(to: CMTime(seconds: c.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in self?.player.play() } } else { player.play() }
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        pos = t
        if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { dur = d }
        let now = Date()
        if !paused, let l = lastTick { watched += min(max(0, now.timeIntervalSince(l)), 1.5) }
        lastTick = now
        if dur > 0, t - lastSave > 20 { lastSave = t; onProgress(t, dur, watched); watched = 0 }
    }

    private func loadTracks() {
        guard let item = player.currentItem else { return }
        Task {
            audioGroup = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            subGroup = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            refreshTracks()
        }
    }
    private func lang(_ o: AVMediaSelectionOption) -> String { o.extendedLanguageTag ?? o.locale?.identifier ?? "" }
    private func refreshTracks() {
        guard let item = player.currentItem else { return }
        let sel = item.currentMediaSelection
        audioMap = [:]; subMap = [:]
        if let g = audioGroup {
            audio = g.options.enumerated().map { i, o in
                let id = "a\(i)"; audioMap[id] = o
                return AudioTrack(id: id, title: o.displayName, selected: sel.selectedMediaOption(in: g) == o, lang: lang(o))
            }
        }
        if let g = subGroup {
            var out: [TVSubOpt] = []
            for (i, o) in g.options.enumerated() where !o.hasMediaCharacteristic(.containsOnlyForcedSubtitles) {
                let id = "e\(i)"; subMap[id] = o
                out.append(TVSubOpt(id: id, lang: lang(o), label: o.displayName, unknown: lang(o).isEmpty))
                if sel.selectedMediaOption(in: g) == o { subID = id }
            }
            subOpts = out
            if sel.selectedMediaOption(in: g) == nil { subID = nil }
        }
    }

    func toggle() { if player.timeControlStatus == .paused { player.play() } else { player.pause() } }
    func seek(to t: Double) {
        let v = max(0, dur > 0 ? min(dur - 1, t) : t)
        player.seek(to: CMTime(seconds: v, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); pos = v
    }
    func setSpeed(_ s: Double) { speed = s; player.defaultRate = Float(s); if player.timeControlStatus != .paused { player.rate = Float(s) } }
    func pickAudio(_ a: AudioTrack) { if let g = audioGroup, let o = audioMap[a.id] { player.currentItem?.select(o, in: g); refreshTracks() } }
    func pickSub(_ o: TVSubOpt?) {
        guard let g = subGroup else { return }
        player.currentItem?.select(o.flatMap { subMap[$0.id] }, in: g)
        subID = o?.id
    }
    func stop() {
        guard !stopped else { return }
        stopped = true
        if let o = obs { player.removeTimeObserver(o); obs = nil }
        if let e = endObs { NotificationCenter.default.removeObserver(e); endObs = nil }
        kv.removeAll()
        player.pause(); player.replaceCurrentItem(with: nil)
        if TVLan.shared.hook === self { TVLan.shared.hook = nil }
    }
}

// MARK: mpv engine (MKV, external subtitles)

@MainActor
final class TVMPVModel: TVEngine {
    var ctx: TVPlayCtx?
    var rPosition: Double { pos }
    var rPlaying: Bool { !paused }
    var rTitle: String { ctx?.meta.name ?? "" }
    func rToggle() { toggle() }
    func rSeek(_ by: Double) { seek(to: pos + by) }
    let host = MPVHostView()
    var surfaceView: AnyView { AnyView(MPVRepresentable(host: host).ignoresSafeArea()) }
    @Published var pos = 0.0
    @Published var dur = 0.0
    @Published var paused = false
    @Published var started = false
    @Published var audio: [AudioTrack] = []
    @Published var subTracks: [MPVHostView.SubTrack] = []
    @Published var subID: String?
    @Published var speed = 1.0
    @Published var segments: [TVSeg] = []
    @Published var secondID: String?
    @Published var subText = ""
    @Published var sub2Text = ""
    private var ownDraw = false
    var watched = 0.0
    private var lastTick: Date?; private var lastSave = 0.0; private var ended = false; private var stopped = false
    var onFailed: () -> Void = {}
    var onProgress: (Double, Double, Double) -> Void = { _, _, _ in }
    var onEnd: () -> Void = {}

    var subOpts: [TVSubOpt] {
        guard let c = ctx else { return [] }
        let emb = subTracks.map { t in TVSubOpt(id: "t:\(t.id)", lang: t.lang, label: t.title, unknown: t.lang.isEmpty) }
        let ext = c.subs.filter { !$0.bitmap }.prefix(60).map { s in TVSubOpt(id: "x:\(s.id)", lang: s.lang, label: s.addon, unknown: s.stream || s.lang.count > 8) }
        return emb + ext
    }

    private var holdPaused = true
    private func release() {
        guard holdPaused, !stopped else { return }
        holdPaused = false
        host.applyAudioOutput()   // channels / rate of the route as it is now, not as it was asked for
        host.setPaused(false)
    }
    private func markStarted() {
        guard !started else { return }
        started = true
        matchDisplay()
        Task { try? await Task.sleep(nanoseconds: 700_000_000); guard !self.stopped else { return }; self.audio = self.host.audioTracks(); self.subTracks = self.host.subTracks() }
    }

    func begin(_ c: TVPlayCtx) {
        guard !stopped else { return }
        ctx = c
        Self.configureAudioSession()
        TVLan.shared.hook = self
        host.onTime = { [weak self] t in
            guard let self else { return }
            let now = Date()
            if !self.paused, let l = self.lastTick { self.watched += min(max(0, now.timeIntervalSince(l)), 1.5) }
            self.lastTick = now
            self.pos = t
            if t > 0.3, !self.holdPaused { self.markStarted() }   // the picture is moving: drop the spinner even if mpv's "started" event is late
            if t - self.lastSave > 20, self.dur > 0 { self.lastSave = t; self.onProgress(t, self.dur, self.watched); self.watched = 0 }
            if self.dur > 60, t >= self.dur - 1, !self.ended { self.ended = true; self.onEnd() }
        }
        host.onDuration = { [weak self] d in self?.dur = d }
        host.onSubText = { [weak self] t in self?.subText = t }
        host.onSecondaryText = { [weak self] t in self?.sub2Text = t }
        host.onPause = { [weak self] p in self?.paused = p }
        host.onStarted = { [weak self] in self?.release(); self?.markStarted() }
        host.onFailed = { [weak self] _ in guard let self, !self.started else { return }; self.onFailed() }
        // Start paused and release at the first picture (or after 8 s): the sound no longer runs ahead of a picture that is still being built,
        // and the audio output is opened after the HDMI route had time to settle (it crackled until the volume was touched, Cane 24/12).
        host.load(c.url, start: c.start, headers: c.headers, paused: true)
        Task { try? await Task.sleep(nanoseconds: 8_000_000_000); self.release() }
        if let s = c.chosenSub { Task { try? await Task.sleep(nanoseconds: 1_500_000_000); guard !self.stopped else { return }; self.host.addSub(s.url); self.subID = "x:\(s.id)" } }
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
    func toggle() { guard !stopped else { return }; host.setPaused(!paused) }
    func seek(to t: Double) { let v = max(0, min(dur > 0 ? dur - 1 : .infinity, t)); host.seek(to: v); pos = v }
    func pickAudio(_ a: AudioTrack) { host.setAudio(a.id); audio = host.audioTracks() }
    func pickSub(_ o: TVSubOpt?) {
        guard let o else { host.setSub(nil, bitmap: true); subID = nil; return }
        if o.id.hasPrefix("x:"), let s = ctx?.subs.first(where: { "x:\($0.id)" == o.id }) { host.addSub(s.url) }
        else if o.id.hasPrefix("t:"), let t = subTracks.first(where: { "t:\($0.id)" == o.id }) { host.setSub(t.id, bitmap: true) }
        subID = o.id
        if ownDraw { host.setSubVisibility(false) }   // the app draws the pair
    }
    func subStyleChanged() { host.applySubStyle() }
    func setSpeed(_ s: Double) { speed = s; host.setSpeed(s) }
    var canStyle: Bool { true }
    var canBilingual: Bool { true }
    func setOwnSubs(_ on: Bool) { ownDraw = on; host.setSubVisibility(!on && subID != nil); if !on { pickSecond(nil) } }
    func pickSecond(_ o: TVSubOpt?) {
        guard let o else { host.setSecondarySub(nil); secondID = nil; sub2Text = ""; return }
        secondID = o.id
        if o.id.hasPrefix("x:"), let s = ctx?.subs.first(where: { "x:\($0.id)" == o.id }) {
            host.addSubQuiet(s.url) { [weak self] id in guard let self, self.secondID == o.id else { return }; self.host.setSecondarySub(id); if self.ownDraw { self.host.setSubVisibility(false) } }
        } else if o.id.hasPrefix("t:") { host.setSecondarySub(String(o.id.dropFirst(2))) }
    }
    func setSubDelay(_ d: Double) { host.setSubDelay(-d) }   // Orbo's offset > 0 shows a cue earlier; mpv's delay > 0 shows it later
    func stop() { guard !stopped else { return }; stopped = true; resetDisplay(); host.stop(); if TVLan.shared.hook === self { TVLan.shared.hook = nil } }
}

// MARK: The control UI (same for both engines)

struct TVPlayerView<M: TVEngine>: View {
    @EnvironmentObject var tv: TVState
    let ctx: TVPlayCtx
    let onFailed: () -> Void
    @StateObject private var m: M
    init(ctx: TVPlayCtx, onFailed: @escaping () -> Void, make: @autoclosure @escaping () -> M) {
        self.ctx = ctx; self.onFailed = onFailed; _m = StateObject(wrappedValue: make())
    }
    private enum F: Hashable { case root, bar, play, next, subs, audio, speed, eps, src, skip, item(String) }
    @FocusState private var focus: F?
    @State private var show = false
    @State private var panel: String?
    @State private var hideTask: Task<Void, Never>?
    @State private var finishing = false
    @State private var flash: String?
    @State private var flashTotal = 0
    @State private var flashTask: Task<Void, Never>?
    @State private var guide: [(String, String)] = []
    @State private var guideStep = 0
    @State private var showGuide = false
    @State private var epSeason = 1
    @State private var sources: [StreamItem] = []
    @State private var loadingSources = false
    @State private var subLang: String?
    @State private var swipeBlockUntil = Date.distantPast
    @State private var swipePeak: CGFloat = 0
    @State private var lastSub: TVSubOpt?
    @State private var subDelay = 0.0

    private var seg: TVSeg? { m.segments.first { m.pos >= $0.start - 1 && m.pos < $0.end - 1 } }
    private var nextID: String? { ctx.meta.isSeries ? tv.nextVideoID(after: ctx.videoID, in: ctx.videos) : nil }
    private var currentEp: Video? { ctx.videos.first { $0.id == ctx.videoID } }
    private var nextVisible: Bool { nextID != nil && m.dur > 300 && (seg?.kind == "outro" || m.dur - m.pos <= 40) }
    private var skipAct: (String, () -> Void)? {
        guard m.started, panel == nil else { return nil }
        if nextVisible { return (tv.tr("Tập tiếp theo", "Next episode"), { playNext() }) }
        if let s = seg, s.kind != "outro" || nextID == nil {
            let l = s.kind == "intro" ? tv.tr("Bỏ qua phần mở đầu", "Skip intro") : (s.kind == "recap" ? tv.tr("Bỏ qua tóm tắt", "Skip recap") : tv.tr("Bỏ qua phần cuối", "Skip outro"))
            return (l, { m.seek(to: s.end) })
        }
        return nil
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            m.surfaceView
            // key catcher while the controls are hidden: ◀▶ 10 s, OK = skip button or the controls, ▲▼ = controls
            Color.clear.contentShape(Rectangle()).focusable(!show && panel == nil).focused($focus, equals: .root)
                .onTapGesture { if let a = skipAct { a.1() } else { let wasPlaying = !m.paused; m.toggle(); if wasPlaying { reveal(.play) } } }   // OK = pause / resume (Android TV); pausing shows the controls so the state is visible
                .onPlayPauseCommand { m.toggle(); reveal(.play) }
                .onMoveCommand { d in
                    switch d {
                    case .left: nudge(-10)
                    case .right: nudge(10)
                    case .up: reveal(.play)      // ▲ opens the buttons on play / pause, ▼ on the progress bar (Android TV 16.6)
                    default: reveal(.bar)
                    }
                }
            if let f = flash {
                HStack { if f == "fwd" { Spacer() }
                    VStack(spacing: 4 * U) { Image(systemName: f == "back" ? "backward.fill" : "forward.fill").font(.system(size: 34 * U)); Text("\(flashTotal) s").font(.system(size: 15 * U, weight: .bold)) }
                    if f == "back" { Spacer() } }.padding(.horizontal, 90 * U).foregroundColor(.white).allowsHitTesting(false)
            }
            if showGuide && !guide.isEmpty { guideView }
            if let a = skipAct, panel == nil { skipPill(a) }
            bilingualOverlay
            if show && panel == nil { controls }
            TVSwipe { dx, vx, ended in swipe(dx, vx, ended) }.frame(width: 0, height: 0)
            if let pn = panel { if pn == "subs" { subsPanel } else if pn == "eps" { epsPanel } else { panelView(pn) } }
            if !m.started { loading }
        }
        .defaultFocus($focus, .root)
        .onAppear { focus = .root }
        .onExitCommand { exit() }
        .onChange(of: m.started) { _, s in if s { installSiri(); if bilingualOn { m.setOwnSubs(true) } } }
        .onChange(of: Int(m.pos)) { _, _ in updateNowPlaying() }
        .onChange(of: m.paused) { _, _ in updateNowPlaying() }
        .onDisappear { m.stop(); TVSiri.clear() }   // however the player goes away (second play request, fallback, Menu), the old engine never keeps playing
        .task {
            m.onFailed = { m.stop(); onFailed() }   // the engine that failed must be silent before the other one starts
            m.onProgress = { p, d, w in tv.saveProgress(ctx, position: p, duration: d, watched: w) }
            m.onEnd = { finish(ended: true) }
            m.begin(ctx)
            m.segments = ctx.meta.isSeries ? await tv.loadSegments(ctx.videoID) : []
        }
        .task { await loadGuide() }
        .onChange(of: m.pos) { _, _ in
            if tv.autoSkipIntro, let s = seg, s.kind != "outro", !skipped.contains(s.start) { skipped.insert(s.start); m.seek(to: s.end) }
        }
    }
    @State private var skipped = Set<Double>()

    // MARK: pieces

    private var loading: some View {
        ZStack {
            Color.black
            TVRemoteImage(url: ctx.meta.background ?? ctx.meta.poster).opacity(0.35).ignoresSafeArea()
            VStack(spacing: 18 * U) {
                ProgressView().scaleEffect(2)
                Text(tv.tr("Đang dựng trình phát", "Building the player")).font(.system(size: 16 * U)).foregroundColor(.white.opacity(0.8))
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }

    private func skipPill(_ a: (String, () -> Void)) -> some View {
        VStack { Spacer(); HStack { Spacer()
            Button(action: a.1) { HStack(spacing: 6 * U) { Text(a.0).font(.system(size: 15 * U, weight: .semibold)); Image(systemName: "forward.fill").font(.system(size: 14 * U)) } }
                .buttonStyle(TVPillStyle(primary: nextVisible)).focused($focus, equals: .skip).disabled(!show)
        }.padding(.trailing, 40 * U).padding(.bottom, show ? 110 * U : 60 * U) }
    }

    private var guideView: some View {
        VStack { HStack(alignment: .top, spacing: 12 * U) {
            Rectangle().fill(Color.white).frame(width: 3 * U).opacity(guideStep > 0 ? 1 : 0)
            VStack(alignment: .leading, spacing: 6 * U) {
                ForEach(Array(guide.enumerated()), id: \.offset) { i, g in
                    HStack(spacing: 0) { Text(g.0).font(.system(size: 15 * U, weight: .bold)); Text(" · \(g.1)").font(.system(size: 15 * U)).opacity(0.65) }
                        .opacity(i < guideStep ? 1 : 0).offset(y: i < guideStep ? 0 : -6 * U)
                }
            }
            Spacer()
        }.fixedSize(horizontal: false, vertical: true).padding(.leading, 75 * U).padding(.top, 24 * U); Spacer() }
        .foregroundColor(.white).animation(.easeOut(duration: 0.45), value: guideStep).allowsHitTesting(false)
    }

    private var controls: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.45), .init(color: .black.opacity(0.65), location: 1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 8 * U) {
                Text(ctx.meta.name).font(.system(size: 22 * U, weight: .bold))
                if let e = currentEp, let s = e.season, let n = e.episode, s > 0 {
                    Text("S\(s) E\(n)" + ((e.title ?? "").isEmpty ? "" : " • \(e.title!)")).font(.system(size: 15 * U)).opacity(0.8)
                }
                bar
                HStack(spacing: 18 * U) {
                    icon(m.paused ? "play.fill" : "pause.fill", .play) { m.toggle(); scheduleHide() }
                    if let nid = nextID { icon("forward.end.fill", .next) { playEpisode(nid) } }
                    icon("captions.bubble", .subs) { panel = "subs" }
                    icon("speaker.wave.2", .audio) { panel = "audio" }
                    icon("cloud", .src) { panel = "sources"; loadSources() }
                    if m.speed == 1 { icon("speedometer", .speed) { panel = "speed" } }
                    else { Button { panel = "speed" } label: { Text(String(format: "%g×", m.speed)).font(.system(size: 15 * U, weight: .bold)).frame(minWidth: 44 * U, minHeight: 44 * U) }.buttonStyle(TVBarIconStyle()).focused($focus, equals: .speed) }
                    if ctx.meta.isSeries, !ctx.videos.isEmpty { icon("square.stack", .eps) { epSeason = currentEp?.season ?? 1; panel = "eps" } }
                    Spacer()
                    Text("\(fmt(m.pos)) / \(fmt(m.dur))").font(.system(size: 16 * U)).monospacedDigit()
                }.focusSection()
            }.padding(.horizontal, 75 * U).padding(.bottom, 28 * U)
        }.foregroundColor(.white).transition(.opacity)
    }

    private func icon(_ name: String, _ f: F, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 22 * U)).frame(width: 44 * U, height: 44 * U) }.buttonStyle(TVBarIconStyle()).focused($focus, equals: f)
    }

    /// Progress bar: white like Android TV; focused = thicker with a thumb; ◀▶ = 10 s, ▼ = play / pause.
    private var bar: some View {
        let on = focus == .bar
        let frac = CGFloat(m.dur > 0 ? min(1, max(0, m.pos / m.dur)) : 0)
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: (on ? 6 : 3) * U)
                Capsule().fill(Color.white).frame(width: g.size.width * frac, height: (on ? 6 : 3) * U)
                Circle().fill(Color.white).frame(width: (on ? 20 : 12) * U, height: (on ? 20 : 12) * U).offset(x: g.size.width * frac - (on ? 10 : 6) * U)
            }.frame(maxHeight: .infinity)
        }
        .frame(height: 24 * U)
        .focusable().focused($focus, equals: .bar)
        .onTapGesture { m.toggle(); scheduleHide() }
        .onMoveCommand { d in
            switch d { case .left: nudge(-10); case .right: nudge(10); case .down: focus = .play; default: break }
            scheduleHide()
        }
        .animation(.easeOut(duration: 0.12), value: on)
    }

    // MARK: side panels

    private var subList: [TVSubOpt] {
        let p = tv.current
        let pref = p?.subPriority ?? []
        func rank(_ o: TVSubOpt) -> Int {
            if o.unknown { return pref.firstIndex(of: "unknown") ?? -1 }
            return pref.firstIndex { Langs.matches(o.lang, $0) } ?? 99
        }
        var l = m.subOpts.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map { $0.element }
        if p?.onlyPreferredSubs == true, !pref.isEmpty { l = l.filter { rank($0) < 99 } }   // same rule as the iPhone player
        return l
    }
    private func langName(_ o: TVSubOpt) -> String {
        if o.unknown { return tv.tr("Không rõ", "Unknown") }
        return Langs.all.first { Langs.matches(o.lang, $0.code) }?.name ?? o.lang.uppercased()
    }

    /// Episode tile like Android TV's EpRow: picture, number + title, three lines of summary.
    private func epRow(_ v: Video) -> some View {
        Button { playEpisode(v.id) } label: {
            HStack(alignment: .top, spacing: 12 * U) {
                ZStack { Theme.surface; TVRemoteImage(url: v.thumbnail ?? ctx.meta.background) }.frame(width: 130 * U, height: 73 * U).clipShape(RoundedRectangle(cornerRadius: 6 * U))
                VStack(alignment: .leading, spacing: 3 * U) {
                    Text("\(v.episode ?? 0). " + (v.title ?? "")).font(.system(size: 16 * U, weight: .bold)).lineLimit(1)
                    if let o = v.overview, !o.isEmpty { Text(o).font(.system(size: 12 * U)).opacity(0.7).lineLimit(3).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 0)
            }
        }.buttonStyle(TVCardRowStyle(selected: v.id == ctx.videoID)).focused($focus, equals: .item("ep\(v.id)"))
    }

    private func row(_ title: String, _ sub: String? = nil, _ selected: Bool, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack { VStack(alignment: .leading, spacing: 2 * U) { Text(title).font(.system(size: 17 * U, weight: .semibold)).lineLimit(1); if let sub, !sub.isEmpty { Text(sub).font(.system(size: 13 * U)).opacity(0.65).lineLimit(1) } }
                Spacer(); if selected { Image(systemName: "checkmark") } }
        }.buttonStyle(TVCardRowStyle(selected: selected)).focused($focus, equals: .item(id))
    }

    @ViewBuilder private func panelView(_ pn: String) -> some View {
        let popover = pn == "audio" || pn == "speed" || pn == "sources"
        // the choice opens right above the bar button it came from (Apple style); Episodes stays a side sheet
        let slot = pn == "audio" ? 2 : pn == "sources" ? 3 : 4
        ZStack(alignment: popover ? .bottomLeading : .trailing) {
            Color.black.opacity(popover ? 0.18 : 0.3).ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 10 * U) {
                Text(pn == "subs" ? tv.tr("Phụ đề", "Subtitles") : pn == "audio" ? tv.tr("Âm thanh", "Audio") : pn == "speed" ? tv.tr("Tốc độ", "Speed") : pn == "sources" ? tv.tr("Nguồn", "Sources") : tv.tr("Tập", "Episodes")).font(.system(size: 20 * U, weight: .bold))
                if pn == "eps" {
                    let seasons = Array(Set(ctx.videos.compactMap { $0.season }.filter { $0 > 0 })).sorted()
                    ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(seasons, id: \.self) { s in
                        Button { epSeason = s } label: { Text("\(tv.t("season")) \(s)").font(.system(size: 14 * U, weight: .semibold)) }.buttonStyle(TVPillStyle(selected: epSeason == s)).focused($focus, equals: .item("s\(s)"))
                    } } }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6 * U) {
                        switch pn {
                        case "audio":
                            ForEach(m.audio) { a in row(a.title, nil, a.selected, a.id) { m.pickAudio(a); closePanel(.audio) } }
                        case "speed":
                            ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], id: \.self) { s in row(String(format: "%g×", s), nil, m.speed == s, "sp\(s)") { m.setSpeed(s); closePanel(.speed) } }
                        case "sources":
                            if sources.isEmpty { Text(loadingSources ? tv.tr("Đang tìm nguồn…", "Finding sources…") : tv.tr("Không có nguồn phát", "No playable source")).font(.system(size: 15 * U)).opacity(0.6) }
                            ForEach(Array(sources.enumerated()), id: \.offset) { i, src in
                                row(src.addon + " · " + src.name.replacingOccurrences(of: "\n", with: " "), src.detail.replacingOccurrences(of: "\n", with: " "), src.url == ctx.url, "src\(i)") { switchTo(src) }
                            }
                        default:
                            ForEach(ctx.videos.filter { ($0.season ?? 0) == epSeason && $0.episode != nil }.sorted { $0.episode! < $1.episode! }) { v in
                                epRow(v)
                            }
                        }
                    }
.padding(8 * U) }
            }.padding(20 * U).frame(width: (pn == "eps" || pn == "sources" ? 440 : 300) * U)
            .frame(maxHeight: popover ? 330 * U : .infinity).fixedSize(horizontal: false, vertical: false)
            .tvGlass(24).padding(popover ? 0 : 14 * U)
            .padding(.leading, popover ? max(40, 75 + CGFloat(slot + (nextID != nil ? 1 : 0)) * 62 - 20) * U : 0)
            .padding(.bottom, popover ? 100 * U : 0).focusSection()
        }
        .onAppear {
            hideTask?.cancel()
            switch pn {
            case "audio": focus = (m.audio.first(where: { $0.selected }) ?? m.audio.first).map { F.item($0.id) } ?? F.root
            case "speed": focus = .item("sp\(m.speed)")
            case "sources": focus = .item("src0")
            default: focus = .item("ep\(ctx.videoID)")
            }
        }
    }
    // MARK: subtitles panel (Android TV layout: on/off switch, language groups, the subtitles of the chosen language, live style controls)

    private var subGroups: [(name: String, items: [TVSubOpt])] {
        var order: [String] = []; var by: [String: [TVSubOpt]] = [:]
        for o in subList { let n = langName(o); if by[n] == nil { order.append(n) }; by[n, default: []].append(o) }
        return order.map { ($0, by[$0] ?? []) }
    }
    private var subLangNow: String {
        if let l = subLang, subGroups.contains(where: { $0.name == l }) { return l }
        if let id = m.subID, let o = subList.first(where: { $0.id == id }) { return langName(o) }
        return subGroups.first?.name ?? ""
    }
    private func setSubsOn(_ on: Bool) {
        if on { if let o = lastSub ?? subList.first(where: { $0.id == m.subID }) ?? subGroups.first(where: { $0.name == subLangNow })?.items.first ?? subList.first { m.pickSub(o); lastSub = o } }
        else { if let id = m.subID { lastSub = subList.first { $0.id == id } }; m.pickSub(nil) }
    }
    private func subDelayStep(_ d: Double) {
        subDelay = d == 0 ? 0 : ((subDelay + d) * 10).rounded() / 10
        m.setSubDelay(subDelay)
        if let id = tv.current?.id { let v = ctx.videoID; let off = subDelay; tv.edit(id) { if off == 0 { $0.subOffsets[v] = nil } else { $0.subOffsets[v] = off } } }
    }
    private func subPosStep(_ d: Double) {
        let cur = UserDefaults.standard.object(forKey: "subPos") as? Double ?? 0.05
        UserDefaults.standard.set(min(0.4, max(0, ((cur + d) * 100).rounded() / 100)), forKey: "subPos")
        tv.capturePrefs(); m.subStyleChanged(); sizeTick += 1
    }
    private var subPosNow: Int { _ = sizeTick; return Int(((UserDefaults.standard.object(forKey: "subPos") as? Double ?? 0.05) * 100).rounded()) }

    private func stepper(_ icon: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 18 * U, weight: .bold)).frame(width: 44 * U, height: 40 * U) }.buttonStyle(TVSquareStyle()).focused($focus, equals: .item(id))
    }
    private var bilingualOn: Bool { _ = sizeTick; return m.canBilingual && UserDefaults.standard.bool(forKey: "bilingual") }
    private func setBilingual(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "bilingual"); tv.capturePrefs()
        m.setOwnSubs(on); sizeTick += 1
    }
    /// Android TV's pick rules: single = toggle; bilingual = first pick is line 1, second pick is line 2, picking line 1 again promotes line 2.
    private func pickSubUI(_ o: TVSubOpt) {
        if !bilingualOn {
            if m.subID == o.id { m.pickSub(nil) } else { m.pickSub(o); lastSub = o }
            m.pickSecond(nil)
        } else if m.subID == o.id {
            let sec = m.secondID.flatMap { id in subList.first { $0.id == id } }
            m.pickSecond(nil); m.pickSub(sec)
        } else if m.secondID == o.id { m.pickSecond(nil) }
        else if m.subID == nil { m.pickSub(o); lastSub = o }
        else { m.pickSecond(o) }
    }
    private func cleanCue(_ t: String) -> String {
        t.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: #"\{[^}]*\}|<[^>]+>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The pair drawn by the app (bilingual): line 1 white, line 2 yellow italic, under it; bottom offset from the position setting like Android TV.
    @ViewBuilder private var bilingualOverlay: some View {
        if bilingualOn, m.subID != nil {
            let d = UserDefaults.standard
            let size = d.object(forKey: "subSize") as? Double ?? 20, size2 = d.object(forKey: "sub2_size") as? Double ?? 18
            let pos = d.object(forKey: "subPos") as? Double ?? 0.05
            VStack(spacing: 4 * U) {
                Spacer()
                let p = cleanCue(m.subText), q = cleanCue(m.sub2Text)
                if !p.isEmpty { Text(p).font(.system(size: size * U, weight: d.bool(forKey: "sub_bold") ? .bold : .medium)).foregroundColor(.white) }
                if !q.isEmpty { Text(q).font(.system(size: size2 * U, weight: .medium)).italic().foregroundColor(Color(red: 1, green: 0.84, blue: 0.04)) }
            }
            .multilineTextAlignment(.center).shadow(color: .black, radius: 3 * U).shadow(color: .black, radius: 1 * U)
            .padding(.horizontal, 160 * U).padding(.bottom, (12 + pos * 420) * U).allowsHitTesting(false)
        }
    }

    private var subsPanel: some View {
        let groups = subGroups
        let sel = subLangNow
        let shown = groups.first { $0.name == sel }?.items ?? []
        let on = m.subID != nil
        let bi = bilingualOn
        return ZStack {
            Color.black.opacity(0.3).ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 14 * U) {
                HStack(spacing: 14 * U) {
                    Text(tv.tr("Phụ đề", "Subtitles")).font(.system(size: 34 * U, weight: .bold))
                    Spacer()
                    switchPill(on, "tog") { setSubsOn(!on) }
                    Button { closePanel(.subs) } label: { Image(systemName: "xmark").font(.system(size: 20 * U, weight: .semibold)).frame(width: 44 * U, height: 44 * U) }
                        .buttonStyle(TVSquareStyle(round: true)).focused($focus, equals: .item("close"))
                }
                HStack(alignment: .top, spacing: 26 * U) {
                    if on || !groups.isEmpty {
                        VStack(alignment: .leading, spacing: 8 * U) {
                            Text(tv.tr("Ngôn ngữ", "Languages")).font(.system(size: 15 * U, weight: .semibold)).opacity(0.6)
                            ScrollView { VStack(spacing: 8 * U) {
                                ForEach(groups, id: \.name) { g in
                                    Button { subLang = g.name } label: { HStack { Text("\(g.name)  (\(g.items.count))").font(.system(size: 17 * U, weight: .semibold)).lineLimit(1); Spacer(); if g.name == sel { Image(systemName: "checkmark") } } }
                                        .buttonStyle(TVCardRowStyle(selected: g.name == sel)).focused($focus, equals: .item("lang:\(g.name)"))
                                }
                                if groups.isEmpty { Text(tv.tr("Không có phụ đề", "No subtitles")).font(.system(size: 15 * U)).opacity(0.6) }
                            }
.padding(8 * U) }
                        }.frame(width: 215 * U).focusSection()
                        VStack(alignment: .leading, spacing: 8 * U) {
                            Text(tv.tr("Phụ đề", "Subtitles")).font(.system(size: 15 * U, weight: .semibold)).opacity(0.6)
                            ScrollView { VStack(spacing: 8 * U) {
                                ForEach(Array(shown.enumerated()), id: \.element.id) { i, o in
                                    let mark: String? = m.subID == o.id ? (bi ? "1" : "✓") : (m.secondID == o.id ? "2" : nil)
                                    Button { pickSubUI(o) } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2 * U) {
                                                Text((o.label.isEmpty ? langName(o) : o.label) + "  #\(i + 1)").font(.system(size: 16 * U, weight: .semibold)).lineLimit(1)
                                                Text("\(langName(o)) · \(o.id.split(separator: ":").last.map(String.init) ?? o.id)").font(.system(size: 12 * U)).opacity(0.6).lineLimit(1)
                                            }
                                            Spacer()
                                            if mark == "✓" { Image(systemName: "checkmark") }
                                            else if let mk = mark { Text(mk).font(.system(size: 14 * U, weight: .bold)).foregroundColor(.white).frame(width: 26 * U, height: 26 * U).background(Circle().fill(Color.black)) }
                                        }
                                    }.buttonStyle(TVCardRowStyle(selected: mark != nil)).focused($focus, equals: .item(o.id))
                                }
                            }
.padding(8 * U) }
                        }.frame(maxWidth: .infinity).focusSection()
                    } else { Spacer() }
                    if m.canStyle {
                        VStack(alignment: .leading, spacing: 10 * U) {
                            Text(tv.tr("Kiểu hiển thị", "Style")).font(.system(size: 15 * U, weight: .semibold)).opacity(0.6)
                            Text(tv.tr("Độ trễ phụ đề", "Subtitle delay")).font(.system(size: 16 * U))
                            HStack(spacing: 8 * U) { stepper("minus", "d-") { subDelayStep(-0.1) }; Text(String(format: "%+.3fs", subDelay)).font(.system(size: 16 * U)).monospacedDigit().frame(width: 84 * U); stepper("plus", "d+") { subDelayStep(0.1) } }
                            Button { subDelayStep(0) } label: { Text(tv.tr("Đặt lại", "Reset")).font(.system(size: 15 * U, weight: .semibold)).foregroundColor(Color(red: 1, green: 0.84, blue: 0.04)) }
                                .buttonStyle(TVLinkStyle()).focused($focus, equals: .item("dr"))
                            Text(tv.tr("Cỡ phụ đề", "Subtitle size")).font(.system(size: 16 * U))
                            HStack(spacing: 8 * U) { stepper("minus", "size-") { subSizeStep(-2) }; Text("\(Int(subSizeNow))").font(.system(size: 16 * U)).monospacedDigit().frame(width: 84 * U); stepper("plus", "size+") { subSizeStep(2) } }
                            Text(tv.tr("Vị trí phụ đề", "Subtitle position")).font(.system(size: 16 * U))
                            HStack(spacing: 8 * U) { stepper("arrow.down", "pos-") { subPosStep(-0.05) }; Text("\(subPosNow)%").font(.system(size: 16 * U)).monospacedDigit().frame(width: 84 * U); stepper("arrow.up", "pos+") { subPosStep(0.05) } }
                            Spacer(minLength: 0)
                            if m.canBilingual {
                                HStack { Text(tv.tr("Phụ đề song ngữ", "Bilingual subtitles")).font(.system(size: 15 * U)); Spacer(); switchPill(bi, "bi") { setBilingual(!bi) } }
                            }
                        }.frame(width: 250 * U).focusSection()
                    }
                }
            }.padding(.horizontal, 28 * U).padding(.vertical, 22 * U).tvGlass(24).padding(.horizontal, 60 * U).padding(.vertical, 40 * U)
        }
        .onAppear {
            hideTask?.cancel()
            if let id = m.subID, subList.contains(where: { $0.id == id }) { focus = .item(id) }
            else if let g = subGroups.first { focus = .item("lang:\(g.name)") } else { focus = .item("tog") }
        }
    }

    /// iOS-style switch (blue when on) as one focusable control.
    private func switchPill(_ on: Bool, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? Color(red: 0.275, green: 0.345, blue: 0.941) : Color.white.opacity(0.25)).frame(width: 52 * U, height: 30 * U)
                Circle().fill(Color.white).frame(width: 26 * U, height: 26 * U).padding(2 * U)
            }.animation(.easeOut(duration: 0.12), value: on)
        }.buttonStyle(TVLinkStyle(ring: true)).focused($focus, equals: .item(id))
    }

    /// Episodes (Android TV EpRow): season menu, then a picture + number + title + three lines of summary per episode.
    private var epsPanel: some View {
        let seasons = Array(Set(ctx.videos.compactMap { $0.season }.filter { $0 > 0 })).sorted()
        return ZStack(alignment: .trailing) {
            Color.black.opacity(0.3).ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 10 * U) {
                Text(tv.tr("Tập", "Episodes")).font(.system(size: 20 * U, weight: .bold))
                Menu {
                    ForEach(seasons, id: \.self) { sn in Button("\(tv.t("season")) \(sn)") { epSeason = sn } }
                } label: { Text("\(tv.t("season")) \(epSeason) ▾").font(.system(size: 16 * U)) }
                    .buttonStyle(TVLinkStyle()).focused($focus, equals: .item("seasonMenu"))
                ScrollView { VStack(spacing: 6 * U) {
                    ForEach(ctx.videos.filter { ($0.season ?? 0) == epSeason && $0.episode != nil }.sorted { $0.episode! < $1.episode! }) { v in epRow(v) }
                }
.padding(8 * U) }
            }.padding(20 * U).frame(width: 440 * U).frame(maxHeight: .infinity).tvGlass(24).padding(14 * U).focusSection()
        }
        .onAppear { hideTask?.cancel(); focus = .item("ep\(ctx.videoID)") }
    }

    @State private var sizeTick = 0
    private var subSizeNow: Double { _ = sizeTick; return UserDefaults.standard.object(forKey: "subSize") as? Double ?? 20 }
    /// Size buttons in the subtitle panel (same step and 12–40 range as the iOS/Android players, Cane 24/12); tvOS has no second subtitle, so only `subSize`.
    private func subSizeStep(_ d: Double) {
        let cur = UserDefaults.standard.object(forKey: "subSize") as? Double ?? 20
        let new = min(40, max(12, cur + d))
        UserDefaults.standard.set(new, forKey: "subSize")
        if bilingualOn { let c2 = UserDefaults.standard.object(forKey: "sub2_size") as? Double ?? 18; UserDefaults.standard.set(min(40, max(12, c2 + (new - cur))), forKey: "sub2_size") }   // the second line follows (Android TV)
        tv.capturePrefs(); m.subStyleChanged(); sizeTick += 1
    }
    private func closePanel(_ back: F) { panel = nil; show = true; focus = back; scheduleHide() }

    // MARK: actions

    private func reveal(_ at: F = .bar) { show = true; DispatchQueue.main.async { focus = at }; scheduleHide() }
    private func scheduleHide() { hideTask?.cancel(); hideTask = Task { try? await Task.sleep(nanoseconds: 4_500_000_000); if !Task.isCancelled, panel == nil { show = false; focus = .root } } }
    private func nudge(_ d: Double) {
        guard Date() > swipeBlockUntil else { return }   // a swipe on the touch pad also sends ◀▶ moves: the swipe already seeks
        m.seek(to: m.pos + d)
        let side = d < 0 ? "back" : "fwd"
        flashTotal = flash == side ? flashTotal + Int(abs(d)) : Int(abs(d)); flash = side
        flashTask?.cancel(); flashTask = Task { try? await Task.sleep(nanoseconds: 800_000_000); if !Task.isCancelled { flash = nil } }
    }
    /// Swipe on the Siri Remote touch pad = seek: ~2 min per full-pad swipe, up to 4x more when it is fast; a click on the edge keeps the 10 s step.
    private func swipe(_ dx: CGFloat, _ vx: CGFloat, _ ended: Bool) {
        guard panel == nil else { return }
        swipePeak = max(swipePeak, abs(vx))
        if abs(dx) > 30 { swipeBlockUntil = Date().addingTimeInterval(ended ? 0.4 : 0.8) }
        guard abs(dx) >= 60 else { if ended { swipePeak = 0 }; return }
        let secs = Double(dx) / 1000 * 120 * Double(1 + min(3, swipePeak / 1500))
        flash = dx < 0 ? "back" : "fwd"; flashTotal = Int(abs(secs))
        if ended {
            m.seek(to: m.pos + secs); swipePeak = 0
            flashTask?.cancel(); flashTask = Task { try? await Task.sleep(nanoseconds: 800_000_000); if !Task.isCancelled { flash = nil } }
        }
    }

    // MARK: Siri / Now Playing ("skip forward 10 minutes", "pause"): commands go to whichever engine is playing
    private func installSiri() {
        TVSiri.install(play: { if m.paused { m.toggle() } }, pause: { if !m.paused { m.toggle() } }, toggle: { m.toggle() },
                       seekBy: { m.seek(to: m.pos + $0) }, seekTo: { m.seek(to: $0) })
        updateNowPlaying()
    }
    private func updateNowPlaying() {
        guard m.started else { return }
        TVSiri.update(title: ctx.meta.name, pos: m.pos, dur: m.dur, rate: m.paused ? 0 : m.speed)
    }

    private func exit() {
        if let p = panel { panel = nil; show = true; focus = p == "subs" ? .subs : p == "audio" ? .audio : p == "speed" ? .speed : p == "sources" ? .src : .eps; scheduleHide(); return }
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
    private func loadSources() {
        guard sources.isEmpty, !loadingSources, let p = tv.current else { return }
        loadingSources = true
        Task {
            let all = await AddonClient.collectStreams(tv.addons, type: ctx.meta.type, id: ctx.videoID, wait: max(4, p.stream.timeout))
            sources = StreamPicker.order(all, p.stream, pick: p.seriesPicks[ctx.meta.imdbID]).filter { $0.url != nil }.prefix(60).map { $0 }
            loadingSources = false
            if panel == "sources" { focus = .item("src0") }
        }
    }
    /// Another source from the player: same position, same episode.
    private func switchTo(_ src: StreamItem) {
        guard !finishing else { return }
        finishing = true
        let at = m.pos
        if m.dur > 0 { tv.saveProgress(ctx, position: m.pos, duration: m.dur, watched: m.watched) }
        m.stop()
        Task { await tv.flushHistory(); if let e = await tv.play(meta: ctx.meta, videos: ctx.videos, videoID: ctx.videoID, source: src, startAt: at) { tv.error = e; if tv.stack.last == .player { tv.stack.removeLast() } } }
    }
    private func playNext() { if let n = nextID { playEpisode(n) } }
    private func playEpisode(_ id: String) {
        guard !finishing else { return }
        finishing = true
        if m.dur > 0 { tv.saveProgress(ctx, position: m.pos, duration: m.dur, watched: m.watched) }
        m.stop()
        Task { await tv.flushHistory(); if let e = await tv.play(meta: ctx.meta, videos: ctx.videos, videoID: id) { tv.error = e; if tv.stack.last == .player { tv.stack.removeLast() } } }
    }
    private func fmt(_ s: Double) -> String { let t = Int(max(0, s)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }

    /// Parents guide lines (Nudity, Violence...) fade in one by one from the top-left shortly after the picture starts (APP_SPEC 6.3).
    private func loadGuide() async {
        let id = ctx.meta.imdbID
        guard id.hasPrefix("tt"), let d = try? await Net.data("https://api.tiffara.com/titles/\(id)/parentsGuide", headers: ["Accept": "application/json"], timeout: 10),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let cats = j["parentsGuide"] as? [[String: Any]] else { return }
        let names = ["SEXUAL_CONTENT": tv.tr("Khỏa thân", "Nudity"), "VIOLENCE": tv.tr("Bạo lực", "Violence"), "PROFANITY": tv.tr("Ngôn từ tục", "Profanity"),
                     "ALCOHOL_DRUGS": tv.tr("Rượu, ma túy", "Alcohol & drugs"), "FRIGHTENING_INTENSE_SCENES": tv.tr("Cảnh đáng sợ", "Frightening scenes")]
        let order = ["severe": 0, "moderate": 1, "mild": 2]
        let lv = ["severe": tv.tr("Nặng", "Severe"), "moderate": tv.tr("Vừa", "Moderate"), "mild": tv.tr("Nhẹ", "Mild")]
        var out: [(Int, String, String)] = []
        for c in cats {
            guard let name = names[(c["category"] as? String ?? "").uppercased()], let bd = c["severityBreakdowns"] as? [[String: Any]] else { continue }
            var none = 0, dom = "", votes = -1
            for b in bd { let l = (b["severityLevel"] as? String ?? "").lowercased(); let v = b["voteCount"] as? Int ?? 0; if l == "none" { none = v } else if v > votes { votes = v; dom = l } }
            guard let r = order[dom], votes > none else { continue }
            out.append((r, name, lv[dom] ?? dom))
        }
        let top = out.sorted { $0.0 < $1.0 }.prefix(5).map { ($0.1, $0.2) }
        guard !top.isEmpty else { return }
        while !m.started { try? await Task.sleep(nanoseconds: 300_000_000); if Task.isCancelled { return } }
        guide = Array(top); showGuide = true; guideStep = 0
        for i in 1...guide.count { try? await Task.sleep(nanoseconds: i == 1 ? 150_000_000 : 450_000_000); guideStep = i }
        try? await Task.sleep(nanoseconds: 7_000_000_000); showGuide = false
    }
}


// MARK: Siri Remote touch pad swipe + Siri / Now Playing commands

/// Reports horizontal swipes on the touch pad (translation in pad points, velocity, ended). The recogniser sits on the window: the focused view, not this one, is what the pad's touches reach.
struct TVSwipe: UIViewRepresentable {
    let onPan: (CGFloat, CGFloat, Bool) -> Void
    func makeCoordinator() -> Coord { Coord(onPan) }
    func makeUIView(context: Context) -> Host { let v = Host(); v.coord = context.coordinator; return v }
    func updateUIView(_ v: Host, context: Context) { context.coordinator.onPan = onPan }
    static func dismantleUIView(_ v: Host, coordinator: Coord) { coordinator.detach() }

    final class Host: UIView {
        weak var coord: Coord?
        override func didMoveToWindow() { super.didMoveToWindow(); if let w = window { coord?.attach(w) } else { coord?.detach() } }
    }
    final class Coord: NSObject, UIGestureRecognizerDelegate {
        var onPan: (CGFloat, CGFloat, Bool) -> Void
        private var pan: UIPanGestureRecognizer?
        private weak var win: UIWindow?
        init(_ f: @escaping (CGFloat, CGFloat, Bool) -> Void) { onPan = f }
        func attach(_ w: UIWindow) {
            guard pan == nil else { return }
            let p = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            p.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            p.cancelsTouchesInView = false
            p.delegate = self
            w.addGestureRecognizer(p); pan = p; win = w
        }
        func detach() { if let p = pan { win?.removeGestureRecognizer(p) }; pan = nil }
        @objc func handle(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view), v = g.velocity(in: g.view)
            switch g.state {
            case .changed: onPan(t.x, v.x, false)
            case .ended, .cancelled, .failed: onPan(t.x, v.x, true)
            default: break
            }
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
}

/// Registers play / pause / skip / scrub with the system so Siri ("skip forward 10 minutes", "rewind 30 seconds", "pause") and the Control Centre reach the player.
@MainActor
enum TVSiri {
    private static var tokens: [(MPRemoteCommand, Any)] = []
    static func install(play: @escaping () -> Void, pause: @escaping () -> Void, toggle: @escaping () -> Void, seekBy: @escaping (Double) -> Void, seekTo: @escaping (Double) -> Void) {
        clear()
        let c = MPRemoteCommandCenter.shared()
        func add(_ cmd: MPRemoteCommand, _ h: @escaping (MPRemoteCommandEvent) -> Void) {
            cmd.isEnabled = true
            tokens.append((cmd, cmd.addTarget { e in Task { @MainActor in h(e) }; return .success }))
        }
        add(c.playCommand) { _ in play() }
        add(c.pauseCommand) { _ in pause() }
        add(c.togglePlayPauseCommand) { _ in toggle() }
        c.skipForwardCommand.preferredIntervals = [10, 30, 60, 600]
        c.skipBackwardCommand.preferredIntervals = [10, 30, 60, 600]
        add(c.skipForwardCommand) { e in seekBy((e as? MPSkipIntervalCommandEvent)?.interval ?? 10) }
        add(c.skipBackwardCommand) { e in seekBy(-((e as? MPSkipIntervalCommandEvent)?.interval ?? 10)) }
        add(c.changePlaybackPositionCommand) { e in if let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime { seekTo(t) } }
    }
    static func update(title: String, pos: Double, dur: Double, rate: Double) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: dur,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: pos,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        MPNowPlayingInfoCenter.default().playbackState = rate == 0 ? .paused : .playing
    }
    static func clear() {
        for (cmd, t) in tokens { cmd.removeTarget(t); cmd.isEnabled = false }
        tokens = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}


/// Glass list row (tvOS look): translucent, the open choice slightly lighter, the focused row bright white and a touch larger.
struct TVCardRowStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, selected: selected) }
    struct Body<L: View>: View {
        let label: L; let selected: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.foregroundColor(f ? .black : .white)
                .padding(.horizontal, 14 * U).padding(.vertical, 10 * U).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12 * U, style: .continuous).fill(f ? Color.white.opacity(0.92) : Color.white.opacity(selected ? 0.18 : 0.07)))
                .shadow(color: .black.opacity(f ? 0.35 : 0), radius: 14 * U, y: 6 * U)
                .scaleEffect(f ? 1.03 : 1)
                .animation(.easeOut(duration: 0.12), value: f)
        }
    }
}
/// Frosted glass card for the player panels (material blur + hairline edge + soft shadow).
struct TVGlass: ViewModifier {
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: radius * U, style: .continuous).fill(.regularMaterial).environment(\.colorScheme, .dark))
            .overlay(RoundedRectangle(cornerRadius: radius * U, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 30 * U, y: 12 * U)
    }
}
extension View { func tvGlass(_ r: CGFloat = 22) -> some View { modifier(TVGlass(radius: r)) } }
/// Small square (or round) control: dark grey, white ring when focused.
struct TVSquareStyle: ButtonStyle {
    var round = false
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, round: round) }
    struct Body<L: View>: View {
        let label: L; let round: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.foregroundColor(f ? .black : .white)
                .background(RoundedRectangle(cornerRadius: round ? 22 * U : 10 * U, style: .continuous).fill(f ? Color.white.opacity(0.92) : Color.white.opacity(0.14)))
                .scaleEffect(f ? 1.06 : 1).animation(.easeOut(duration: 0.12), value: f)
        }
    }
}
/// Plain text / switch control with a ring when focused.
struct TVLinkStyle: ButtonStyle {
    var ring = false
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, ring: ring) }
    struct Body<L: View>: View {
        let label: L; let ring: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.foregroundColor(.white).padding(.horizontal, ring ? 0 : 6 * U).padding(.vertical, ring ? 0 : 3 * U)
                .background(RoundedRectangle(cornerRadius: ring ? 16 * U : 8 * U, style: .continuous).fill(Color.white.opacity(f ? 0.28 : 0)).padding(ring ? -4 * U : 0))
        }
    }
}
