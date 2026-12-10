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
            if self.ready { self.time = t.seconds }
            if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            if self.ready && self.time - self.lastSave > 20 { self.lastSave = self.time; self.onProgress?(self.time, self.duration) }
        }
        load(request.url, seek: request.start)
    }

    func load(_ url: URL, seek: Double) {
        tried.insert(url)
        currentURL = url
        failed = false; ready = false
        pendingSeek = seek
        let item = AVPlayerItem(url: url)
        item.allowedAudioSpatializationFormats = .monoStereoAndMultichannel
        statusSub = item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] s in
            guard let self else { return }
            if s == .failed { self.handleFailure() }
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
            if !Task.isCancelled { self?.handleFailure(onlyIfNotReady: true) }
        }
    }

    private func handleFailure(onlyIfNotReady: Bool = false) {
        if onlyIfNotReady && ready { return }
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

    init(request: PlayRequest) {
        self.request = request
        _model = StateObject(wrappedValue: PlayerModel(request: request))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: model.player).ignoresSafeArea()
            VStack(spacing: 4) {
                Spacer()
                if let s = model.text(model.secondaryCues) { cueText(s, size: 16, color: .yellow) }
                if let p = model.text(model.primaryCues) { cueText(p, size: 20, color: .white) }
            }
            .padding(.bottom, 70).padding(.horizontal, 30).allowsHitTesting(false)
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
                        Menu(app.t("primarySub")) { subMenu(selected: model.primary) { s in model.userPickedSub = true; Task { await model.choose(primary: s, secondary: model.secondary) } } }
                        Menu(app.t("secondarySub")) { subMenu(selected: model.secondary) { s in model.userPickedSub = true; Task { await model.choose(primary: model.primary, secondary: s) } } }
                    } label: { Image(systemName: "captions.bubble.fill").font(.title2).foregroundColor(.white.opacity(0.85)) }
                }.padding()
                if model.failed {
                    VStack(spacing: 8) {
                        Text(app.t("playerFailed")).foregroundColor(.white)
                    }.padding().background(.black.opacity(0.7)).cornerRadius(10)
                }
                Spacer()
            }
        }
        .statusBarHidden(true)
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

    @ViewBuilder
    private func subMenu(selected: SubItem?, pick: @escaping (SubItem?) -> Void) -> some View {
        Button(app.t("none")) { pick(nil) }
        ForEach(model.subs.prefix(60)) { s in
            Button("\(Langs.all.first { Langs.matches(s.lang, $0.code) }?.name ?? s.lang) · \(s.addon)") { pick(s) }
        }
    }
}
