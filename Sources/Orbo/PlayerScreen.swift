import SwiftUI
import AVKit
import Combine
import MediaPlayer

struct Cue { var start: Double; var end: Double; var text: String }

/// Keeps bold / italic / underline (HTML tags and ASS overrides) and drops everything else.
enum StyledSub {
    static func normalize(_ raw: String) -> String {
        var b = raw
        for (k, t) in [("i", "i"), ("b", "b"), ("u", "u")] {
            b = b.replacingOccurrences(of: "\\{\\\\\(k)1\\}", with: "<\(t)>", options: .regularExpression)
            b = b.replacingOccurrences(of: "\\{\\\\\(k)0\\}", with: "</\(t)>", options: .regularExpression)
        }
        b = b.replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
        b = b.replacingOccurrences(of: "\\\\[Nn]", with: "\n", options: .regularExpression)
        b = b.replacingOccurrences(of: "<(?!/?[biu]>)[^>]*>", with: "", options: [.regularExpression, .caseInsensitive])
        return b
    }

    static func attributed(_ raw: String, size: CGFloat, color: Color, design: Font.Design = .default, bold forceBold: Bool = false, italic: Bool = false) -> AttributedString {
        var out = AttributedString()
        var bold = false, ital = false, und = false
        var rest = Substring(raw)
        func add(_ t: Substring) {
            guard !t.isEmpty else { return }
            var a = AttributedString(String(t))
            var f = Font.system(size: size, weight: (bold || forceBold) ? .heavy : .semibold, design: design)
            if ital || italic { f = f.italic() }
            a.font = f; a.foregroundColor = color
            if und { a.underlineStyle = .single }
            out += a
        }
        while let r = rest.range(of: "<[/]?[biuBIU]>", options: .regularExpression) {
            add(rest[rest.startIndex..<r.lowerBound])
            let tag = rest[r].lowercased()
            let on = !tag.hasPrefix("</")
            if tag.contains("b") { bold = on } else if tag.contains("i") { ital = on } else { und = on }
            rest = rest[r.upperBound...]
        }
        add(rest)
        return out
    }
}

enum SubtitleParser {
    static func parse(_ raw: String) -> [Cue] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n[ \t]+\n", with: "\n\n", options: .regularExpression)
        var cues: [Cue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[i].components(separatedBy: "-->")
            guard parts.count == 2, let s = time(parts[0]), let e = time(parts[1]) else { continue }
            var body = lines[(i + 1)...].joined(separator: "\n")
            body = StyledSub.normalize(body)
            body = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { cues.append(Cue(start: s, end: e, text: body)) }
        }
        return cues
    }

    private static func time(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""
        let p = t.replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        guard p.count >= 2 else { return nil }
        let nums = p.compactMap { Double($0) }
        guard nums.count == p.count else { return nil }
        return nums.reduce(0) { $0 * 60 + $1 }
    }

    static func load(_ url: String, headers: [String: String]? = nil) async -> [Cue] {
        guard let d = try? await Net.data(url, headers: headers ?? [:], timeout: 25) else { return [] }
        var s: String
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { s = String(data: d, encoding: .utf16) ?? "" }
        else { s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(data: d, encoding: .isoLatin1) ?? "" }
        s = s.replacingOccurrences(of: "\u{FEFF}", with: "")
        return parse(s)
    }
}

@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    let dub = Dubbing()   // Vietnamese AI narration (test)
    @Published var dubStatus = ""   // why narration is silent ("" = working)
    @Published var dubInfo = ""     // voice load / speed figures (test build)
    let request: PlayRequest
    @Published var time = 0.0
    @Published var duration = 0.0
    @Published var failed = false
    @Published var subs: [SubItem] = []
    @Published var primary: SubItem?
    @Published var secondary: SubItem?
    @Published var primaryCues: [Cue] = []
    @Published var secondaryCues: [Cue] = []
    @Published var sources: [StreamItem] = []
    @Published var subOffset = 0.0 { didSet { if primaryIsEmbedded { mpv.setSubDelay(subOffset) } } }
    @Published var embeddedText = ""
    @Published var mpvDraws = false   // mpv draws the main subtitle itself (ASS/SSA or picture track): Orbo's own cue view stays empty
    var primaryIsEmbedded: Bool { primary?.url.hasPrefix("embedded:") == true }
    @Published var useMPV = false
    @Published var paused = false { didSet { if paused != oldValue { setAwake(!paused, why: paused ? "pause" : "play") } } }
    /// Screen stays on only while playing/loading (APP_SPEC 6.15). The result is written to the diagnostics lines so it can be read in a test build.
    func setAwake(_ on: Bool, why: String) {
        UIApplication.shared.isIdleTimerDisabled = on
        mark("awake=\(on) (\(why), engine \(useMPV ? "mpv" : "av"))")
        if !on {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.paused, UIApplication.shared.isIdleTimerDisabled else { return }
                UIApplication.shared.isIdleTimerDisabled = false
                self.mark("awake=false forced: something set it back on")
            }
        }
    }
    @Published var errors: [String] = []
    @Published var phase = ""
    @Published var subsOn = true
    @Published var bilingual = false
    /// Zoom-to-fill (pinch or the button): crops the video to cover the screen.
    @Published var fill = false { didSet { mpv.setFill(fill) } }
    /// Playback speed 0.25x–4x like YouTube (APP_SPEC 6.3). Kept for the whole player session: source switches and next episodes too.
    @Published var speed = 1.0 { didSet { applySpeed() } }
    static let speedRange = 0.25...4.0
    private func applySpeed() {
        player.defaultRate = Float(speed)            // play() uses it, so a pause/resume keeps the speed
        if player.rate != 0 { player.rate = Float(speed) }
        mpv.setSpeed(speed)
    }
    private let t0 = Date()
    private func mark(_ s: String) {
        let line = String(format: "%.1fs %@", Date().timeIntervalSince(t0), s)
        errors.append("⏱ " + line)
        phase = errors.filter { $0.hasPrefix("⏱") }.suffix(4).map { String($0.dropFirst(2)) }.joined(separator: "\n")
    }
    @Published var videoID: String
    @Published var audio: [AudioTrack] = []
    @Published var switchingEpisode = false
    var extraSubs: [SubItem]
    private var avAudioOptions: [AVMediaSelectionOption] = []
    private func headers(for url: URL) -> [String: String]? {
        (sources.first { $0.url == url } ?? (request.chosen?.url == url ? request.chosen : nil))?.headers
    }
    private func note(_ e: String) { errors.append(e) }
    let mpv = MPVHostView()
    private var mpvTried: Set<URL> = []
    var userPickedSub = false
    @Published var currentURL: URL
    private var statusSub: AnyCancellable?
    private var pauseSub: AnyCancellable?
    private var obs: Any?
    private var lastSave = 0.0
    private var tried: Set<URL> = []
    private var startWatch: Task<Void, Never>?
    private var pendingSeek = 0.0
    @Published private(set) var ready = false { didSet { if ready { everReady = true } } }
    /// played at least once: a reload after the background never brings back the loading screen
    private(set) var everReady = false
    var fallback: Bool
    var onProgress: ((Double, Double) -> Void)?
    /// Stream that is playing now (the list entry, before a debrid link is resolved): remembered per series.
    private(set) var currentStream: StreamItem?
    var profileNow: (() -> Profile?)?
    // watch-time log: seconds really played (wall clock while playing, gaps capped) since the last progress save
    private var watchedAcc = 0.0
    private var lastTickAt: Date?
    func takeWatched() -> Double { let w = watchedAcc; watchedAcc = 0; return w }
    // subtitle picked by hand since the last progress save -> remembered for the series
    private var subDirty = false
    func takeSubPick() -> String? {
        guard subDirty else { return nil }
        subDirty = false
        guard let s = primary, subsOn else { return "off" }
        if Self.isUnknown(s) { return "unknown" }
        return currentProfile?.subPriority.first { $0 != "unknown" && Langs.matches(s.lang, $0) } ?? s.lang
    }
    /// The series' remembered subtitle language ("off" = no subtitles), nil when none was picked by hand.
    func seriesSub(_ p: Profile) -> String? { request.meta.isSeries ? p.seriesPicks[request.meta.imdbID]?.sub : nil }
    /// Subtitle priority for this title: the series' remembered language first, then the profile's list.
    func prio(_ p: Profile) -> [String] {
        guard let s = seriesSub(p), s != "off" else { return p.subPriority }
        return [s] + p.subPriority.filter { $0 != s }
    }

    // MARK: skip intro / recap / credits (IntroDB)
    struct Seg: Equatable { var kind: String; var start: Double; var end: Double }
    @Published var segments: [Seg] = []
    @Published var nextCountdown: Int?
    @Published var fireNext = false
    var nextCancelled = false
    private var skipped = Set<Double>()
    private var audioApplied = false
    private var origLang = ""

    /// Audio track: the chosen language (default: original language of the video) when the stream has several tracks.
    func applyAudioPref() async {
        let want = UserDefaults.standard.string(forKey: "audioLang") ?? "original"
        if want == "original", origLang.isEmpty {
            origLang = await TmdbDetail.originalLanguage(imdb: request.meta.imdbID, series: request.meta.isSeries) ?? ""
        }
        let target = want == "original" ? origLang : want
        guard !target.isEmpty else { return }
        refreshAudio()
        guard audio.count > 1, !audio.contains(where: { $0.selected && Langs.matches($0.lang, target) }),
              let t = audio.first(where: { Langs.matches($0.lang, target) }) else { return }
        selectAudio(t)
    }
    var activeSegment: Seg? { segments.first { time >= $0.start - 1 && time < $0.end - 1 } }

    func loadSegments() async {
        segments = []
        let parts = videoID.split(separator: ":").map(String.init)
        guard parts.count == 3, let sn = Int(parts[1]), let ep = Int(parts[2]), parts[0].hasPrefix("tt"), !request.offline else { return }
        let vid = videoID
        let urlS = "https://api.introdb.app/segments?imdb_id=\(parts[0])&season=\(sn)&episode=\(ep)"
        var raw = await ResponseCache.shared.get(urlS)
        if raw == nil, let d = await Inflight.shared.data(urlS, { try? await Net.data(urlS) }) { await ResponseCache.shared.set(urlS, d); raw = d }
        guard let d = raw, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], vid == videoID else { return }
        var out: [Seg] = []
        for k in ["recap", "intro", "outro"] {
            if let o = j[k] as? [String: Any], let a = (o["start_sec"] as? Double), let b = (o["end_sec"] as? Double), b > a { out.append(Seg(kind: k, start: a, end: b)) }
        }
        segments = out
    }

    @Published var externalPending = false

    init(request: PlayRequest) {
        self.request = request
        videoID = request.videoID
        extraSubs = request.extraSubs
        sources = request.streams
        fallback = request.fallback
        currentURL = request.url
        dub.onStatus = { [weak self] s in self?.dubStatus = s }
        dub.setFilmVolume = { [weak self] v in self?.player.volume = Float(v); self?.mpv.setVolume(v) }
        player.allowsExternalPlayback = true   // AirPlay video for AVPlayer; mpv (MKV) cannot do this: use system Screen Mirroring
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.preventsDisplaySleepDuringVideoPlayback = true
        obs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            guard let self else { return }
            guard !self.useMPV else { return }
            if self.ready { self.time = t.seconds }
            if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            self.tick()
        }
        pauseSub = player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] st in
            guard let self, !self.useMPV else { return }
            self.paused = st == .paused
        }
        mpv.onTime = { [weak self] t in guard let self, self.useMPV else { return }; self.time = t; self.tick() }
        mpv.onDuration = { [weak self] d in self?.duration = d }
        mpv.onStarted = { [weak self] in guard let self, self.useMPV else { return }; self.ready = true; self.mpv.setFill(self.fill); self.mark("mpv: first frame"); self.startWatch?.cancel(); self.addEmbedded() }
        mpv.onSubText = { [weak self] t in self?.embeddedText = t }
        mpv.onFailed = { [weak self] m in guard let self, self.useMPV else { return }; self.note("mpv: \(m)"); self.handleFailure() }
        mpv.onPause = { [weak self] p in self?.paused = p }
        if request.url.scheme != Debrid.scheme, ExternalPlayer.wants(request.url, offline: request.offline) { externalPending = true } else { load(request.url, seek: request.start) }
    }

    private func tick() {
        let now = Date()
        if ready && !paused, let l = lastTickAt { watchedAcc += min(max(0, now.timeIntervalSince(l)), 1.5) }
        lastTickAt = now
        if ready, UserDefaults.standard.bool(forKey: Dubbing.key) {
            if let p = primary, primaryIsEmbedded, !p.bitmap, Dubbing.isVietnamese(p.lang) {
                dub.updateLive(time: time - subOffset, text: embeddedText, paused: paused)
                if dubInfo != dub.info { dubInfo = dub.info }
            } else if let p = primary, dub.shouldRead(id: p.id, lang: p.lang, unlabelled: Self.isUnknown(p), cues: primaryCues) {
                dub.update(time: time - subOffset, cues: primaryCues, paused: paused)
                if dubInfo != dub.info { dubInfo = dub.info }
            }
            else {
                dub.silence()
                dub.setStatus(primary == nil ? "nosub" : (primary?.bitmap == true) ? "bitmap" : (primaryIsEmbedded || mpvDraws || primaryCues.isEmpty) ? "embedded" : "notvi")
            }
        } else { dub.silence(); dub.setStatus("") }
        if ready && abs(time - lastSave) > 20 { lastSave = time; onProgress?(time, duration) }
        if ready && !audioApplied { audioApplied = true; Task { try? await Task.sleep(nanoseconds: 600_000_000); await applyAudioPref() } }
        let ud = UserDefaults.standard
        if ready, ud.bool(forKey: "autoSkipIntro"), let seg = activeSegment, seg.kind != "outro", !skipped.contains(seg.start) {
            skipped.insert(seg.start); seek(to: seg.end)
        }
        if ready, ud.bool(forKey: "autoNext"), nextEpisode != nil, duration > 120, !nextCancelled {
            let rem = duration - time
            if rem <= 10 && rem > 0.4 { nextCountdown = Int(ceil(rem)) }
            else if rem <= 0.4 { nextCountdown = nil; if !fireNext { fireNext = true } }
            else { nextCountdown = nil }
        } else if nextCountdown != nil { nextCountdown = nil }
        // Audio + clock but no picture: AVPlayer can't decode this video track (HEVC10/DV/AV1...) -> hand over to mpv.
        if ready, !useMPV, time > 2.5, !mpvTried.contains(currentURL), let it = player.currentItem, it.presentationSize == .zero {
            note("AVPlayer: no video frames (presentationSize 0)")
            loadMPV(currentURL, seek: time)
        }
    }

    /// AVPlayer handles MP4/MOV/HLS (keeps Atmos EAC3 / HDR / Dolby Vision); mpv takes MKV and other containers.
    private func needsMPV(_ url: URL) -> Bool {
        ["mkv", "avi", "wmv", "flv", "webm", "ts", "m2ts", "ogm"].contains(url.pathExtension.lowercased())
    }

    /// App goes to the background with the player open: pause (AirPlay keeps going). A player left running for hours in the background
    /// keeps downloading and holding its buffers, which is how other players end up using GBs of memory.
    func pauseForBackground() {
        if useMPV { mpv.setPaused(true); mpv.videoOff() } else if !player.isExternalPlaybackActive { player.pause() }
        onProgress?(time, duration)
        bgAt = Date(); fgAt = nil; reopenCount = 0; reopenPending = false
    }

    // The stream's connection often dies while the app sits in the background. Coming back, that failure must not show the loading
    // screen or jump to another source: the same link is reopened where it was, paused, behind the last picture (APP_SPEC 6.12).
    /// The link the engine actually opened (after debrid resolving).
    private var playingURL: URL?
    private var bgAt: Date?
    private var fgAt: Date?
    private var reopenCount = 0
    private var reopenPending = false
    private var failedAfterBackground: Bool {
        guard bgAt != nil else { return false }
        guard let f = fgAt else { return true }
        return Date().timeIntervalSince(f) < 30
    }

    func backToForeground() {
        guard bgAt != nil else { return }
        fgAt = Date()
        if useMPV { mpv.videoOn() }
        if reopenPending { reopenPending = false; reopenSame() }
    }

    /// Quiet reopen: same link, same position, paused, the player screen kept. 1st try the same engine; AVPlayer failing again goes to mpv.
    private func reopenSame() {
        mark("reopen after background #\(reopenCount)")
        let at = time, u = playingURL ?? currentURL   // the real link (a debrid entry's currentURL is only its orbo-debrid:// id)
        if useMPV { mpvOpen(u, start: at, paused: true) }
        else if reopenCount == 1 { loadAV(u, seek: at, keepUI: true) }
        else { loadMPV(u, seek: at, keepUI: true) }
    }

    func togglePause() {
        if useMPV { mpv.setPaused(!paused) } else if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    func seek(to s: Double) {
        lastSeekAt = Date()
        if useMPV { mpv.seek(to: s) } else { player.seek(to: CMTime(seconds: s, preferredTimescale: 600)) }
        time = s
    }

    /// Opens `url` in mpv. A debrid link goes through the local parallel-range proxy when the speed test found a clear gain (APP_SPEC 6.14); anything else plays directly.
    private func mpvOpen(_ url: URL, start: Double, paused: Bool) {
        let h = headers(for: url)
        guard let tune = DebridTune.active, DebridTune.looksDebrid(url, entry: currentURL.scheme == Debrid.scheme || request.chosen?.isDebrid == true) else {
            mpv.load(url, start: start, headers: h, paused: paused); return
        }
        Task { @MainActor [weak self] in
            let local = await RangeProxy.shared.wrap(url, headers: h, tune: tune)
            guard let self else { return }
            if let local { self.mark("mpv: debrid proxy \(tune.conns)×\(tune.chunkMB) MB"); self.mpv.load(local, start: start, headers: nil, paused: paused) }
            else { self.mpv.load(url, start: start, headers: h, paused: paused) }
        }
    }

    private func loadMPV(_ url: URL, seek: Double, keepUI: Bool = false) {
        mpvTried.insert(url)
        mark("mpv: opening")
        statusSub = nil
        player.pause(); player.replaceCurrentItem(with: nil)
        useMPV = true; failed = false; if !keepUI { ready = false }
        playingURL = url
        mpvOpen(url, start: seek, paused: keepUI)
        startWatch?.cancel()
        startWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled, let me = self, !me.ready { me.note("timeout: no data / not started"); me.handleFailure(onlyIfNotReady: true) }
        }
    }

    /// Debrid entries (orbo-debrid://) are turned into a real link right before playback; everything else plays as is.
    func load(_ url: URL, seek: Double) {
        if let s = sources.first(where: { $0.url == url }) ?? (request.chosen?.url == url ? request.chosen : nil) { currentStream = s }
        guard url.scheme == Debrid.scheme else { loadResolved(url, seek: seek); return }
        tried.insert(url)
        mark("Debrid: resolving")
        let vid = videoID
        Task { [weak self] in
            let real = await Debrid.resolve(url, videoID: vid)
            guard let self else { return }
            if let real { self.loadResolved(real, seek: seek) } else { self.note("Debrid: file not available"); self.handleFailure() }
        }
    }

    private func loadResolved(_ url: URL, seek: Double) {
        tried.insert(url)
        let ext = url.pathExtension.lowercased()
        if needsMPV(url) { loadMPV(url, seek: seek); return }
        // Like Nuvio, everything that is not clearly MP4/MOV/HLS goes straight to mpv: no probing request, no AVPlayer timeout.
        if !["mp4", "m4v", "mov", "m3u8"].contains(ext) { loadMPV(url, seek: seek); return }
        loadAV(url, seek: seek)
    }

    private var pendingSniff: Task<Void, Never>?

    /// keepUI: reopening after the background – stays "ready" (no loading screen) and paused.
    private func loadAV(_ url: URL, seek: Double, keepUI: Bool = false) {
        mark("AVPlayer: opening")
        if useMPV { mpv.setPaused(true); useMPV = false }
        currentURL = url; playingURL = url
        failed = false; if !keepUI { ready = false }
        pendingSeek = seek
        let asset: AVURLAsset
        if let h = headers(for: url), !h.isEmpty { asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": h]) } else { asset = AVURLAsset(url: url) }
        let item = AVPlayerItem(asset: asset)
        item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        item.audioTimePitchAlgorithm = .spectral   // keeps the voice pitch at every speed from 0.25x to 4x (timeDomain stops at 2x)
        // Big remote files (debrid 4K): let AVPlayer read further ahead than its default (a few seconds) so a slow line
        // fills a long buffer instead of stalling every few seconds. Local files need none.
        if !url.isFileURL { item.preferredForwardBufferDuration = 120 }
        statusSub = item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] s in
            guard let self else { return }
            if s == .failed {
                let code = item.errorLog()?.events.last.map { " HTTP \($0.errorStatusCode)" } ?? ""
                self.note("AVPlayer: \(item.error?.localizedDescription ?? "?")\(code)")
                self.handleFailure()
            }
            if s == .readyToPlay {
                self.mark("AVPlayer: ready")
                self.ready = true
                self.startWatch?.cancel()
                let d = item.duration.seconds
                if d.isFinite { self.duration = d }
                if self.pendingSeek > 5 { self.player.seek(to: CMTime(seconds: self.pendingSeek, preferredTimescale: 600)) }
            }
        }
        player.replaceCurrentItem(with: item)
        if keepUI { if pendingSeek > 5 { player.seek(to: CMTime(seconds: pendingSeek, preferredTimescale: 600)) }; return }
        player.play()
        startWatch?.cancel()
        startWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            if !Task.isCancelled, let me = self, !me.ready { me.note("timeout: no data / not started"); me.handleFailure(onlyIfNotReady: true) }
        }
    }

    private func handleFailure(onlyIfNotReady: Bool = false) {
        if onlyIfNotReady && ready { return }
        if everReady && failedAfterBackground && reopenCount < 3 {
            reopenCount += 1
            if fgAt == nil { reopenPending = true } else { reopenSame() }
            return
        }
        // AVPlayer could not play it -> try mpv at the same position before moving to another source
        if !useMPV, currentURL.scheme != Debrid.scheme, !mpvTried.contains(currentURL) { loadMPV(currentURL, seek: max(time, pendingSeek)); return }
        if fallback, let next = sources.first(where: { $0.url != nil && !tried.contains($0.url!) }) {
            load(next.url!, seek: max(time, pendingSeek))
        } else if !ready { failed = true }
        else { failed = true }
    }

    /// Switch source/quality keeping the current position.
    func switchTo(_ s: StreamItem) {
        guard let u = s.url, u != currentURL else { return }
        load(u, seek: time)
    }

    func refreshAudio() {
        if useMPV { audio = mpv.audioTracks(); return }
        guard let item = player.currentItem, let g = item.asset.mediaSelectionGroup(forMediaCharacteristic: .audible) else { audio = []; return }
        avAudioOptions = g.options
        let cur = item.currentMediaSelection.selectedMediaOption(in: g)
        audio = g.options.enumerated().map { AudioTrack(id: "\($0.offset)", title: $0.element.displayName, selected: $0.element == cur, lang: $0.element.locale?.language.languageCode?.identifier ?? "") }
    }

    func selectAudio(_ t: AudioTrack) {
        if useMPV { mpv.setAudio(t.id) }
        else if let i = Int(t.id), i < avAudioOptions.count, let item = player.currentItem, let g = item.asset.mediaSelectionGroup(forMediaCharacteristic: .audible) {
            item.select(avAudioOptions[i], in: g)
        }
        refreshAudio()
    }

    var episodes: [Video] {
        (request.meta.videos ?? []).filter { ($0.season ?? 0) > 0 }.sorted { ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0) }
    }
    var currentEpisode: Video? { episodes.first { $0.id == videoID } }
    var nextEpisode: Video? {
        guard let i = episodes.firstIndex(where: { $0.id == videoID }), i + 1 < episodes.count else { return nil }
        return episodes[i + 1]
    }

    /// Switch to another episode inside the player: resolve sources with the profile's stream preferences, then start.
    func playEpisode(_ v: Video, addons: [Addon], profile given: Profile?) async {
        guard v.id != videoID else { return }
        onProgress?(time, duration)
        let profile = profileNow?() ?? given   // after the save above: holds the source / subtitle just remembered for the series
        switchingEpisode = true
        let prefs = profile?.stream ?? StreamPrefs()
        let list = addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
        let all = await AddonClient.collectStreams(list, type: request.meta.type, id: v.id, wait: max(prefs.timeout, 4), year: request.meta.yearInt, title: request.meta.name)
        let pick = request.meta.isSeries ? profile?.seriesPicks[request.meta.imdbID] : nil
        let ranked = StreamPicker.order(all, prefs, pick: pick)
        guard let first = ranked.first, let u = first.url else { switchingEpisode = false; failed = true; errors.append("No playable source for the next episode"); return }
        videoID = v.id
        audioApplied = false; skipped = []; nextCancelled = false; fireNext = false; nextCountdown = nil
        Task { await loadSegments() }
        extraSubs = first.subs
        subs = []; primary = nil; secondary = nil; primaryCues = []; secondaryCues = []; mpvDraws = false
        dub.reset()
        userPickedSub = false; subOffset = 0; time = 0; duration = 0; errors = []
        sources = ranked
        tried = []; mpvTried = []
        load(u, seek: 0)
        switchingEpisode = false
        await loadSubs(addons: addons, profile: profile)
        await matchRelease(addons: addons, profile: profile)
    }

    func stop() {
        pendingSniff?.cancel()
        syncTask?.cancel()
        onProgress?(time, duration)
        startWatch?.cancel()
        dub.silence()
        player.pause()
        mpv.stop()
        if let o = obs { player.removeTimeObserver(o); obs = nil }
    }

    /// Sub whose language is not a real language label (e.g. an addon's release name) – shown first, as "Unknown".
    static func isUnknown(_ s: SubItem) -> Bool {
        if s.url.hasPrefix("embedded:") { return s.stream }
        return s.stream || weirdLang(s.lang)
    }
    /// A "language" that is a release label, not a language.
    static func weirdLang(_ l: String) -> Bool { l.count > 8 || l.contains { !$0.isLetter && $0 != "-" && $0 != "_" } }
    static func isEmbedded(_ s: SubItem) -> Bool { s.url.hasPrefix("embedded:") }

    /// Subtitle tracks muxed into the file (mpv only): listed next to the addon subtitles; auto-picked by the language priority.
    func addEmbedded() {
        guard useMPV else { return }
        let tracks = mpv.subTracks()
        guard !tracks.isEmpty else { return }
        subs.removeAll { $0.url.hasPrefix("embedded:") }
        let items = tracks.map { t -> SubItem in
            let lang = t.lang.isEmpty ? "und" : t.lang
            let base = t.title.isEmpty ? "#\(t.id)" : t.title
            var it = SubItem(id: t.bitmap ? base + " · PGS" : (t.ass ? base + " · ASS" : base), url: "embedded:" + t.id, lang: lang, addon: "Built-in")
            it.bitmap = t.bitmap; it.ass = t.ass
            it.forced = t.forced || t.title.lowercased().contains("forced")
            it.stream = t.lang.isEmpty || lang == "und"
            return it
        }
        subs = items + subs
        defer { startAutoSync() }
        guard !userPickedSub, let p = currentProfile else { return }
        // the built-in tracks arrive after the addons': pick again over the full list. A hand pick for this video wins over every automatic rule
        switch Self.savedSubPick(videoID, subs) {
        case .off?: return
        case .sub(let s)?:
            if s.url != primary?.url { subsOn = true; Task { await choose(primary: s, secondary: nil) } }
            return
        case nil: break
        }
        guard p.autoSubs else { return }
        if forcedActive(p) {
            // forced mode: the forced track in the main language, otherwise no subtitles at all
            let main = p.subPriority.first { $0 != "unknown" } ?? ""
            if let f = items.first(where: { $0.forced && Langs.matches($0.lang, main) }) { subsOn = true; Task { await choose(primary: f, secondary: nil) } }
            else { subsOn = false; Task { await choose(primary: nil, secondary: nil) } }
            return
        }
        guard seriesSub(p) != "off", let best = autoPick(subs, p), best.url != primary?.url else { return }
        subsOn = true
        Task { await choose(primary: best, secondary: nil) }
    }
    var currentProfile: Profile?

    func loadSubs(addons: [Addon], profile: Profile?, extra: [String: String] = [:]) async {
        let net = request.offline ? [] : await AddonClient.subtitles(addons, type: request.meta.type, id: videoID, extra: extra)
        let fresh = extraSubs.map { var x = $0; x.stream = true; return x } + net
        // union with what is already listed (a narrower re-query by file name must not shrink the list), then drop duplicates
        var seen = Set<String>(), all: [SubItem] = []
        // an addon that lists its loose files by name also repeats them as id-only entries whose "language" is a release label: keep the named ones
        let namedAddons = Set((fresh + subs).filter { $0.stream }.map { $0.addon })
        for x in (fresh + subs.filter({ !$0.url.hasPrefix("embedded:") })).filter({ !(Self.weirdLang($0.lang) && !$0.stream && namedAddons.contains($0.addon)) }) {
            let k1 = "u|" + x.url, k2 = x.id.count > 8 ? "i|" + x.id : k1
            // loose files the stream addon lists twice (again inside the stream, other URL): same file name = same subtitle
            let file = (x.url.split(separator: "?").first.map(String.init) ?? x.url).split(separator: "/").last.map { String($0).removingPercentEncoding ?? String($0) }?.lowercased() ?? ""
            let k3 = (x.stream || Self.isUnknown(x)) && file.count > 4 ? "n|" + file : k1
            if seen.contains(k1) || seen.contains(k2) || seen.contains(k3) { continue }
            seen.insert(k1); seen.insert(k2); seen.insert(k3); all.append(x)
        }
        subs = subs.filter { $0.url.hasPrefix("embedded:") } + all
        currentProfile = profile
        guard let p = profile, !userPickedSub else { return }
        // picked by hand the last time this video played: wins over every automatic rule, also with automatic subtitles off
        let saved = Self.savedSubPick(videoID, subs)
        if case .sub(let s)? = saved { subsOn = true; await choose(primary: s, secondary: nil); return }
        guard saved == nil, p.autoSubs, seriesSub(p) != "off" else { subsOn = false; await choose(primary: nil, secondary: nil); return }
        if forcedActive(p) { return }   // addEmbedded decides: forced track or nothing
        // first language of the profile's list that has a file; inside it: the stream's own loose files, then built-in tracks, then subtitle addons
        // (a hash-matched file first). "Prefer loose" still wins. Never auto-bilingual. Same on Android / Android TV (Cane 25/12).
        let first = autoPick(subs, p)
        if first == nil && primaryIsEmbedded { return }
        subsOn = first != nil
        await choose(primary: first, secondary: nil)
    }

    /// What the user picked by hand for this video: [video, subtitle url ("" = subtitles off), language], on this device, newest 200 (Cane 25/12).
    static func saveSubPick(_ vid: String, _ s: SubItem?) {
        guard !vid.isEmpty else { return }
        var a = (UserDefaults.standard.array(forKey: "subPicks") as? [[String]] ?? []).filter { $0.first != vid }
        a.insert([vid, s?.url ?? "", s?.lang ?? ""], at: 0)
        UserDefaults.standard.set(Array(a.prefix(200)), forKey: "subPicks")
    }
    enum SubPick: Equatable { case off, sub(SubItem) }
    /// nil = nothing picked, or not in the list (yet). A built-in track is known by its number, but another source of the same film can have
    /// other tracks: its language has to fit too, otherwise the track of the same language is taken. Same on Android and in tv-common/src/subs.ts.
    static func savedSubPick(_ vid: String, _ subs: [SubItem]) -> SubPick? {
        guard let x = (UserDefaults.standard.array(forKey: "subPicks") as? [[String]])?.first(where: { $0.first == vid && $0.count > 1 }) else { return nil }
        let url = x[1], lang = x.count > 2 ? x[2] : ""
        if url.isEmpty { return .off }
        let same = subs.first { $0.url == url }
        guard url.hasPrefix("embedded:") else { return same.map { .sub($0) } }
        if let s = same, s.lang == lang { return .sub(s) }
        guard !lang.isEmpty, lang != "und" else { return nil }
        return subs.first { isEmbedded($0) && $0.lang == lang }.map { .sub($0) }
    }

    func autoPick(_ list: [SubItem], _ p: Profile) -> SubItem? {
        func own(_ s: SubItem) -> Bool { s.stream && !Self.isEmbedded(s) }   // a file the source brought along
        if p.preferLooseSubs, let s = list.first(where: { !Self.isEmbedded($0) && Self.isUnknown($0) }) { return s }
        for c in prio(p) {
            let inLang = c == "unknown" ? list.filter { Self.isUnknown($0) } : list.filter { (own($0) ? !Self.weirdLang($0.lang) : !Self.isUnknown($0)) && Langs.matches($0.lang, c) }
            if let s = inLang.first(where: own) ?? inLang.first(where: { Self.isEmbedded($0) }) ?? inLang.sorted(by: { $0.matched && !$1.matched }).first { return s }
        }
        return nil
    }

    static func isASS(_ s: SubItem) -> Bool {
        let path = (s.url.split(separator: "?").first.map(String.init) ?? s.url).lowercased(), id = s.id.lowercased()
        return [".ass", ".ssa"].contains { path.hasSuffix($0) || id.hasSuffix($0) }
    }
    /// An external subtitle as a local file (mpv's sub-add takes no HTTP headers).
    static func localSubFile(_ url: String, headers: [String: String]?) async -> URL? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u); headers?.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        guard let (d, _) = try? await URLSession.shared.data(for: r), d.count > 20 else { return nil }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("sub-\(UInt(bitPattern: url.hashValue)).ass")
        guard (try? d.write(to: f)) != nil else { return nil }
        return f
    }

    /// Subtitle switch off while narration is on: hide the text (also what mpv draws itself) but keep the track.
    func setTextHidden(_ hidden: Bool) {
        guard useMPV, primary != nil else { return }
        if mpvDraws { mpv.setSubVisibility(!hidden) }
    }

    func choose(primary p: SubItem?, secondary s: SubItem?) async {
        primary = p; secondary = s
        if userPickedSub { subDirty = true; Self.saveSubPick(videoID, p) }
        embeddedText = ""
        // ASS/SSA (embedded, or an external .ass/.ssa file): mpv's libass draws it (styles, fonts, positions, karaoke); Orbo draws everything else
        var draws = false, extASS = false
        if useMPV {
            if let e = p, e.url.hasPrefix("embedded:") { draws = e.bitmap || e.ass; mpv.setSub(String(e.url.dropFirst(9)), bitmap: draws); mpv.setSubDelay(subOffset) }
            else if let e = p, Self.isASS(e), let f = await Self.localSubFile(e.url, headers: e.headers) { mpv.setSub(nil); mpv.addSub(f.path); mpv.setSubDelay(subOffset); draws = true; extASS = true }
            else { mpv.setSub(nil) }
        }
        mpvDraws = draws
        let emb = p?.url.hasPrefix("embedded:") == true
        primaryCues = (p == nil || emb || extASS) ? [] : await SubtitleParser.load(p!.url, headers: p!.headers)
        secondaryCues = (s == nil || s!.url.hasPrefix("embedded:")) ? [] : await SubtitleParser.load(s!.url, headers: s!.headers)
        startAutoSync()
    }

    // MARK: forced subtitles / SDH / auto sync

    /// "Forced only" applies when the audio plays in the language of the main subtitle.
    func forcedActive(_ p: Profile) -> Bool {
        guard UserDefaults.standard.bool(forKey: "sub_forced"), useMPV else { return false }
        if audio.isEmpty { refreshAudio() }
        guard let main = p.subPriority.first(where: { $0 != "unknown" }), let a = audio.first(where: { $0.selected }), !a.lang.isEmpty else { return false }
        return Langs.matches(a.lang, main)
    }

    func clean(_ s: String) -> String? { UserDefaults.standard.bool(forKey: "sub_stripSDH") ? SDH.strip(s) : s }

    @Published var syncApplied: Double?
    private var syncStarts: [Double] = []
    private var syncFor: String?
    private var syncTask: Task<Void, Never>?
    private var lastSeekAt = Date.distantPast

    /// Listens to an embedded text track for a while (invisible) and shifts the addon subtitle to match its timing, only when confident.
    func startAutoSync() {
        guard useMPV, ready, subOffset == 0, UserDefaults.standard.object(forKey: "sub_autoSync") as? Bool ?? true,
              let p = primary, !p.url.hasPrefix("embedded:"), syncFor != p.id, !primaryCues.isEmpty else { return }
        let embs = subs.filter { $0.url.hasPrefix("embedded:") && !$0.bitmap }
        guard let e = embs.first(where: { Langs.matches($0.lang, "en") }) ?? embs.first else { return }
        syncTask?.cancel()
        syncFor = p.id; syncStarts = []
        mpv.setSecondarySub(String(e.url.dropFirst(9)))
        mpv.onSecondaryText = { [weak self] t in
            guard let self, !t.isEmpty, !self.paused, Date().timeIntervalSince(self.lastSeekAt) > 2 else { return }
            self.syncStarts.append(self.time)
        }
        let ext = primaryCues.map { $0.start }
        syncTask = Task { [weak self] in
            var waited = 0
            while !Task.isCancelled, let me = self, waited < 300, me.syncStarts.count < 25 {
                try? await Task.sleep(nanoseconds: 2_000_000_000); waited += 2
            }
            guard let me = self, !Task.isCancelled else { return }
            me.finishAutoSync(ext: ext)
        }
    }

    private func finishAutoSync(ext: [Double]) {
        mpv.setSecondarySub(nil); mpv.onSecondaryText = nil
        let tol = Double(UserDefaults.standard.object(forKey: "sub_syncTol") as? Int ?? 300) / 1000
        guard subOffset == 0, let r = SubAlign.bestOffset(emb: syncStarts, ext: ext), abs(r) > tol else { return }
        let v = (r * 10).rounded() / 10
        subOffset = v
        syncApplied = v
        Task { try? await Task.sleep(nanoseconds: 3_500_000_000); syncApplied = nil }
    }

    func text(_ cues: [Cue]) -> String? {
        let t = time - subOffset
        guard let raw = cues.first(where: { $0.start <= t && t <= $0.end })?.text else { return nil }
        return clean(raw)
    }

    /// Release matching: ask the subtitle addons again with videoHash/videoSize/filename (as Stremio does).
    func matchRelease(addons: [Addon], profile: Profile?) async {
        guard !request.offline else { return }
        let cur = sources.first { $0.url == currentURL } ?? request.chosen
        var hash = cur?.videoHash, size = cur?.videoSize
        let fname = cur?.filename ?? currentURL.lastPathComponent
        if hash == nil || size == nil, let c = await OSHash.compute(currentURL) { hash = c.hash; size = c.size }
        var extra: [String: String] = [:]
        if let h = hash { extra["videoHash"] = h }
        if let s = size { extra["videoSize"] = String(s) }
        if !fname.isEmpty { extra["filename"] = fname }
        guard extra["videoHash"] != nil || cur?.filename != nil, !userPickedSub else { return }
        await loadSubs(addons: addons, profile: profile, extra: extra)
    }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

enum SystemVolume {
    static let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    static var value: Float { AVAudioSession.sharedInstance().outputVolume }
    static func set(_ v: Float) {
        guard let sl = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
        DispatchQueue.main.async { sl.value = v }
    }
}
struct VolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { SystemVolume.view }
    func updateUIView(_ v: MPVolumeView, context: Context) {}
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white; v.activeTintColor = .systemBlue; v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var fill = false
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ uiView: PlayerUIView, context: Context) { uiView.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect }
}

/// Player UI modelled on Nuvio's: loading splash, content warnings, controls with side panels, 3-column subtitle picker, lock.
struct PlayerScreen: View {
    enum Panel { case subs, sources, episodes, audio, speed }

    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let request: PlayRequest
    @StateObject private var model: PlayerModel
    @State private var showControls = false   // the film starts bare: picture + parents guide only (APP_SPEC 6.3)
    @State private var showMirrorHint = false
    @ObservedObject private var cast = CastBridge.shared
    @ObservedObject private var lan = OrboLan.shared
    @State private var casting = false
    @State private var castSheet = false
    @State private var locked = false
    @State private var origBrightness: CGFloat?
    @State private var lastScrubMinute = -1
    @State private var scrubbing = false
    @State private var panel: Panel?
    @State private var hideTask: Task<Void, Never>?
    @State private var guide: [(String, String)] = []
    @State private var showGuide = false
    @State private var guideShown = false
    @State private var guideStep = 0
    @State private var subLang = ""
    @State private var epSeason = 1
    @AppStorage("dubOn") private var dubOn = false
    @AppStorage("dubDelay") private var dubDelay = 0.5
    @AppStorage("dubVoice") private var dubVoice = "thuc_doan"
    @AppStorage("subSize") private var subSize = 20.0
    @AppStorage("subPos") private var subPos = 0.05
    @AppStorage("sub2_pos") private var sub2Pos = "below"
    @AppStorage("sub2_size") private var sub2Size = 18.0

    init(request: PlayRequest) {
        self.request = request
        _model = StateObject(wrappedValue: PlayerModel(request: request))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.useMPV { MPVRepresentable(host: model.mpv).ignoresSafeArea() }
            else { PlayerLayerView(player: model.player, fill: model.fill).ignoresSafeArea() }

            // subtitles
            if sub2Pos == "top", let s = model.text(model.secondaryCues) {
                VStack { StyledCue(text: s, size: sub2Size, secondary: true).padding(.top, 24); Spacer() }.padding(.horizontal, 60).allowsHitTesting(false)
            }
            VStack(spacing: 4) {
                Spacer()
                if !model.subsOn || model.mpvDraws { EmptyView() }
                else if model.primaryIsEmbedded { if let e = model.clean(model.embeddedText), !e.isEmpty { StyledCue(text: e, size: subSize) } }
                else if let p = model.text(model.primaryCues) { StyledCue(text: p, size: subSize) }
                if model.subsOn, sub2Pos != "top", let s = model.text(model.secondaryCues) { StyledCue(text: s, size: sub2Size, secondary: true) }
            }
            // fixed: the cue never jumps up when the controls show (APP_SPEC 6.3)
            .padding(.bottom, 12 + subPos * (min(UIScreen.main.bounds.width, UIScreen.main.bounds.height) - 120)).padding(.horizontal, 60).allowsHitTesting(false)

            Color.clear.contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2).onEnded { v in doubleTap(at: v.location.x) })
                .simultaneousGesture(SpatialTapGesture(count: 1).onEnded { _ in toggleControls() })
                .gesture(DragGesture(minimumDistance: 14).onChanged { v in dragChanged(v) }.onEnded { _ in dragEnd() })
                .gesture(MagnificationGesture().onEnded { v in
                    if v > 1.08 { withAnimation { model.fill = true } } else if v < 0.92 { withAnimation { model.fill = false } }
                })
                .allowsHitTesting(panel == nil && !locked)
            if locked {   // locked: every gesture is blocked, but a tap still brings up the unlock button
                Color.clear.contentShape(Rectangle()).onTapGesture { showControls.toggle(); if showControls { scheduleHide() } }
            }
            Color.clear.frame(width: 0, height: 0).alert(app.t("mirrorTitle"), isPresented: $showMirrorHint) { Button("OK", role: .cancel) {} } message: { Text(app.t("mirrorHint")) }
            VolumeHost().frame(width: 1, height: 1).opacity(0.01).allowsHitTesting(false)
            gestureHUD
            skipOverlay
            if let v = model.syncApplied {
                let sv = String(format: "%+.1f", v)
                VStack {
                    Text(app.trf("Đã đồng bộ phụ đề %@s", "Subtitles synced %@s", "\(sv)")).font(.footnote.weight(.semibold)).foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.65), in: Capsule())
                    Spacer()
                }.padding(.top, 24).allowsHitTesting(false)
            }

            if showGuide && !guide.isEmpty { guideView }
            if showControls && !locked && panel == nil { controls.transition(.opacity) }
            if locked && showControls { lockedOverlay }
            if let p = panel { panelView(p).transition(.opacity) }
            if model.failed { failureView }
            if !model.ready && !model.failed { loadingView }
            if casting {
                CastingOverlay(title: titleText, poster: request.meta.poster, onStop: stopCasting, onClose: { dismiss() }).transition(.opacity)
            }
        }
        .onAppear {
            CastBridge.shared.onConnected = { startCasting() }
            OrboLan.shared.app = app; OrboLan.shared.onSelected = { startCasting() }
            if CastHub.active, !request.offline { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { startCasting() } }   // TV picked before opening the player (detail page)
        }
        .onChange(of: cast.device) { d in if d == nil && lan.target == nil && casting { casting = false } }
        .onChange(of: lan.target) { t in if t == nil && cast.device == nil && casting { casting = false } }
        .task(id: casting) { while casting && lan.target != nil && !Task.isCancelled { await lan.refresh(); try? await Task.sleep(nanoseconds: 5_000_000_000) } }   // LAN only, no server
        .sheet(isPresented: $castSheet) { CastSheet(mirrorOnly: model.useMPV, allowCast: !request.offline) { castSheet = false }.environmentObject(app) }
        .task { await model.loadSegments() }
        .onChange(of: model.fireNext) { v in if v { model.fireNext = false; playNext() } }
        .animation(.easeInOut(duration: 0.2), value: showControls)
        .animation(.easeInOut(duration: 0.2), value: panel)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear { Orient.set(.landscape) }
        .task {
            if model.externalPending {
                ExternalPlayer.open(request.url, start: request.start)
                app.extPrompt = ExtPrompt(meta: request.meta, videoID: request.videoID, title: request.title, start: request.start)
                dismiss()
            }
        }
        .onDisappear { Orient.set(UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait) }
        .task {
            model.subOffset = app.current?.subOffsets[model.videoID] ?? 0
            await model.loadSubs(addons: app.addons, profile: app.current)
            // hash lookups read bytes from the stream link – wait until playback runs so they don't compete with startup
            var waited = 0
            while !model.ready && waited < 120 { try? await Task.sleep(nanoseconds: 500_000_000); waited += 1 }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await model.matchRelease(addons: app.addons, profile: app.current)
        }
        .task { await loadGuide() }
        .onChange(of: model.ready) { r in
            if r { scheduleHide(); if !guide.isEmpty { flashGuide() } }
        }
        .onChange(of: model.subOffset) { v in
            let vid = model.videoID
            app.mutateCurrent { if v == 0 { $0.subOffsets.removeValue(forKey: vid) } else { $0.subOffsets[vid] = v } }
        }
        .onAppear {
            model.setAwake(!model.paused, why: "open")
            let meta = request.meta
            model.profileNow = { app.current }
            model.onProgress = { pos, dur in
                if meta.id.hasPrefix("ext:") { return }   // external sources are not part of the watch history
                app.record(meta: meta, videoID: model.videoID, position: pos, duration: dur, watched: model.takeWatched())
                app.rememberLink(model.videoID, model.currentURL)
                if model.ready { app.rememberPick(meta, stream: model.currentStream, sub: model.takeSubPick()) }
            }
        }
        .task {
            if model.sources.isEmpty, !request.offline {
                try? await Task.sleep(nanoseconds: 4_000_000_000)   // don't compete with the stream that is being opened
                let prefs = app.current?.stream ?? StreamPrefs()
                let list = app.addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
                let all = await AddonClient.collectStreams(list, type: request.meta.type, id: request.videoID, wait: 6, year: request.meta.yearInt, title: request.meta.name)
                model.sources = StreamPicker.order(all, StreamPrefs())
                model.fallback = prefs.fallback
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in model.pauseForBackground() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in model.backToForeground() }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if let b = origBrightness { UIScreen.main.brightness = b }   // give the screen its brightness back
            model.stop()
            CastBridge.shared.onConnected = nil; OrboLan.shared.onSelected = nil
            SmartDownloads.playerClosed()
            Task { await app.flushHistory() }
        }
    }

    // MARK: pieces

    private var titleText: String { request.meta.name }
    private var episodeText: String? {
        guard let v = model.currentEpisode else { return nil }
        return "S\(v.season ?? 0) E\(v.episode ?? 0)" + (v.title.map { " • " + $0 } ?? "")
    }

    private func icon(_ name: String, size: CGFloat = 22, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: size)).foregroundColor(.white).frame(width: 44, height: 44) }
    }

    private var controls: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.55), .clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                .allowsHitTesting(false)
            VStack {
                HStack(spacing: 14) {
                    Spacer()
                    icon("lock.fill") { Haptic.tap(.medium); locked = true; showControls = true; scheduleHide() }
                    // one list, top-right next to close (Netflix): Orbo TV, Chromecast, AirPlay (APP_SPEC 16.7, 17.5)
                    Button { castSheet = true } label: { CastGlyph(on: CastHub.active).frame(width: 22, height: 18).frame(width: 44, height: 44) }
                    icon("arrow.left") { dismiss() }
                }
                Spacer()
                VStack(alignment: .leading, spacing: 8) {
                    Text(titleText).font(.title2.bold()).foregroundColor(.white)
                    if let e = episodeText { Text(e).font(.subheadline).foregroundColor(.white.opacity(0.8)) }
                    Slider(value: Binding(get: { model.time }, set: { model.seek(to: $0); scheduleHide() }), in: 0...max(model.duration, 1)) { scrubbing = $0 }.tint(.white)
                        .overlay(alignment: .topLeading) {
                            GeometryReader { g in
                                if scrubbing {
                                    let frac = min(max(model.time / max(model.duration, 1), 0), 1)
                                    Text(timeString(model.time)).font(.headline.weight(.semibold).monospacedDigit()).foregroundColor(.white)
                                        .padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.55), in: Capsule())
                                        .position(x: min(max(14 + frac * (g.size.width - 28), 36), g.size.width - 36), y: -20)
                                }
                            }
                        }
                    HStack(spacing: 18) {
                        if model.nextEpisode != nil { icon("forward.end.fill") { playNext() } }
                        icon("captions.bubble") { model.addEmbedded(); openPanel(.subs) }
                        icon("speaker.wave.2") { model.refreshAudio(); openPanel(.audio) }
                        icon("cloud") { openPanel(.sources) }
                        Button { openPanel(.speed) } label: {
                            Group {
                                if model.speed == 1 { Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 22)) }
                                else { Text(speedLabel(model.speed, short: true) + "x").font(.callout.weight(.bold).monospacedDigit()) }
                            }.foregroundColor(.white).frame(minWidth: 44, minHeight: 44)
                        }
                        icon(model.fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { model.fill.toggle(); scheduleHide() }
                        if !model.episodes.isEmpty { icon("square.on.square") { epSeason = model.currentEpisode?.season ?? 1; openPanel(.episodes) } }
                        Spacer()
                        Text("\(timeString(model.time)) / \(timeString(model.duration))").font(.callout.monospacedDigit()).foregroundColor(.white)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 12)
            HStack(spacing: 64) {
                icon("gobackward.10", size: 34) { model.seek(to: max(0, model.time - 10)); scheduleHide() }
                icon(model.paused ? "play.fill" : "pause.fill", size: 48) { model.togglePause(); scheduleHide() }
                icon("goforward.10", size: 34) { model.seek(to: min(model.duration, model.time + 10)); scheduleHide() }
            }
        }
    }

    private var lockedOverlay: some View {
        VStack {
            HStack { Spacer(); icon("lock.open.fill") { Haptic.tap(.medium); locked = false; scheduleHide() } }.padding(.trailing, 22).padding(.top, 14)
            Spacer()
        }
    }

    private var guideView: some View {
        VStack { HStack {
            // lines appear one by one from the top, each fading in (APP_SPEC 6.3)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(guide.indices, id: \.self) { i in
                    HStack(spacing: 6) { Text(guide[i].0).bold().foregroundColor(.white); Text("· " + guide[i].1).foregroundColor(.white.opacity(0.65)) }.font(.subheadline)
                        .opacity(i < guideStep ? 1 : 0).offset(y: i < guideStep ? 0 : -6)
                }
            }.padding(.leading, 12).overlay(alignment: .leading) { Rectangle().fill(Color.white).frame(width: 3).opacity(guideStep > 0 ? 1 : 0) }
            Spacer()
        }.padding(.horizontal, 20).padding(.top, 24); Spacer() }
        .transition(.opacity).allowsHitTesting(false)
    }

    private var loadingView: some View {
        // Same safe-area layout as `controls`, so the back button sits exactly where it does during playback.
        VStack {
            HStack(spacing: 14) { Spacer(); Color.clear.frame(width: 44, height: 44); icon("arrow.left") { dismiss() } }
            Spacer()
            VStack(spacing: 14) {
                LogoView(meta: request.meta, maxWidth: 320, maxHeight: 130, font: .largeTitle.bold(), alignment: .center)
                Text(model.switchingEpisode ? app.t("findingSources") : model.useMPV ? app.t("openingStream") : app.t("buildingPlayer")).font(.callout.weight(.semibold)).foregroundColor(.white.opacity(0.7))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                Color.black
                AsyncImage(url: URL(string: (request.meta.background ?? request.meta.poster ?? "").hiRes)) { $0.resizable().scaledToFill() } placeholder: { Color.clear }.opacity(0.35)
                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            }.ignoresSafeArea()
        )
    }

    private var failureView: some View {
        VStack(spacing: 8) {
            Text(app.t("playerFailed")).foregroundColor(.white).bold()
            Text(failureDetail).font(.caption2).foregroundColor(.white.opacity(0.75)).multilineTextAlignment(.leading).textSelection(.enabled)
            Button(app.t("back")) { dismiss() }.foregroundColor(Theme.light)
        }.padding().background(.black.opacity(0.8)).cornerRadius(12)
    }

    // MARK: panels

    @ViewBuilder private func panelView(_ p: Panel) -> some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(p == .subs ? 0.88 : 0.45).ignoresSafeArea().onTapGesture { panel = nil; scheduleHide() }
            if p == .subs { subsPanel }
            else if p == .speed { speedPanel }
            else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(p == .sources ? app.t("streams") : p == .audio ? app.t("audio") : app.t("episodes")).font(.title3.bold()).foregroundColor(.white)
                    if p == .episodes {
                        Picker("", selection: $epSeason) {
                            ForEach(Array(Set(model.episodes.compactMap { $0.season })).sorted(), id: \.self) { Text("\(app.t("season")) \($0)").tag($0) }
                        }.pickerStyle(.menu).tint(.white)
                    }
                    ScrollView {
                        VStack(spacing: 8) {
                            switch p {
                            case .sources: ForEach(model.sources.filter { $0.playable }.prefix(60)) { sourceRow($0) }
                            case .audio:
                                if model.audio.isEmpty { Text(app.t("none")).foregroundColor(.white.opacity(0.6)) }
                                ForEach(model.audio) { t in row(t.title, nil, t.selected) { model.selectAudio(t) } }
                            case .episodes:
                                ForEach(model.episodes.filter { $0.season == epSeason }) { v in
                                    episodeRow(v) {
                                        panel = nil
                                        Task { await model.playEpisode(v, addons: app.addons, profile: app.current) }
                                    }
                                }
                            default: EmptyView()
                            }
                        }
                    }
                }
                .padding(20).frame(width: p == .episodes ? 440 : 340).frame(maxHeight: .infinity)
                .background(.ultraThinMaterial).background(Color.black.opacity(0.4)).ignoresSafeArea()
            }
        }
    }

    /// "1.5" / "1.25" (short, for the button) or "1.50" (the sheet's big readout).
    private func speedLabel(_ v: Double, short: Bool = false) -> String {
        if !short { return String(format: "%.2f", v) }
        var s = String(format: "%.2f", v); while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s += "0" }
        return s
    }

    /// Speed sheet (APP_SPEC 6.5): big readout, − slider + (steps of 0.05 between 0.25x and 4x) and preset chips, like YouTube.
    private var speedPanel: some View {
        let setSpeed = { (v: Double) in
            let r = PlayerModel.speedRange
            model.speed = min(max((v * 20).rounded() / 20, r.lowerBound), r.upperBound)
        }
        let circleBtn = { (name: String, action: @escaping () -> Void) in
            Button(action: action) { Image(systemName: name).font(.system(size: 24, weight: .semibold)).foregroundColor(.white).frame(width: 60, height: 60).background(Color.white.opacity(0.12), in: Circle()) }
        }
        return VStack {
            Spacer()
            VStack(spacing: 18) {
                Capsule().fill(Color.white.opacity(0.3)).frame(width: 50, height: 5)
                Text(speedLabel(model.speed) + "x").font(.title2.bold().monospacedDigit()).foregroundColor(.white)
                HStack(spacing: 16) {
                    circleBtn("minus") { setSpeed(model.speed - 0.05) }
                    Slider(value: Binding(get: { model.speed }, set: { setSpeed($0) }), in: PlayerModel.speedRange).tint(.white)
                    circleBtn("plus") { setSpeed(model.speed + 0.05) }
                }
                HStack(spacing: 8) {
                    ForEach([0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0], id: \.self) { v in
                        Button { setSpeed(v) } label: {
                            Text(speedLabel(v, short: true)).font(.subheadline.weight(.semibold)).foregroundColor(model.speed == v ? .black : .white)
                                .frame(maxWidth: .infinity, minHeight: 40).background(model.speed == v ? Color.white : Color.white.opacity(0.12), in: Capsule())
                        }
                    }
                }
                Text(app.tr("1.0 = Bình thường", "1.0 = Normal")).font(.caption).foregroundColor(.white.opacity(0.6))
            }
            .padding(20).frame(maxWidth: 720)
            .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 24))
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity)
    }

    /// Episode list row (APP_SPEC 6.3): still on the left, title on the right, the summary below it fills the still's height, then "…".
    private func episodeRow(_ v: Video, _ action: @escaping () -> Void) -> some View {
        let h: CGFloat = 72, on = v.id == model.videoID
        return Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                CachedImage(url: v.thumbnail, maxPixel: 128 * 3, fallback: request.meta.background) { Color.white.opacity(0.08) }
                    .frame(width: 128, height: h).clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white, lineWidth: on ? 2 : 0))
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(v.episode ?? 0). \(v.title ?? "")").font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
                    if let o = v.overview, !o.isEmpty {
                        Text(o).font(.caption).foregroundColor(.white.opacity(0.65)).lineLimit(3).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: h, alignment: .topLeading)
            }
            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? Color.white.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func row(_ title: String, _ sub: String?, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundColor(selected ? .black : .white).multilineTextAlignment(.leading)
                    if let s = sub { Text(s).font(.caption).foregroundColor(selected ? .black.opacity(0.6) : .white.opacity(0.6)).lineLimit(2).multilineTextAlignment(.leading) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundColor(.black) }
            }
            .padding(12).frame(maxWidth: .infinity).background(selected ? Color.white : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func sourceRow(_ s: StreamItem) -> some View {
        let l = s.info.label
        return row(s.addon + " · " + (l.isEmpty ? s.name : l), s.detail, s.url == model.currentURL) { model.switchTo(s); panel = nil; scheduleHide() }
    }

    private func langName(_ code: String) -> String { Langs.all.first { Langs.matches(code, $0.code) }?.name ?? code.uppercased() }
    private func langName(_ s: SubItem) -> String { PlayerModel.isUnknown(s) ? app.t("unknown") : langName(s.lang) }

    private func pickSub(_ s: SubItem) {
        model.userPickedSub = true
        let pr = model.primary, se = model.secondary
        var np = pr, ns = se
        if !model.bilingual { np = (pr == s) ? nil : s; ns = nil }
        else if pr == s { np = se; ns = nil }
        else if se == s { ns = nil }
        else if pr == nil { np = s }
        else if se == nil { ns = s }
        else { ns = s }
        Task { await model.choose(primary: np, secondary: ns) }
    }

    private func subMark(_ s: SubItem) -> String? {
        if model.primary == s { return model.bilingual ? "1" : "✓" }
        if model.secondary == s { return "2" }
        return nil
    }

    private func subRow(_ title: String, _ sub: String?, _ s: SubItem) -> some View {
        let mark = subMark(s)
        return Button { pickSub(s) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundColor(mark != nil ? .black : .white).multilineTextAlignment(.leading)
                    if let t = sub { Text(t).font(.caption).foregroundColor(mark != nil ? .black.opacity(0.6) : .white.opacity(0.6)).lineLimit(2).multilineTextAlignment(.leading) }
                }
                Spacer()
                if let k = mark {
                    if k == "✓" { Image(systemName: "checkmark").foregroundColor(.black) }
                    else { Text(k).font(.headline.bold()).foregroundColor(.white).frame(width: 26, height: 26).background(Circle().fill(Color.black)) }
                }
            }
            .padding(12).frame(maxWidth: .infinity).background(mark != nil ? Color.white : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var subsPanel: some View {
        let groups = orderedGroups
        let selLang = subLang.isEmpty ? (model.primary.map { langName($0) } ?? groups.first?.0 ?? "") : subLang
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(app.t("subtitles")).font(.largeTitle.bold()).foregroundColor(.white)
                Spacer()
                Toggle("", isOn: Binding(get: { model.subsOn }, set: { on in
                    model.subsOn = on
                    model.userPickedSub = true
                    // narration on: the switch only hides the text, the track stays so the voice keeps reading
                    let keep = dubOn && model.primary != nil
                    model.setTextHidden(!on)
                    if !on { if !keep { Task { await model.choose(primary: nil, secondary: nil) } } }
                    else if model.primary != nil { }
                    else if let f = orderedSubs.first(where: { !PlayerModel.isUnknown($0) }) ?? orderedSubs.first { Task { await model.choose(primary: f, secondary: nil) } }
                })).labelsHidden().tint(Theme.brand).padding(.trailing, 14)
                icon("xmark") { panel = nil; scheduleHide() }
            }
            HStack(alignment: .top, spacing: 26) {
                if model.subsOn {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(app.t("languages")).font(.subheadline.weight(.semibold)).foregroundColor(.white.opacity(0.6))
                        ScrollView { VStack(spacing: 8) {
                            ForEach(groups, id: \.0) { g in
                                row("\(g.0)  (\(g.1.count))", nil, selLang == g.0) { subLang = g.0 }
                            }
                        } }
                    }.frame(width: 210)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(app.t("subtitles")).font(.subheadline.weight(.semibold)).foregroundColor(.white.opacity(0.6))
                        ScrollView { VStack(spacing: 8) {
                            ForEach(groups.first { $0.0 == selLang }?.1 ?? []) { s in
                                subRow(s.matched ? s.addon + " · " + app.t("subMatched") : s.addon, s.lang == "und" ? s.id : (PlayerModel.isUnknown(s) ? "\(s.lang) · \(s.id)" : "\(langName(s)) · \(s.id)"), s)
                            }
                        } }
                    }.frame(maxWidth: .infinity)
                } else {
                    Text(app.t("subsOffNote")).font(.callout).foregroundColor(.white.opacity(0.6)).frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollView(showsIndicators: false) { VStack(alignment: .leading, spacing: 12) {
                    Text(app.t("style")).font(.subheadline.weight(.semibold)).foregroundColor(.white.opacity(0.6))
                    Text(app.t("subDelay")).foregroundColor(.white)
                    HStack(spacing: 8) {
                        stepper("minus") { model.subOffset = ((model.subOffset - 0.1) * 10).rounded() / 10 }
                        Text(String(format: "%+.3fs", model.subOffset)).font(.callout.monospacedDigit()).foregroundColor(.white).frame(width: 90)
                        stepper("plus") { model.subOffset = ((model.subOffset + 0.1) * 10).rounded() / 10 }
                    }
                    Button(app.t("reset")) { model.subOffset = 0 }.foregroundColor(.yellow)
                    Text(app.t("subSize")).foregroundColor(.white)
                    HStack(spacing: 8) {
                        stepper("minus") { subSize = max(12, subSize - 2); if model.bilingual { sub2Size = max(12, sub2Size - 2) } }
                        Text("\(Int(subSize))").font(.callout.monospacedDigit()).foregroundColor(.white).frame(width: 60)
                        stepper("plus") { subSize = min(40, subSize + 2); if model.bilingual { sub2Size = min(40, sub2Size + 2) } }
                    }
                    Text(app.t("subPosition")).foregroundColor(.white)
                    HStack(spacing: 8) {
                        stepper("arrow.down") { subPos = max(0, subPos - 0.05) }
                        Text("\(Int(subPos * 100))%").font(.callout.monospacedDigit()).foregroundColor(.white).frame(width: 60)
                        stepper("arrow.up") { subPos = min(1, subPos + 0.05) }
                    }
                    Toggle(app.t("bilingual"), isOn: Binding(get: { model.bilingual }, set: { on in
                        model.bilingual = on
                        if !on, model.secondary != nil { model.userPickedSub = true; Task { await model.choose(primary: model.primary, secondary: nil) } }
                    })).tint(Theme.brand).foregroundColor(.white).font(.subheadline)
                    Toggle(app.t("dubVi"), isOn: $dubOn).tint(Theme.brand).foregroundColor(.white).font(.subheadline)
                        .onChange(of: dubOn) { on in
                            if !on { model.dub.silence(); if !model.subsOn, model.primary != nil { Task { await model.choose(primary: nil, secondary: nil) } } }
                        }
                    if dubOn {
                        Text(model.dubStatus.isEmpty ? app.t("dubViOk") : app.t("dubVi_" + model.dubStatus)).font(.caption)
                            .foregroundColor(model.dubStatus.isEmpty ? .white.opacity(0.6) : .yellow).fixedSize(horizontal: false, vertical: true)
                        Picker(app.t("dubVoice"), selection: $dubVoice) {
                            ForEach(VieNeu.voices, id: \.id) { Text($0.label).tag($0.id) }
                            Text("Piper (nhẹ)").tag("piper")
                        }.pickerStyle(.menu).tint(.white).onChange(of: dubVoice) { _ in model.dub.silence() }
                        if !model.dubInfo.isEmpty { Text(model.dubInfo).font(.caption2).foregroundColor(.white.opacity(0.4)) }
                        Text(app.t("dubDelay")).font(.caption).foregroundColor(.white)
                        HStack(spacing: 8) {
                            stepper("minus") { dubDelay = max(0, ((dubDelay - 0.25) * 4).rounded() / 4) }
                            Text(String(format: "%.2fs", dubDelay)).font(.callout.monospacedDigit()).foregroundColor(.white).frame(width: 70)
                            stepper("plus") { dubDelay = min(4, ((dubDelay + 0.25) * 4).rounded() / 4) }
                        }
                    }
                }.frame(width: 240) }
            }
        }.padding(.horizontal, 24).padding(.vertical, 12)
    }

    private func stepper(_ sym: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: sym).foregroundColor(.white).frame(width: 44, height: 40).background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10)) }
    }

    // MARK: logic

    // MARK: gestures (Netflix-style)
    @State private var hud: (kind: String, value: CGFloat)?
    @State private var flash: String?
    @State private var seekTotal = 10
    @State private var seekDelta: Int?
    @State private var seekTick = 0
    @State private var dragKind: String?
    @State private var dragStartValue: CGFloat = 0
    @State private var hudTask: Task<Void, Never>?

    private func doubleTap(at x: CGFloat) {
        let w = UIScreen.main.bounds.width
        let back = x < w / 2
        model.seek(to: back ? max(0, model.time - 10) : min(model.duration, model.time + 10))
        let side = back ? "back" : "fwd"
        seekTotal = (flash == side) ? seekTotal + 10 : 10
        seekTick += 1
        flash = side
        hudTask?.cancel()
        hudTask = Task { try? await Task.sleep(nanoseconds: 700_000_000); if !Task.isCancelled { flash = nil } }
    }

    private func dragChanged(_ v: DragGesture.Value) {
        let w = UIScreen.main.bounds.width
        if dragKind == nil {
            if abs(v.translation.width) > abs(v.translation.height) {
                dragKind = "seek"; dragStartValue = CGFloat(model.time); lastScrubMinute = 0
            } else {
                dragKind = v.startLocation.x < w / 2 ? "brightness" : "volume"
                dragStartValue = dragKind == "brightness" ? UIScreen.main.brightness : CGFloat(SystemVolume.value)
            }
        }
        guard let k = dragKind else { return }
        if k == "seek" {
            let target = min(max(0, Double(dragStartValue) + Double(v.translation.width / w) * 180), max(model.duration, 0))
            seekDelta = Int((target - Double(dragStartValue)).rounded())
            let mk = Int((target - Double(dragStartValue)) / 60); if mk != lastScrubMinute { lastScrubMinute = mk; Haptic.tick() }   // tick each time the shown +/-m:ss crosses a whole minute
            return
        }
        let h = max(UIScreen.main.bounds.height, 1)
        let nv = min(1, max(0, dragStartValue - v.translation.height / (h * 0.6)))
        if k == "brightness" { if origBrightness == nil { origBrightness = dragStartValue }; UIScreen.main.brightness = nv } else { SystemVolume.set(Float(nv)) }
        hud = (k, nv)
        hudTask?.cancel()
    }

    private func dragEnd() {
        if dragKind == "seek", let d = seekDelta {
            model.seek(to: min(max(0, Double(dragStartValue) + Double(d)), max(model.duration, 0)))
            seekDelta = nil
        }
        dragKind = nil
        hudTask?.cancel()
        hudTask = Task { try? await Task.sleep(nanoseconds: 900_000_000); if !Task.isCancelled { hud = nil } }
    }

    @ViewBuilder private var gestureHUD: some View {
        if let h = hud {
            HStack {
                if h.kind == "volume" { Spacer() }
                VStack(spacing: 10) {
                    Image(systemName: h.kind == "brightness" ? "sun.max.fill" : (h.value <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")).foregroundColor(.white)
                    ZStack(alignment: .bottom) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(Color.white).frame(height: 150 * h.value)
                    }.frame(width: 6, height: 150)
                }.padding(.vertical, 14).padding(.horizontal, 12).background(.black.opacity(0.5), in: Capsule())
                if h.kind == "brightness" { Spacer() }
            }.padding(.horizontal, 76).ignoresSafeArea().allowsHitTesting(false).transition(.opacity)
        }
        if let d = seekDelta {
            ZStack {
                Text("\(d >= 0 ? "+" : "-")" + (abs(d) >= 60 ? String(format: "%d:%02d", abs(d) / 60, abs(d) % 60) : "\(abs(d))s")).font(.title2.weight(.heavy)).monospacedDigit().offset(y: -82)
                Text(timeString(max(0, min(model.duration, Double(dragStartValue) + Double(d))))).font(.headline.weight(.semibold)).monospacedDigit().opacity(0.9).offset(y: 74)
            }.foregroundColor(.white).shadow(color: .black.opacity(0.6), radius: 6).allowsHitTesting(false)
        }
        if let f = flash {
            SeekFlash(back: f == "back", total: seekTotal, tick: seekTick).allowsHitTesting(false).transition(.opacity)
        }
    }

    /// Skip intro / recap / credits, and "Next episode" at the end of a series episode (always offered, even with auto-play off).
    @ViewBuilder private var skipOverlay: some View {
        let seg = model.activeSegment
        let rem = model.duration - model.time
        let nextVisible = model.nextEpisode != nil && model.nextCountdown == nil && !model.nextCancelled && model.duration > 300 && ((seg?.kind == "outro") || rem <= 40)
        if !locked, panel == nil {
            VStack { Spacer(); HStack { Spacer()
                if let n = model.nextCountdown {
                    VStack(alignment: .trailing, spacing: 8) {
                        Text("\(app.t("nextEpIn")) \(n)s").font(.subheadline.weight(.semibold)).foregroundColor(.white)
                        HStack(spacing: 10) {
                            Button(app.t("cancel")) { model.nextCancelled = true; model.nextCountdown = nil }
                                .padding(.horizontal, 14).padding(.vertical, 8).background(.ultraThinMaterial, in: Capsule())
                            Button(app.t("playNow")) { model.nextCancelled = true; model.nextCountdown = nil; playNext() }
                                .padding(.horizontal, 14).padding(.vertical, 8).background(Color.white, in: Capsule()).foregroundColor(.black)
                        }.font(.subheadline.weight(.semibold)).foregroundColor(.white)
                    }.padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                } else if nextVisible {
                    Button { model.nextCancelled = true; playNext() } label: {
                        HStack(spacing: 6) { Text(app.t("nextEpisode")); Image(systemName: "forward.end.fill") }
                            .font(.subheadline.weight(.semibold)).foregroundColor(.black).padding(.horizontal, 18).padding(.vertical, 11)
                            .background(Color.white, in: Capsule())
                    }
                } else if let seg, seg.kind != "outro" || model.nextEpisode == nil {
                    Button { model.seek(to: seg.end) } label: {
                        HStack(spacing: 6) { Text(app.t(seg.kind == "intro" ? "skipIntro" : seg.kind == "recap" ? "skipRecap" : "skipOutro")); Image(systemName: "forward.fill") }
                            .font(.subheadline.weight(.semibold)).foregroundColor(.white).padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.5), lineWidth: 1))
                    }
                }
            }.padding(.trailing, 40).padding(.bottom, showControls ? 110 : 60) }
        }
    }

    private func toggleControls() {
        showControls.toggle()
        if showControls { scheduleHide() }
    }

    private func openPanel(_ p: Panel) { panel = p; hideTask?.cancel() }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled, panel == nil, !model.paused { showControls = false }
        }
    }

    /// Hand the current stream to the TV at the current position; the phone player pauses under the casting screen.
    private func startCasting() {
        guard !request.offline, !casting else { return }
        if !model.paused { model.togglePause() }
        if let tv = lan.target {   // Orbo TV: same link, the TV's own player (DTS / TrueHD kept)
            withAnimation { casting = true }
            let t = episodeText.map { titleText + " · " + $0 } ?? titleText
            Task {
                if let err = await lan.play(tv, meta: request.meta, videoID: model.videoID, title: t, url: model.currentURL, position: model.time, duration: model.duration) {
                    lan.target = nil; withAnimation { casting = false }; app.showToast(err)
                    if model.paused { model.togglePause() }
                }
            }
            return
        }
        let subName = model.primary.map { subLabel($0) }
        cast.load(url: model.currentURL, title: titleText, subtitle: episodeText, poster: request.meta.poster, start: model.time,
                  mkv: model.useMPV, sub: model.primary, subName: subName)
        withAnimation { casting = true }
    }

    private func stopCasting() {
        if lan.target != nil {
            Task {
                let p = await lan.stop()
                withAnimation { casting = false }
                if p > 0 { model.seek(to: p) }
                if model.paused { model.togglePause() }
            }
            return
        }
        let p = cast.position
        cast.stop()
        withAnimation { casting = false }
        if p > 0 { model.seek(to: p) }
        if model.paused { model.togglePause() }
    }

    private func playNext() {
        guard let v = model.nextEpisode else { return }
        Task { await model.playEpisode(v, addons: app.addons, profile: app.current) }
    }

    private func loadGuide() async {
        let id = request.meta.imdbID
        let gu = "https://api.tiffara.com/titles/\(id)/parentsGuide"
        var gd = await ResponseCache.shared.get(gu)   // parents guide hardly changes: kept 3 h like other lookups
        if gd == nil, id.hasPrefix("tt"), let n = try? await Net.data(gu, headers: ["Accept": "application/json"], timeout: 10) { await ResponseCache.shared.set(gu, n); gd = n }
        guard id.hasPrefix("tt"), let d = gd,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let cats = o["parentsGuide"] as? [[String: Any]] else { return }
        let names = ["SEXUAL_CONTENT": app.t("gNudity"), "VIOLENCE": app.t("gViolence"), "PROFANITY": app.t("gProfanity"),
                     "ALCOHOL_DRUGS": app.t("gAlcohol"), "FRIGHTENING_INTENSE_SCENES": app.t("gFrightening")]
        let order = ["severe": 0, "moderate": 1, "mild": 2]
        let sev = [("severe", app.t("gSevere")), ("moderate", app.t("gModerate")), ("mild", app.t("gMild"))]
        var out: [(Int, String, String)] = []
        for c in cats {
            guard let key = (c["category"] as? String)?.uppercased(), let name = names[key], let bd = c["severityBreakdowns"] as? [[String: Any]] else { continue }
            let none = bd.first { ($0["severityLevel"] as? String)?.lowercased() == "none" }?["voteCount"] as? Int ?? 0
            let dom = bd.filter { ($0["severityLevel"] as? String)?.lowercased() != "none" }.max { ($0["voteCount"] as? Int ?? 0) < ($1["voteCount"] as? Int ?? 0) }
            guard let lv = (dom?["severityLevel"] as? String)?.lowercased(), (dom?["voteCount"] as? Int ?? 0) > none, let r = order[lv] else { continue }
            out.append((r, name, sev.first { $0.0 == lv }?.1 ?? lv))
        }
        guide = out.sorted { $0.0 < $1.0 }.prefix(5).map { ($0.1, $0.2) }
        if model.ready && !guide.isEmpty && !guideShown { flashGuide() }
    }

    private func flashGuide() {
        guard !guideShown, !guide.isEmpty else { return }
        guideShown = true
        guideStep = 0
        showGuide = true
        Task {
            for i in 1...guide.count {
                try? await Task.sleep(nanoseconds: i == 1 ? 150_000_000 : 450_000_000)
                withAnimation(.easeOut(duration: 0.45)) { guideStep = i }
            }
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            withAnimation(.easeInOut(duration: 0.4)) { showGuide = false }
        }
    }

    private var failureDetail: String {
        let u = model.currentURL
        var l = ["\(u.host ?? "?") · .\(u.pathExtension.isEmpty ? "?" : u.pathExtension)"]
        if let s = model.sources.first(where: { $0.url == u }) ?? request.chosen { l.append("\(s.addon) · \(s.name)") }
        l += model.errors.suffix(4)
        return l.joined(separator: "\n")
    }

    private func timeString(_ s: Double) -> String {
        guard s.isFinite, s >= 0 else { return "00:00" }
        let t = Int(s); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
    }

    /// Unknown (addon-supplied) first, then the main / second language, then the rest; "only preferred" hides the rest.
    private var orderedSubs: [SubItem] {
        let pr = app.current
        let pref = pr?.subPriority ?? []
        func rank(_ s: SubItem) -> Int {
            if PlayerModel.isUnknown(s) { return pref.firstIndex(of: "unknown") ?? -1 }
            return pref.firstIndex { Langs.matches(s.lang, $0) } ?? 99
        }
        var list = model.subs.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map { $0.element }
        if pr?.onlyPreferredSubs == true, !pref.isEmpty { list = list.filter { rank($0) < 99 } }
        return list
    }

    private var orderedGroups: [(String, [SubItem])] {
        var names: [String] = []
        var map: [String: [SubItem]] = [:]
        for s in orderedSubs { let n = langName(s); if map[n] == nil { names.append(n) }; map[n, default: []].append(s) }
        return names.map { ($0, map[$0] ?? []) }
    }

    private func subLabel(_ s: SubItem) -> String { "\(langName(s)) · \(s.addon)" }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var lock: UIInterfaceOrientationMask = .allButUpsideDown
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { AppDelegate.lock }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CastBridge.setup()
        return true
    }

    /// App-icon shortcuts arrive through the scene delegate (APP_SPEC 17.2).
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = OrboSceneDelegate.self
        return c
    }

    /// iOS woke Orbo because background downloads finished: let the download session deliver its events, then tell iOS we're done.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == DownloadManager.sessionID else { completionHandler(); return }
        Task { @MainActor in DownloadManager.backgroundDone = completionHandler; _ = DownloadManager.shared }
    }
}

/// Container sniffing from the first bytes (Range request).
enum ContainerSniff {
    static func kind(_ url: URL, headers: [String: String]?) async -> String {
        var r = URLRequest(url: url)
        r.timeoutInterval = 6
        r.setValue("bytes=0-31", forHTTPHeaderField: "Range")
        for (k, v) in headers ?? [:] { r.setValue(v, forHTTPHeaderField: k) }
        guard let (d, _) = try? await URLSession.shared.data(for: r), d.count >= 4 else { return "unknown" }
        let b = [UInt8](d.prefix(32))
        if b.count >= 4, b[0] == 0x1A, b[1] == 0x45, b[2] == 0xDF, b[3] == 0xA3 { return "mkv" }
        if b.count >= 12, Array(b[4..<8]) == Array("ftyp".utf8) { return "mp4" }
        if b.count >= 7, String(decoding: b.prefix(7), as: UTF8.self) == "#EXTM3U" { return "hls" }
        if b.count >= 4, Array(b[0..<4]) == Array("RIFF".utf8) { return "avi" }
        return "unknown"
    }
}

enum Orient {
    static func set(_ mask: UIInterfaceOrientationMask) {
        AppDelegate.lock = mask == .landscape ? .landscape : (mask == .all ? .all : .allButUpsideDown)
        UIViewController.attemptRotationToDeviceOrientation()
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}

struct AudioTrack: Identifiable { let id: String; let title: String; var selected: Bool; var lang: String = "" }


/// YouTube-style double-tap seek indicator: "+10 ›" at the edge, chevrons run from the centre outwards.
struct SeekFlash: View {
    let back: Bool
    let total: Int
    let tick: Int
    @State private var go = false

    var body: some View {
        let chevron = Image(systemName: back ? "chevron.left" : "chevron.right").font(.title2.weight(.bold))
            .offset(x: go ? (back ? -34 : 34) : 0)
            .opacity(go ? 0 : 1)
            .animation(.easeOut(duration: 0.45), value: go)
        let label = Text("\(back ? "-" : "+")\(total)").font(.title2.weight(.heavy)).monospacedDigit()
        HStack(spacing: 8) {
            if back { chevron; label } else { label; chevron }
        }
        .foregroundColor(.white).shadow(color: .black.opacity(0.5), radius: 4)
        .padding(.horizontal, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: back ? .leading : .trailing)
        .onAppear { replay() }
        .onChange(of: tick) { _ in replay() }
    }

    private func replay() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { go = false }
        DispatchQueue.main.async { go = true }
    }
}
