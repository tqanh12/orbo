import SwiftUI
import AVKit
import Libmpv
import MediaPlayer

// Apple TV player: ONE control UI (Android TV layout: title, episode, purple progress bar, icon row, side panels) on top of either engine,
// AVPlayer (MP4 / HLS, display + audio matching by the system) or mpv (MKV, external subtitles).

struct TVSubOpt: Identifiable, Hashable {
    let id: String        // address of the file, or "embedded:<number>"
    let lang: String
    let label: String
    let note: String
    let unknown: Bool
    init(_ s: SubItem) { id = s.url; lang = s.lang; label = s.embedded ? s.id : s.addon; note = s.embedded ? s.addon : s.id; unknown = s.unknown }
}

@MainActor
protocol TVEngine: ObservableObject, TVRemoteHook {
    var pos: Double { get }
    var dur: Double { get }
    var paused: Bool { get }
    var started: Bool { get }
    var audio: [AudioTrack] { get }
    /// Every subtitle there is: the file's own tracks first, then the addons'.
    var subItems: [SubItem] { get }
    /// The subtitle to start with, asked once when the file's own tracks are known.
    var startSub: ([SubItem], String?) -> SubItem? { get set }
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
    @State private var failed: UUID?   // the playback whose first engine failed
    var body: some View {
        if let ctx = tv.playCtx {
            let mpv = ctx.useMPV != (failed == ctx.id)
            Group {
                if mpv { TVPlayerView(ctx: ctx, onFailed: { failed = failed == ctx.id ? nil : ctx.id }, make: TVMPVModel()) }
                else { TVPlayerView(ctx: ctx, onFailed: { failed = failed == ctx.id ? nil : ctx.id }, make: TVAVModel()) }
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
    @Published private var tracks: [SubItem] = []
    var subItems: [SubItem] { tracks + (ctx?.subs ?? []) }
    var startSub: ([SubItem], String?) -> SubItem? = { _, _ in nil }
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
        if dur > 0, abs(t - lastSave) > 20 { lastSave = t; onProgress(t, dur, watched); watched = 0 }
    }

    private func loadTracks() {
        guard let item = player.currentItem else { return }
        Task {
            audioGroup = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            subGroup = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            refreshTracks()
            let s = startSub(subItems, audio.first { $0.selected }?.lang)
            pickSub(s?.embedded == true ? s.map { TVSubOpt($0) } : nil)   // also none: the system may have switched one on by itself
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
            var out: [SubItem] = []
            for (i, o) in g.options.enumerated() where !o.hasMediaCharacteristic(.containsOnlyForcedSubtitles) {
                let id = "embedded:\(i)"; subMap[id] = o
                var s = SubItem(id: o.displayName, url: id, lang: lang(o).isEmpty ? "und" : lang(o), addon: "Built-in"); s.stream = lang(o).isEmpty
                out.append(s)
                if sel.selectedMediaOption(in: g) == o { subID = id }
            }
            tracks = out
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
        guard let g = subGroup else { subID = nil; return }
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

    var startSub: ([SubItem], String?) -> SubItem? = { _, _ in nil }
    private var subAsked = false
    var subItems: [SubItem] {
        subTracks.map { t -> SubItem in
            let none = t.lang.isEmpty || t.lang == "und", name = t.title.isEmpty ? "#\(t.id)" : t.title
            var s = SubItem(id: t.bitmap ? name + " · PGS" : (t.ass ? name + " · ASS" : name), url: "embedded:" + t.id, lang: none ? "und" : t.lang, addon: "Built-in")
            s.bitmap = t.bitmap; s.ass = t.ass; s.forced = t.forced || t.title.lowercased().contains("forced"); s.stream = none
            return s
        } + (ctx?.subs ?? [])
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
        Task { try? await Task.sleep(nanoseconds: 700_000_000); guard !self.stopped else { return }
            self.audio = self.host.audioTracks(); self.subTracks = self.host.subTracks()
            if !self.subAsked, let s = self.startSub(self.subItems, self.audio.first { $0.selected }?.lang) { self.pickSub(TVSubOpt(s)) }
        }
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
            if abs(t - self.lastSave) > 20, self.dur > 0 { self.lastSave = t; self.onProgress(t, self.dur, self.watched); self.watched = 0 }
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
        subAsked = true
        guard let o else { host.setSub(nil, bitmap: true); subID = nil; showSubs(); return }
        if o.id.hasPrefix("embedded:") { host.setSub(String(o.id.dropFirst(9)), bitmap: true) } else { host.addSub(o.id) }
        subID = o.id
        showSubs()
    }
    func subStyleChanged() { host.applySubStyle() }
    func setSpeed(_ s: Double) { speed = s; host.setSpeed(s) }
    var canStyle: Bool { true }
    var canBilingual: Bool { true }
    func setOwnSubs(_ on: Bool) { ownDraw = on; if !on { pickSecond(nil) } else { showSubs() } }
    /// One subtitle is drawn by mpv. Only a pair is drawn by the app, and then mpv shows nothing: both at once put every line on the screen twice.
    private func showSubs() { host.setSubVisibility(subID != nil && !(ownDraw && secondID != nil)) }
    func pickSecond(_ o: TVSubOpt?) {
        guard let o else { host.setSecondarySub(nil); secondID = nil; sub2Text = ""; showSubs(); return }
        secondID = o.id; showSubs()
        if o.id.hasPrefix("embedded:") { host.setSecondarySub(String(o.id.dropFirst(9))) }
        else {
            host.addSubQuiet(o.id) { [weak self] id in guard let self, self.secondID == o.id else { return }; self.host.setSecondarySub(id); self.showSubs() }
        }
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
    private enum F: Hashable { case play, next, subs, audio, speed, eps, src, skip, item(String) }
    @FocusState private var focus: F?
    /// Who gets the remote: the film (controls hidden) and the progress bar take the keys and swipes themselves (`TVRemoteCatcher`, as on the main screen),
    /// the buttons and panels use the tvOS focus.
    private enum At: String { case film, bar, buttons }
    @State private var at = At.film
    @State private var barTick = 0       // the buttons are built anew when the remote goes up to the bar
    @State private var sending = false   // `to` is bringing the focus to a button
    @State private var show = false
    @State private var panel: String?
    @State private var hideTask: Task<Void, Never>?
    @State private var focusTask: Task<Void, Never>?
    @State private var flipped = Date.distantPast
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
    /// Where the film will go: set while seeking, nothing moves until it is confirmed (OK, or the remote rests).
    @State private var target: Double?
    /// Just sent there: shown until the engine reports a time near it.
    @State private var landing: Double?
    @State private var fingerDown = false
    @State private var steps = 0
    @State private var seekTask: Task<Void, Never>?
    @State private var coast: Task<Void, Never>?
    @State private var wheel = TVWheel()
    @State private var lastSub: TVSubOpt?
    @State private var subDelay = 0.0

    private var seg: TVSeg? { m.segments.first { m.pos >= $0.start - 1 && m.pos < $0.end - 1 } }
    private var nextID: String? { ctx.meta.isSeries ? tv.nextVideoID(after: ctx.videoID, in: ctx.videos) : nil }
    private var currentEp: Video? { ctx.videos.first { $0.id == ctx.videoID } }
    private var nextVisible: Bool { nextID != nil && m.dur > 300 && (seg?.kind == "outro" || m.dur - m.pos <= 40) }
    private var skipAct: (String, () -> Void)? {
        guard m.started, panel == nil, target == nil else { return nil }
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
            if let f = flash {
                HStack { if f == "fwd" { Spacer() }
                    VStack(spacing: 4 * U) { Image(systemName: f == "back" ? "backward.fill" : "forward.fill").font(.system(size: 34 * U)); Text("\(flashTotal) s").font(.system(size: 15 * U, weight: .bold)) }
                    if f == "back" { Spacer() } }.padding(.horizontal, 90 * U).foregroundColor(.white).allowsHitTesting(false)
            }
            if showGuide && !guide.isEmpty { guideView }
            if let a = skipAct, panel == nil { skipPill(a) }
            bilingualOverlay
            if show { controls }
            if !m.started { loading }
            // on top of everything: tvOS refuses the focus to a view that lies under others, and the controls cover the whole screen
            TVRemoteCatcher(active: at != .buttons && panel == nil, onKey: key, onRelease: released, onSwipe: swipe,
                            spoken: { at == .bar ? fmt(shownPos) + " / " + fmt(m.dur) : ctx.meta.name },
                            place: { "player|\(at.rawValue)|\(Int(shownPos))|\(target == nil ? "" : "seeking")|\(m.paused ? "paused" : "playing")|\(show ? "controls" : "")" }).frame(width: 2, height: 2)
        }
        .onAppear { wheel.onTurn = { turned($0) }; wheel.start() }
        .onExitCommand { exit() }
        .onChange(of: at) { _, a in tvTrace("at \(a.rawValue)") }
        .onChange(of: focus) { old, f in
            tvTrace("focus \(String(describing: old)) -> \(String(describing: f))")
            if panel == nil { scheduleHide() }
            if case .item(let id)? = f, id.hasPrefix("lang:") { subLang = String(id.dropFirst(5)) }   // resting on a language lists its subtitles
            // what had the focus is gone (a skip button that timed out): never leave the remote without a place
            if f == nil, at == .buttons, !sending { Task { try? await Task.sleep(nanoseconds: 250_000_000); if focus == nil, at == .buttons, !sending { if panel == nil { at = .bar } else { panelFocus() } } } }
        }
        .onChange(of: panel) { old, pn in
            hideTask?.cancel()
            if pn != nil { panelFocus() } else if let old { to(Self.icon(of: old)); scheduleHide() }
        }
        .onChange(of: m.started) { _, s in if s { installSiri(); if bilingualOn { m.setOwnSubs(true) }; subDelay = tv.current?.subOffsets[ctx.videoID] ?? 0; if subDelay != 0 { m.setSubDelay(subDelay) } } }
        .onChange(of: Int(m.pos)) { _, _ in updateNowPlaying() }
        .onChange(of: m.paused) { _, p in updateNowPlaying(); if p, m.started, at == .film, target == nil, !finishing, m.dur - m.pos > 2 { reveal(.buttons) } else { scheduleHide() } }   // paused by ▶, Siri or the phone: the controls show it
        .onPlayPauseCommand { flip() }
        .onDisappear { m.stop(); TVSiri.clear(); wheel.stop(); seekTask?.cancel(); coast?.cancel(); hideTask?.cancel() }   // however the player goes away (second play request, fallback, Menu), the old engine never keeps playing
        .task {
            m.onFailed = { m.stop(); onFailed() }   // the engine that failed must be silent before the other one starts
            m.onProgress = { p, d, w in tv.saveProgress(ctx, position: p, duration: d, watched: w) }
            m.onEnd = { finish(ended: true) }
            m.startSub = { tv.startSub($0, ctx.meta, ctx.videoID, audio: $1) }
            m.begin(ctx)
            m.segments = ctx.meta.isSeries ? await tv.loadSegments(ctx.videoID) : []
        }
        .task { await loadGuide() }
        .onChange(of: m.pos) { _, p in
            if let l = landing, abs(p - l) < 4 { landing = nil }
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
                .buttonStyle(TVPillStyle(primary: nextVisible)).focused($focus, equals: .skip).disabled(at != .buttons).id(barTick).onMoveCommand { if $0 == .down { toBar() } }
        }.padding(.trailing, 150).padding(.bottom, show ? 290 : 120) }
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

    /// Title, progress bar and buttons. They stay while a panel is open: the panel grows out of its button, which stays lit.
    private var controls: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.45), .init(color: .black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    if target != nil { Text(tv.tr("OK: xem từ đây   ·   Back: huỷ", "OK: play from here   ·   Back: cancel")).font(.system(size: 30, weight: .medium)).opacity(0.85) }
                    else {
                        Text(ctx.meta.name).font(.system(size: 44, weight: .bold))
                        if let e = currentEp, let s = e.season, let n = e.episode, s > 0 { Text("S\(s) E\(n)" + ((e.title ?? "").isEmpty ? "" : " • \(e.title!)")).font(.system(size: 30)).opacity(0.8) }
                    }
                }.lineLimit(1).opacity(panel == nil ? 1 : 0)
                bar.padding(.top, target == nil ? 18 : 130)
                HStack(spacing: 28) {
                    icon(m.paused ? "play.fill" : "pause.fill", .play) { m.toggle(); scheduleHide() }
                    if let nid = nextID { icon("forward.end.fill", .next) { playEpisode(nid) } }
                    icon("captions.bubble", .subs, "subs") { panel = "subs" }
                    icon("speaker.wave.2", .audio, "audio") { panel = "audio" }
                    icon("cloud", .src, "sources") { panel = "sources"; loadSources() }
                    icon("speedometer", .speed, "speed", text: m.speed == 1 ? nil : String(format: "%g×", m.speed)) { panel = "speed" }
                    if ctx.meta.isSeries, !ctx.videos.isEmpty { icon("square.stack", .eps, "eps") { epSeason = currentEp?.season ?? 1; panel = "eps" } }
                    Spacer()
                    Text("\(fmt(shownPos)) / \(fmt(m.dur))").font(.system(size: 32)).monospacedDigit().opacity(panel == nil ? 1 : 0.4)
                }
                // Disabled while the bar has the remote, and built anew when it leaves the buttons: a disabled button that had the focus keeps it, and then tvOS refuses it to the bar
                .padding(.top, 14).focusSection().disabled(panel != nil || at != .buttons).id(barTick).onMoveCommand { if $0 == .up { toBar() } }
            }.padding(.horizontal, 150).padding(.bottom, 44)
        }
        .foregroundColor(.white).frame(width: 1920, height: 1080)
        .overlayPreferenceValue(TVIconSpot.self) { spots in
            GeometryReader { g in if let pn = panel { popover(pn, at: spots[pn].map { g[$0].midX } ?? 960) } }
        }
        .transition(.opacity).animation(.spring(response: 0.32, dampingFraction: 0.86), value: panel)
    }

    /// The glass panel of `pn`, standing on the progress bar right above its button.
    private func popover(_ pn: String, at x: CGFloat) -> some View {
        let w: CGFloat = pn == "subs" ? (m.canStyle ? 1620 : 1100) : pn == "speed" ? 1270 : pn == "audio" ? 640 : 980
        let left = min(max(60, x - w / 2), 1860 - w)
        return Group {
            switch pn {
            case "subs": subsPanel
            case "eps": epsPanel
            case "speed": speedPanel
            default: listPanel(pn)
            }
        }
        .foregroundColor(.white).frame(width: w).tvGlass(22).focusSection()
        .frame(width: 1920, height: 852, alignment: .bottomLeading).offset(x: left)
        .transition(.scale(scale: 0.3, anchor: UnitPoint(x: x / 1920, y: 1)).combined(with: .opacity))
    }

    private func icon(_ name: String, _ f: F, _ pn: String? = nil, text: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Group { if let text { Text(text).font(.system(size: 30, weight: .bold)) } else { Image(systemName: name).font(.system(size: 36, weight: .medium)) } }.frame(width: 88, height: 88) }
            .buttonStyle(TVPlayerIconStyle(lit: pn != nil && pn == panel)).focused($focus, equals: f).opacity(panel == nil || pn == panel ? 1 : 0.35)
            .accessibilityIdentifier("player.\(f)").anchorPreference(key: TVIconSpot.self, value: .bounds) { pn == nil ? [:] : [pn!: $0] }
    }
    private static func icon(of pn: String) -> F { switch pn { case "subs": return .subs; case "audio": return .audio; case "speed": return .speed; case "sources": return .src; default: return .eps } }

    private var shownPos: Double { target ?? landing ?? m.pos }
    /// Progress bar. Under the remote it is thicker; while seeking the knob goes ahead with its time above it, a mark stays where the film is.
    private var bar: some View {
        let on = at == .bar && panel == nil
        func part(_ t: Double) -> CGFloat { CGFloat(m.dur > 0 ? min(1, max(0, t / m.dur)) : 0) }
        let k = part(shownPos), film = part(landing ?? m.pos), line: CGFloat = on ? 14 : 6, knob: CGFloat = on ? 40 : 24
        return GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: line)
                Capsule().fill(Color.white.opacity(target == nil ? 1 : 0.55)).frame(width: max(line, w * min(k, film)), height: line)
                if target != nil {
                    Rectangle().fill(Color.white).frame(width: w * abs(k - film), height: line).offset(x: w * min(k, film))
                    RoundedRectangle(cornerRadius: 2).fill(Color.white).frame(width: 4, height: line + 16).offset(x: w * film - 2)
                }
                Circle().fill(Color.white).shadow(color: .black.opacity(0.4), radius: 6).frame(width: knob, height: knob).offset(x: w * k - knob / 2)
                if let t = target {
                    VStack(spacing: 0) {
                        Text(fmt(t)).font(.system(size: 40, weight: .bold)).monospacedDigit()
                        Text((t >= (landing ?? m.pos) ? "+" : "−") + fmt(abs(t - (landing ?? m.pos)))).font(.system(size: 26, weight: .medium)).monospacedDigit().opacity(0.75)
                    }.padding(.horizontal, 28).padding(.vertical, 10).tvGlass(14).fixedSize().frame(width: 260).offset(x: min(max(-40, w * k - 130), w - 220), y: -92)
                }
            }.frame(maxHeight: .infinity)
        }
        .frame(height: 48).opacity(panel == nil ? 1 : 0.85).animation(.easeOut(duration: 0.12), value: on)
    }

    // MARK: side panels

    private var subList: [TVSubOpt] {
        let p = tv.current
        let pref = p?.subPriority ?? []
        func rank(_ o: TVSubOpt) -> Int {
            if o.unknown { return pref.firstIndex(of: "unknown") ?? -1 }
            return pref.firstIndex { Langs.matches(o.lang, $0) } ?? 99
        }
        var l = m.subItems.map { TVSubOpt($0) }.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map { $0.element }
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

    private func panelTitle(_ t: String) -> some View { Text(t).font(.system(size: 40, weight: .bold)).padding(.horizontal, 12) }
    /// Audio, sources: a list as tall as it needs.
    private func listPanel(_ pn: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            panelTitle(pn == "audio" ? tv.tr("Âm thanh", "Audio") : tv.tr("Nguồn", "Sources"))
            TVFitScroll(max: 640) {
                VStack(alignment: .leading, spacing: 12) {
                    if pn == "audio" {
                        ForEach(m.audio) { a in row(a.title, nil, a.selected, a.id) { m.pickAudio(a); closePanel() } }
                        if m.audio.isEmpty { emptyRow(tv.tr("Không có lựa chọn khác", "No other choice")) }
                    } else {
                        if sources.isEmpty { emptyRow(loadingSources ? tv.t("findingSources") : tv.tr("Không có nguồn phát", "No playable source")) }
                        ForEach(Array(sources.enumerated()), id: \.offset) { i, src in
                            row(src.addon + " · " + src.name.replacingOccurrences(of: "\n", with: " "), src.detail.replacingOccurrences(of: "\n", with: " "), src.url == ctx.url, "src\(i)") { switchTo(src) }
                        }
                    }
                }.padding(.horizontal, 20).padding(.vertical, 28)   // room for the focused row: a scroll view cuts off what grows out of it
            }
        }.padding(.horizontal, 20).padding(.vertical, 28)
    }
    /// A panel with nothing to choose still holds the focus, so Back works.
    private func emptyRow(_ s: String) -> some View { row(s, nil, false, "none") { closePanel() } }

    private static var speeds: [Double] { [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4] }
    private var speedPanel: some View {
        VStack(alignment: .leading, spacing: 20) {
            panelTitle(tv.tr("Tốc độ", "Speed"))
            HStack(spacing: 14) {
                ForEach(Self.speeds, id: \.self) { s in
                    Button { m.setSpeed(s); closePanel() } label: { Text(String(format: "%g×", s)).font(.system(size: 34, weight: .semibold)).frame(width: 118, height: 88) }
                        .buttonStyle(TVSpeedStyle(selected: m.speed == s)).focused($focus, equals: .item("sp\(s)"))
                }
            }.padding(.horizontal, 12)
        }.padding(.horizontal, 24).padding(.vertical, 28)
    }

    /// The row a panel opens on: what is in use.
    private func panelFocus() {
        guard let pn = panel else { return }
        let f: F
        switch pn {
        case "audio": f = (m.audio.first { $0.selected } ?? m.audio.first).map { .item($0.id) } ?? .item("none")
        case "speed": f = .item("sp\(Self.speeds.min { abs($0 - m.speed) < abs($1 - m.speed) } ?? 1)")
        case "sources": f = sources.isEmpty ? .item("none") : .item("src\(sources.firstIndex { $0.url == ctx.url } ?? 0)")
        case "subs":
            if let id = m.subID, let o = subList.first(where: { $0.id == id }) { subLang = langName(o); f = .item(id) }
            else if !subGroups.isEmpty { f = .item("lang:\(subLangNow)") } else { f = .item("tog") }
        default: f = epSeason == currentEp?.season ? .item("ep\(ctx.videoID)") : .item("s\(epSeason)")
        }
        to(f)
    }
    /// Gives the tvOS focus to `f` once it is there and may have it.
    private func to(_ f: F) {
        at = .buttons
        focusTask?.cancel(); sending = true
        focusTask = Task {
            for i in 0..<10 {
                try? await Task.sleep(nanoseconds: i == 0 ? 40_000_000 : 120_000_000)
                guard !Task.isCancelled, at == .buttons else { return }
                tvTrace("to \(f) try \(i) focus \(String(describing: focus)) catcher \(TVRemoteView.hasFocus)")
                if i > 0 { if focus != nil, !TVRemoteView.hasFocus { sending = false; return }; focus = nil; await Task.yield() }
                focus = f
            }
            sending = false
            if focus == nil, at == .buttons, panel == nil { at = .bar }   // never leave the remote without a place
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
        if on { if let o = lastSub ?? subList.first(where: { $0.id == m.subID }) ?? subGroups.first(where: { $0.name == subLangNow })?.items.first ?? subList.first { use(o) } }
        else { if let id = m.subID { lastSub = subList.first { $0.id == id } }; use(nil) }
    }
    /// The user's own choice of the main subtitle (nil = off): used now and remembered for this video.
    private func use(_ o: TVSubOpt?) {
        if let o { lastSub = o }
        tv.subPicked(o.flatMap { o in m.subItems.first { $0.url == o.id } }, ctx)
        if let o, !m.canStyle, !o.id.hasPrefix("embedded:") { restart(ctx.stream, forceMPV: true) }   // Apple's player only knows the tracks of the file: mpv goes on from here with this one
        else { m.pickSub(o) }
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
        Button(action: action) { Image(systemName: icon).font(.system(size: 18 * U, weight: .bold)).frame(width: 44 * U, height: 40 * U) }.buttonStyle(TVSquareStyle()).focused($focus, equals: .item(id)).accessibilityIdentifier("subs.\(id)")
    }
    private var bilingualOn: Bool { _ = sizeTick; return m.canBilingual && UserDefaults.standard.bool(forKey: "bilingual") }
    private func setBilingual(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "bilingual"); tv.capturePrefs()
        m.setOwnSubs(on); sizeTick += 1
    }
    /// Android TV's pick rules: single = toggle; bilingual = first pick is line 1, second pick is line 2, picking line 1 again promotes line 2.
    private func pickSubUI(_ o: TVSubOpt) {
        if !bilingualOn {
            if m.subID == o.id { use(nil) } else { use(o) }
            m.pickSecond(nil)
        } else if m.subID == o.id {
            let sec = m.secondID.flatMap { id in subList.first { $0.id == id } }
            m.pickSecond(nil); use(sec)
        } else if m.secondID == o.id { m.pickSecond(nil) }
        else if m.subID == nil { use(o) }
        else { m.pickSecond(o) }
    }
    private func cleanCue(_ t: String) -> String {
        t.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: #"\{[^}]*\}|<[^>]+>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The pair drawn by the app (bilingual): line 1 white, line 2 under it, yellow, italic and always two size steps smaller, so the size buttons move both;
    /// bottom offset from the position setting like Android TV.
    @ViewBuilder private var bilingualOverlay: some View {
        if bilingualOn, m.subID != nil, m.secondID != nil {
            let d = UserDefaults.standard
            let size = d.object(forKey: "subSize") as? Double ?? 20, size2 = max(10, size - 4)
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
        return VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 28) {
                    panelTitle(tv.tr("Phụ đề", "Subtitles"))
                    Spacer()
                    switchPill(on, "tog") { setSubsOn(!on) }.padding(.trailing, 8)
                }.focusSection()
                HStack(alignment: .top, spacing: 26 * U) {
                    if on || !groups.isEmpty {
                        VStack(alignment: .leading, spacing: 8 * U) {
                            Text(tv.tr("Ngôn ngữ", "Languages")).font(.system(size: 15 * U, weight: .semibold)).opacity(0.6).padding(.leading, 12)
                            ScrollView { VStack(spacing: 8 * U) {
                                ForEach(groups, id: \.name) { g in
                                    Button { subLang = g.name } label: { HStack { Text("\(g.name)  (\(g.items.count))").font(.system(size: 17 * U, weight: .semibold)).lineLimit(1); Spacer(); if g.name == sel { Image(systemName: "checkmark") } } }
                                        .buttonStyle(TVCardRowStyle(selected: g.name == sel)).focused($focus, equals: .item("lang:\(g.name)"))
                                }
                                if groups.isEmpty { Text(tv.tr("Không có phụ đề", "No subtitles")).font(.system(size: 15 * U)).opacity(0.6) }
                            }.padding(.horizontal, 10 * U).padding(.vertical, 14 * U) }
                        }.frame(width: 215 * U).focusSection()
                        VStack(alignment: .leading, spacing: 8 * U) {
                            Text(tv.tr("Phụ đề", "Subtitles")).font(.system(size: 15 * U, weight: .semibold)).opacity(0.6).padding(.leading, 12)
                            ScrollView { VStack(spacing: 8 * U) {
                                ForEach(Array(shown.enumerated()), id: \.element.id) { i, o in
                                    let mark: String? = m.subID == o.id ? (bi ? "1" : "✓") : (m.secondID == o.id ? "2" : nil)
                                    Button { pickSubUI(o) } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2 * U) {
                                                Text((o.label.isEmpty ? langName(o) : o.label) + "  #\(i + 1)").font(.system(size: 16 * U, weight: .semibold)).lineLimit(1)
                                                Text("\(langName(o)) · \(o.note)").font(.system(size: 12 * U)).opacity(0.6).lineLimit(1)
                                            }
                                            Spacer()
                                            if mark == "✓" { Image(systemName: "checkmark") }
                                            else if let mk = mark { Text(mk).font(.system(size: 14 * U, weight: .bold)).foregroundColor(.white).frame(width: 26 * U, height: 26 * U).background(Circle().fill(Color.black)) }
                                        }
                                    }.buttonStyle(TVCardRowStyle(selected: mark != nil)).focused($focus, equals: .item(o.id)).accessibilityIdentifier("sub.\(o.id)")
                                }
                            }.padding(.horizontal, 10 * U).padding(.vertical, 14 * U) }
                        }.frame(maxWidth: .infinity).focusSection()
                    } else { Text(tv.tr("Không có phụ đề", "No subtitles")).font(.system(size: 30)).opacity(0.6).padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading) }
                    if m.canStyle {
                        VStack(alignment: .leading, spacing: 13) {
                            Text(tv.tr("Kiểu hiển thị", "Style")).font(.system(size: 15 * U, weight: .semibold)).opacity(0.6)
                            // − at the left edge, + at the right: ▼ from the switch above lands on +
                            Text(tv.tr("Độ trễ phụ đề", "Subtitle delay")).font(.system(size: 16 * U))
                            HStack(spacing: 8 * U) { stepper("minus", "d-") { subDelayStep(-0.1) }; Text(String(format: "%+.3fs", subDelay)).font(.system(size: 16 * U)).monospacedDigit().frame(maxWidth: .infinity); stepper("plus", "d+") { subDelayStep(0.1) } }
                            Button { subDelayStep(0) } label: { Text(tv.tr("Đặt lại", "Reset")).font(.system(size: 15 * U, weight: .semibold)).foregroundColor(Color(red: 1, green: 0.84, blue: 0.04)) }
                                .buttonStyle(TVLinkStyle()).focused($focus, equals: .item("dr")).accessibilityIdentifier("subs.dr")
                            Text(tv.tr("Cỡ phụ đề", "Subtitle size")).font(.system(size: 16 * U))
                            HStack(spacing: 8 * U) { stepper("minus", "size-") { subSizeStep(-2) }; Text("\(Int(subSizeNow))").font(.system(size: 16 * U)).monospacedDigit().frame(maxWidth: .infinity); stepper("plus", "size+") { subSizeStep(2) } }
                            Text(tv.tr("Vị trí phụ đề", "Subtitle position")).font(.system(size: 16 * U))
                            HStack(spacing: 8 * U) { stepper("arrow.down", "pos-") { subPosStep(-0.05) }; Text("\(subPosNow)%").font(.system(size: 16 * U)).monospacedDigit().frame(maxWidth: .infinity); stepper("arrow.up", "pos+") { subPosStep(0.05) } }
                            Spacer(minLength: 0)
                            if m.canBilingual {
                                // as wide as the column: from every button above, ▼ lands here
                                Button { setBilingual(!bi) } label: { HStack(spacing: 8 * U) {
                                    VStack(alignment: .leading, spacing: 2 * U) {
                                        Text(tv.tr("Phụ đề song ngữ", "Bilingual subtitles")).font(.system(size: 15 * U, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                                        if bi, m.secondID == nil { Text(tv.tr("Chọn thêm phụ đề 2", "Now pick subtitle 2")).font(.system(size: 12 * U)).opacity(0.7).lineLimit(1) }
                                    }
                                    Spacer(minLength: 0); pill(bi)
                                } }.buttonStyle(TVCardRowStyle(selected: false)).focused($focus, equals: .item("bi")).accessibilityIdentifier("subs.dual").accessibilityValue(bi ? "on" : "off")
                            }
                        }.frame(width: 250 * U).focusSection()
                    }
                }
        }.padding(32).frame(height: groups.isEmpty && !m.canStyle ? nil : 790, alignment: .top)
    }

    private func pill(_ on: Bool) -> some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule().fill(on ? Color(red: 0.275, green: 0.345, blue: 0.941) : Color.gray.opacity(0.55)).frame(width: 52 * U, height: 30 * U)
            Circle().fill(Color.white).frame(width: 26 * U, height: 26 * U).padding(2 * U)
        }.animation(.easeOut(duration: 0.12), value: on)
    }
    /// iOS-style switch (blue when on) as one focusable control.
    private func switchPill(_ on: Bool, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { pill(on) }.buttonStyle(TVLinkStyle(ring: true)).focused($focus, equals: .item(id)).accessibilityIdentifier("subs.\(id)").accessibilityValue(on ? "on" : "off")
    }

    /// Episodes (Android TV EpRow): season menu, then a picture + number + title + three lines of summary per episode.
    private var epsPanel: some View {
        let seasons = Array(Set(ctx.videos.compactMap { $0.season }.filter { $0 > 0 })).sorted()
        return VStack(alignment: .leading, spacing: 12) {
            panelTitle(tv.tr("Tập", "Episodes"))
            if seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(seasons, id: \.self) { sn in Button { epSeason = sn } label: { Text("\(tv.t("season")) \(sn)") }.buttonStyle(TVChipStyle(selected: epSeason == sn)).focused($focus, equals: .item("s\(sn)")) } }.padding(8)
                }.focusSection().defaultFocus($focus, .item("s\(epSeason)"), priority: .userInitiated)
            }
            ScrollViewReader { proxy in
                TVFitScroll(max: 600) {
                    VStack(spacing: 12) { ForEach(ctx.videos.filter { ($0.season ?? 0) == epSeason && $0.episode != nil }.sorted { $0.episode! < $1.episode! }) { v in epRow(v).id(v.id) } }.padding(.horizontal, 20).padding(.vertical, 28)
                }.focusSection().onAppear { proxy.scrollTo(ctx.videoID, anchor: .center) }
            }
        }.padding(28)
        .onChange(of: focus) { _, f in if case .item(let id)? = f, id.hasPrefix("s"), let n = Int(id.dropFirst()) { epSeason = n } }   // resting on a season shows its episodes
    }

    @State private var sizeTick = 0
    private var subSizeNow: Double { _ = sizeTick; return UserDefaults.standard.object(forKey: "subSize") as? Double ?? 20 }
    /// Size buttons in the subtitle panel (same step and 12–40 range as the iOS/Android players, Cane 24/12).
    private func subSizeStep(_ d: Double) {
        let cur = UserDefaults.standard.object(forKey: "subSize") as? Double ?? 20
        let new = min(40, max(12, cur + d))
        UserDefaults.standard.set(new, forKey: "subSize")
        if bilingualOn { let c2 = UserDefaults.standard.object(forKey: "sub2_size") as? Double ?? 18; UserDefaults.standard.set(min(40, max(12, c2 + (new - cur))), forKey: "sub2_size") }   // the second line follows (Android TV)
        tv.capturePrefs(); m.subStyleChanged(); sizeTick += 1
    }
    private func closePanel() { panel = nil }   // `onChange(of: panel)` puts the focus back on its button

    // MARK: actions

    private func reveal(_ where_: At) { show = true; if where_ == .buttons { to(.play) } else { at = where_ }; scheduleHide() }
    private func hide() { tvTrace("hide"); focusTask?.cancel(); sending = false; show = false; focus = nil; at = .film }
    private func toBar() { tvTrace("to the bar"); focusTask?.cancel(); sending = false; at = .bar; focus = nil; barTick += 1; scheduleHide() }
    /// The controls go after 4.5 s without a key, but not while the film is paused, a panel is open or a place is being looked for.
    private func scheduleHide() {
        hideTask?.cancel()
        guard show else { return }
        hideTask = Task { try? await Task.sleep(nanoseconds: 4_500_000_000); if !Task.isCancelled, panel == nil, target == nil, !m.paused, m.started { withAnimation(.easeOut(duration: 0.2)) { hide() } } }
    }

    /// ▶ on the remote. While a film plays tvOS hands it to the "Now Playing" commands, to the view, or to both: one press counts once.
    private func flip() {
        guard Date().timeIntervalSince(flipped) > 0.35 else { return }
        flipped = Date(); m.toggle()
    }
    /// Keys while the film or the progress bar has the remote.
    private func key(_ k: TVKey, _ held: Bool) {
        guard m.started else { return }
        switch k {
        case .left, .right: step(k == .left ? -1 : 1, held)
        case .ok:
            if target != nil { commit() }
            else if at == .film, let a = skipAct { a.1() }
            else { let was = !m.paused; m.toggle(); if at == .film, was { reveal(.buttons) } else { scheduleHide() } }   // pausing shows the controls, so the state is visible
        case .play: if target != nil { commit(); if m.paused { flip() } } else { flip() }
        case .up:
            if target != nil { return }
            if at == .film { reveal(.buttons) } else if skipAct != nil { to(.skip) } else { hide() }
        case .down: if target != nil { return }; if at == .film { reveal(.bar) } else { to(.play); scheduleHide() }
        case .back: break
        }
    }
    private func released(_ k: TVKey) {
        if k == .left || k == .right, steps > 1 { commit() }   // letting go of a held arrow plays from there
    }

    // MARK: seeking: everything moves `target`, the film follows once

    private func aim(_ t: Double) {
        coast?.cancel(); seekTask?.cancel(); hideTask?.cancel()
        target = min(max(0, t), max(0, m.dur - 2))
    }
    /// ◀ ▶: 10 s a press, presses add up. Held: runs, faster and faster.
    private func step(_ dir: Double, _ held: Bool) {
        guard m.dur > 0 else { return }
        steps = held ? steps + 1 : 1
        let by = steps <= 6 ? 10 : steps <= 18 ? 20 : max(30, m.dur / 200)
        if held, !show { reveal(.bar) }
        aim((target ?? landing ?? m.pos) + dir * by)
        let d = (target ?? 0) - (landing ?? m.pos)
        flashTask?.cancel()
        if show { flash = nil } else { flash = dir < 0 ? "back" : "fwd"; flashTotal = Int(abs(d).rounded()) }
        if !held { settle(after: 0.6) }
    }
    /// Swipe: the finger pushes the knob. Slowly it goes second by second, fast it crosses a good part of the film; lifting keeps the place, so the next swipe goes on from there.
    private func swipe(_ e: TVSwipeMove) {
        guard m.started, m.dur > 0, !wheel.on else { return }
        switch e {
        case .began: fingerDown = true; flash = nil; if at == .film { reveal(.bar) }; aim(target ?? landing ?? m.pos)
        case .moved(let dx, let v): guard let t = target else { return }; fingerDown = true; aim(t + Double(dx) * pace(v))
        case .ended(let v):
            fingerDown = false
            guard target != nil else { return }
            settle(after: 1.6)
            guard abs(v) > 2200 else { return }
            var s = Double(v) * pace(v) * 0.025
            coast = Task { for _ in 0..<12 { try? await Task.sleep(nanoseconds: 25_000_000); guard !Task.isCancelled, let t = target else { return }; target = min(max(0, t + s), max(0, m.dur - 2)); s *= 0.75 } }
        }
    }
    /// Seconds of film for one point of finger travel (the pad is about 1900 wide): 1 minute a pad when slow, 15 % of the film a pad when fast.
    private func pace(_ v: CGFloat) -> Double {
        let slow = 60.0 / 1900, fast = max(3 * slow, m.dur * 0.15 / 1900), k = pow(min(1, max(0, (Double(abs(v)) - 500) / 3500)), 1.4)
        return slow + (fast - slow) * k
    }
    /// Ring of the newer remote: a full turn is a minute.
    private func turned(_ part: Double) {
        guard m.started, m.dur > 0, at != .buttons, panel == nil, show || target != nil else { return }
        if at == .film { reveal(.bar) }
        aim((target ?? landing ?? m.pos) + part * 60); settle(after: 1.6)
    }
    /// No OK needed: a moment after the last move the film goes there.
    private func settle(after s: Double) { seekTask?.cancel(); seekTask = Task { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)); if !Task.isCancelled, !fingerDown { commit() } } }
    private func commit() {
        seekTask?.cancel(); coast?.cancel(); fingerDown = false; steps = 0
        guard let t = target else { return }
        target = nil
        if abs(t - (landing ?? m.pos)) >= 1 {
            landing = t; m.seek(to: t)
            Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if landing == t { landing = nil } }
        }
        flashTask?.cancel(); flashTask = Task { try? await Task.sleep(nanoseconds: 500_000_000); if !Task.isCancelled { flash = nil } }
        scheduleHide()
    }

    // MARK: Siri / Now Playing ("skip forward 10 minutes", "pause"): commands go to whichever engine is playing
    private func installSiri() {
        TVSiri.install(play: { if m.paused { flip() } }, pause: { if !m.paused { flip() } }, toggle: { flip() },
                       seekBy: { m.seek(to: m.pos + $0) }, seekTo: { m.seek(to: $0) })
        updateNowPlaying()
    }
    private func updateNowPlaying() {
        guard m.started else { return }
        TVSiri.update(title: ctx.meta.name, pos: m.pos, dur: m.dur, rate: m.paused ? 0 : m.speed)
    }

    private func exit() {
        if panel != nil { closePanel(); return }
        if target != nil { seekTask?.cancel(); coast?.cancel(); target = nil; fingerDown = false; steps = 0; flash = nil; scheduleHide(); return }   // stay where the film is
        if show { hide(); return }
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
            if panel == "sources" { panelFocus() }
        }
    }
    /// Another source from the player: same position, same episode.
    private func switchTo(_ src: StreamItem) { restart(src) }
    private func restart(_ src: StreamItem, forceMPV: Bool = false) {
        guard !finishing else { return }
        finishing = true
        let at = m.pos
        if m.dur > 0 { tv.saveProgress(ctx, position: m.pos, duration: m.dur, watched: m.watched) }
        m.stop()
        Task { await tv.flushHistory(); if let e = await tv.play(meta: ctx.meta, videos: ctx.videos, videoID: ctx.videoID, source: src, forceMPV: forceMPV, startAt: at) { tv.error = e; if tv.stack.last == .player { tv.stack.removeLast() } } }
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


// MARK: Siri / Now Playing commands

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
/// Where the buttons that open a panel are, by panel.
struct TVIconSpot: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}
/// A scrolling list that is only as tall as its content, up to `max`.
struct TVFitScroll<C: View>: View {
    let max: CGFloat
    @ViewBuilder let content: C
    @State private var h: CGFloat = 0
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content.background(GeometryReader { g in Color.clear.onAppear { h = g.size.height }.onChange(of: g.size.height) { _, n in h = n } })
        }.frame(height: min(max, Swift.max(h, 90)))
    }
}
/// Round glass button of the player: white under the remote and while its panel is open.
struct TVPlayerIconStyle: ButtonStyle {
    let lit: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, lit: lit) }
    struct Body<L: View>: View {
        let label: L; let lit: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.foregroundColor(f || lit ? .black : .white).background { ZStack { Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark); Circle().strokeBorder(Color.white.opacity(0.16), lineWidth: 1); Circle().fill(Color.white.opacity(f || lit ? 0.95 : 0)) } }
                .shadow(color: .black.opacity(f ? 0.4 : 0), radius: 18, y: 8).scaleEffect(f ? 1.12 : 1).animation(TV_ZOOM, value: f)
        }
    }
}
struct TVSpeedStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, selected: selected) }
    struct Body<L: View>: View {
        let label: L; let selected: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.foregroundColor(f ? .black : .white).background(Capsule().fill(Color.white.opacity(f ? 0.95 : selected ? 0.3 : 0.1))).overlay(Capsule().strokeBorder(Color.white.opacity(selected && !f ? 0.7 : 0), lineWidth: 3))
                .scaleEffect(f ? 1.08 : 1).animation(TV_ZOOM, value: f)
        }
    }
}
/// Glass card of the player panels: Liquid Glass on tvOS 26, before that a blurred material with a lit edge.
struct TVGlass: ViewModifier {
    var radius: CGFloat = 22
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius * U, style: .continuous)
        #if compiler(>=6.2)
        if #available(tvOS 26.0, *) { content.background(shape.fill(Color.black.opacity(0.35))).glassEffect(.regular, in: shape) } else { material(content, shape) }
        #else
        material(content, shape)
        #endif
    }
    private func material(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content.background { ZStack { shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark); shape.fill(Color.black.opacity(0.28)) } }
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.45), radius: 50, y: 20)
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
