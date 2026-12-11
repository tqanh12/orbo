import SwiftUI
import AVKit
import Combine

struct Cue { var start: Double; var end: Double; var text: String }

enum SubtitleParser {
    static func parse(_ raw: String) -> [Cue] {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var cues: [Cue] = []
        for block in text.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[i].components(separatedBy: "-->")
            guard parts.count == 2, let s = time(parts[0]), let e = time(parts[1]) else { continue }
            var body = lines[(i + 1)...].joined(separator: "\n")
            body = body.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            body = body.replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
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

    static func load(_ url: String) async -> [Cue] {
        guard let d = try? await Net.data(url, timeout: 20) else { return [] }
        let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
        return parse(s)
    }
}

@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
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
    @Published var subOffset = 0.0
    @Published var useMPV = false
    @Published var paused = false
    @Published var errors: [String] = []
    private func headers(for url: URL) -> [String: String]? {
        (sources.first { $0.url == url } ?? (request.chosen?.url == url ? request.chosen : nil))?.headers
    }
    private func note(_ e: String) { errors.append(e) }
    let mpv = MPVHostView()
    private var mpvTried: Set<URL> = []
    var userPickedSub = false
    @Published var currentURL: URL
    private var statusSub: AnyCancellable?
    private var obs: Any?
    private var lastSave = 0.0
    private var tried: Set<URL> = []
    private var startWatch: Task<Void, Never>?
    private var pendingSeek = 0.0
    private var ready = false
    var fallback: Bool
    var onProgress: ((Double, Double) -> Void)?

    init(request: PlayRequest) {
        self.request = request
        sources = request.streams
        fallback = request.fallback
        currentURL = request.url
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.preventsDisplaySleepDuringVideoPlayback = true
        obs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            guard let self else { return }
            guard !self.useMPV else { return }
            if self.ready { self.time = t.seconds }
            if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            self.tick()
        }
        mpv.onTime = { [weak self] t in guard let self, self.useMPV else { return }; self.time = t; self.tick() }
        mpv.onDuration = { [weak self] d in self?.duration = d }
        mpv.onStarted = { [weak self] in guard let self, self.useMPV else { return }; self.ready = true; self.startWatch?.cancel() }
        mpv.onFailed = { [weak self] m in guard let self, self.useMPV else { return }; self.note("mpv: \(m)"); self.handleFailure() }
        mpv.onPause = { [weak self] p in self?.paused = p }
        load(request.url, seek: request.start)
    }

    private func tick() {
        if ready && time - lastSave > 20 { lastSave = time; onProgress?(time, duration) }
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

    func togglePause() {
        if useMPV { mpv.setPaused(!paused) } else if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    func seek(to s: Double) {
        if useMPV { mpv.seek(to: s) } else { player.seek(to: CMTime(seconds: s, preferredTimescale: 600)) }
        time = s
    }

    private func loadMPV(_ url: URL, seek: Double) {
        mpvTried.insert(url)
        statusSub = nil
        player.pause(); player.replaceCurrentItem(with: nil)
        useMPV = true; ready = false; failed = false
        mpv.load(url, start: seek, headers: headers(for: url))
        startWatch?.cancel()
        startWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            if !Task.isCancelled, let me = self, !me.ready { me.note("timeout: no data / not started"); me.handleFailure(onlyIfNotReady: true) }
        }
    }

    func load(_ url: URL, seek: Double) {
        tried.insert(url)
        if needsMPV(url) { loadMPV(url, seek: seek); return }
        if useMPV { mpv.setPaused(true); useMPV = false }
        currentURL = url
        failed = false; ready = false
        pendingSeek = seek
        let asset: AVURLAsset
        if let h = headers(for: url), !h.isEmpty { asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": h]) } else { asset = AVURLAsset(url: url) }
        let item = AVPlayerItem(asset: asset)
        item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        statusSub = item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] s in
            guard let self else { return }
            if s == .failed {
                let code = item.errorLog()?.events.last.map { " HTTP \($0.errorStatusCode)" } ?? ""
                self.note("AVPlayer: \(item.error?.localizedDescription ?? "?")\(code)")
                self.handleFailure()
            }
            if s == .readyToPlay {
                self.ready = true
                self.startWatch?.cancel()
                let d = item.duration.seconds
                if d.isFinite { self.duration = d }
                if self.pendingSeek > 5 { self.player.seek(to: CMTime(seconds: self.pendingSeek, preferredTimescale: 600)) }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        startWatch?.cancel()
        startWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if !Task.isCancelled, let me = self, !me.ready { me.note("timeout: no data / not started"); me.handleFailure(onlyIfNotReady: true) }
        }
    }

    private func handleFailure(onlyIfNotReady: Bool = false) {
        if onlyIfNotReady && ready { return }
        // AVPlayer could not play it -> try mpv at the same position before moving to another source
        if !useMPV, !mpvTried.contains(currentURL) { loadMPV(currentURL, seek: max(time, pendingSeek)); return }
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

    func stop() {
        onProgress?(time, duration)
        startWatch?.cancel()
        player.pause()
        mpv.stop()
        if let o = obs { player.removeTimeObserver(o); obs = nil }
    }

    func loadSubs(addons: [Addon], profile: Profile?, extra: [String: String] = [:]) async {
        let net = request.offline ? [] : await AddonClient.subtitles(addons, type: request.meta.type, id: request.videoID, extra: extra)
        let all = request.extraSubs + net
        subs = all
        guard let p = profile else { return }
        func best(_ code: String?) -> SubItem? {
            guard let c = code else { return nil }
            return all.first { Langs.matches($0.lang, c) }
        }
        var first = best(p.primarySub)
        if first == nil { for c in p.preferredSubs { if let s = best(c) { first = s; break } } }
        await choose(primary: first, secondary: best(p.secondarySub).flatMap { $0 == first ? nil : $0 })
    }

    func choose(primary p: SubItem?, secondary s: SubItem?) async {
        primary = p; secondary = s
        primaryCues = p == nil ? [] : await SubtitleParser.load(p!.url)
        secondaryCues = s == nil ? [] : await SubtitleParser.load(s!.url)
    }

    func text(_ cues: [Cue]) -> String? {
        let t = time - subOffset
        return cues.first { $0.start <= t && t <= $0.end }?.text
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

struct PlayerScreen: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let request: PlayRequest
    @StateObject private var model: PlayerModel
    @State private var showSync = false
    @State private var showMPVControls = true

    init(request: PlayRequest) {
        self.request = request
        _model = StateObject(wrappedValue: PlayerModel(request: request))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.useMPV {
                MPVRepresentable(host: model.mpv).ignoresSafeArea()
                    .onTapGesture { showMPVControls.toggle() }
            } else {
                VideoPlayer(player: model.player).ignoresSafeArea()
            }
            VStack(spacing: 4) {
                Spacer()
                if let s = model.text(model.secondaryCues) { cueText(s, size: 16, color: .yellow) }
                if let p = model.text(model.primaryCues) { cueText(p, size: 20, color: .white) }
            }
            .padding(.bottom, 70).padding(.horizontal, 30).allowsHitTesting(false)
            if model.useMPV && showMPVControls {
                VStack {
                    Spacer()
                    VStack(spacing: 6) {
                        Slider(value: Binding(get: { model.time }, set: { model.seek(to: $0) }), in: 0...max(model.duration, 1))
                        HStack(spacing: 28) {
                            Text(timeString(model.time)).font(.caption.monospacedDigit())
                            Spacer()
                            Button { model.seek(to: max(0, model.time - 10)) } label: { Image(systemName: "gobackward.10") }
                            Button { model.togglePause() } label: { Image(systemName: model.paused ? "play.fill" : "pause.fill").font(.title2) }
                            Button { model.seek(to: min(model.duration, model.time + 10)) } label: { Image(systemName: "goforward.10") }
                            Spacer()
                            Text(timeString(model.duration)).font(.caption.monospacedDigit())
                        }
                    }
                    .foregroundColor(.white).tint(.white).padding(.horizontal, 24).padding(.bottom, 30).padding(.top, 10)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                }
            }
            if showSync {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        ForEach([-0.5, -0.1], id: \.self) { d in syncButton(d) }
                        Text(String(format: "%+.1fs", model.subOffset)).font(.footnote.monospacedDigit()).foregroundColor(.white).frame(minWidth: 52)
                        ForEach([0.1, 0.5], id: \.self) { d in syncButton(d) }
                        Button(app.t("reset")) { model.subOffset = 0 }.font(.footnote).foregroundColor(.yellow)
                    }
                    .padding(10).background(.black.opacity(0.65)).cornerRadius(12).padding(.bottom, 120)
                }
            }
            VStack {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title).foregroundColor(.white.opacity(0.85)) }
                    Spacer()
                    if model.sources.count > 1 {
                        Menu {
                            ForEach(model.sources.filter { $0.playable }.prefix(40)) { src in
                                Button {
                                    model.switchTo(src)
                                } label: {
                                    let l = src.info.label
                                    Text("\(src.url == model.currentURL ? "✓ " : "")\(src.addon) · \(l.isEmpty ? src.name : l)")
                                }
                            }
                        } label: { Image(systemName: "rectangle.stack.badge.play").font(.title2).foregroundColor(.white.opacity(0.85)) }
                    }
                    Button { showSync.toggle() } label: { Image(systemName: "clock.arrow.2.circlepath").font(.title2).foregroundColor(.white.opacity(0.85)) }
                    Menu {
                        Button(app.t("none")) { model.userPickedSub = true; Task { await model.choose(primary: nil, secondary: model.secondary) } }
                        ForEach(orderedSubs) { sub in
                            Button { model.userPickedSub = true; Task { await model.choose(primary: sub, secondary: model.secondary) } } label: {
                                Text("\(model.primary == sub ? "✓ " : "")\(subLabel(sub))")
                            }
                        }
                        Menu(app.t("secondSub")) {
                            Button(app.t("none")) { model.userPickedSub = true; Task { await model.choose(primary: model.primary, secondary: nil) } }
                            ForEach(orderedSubs) { sub in
                                Button { model.userPickedSub = true; Task { await model.choose(primary: model.primary, secondary: sub) } } label: {
                                    Text("\(model.secondary == sub ? "✓ " : "")\(subLabel(sub))")
                                }
                            }
                        }
                    } label: { Image(systemName: "captions.bubble.fill").font(.title2).foregroundColor(.white.opacity(0.85)) }
                }.padding()
                if model.failed {
                    VStack(spacing: 8) {
                        Text(app.t("playerFailed")).foregroundColor(.white)
                        Text(failureDetail).font(.caption2).foregroundColor(.white.opacity(0.75)).multilineTextAlignment(.leading).textSelection(.enabled)
                    }.padding().background(.black.opacity(0.7)).cornerRadius(10)
                }
                Spacer()
            }
        }
        .statusBarHidden(true)
        .onAppear { Orient.set(.landscape) }
        .onDisappear { Orient.set(.portrait) }
        .task {
            model.subOffset = app.current?.subOffsets[request.videoID] ?? 0
            await model.loadSubs(addons: app.addons, profile: app.current)
            await model.matchRelease(addons: app.addons, profile: app.current)
        }
        .onChange(of: model.subOffset) { v in
            let vid = request.videoID
            app.mutateCurrent { if v == 0 { $0.subOffsets.removeValue(forKey: vid) } else { $0.subOffsets[vid] = v } }
        }
        .onAppear {
            let meta = request.meta, vid = request.videoID
            model.onProgress = { pos, dur in
                app.record(meta: meta, videoID: vid, position: pos, duration: dur)
                app.rememberLink(vid, model.currentURL)
            }
        }
        .task {
            if model.sources.isEmpty {
                let prefs = app.current?.stream ?? StreamPrefs()
                let list = app.addons.filter { prefs.allowedAddons.isEmpty || prefs.allowedAddons.contains($0.id) }
                let all = await AddonClient.collectStreams(list, type: request.meta.type, id: request.videoID, wait: 6)
                model.sources = StreamPicker.order(all, StreamPrefs())
                model.fallback = prefs.fallback
            }
        }
        .onDisappear {
            model.stop()
            Task { await app.flushHistory() }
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
        guard s.isFinite, s >= 0 else { return "0:00" }
        let t = Int(s); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    private func syncButton(_ d: Double) -> some View {
        Button { model.subOffset = ((model.subOffset + d) * 10).rounded() / 10 } label: {
            Text(String(format: "%+.1f", d)).font(.footnote.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.white.opacity(0.2)).foregroundColor(.white).cornerRadius(8)
        }
    }

    private func cueText(_ s: String, size: CGFloat, color: Color) -> some View {
        Text(s).font(.system(size: size, weight: .semibold)).foregroundColor(color).multilineTextAlignment(.center)
            .shadow(color: .black, radius: 2).padding(.horizontal, 8).padding(.vertical, 2).background(Color.black.opacity(0.35)).cornerRadius(4)
    }

    /// Preferred languages (main, second, then the profile's list) first; with "only preferred" the rest is hidden.
    private var orderedSubs: [SubItem] {
        let p = app.current
        let pref = [p?.primarySub, p?.secondarySub].compactMap { $0 } + (p?.preferredSubs ?? [])
        func rank(_ s: SubItem) -> Int { pref.firstIndex { Langs.matches(s.lang, $0) } ?? 99 }
        var list = model.subs.sorted { (rank($0), $0.lang) < (rank($1), $1.lang) }
        if p?.onlyPreferredSubs == true { list = list.filter { rank($0) < 99 } }
        return Array(list.prefix(80))
    }

    private func subLabel(_ s: SubItem) -> String {
        "\(Langs.all.first { Langs.matches(s.lang, $0.code) }?.name ?? s.lang) · \(s.addon)"
    }

    @ViewBuilder
    private func subMenu(selected: SubItem?, pick: @escaping (SubItem?) -> Void) -> some View {
        Button(app.t("none")) { pick(nil) }
        ForEach(model.subs.prefix(60)) { s in
            Button("\(Langs.all.first { Langs.matches(s.lang, $0.code) }?.name ?? s.lang) · \(s.addon)") { pick(s) }
        }
    }
}

enum Orient {
    static func set(_ mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0 is UIWindowScene }) as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
