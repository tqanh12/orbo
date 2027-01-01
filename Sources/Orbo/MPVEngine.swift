import SwiftUI
import AVFoundation
import UIKit
import Libmpv

// Fallback engine for what AVPlayer can't play (MKV, AV1, DTS ...). Adapted from the MPVKit iOS demo (Metal/MoltenVK).
// Subtitles are NOT rendered by mpv: Orbo draws its own overlay (dual language + sync offset).

final class MPVMetalLayer: CAMetalLayer {
    // MoltenVK sets drawableSize to 1x1 to force presentation; ignore that to avoid flicker.
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if Int(newValue.width) > 1 && Int(newValue.height) > 1 { super.drawableSize = newValue } }
    }
    #if !os(tvOS)
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue } }   // sync would deadlock with the vo thread
        }
    }
    #endif
}

/// "Stereo downmix" is a phone setting synced with the profile; Apple TV has no switch for it and always keeps multichannel (APP_SPEC 6.13).
private var mpvDownmixStereo: Bool {
    #if os(tvOS)
    return false
    #else
    return UserDefaults.standard.bool(forKey: "downmixStereo")
    #endif
}

final class MPVHostView: UIView {
    let metalLayer = MPVMetalLayer()
    fileprivate var mpv: OpaquePointer?
    private let queue = DispatchQueue(label: "orbo.mpv", qos: .userInitiated)

    var onTime: ((Double) -> Void)?
    var onDuration: ((Double) -> Void)?
    var onStarted: (() -> Void)?
    var onFailed: ((String) -> Void)?
    var onPause: ((Bool) -> Void)?
    var onSubText: ((String) -> Void)?
    var onSecondaryText: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.masksToBounds = true
        metalLayer.contentsGravity = .resize
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        #if !os(tvOS)
        metalLayer.wantsExtendedDynamicRangeContent = true
        #endif
        metalLayer.anchorPoint = CGPoint(x: 0, y: 0)
        metalLayer.position = .zero
        layer.addSublayer(metalLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var lastDrawable = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        // Same as Nuvio's player: explicit bounds + drawableSize (mpv's moltenvk context polls drawableSize to size its swapchain).
        let scale = window?.screen.nativeScale ?? UIScreen.main.nativeScale
        guard bounds.width > 1, bounds.height > 1 else { return }
        let ds = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        CATransaction.begin(); CATransaction.setDisableActions(true)
        metalLayer.contentsScale = scale
        metalLayer.position = .zero
        metalLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        if ds != lastDrawable { metalLayer.drawableSize = ds; lastDrawable = ds }
        CATransaction.commit()
        startIfReady()
    }

    private func setup() {
        guard mpv == nil, let h = mpv_create() else { return }
        mpv = h
        mpv_request_log_messages(h, "no")
        var layerPointer = Int64(Int(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
        mpv_set_option(h, "wid", MPV_FORMAT_INT64, &layerPointer)
        mpv_set_option_string(h, "stop-screensaver", "no")   // Orbo decides (PlayerModel.setAwake): mpv must not keep the screen on while paused
        mpv_set_option_string(h, "vo", "gpu-next")
        mpv_set_option_string(h, "gpu-api", "vulkan")
        mpv_set_option_string(h, "gpu-context", "moltenvk")
        mpv_set_option_string(h, "hwdec", "videotoolbox")
        mpv_set_option_string(h, "hwdec-software-fallback", "300")
        mpv_set_option_string(h, "ao", "audiounit")
        // Settings > Player "Stereo downmix" (APP_SPEC 6.13): 5.1 / 7.1 tracks mixed down to stereo, volume kept even (no clipping) – for phone speakers, headphones, TV soundbars without surround
        let downmix = mpvDownmixStereo
        mpv_set_option_string(h, "audio-channels", downmix ? "stereo" : "auto")
        if downmix { mpv_set_option_string(h, "audio-normalize-downmix", "yes") }
        mpv_set_option_string(h, "audio-fallback-to-null", "yes")
        mpv_set_option_string(h, "vulkan-swap-mode", "fifo")
        mpv_set_option_string(h, "vulkan-queue-count", "1")
        mpv_set_option_string(h, "vulkan-async-compute", "no")
        mpv_set_option_string(h, "vulkan-async-transfer", "no")
        mpv_set_option_string(h, "target-colorspace-hint", "yes")
        mpv_set_option_string(h, "tone-mapping", "auto")
        #if os(tvOS)
        mpv_set_option_string(h, "hdr-compute-peak", "no")   // the peak search on every frame is what kept the first picture waiting on the Apple TV
        #else
        mpv_set_option_string(h, "hdr-compute-peak", "yes")
        #endif
        mpv_set_option_string(h, "video-rotate", "no")
        mpv_set_option_string(h, "sid", "no")          // subtitles drawn by Orbo
        mpv_set_option_string(h, "sub-visibility", "no")   // embedded tracks are read through sub-text and drawn by Orbo too
        mpv_set_option_string(h, "sub-auto", "no")
        mpv_set_option_string(h, "keep-open", "yes")
        mpv_set_option_string(h, "speed", String(speed))
        mpv_set_option_string(h, "network-timeout", "20")
        mpv_set_option_string(h, "demuxer-lavf-probesize", "2000000")
        mpv_set_option_string(h, "demuxer-lavf-analyzeduration", "1")
        for (k, v) in MPVCache.options() { mpv_set_option_string(h, k, v) }
        mpv_initialize(h)
        mpv_observe_property(h, 1, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(h, 2, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(h, 3, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(h, 4, "sub-text", MPV_FORMAT_STRING)
        mpv_observe_property(h, 5, "secondary-sub-text", MPV_FORMAT_STRING)
        mpv_set_wakeup_callback(h, { ctx in
            let me = Unmanaged<MPVHostView>.fromOpaque(ctx!).takeUnretainedValue()
            me.readEvents()
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    private var pending: (url: URL, start: Double, headers: [String: String]?, paused: Bool)?

    /// mpv's Vulkan/Metal output needs a laid-out layer: starting it on a 0x0 layer gives audio but no picture.
    func load(_ url: URL, start: Double, headers: [String: String]? = nil, paused: Bool = false) {
        pending = (url, start, headers, paused)
        startIfReady()
    }

    private var stopped = false
    private func startIfReady() {
        guard !stopped, let p = pending, window != nil, bounds.width > 1, bounds.height > 1 else { return }
        pending = nil
        layoutIfNeeded()
        reallyLoad(p.url, start: p.start, headers: p.headers, paused: p.paused)
    }

    override func didMoveToWindow() { super.didMoveToWindow(); startIfReady() }

    private func reallyLoad(_ url: URL, start: Double, headers: [String: String]?, paused: Bool) {
        setup()
        guard let h = mpv else { return }
        mpv_set_property_string(h, "http-header-fields", (headers ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: ","))
        mpv_set_property_string(h, "start", start > 1 ? String(Int(start)) : "0")
        mpv_set_property_string(h, "pause", paused ? "yes" : "no")
        #if os(tvOS)
        applySubStyle()
        applyAudioOutput()
        #endif
        run(["loadfile", url.absoluteString, "replace"])
    }

    #if os(tvOS)
    /// Sends 5.1 / 7.1 to the receiver instead of a stereo downmix: the Apple TV reports how many channels the HDMI sink takes
    /// (Settings > Video and Audio > Audio Format on the Apple TV decides what it accepts).
    func applyAudioOutput() {
        guard let h = mpv else { return }
        let n = AVAudioSession.sharedInstance().outputNumberOfChannels   // what the HDMI route really takes now (the preferred count is only a request)
        mpv_set_property_string(h, "audio-channels", mpvDownmixStereo ? "stereo" : (n >= 8 ? "7.1" : (n >= 6 ? "5.1" : "stereo")))
        #if os(tvOS)
        // open the audio unit at the output's own rate with a deeper buffer: the HDMI output re-negotiated at the start of a film crackled until the volume was touched
        // HDMI runs at 48 kHz and a Dolby re-encode needs it: never open the unit at 44.1 kHz because the route had not settled yet
        let sr = Int(AVAudioSession.sharedInstance().sampleRate)
        mpv_set_property_string(h, "audio-samplerate", String(sr == 96000 || sr == 192000 ? sr : 48000))
        mpv_set_property_string(h, "audio-buffer", "0.6")
        #endif
    }
    /// (frame rate, gamma) of the playing video, once mpv knows them.
    func videoInfo() -> (Double, String)? {
        guard let h = mpv else { return nil }
        func get(_ n: String) -> String? { guard let c = mpv_get_property_string(h, n) else { return nil }; defer { mpv_free(c) }; return String(cString: c) }
        guard let f = get("container-fps"), let fps = Double(f) else { return nil }
        return (fps, get("video-params/gamma") ?? "")
    }

    /// tvOS lets mpv draw subtitles, so the look chosen in Settings > Subtitles (same keys as iOS SubStyle) is handed to mpv here.
    func applySubStyle() {
        guard let h = mpv else { return }
        let d = UserDefaults.standard
        func set(_ k: String, _ v: String) { mpv_set_property_string(h, k, v) }
        func argb(_ key: String, _ def: String, _ op: Double) -> String {
            let c = (d.string(forKey: key) ?? def).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            return "#" + String(format: "%02X", Int(max(0, min(1, op)) * 255)) + (c.count == 6 ? c : def)
        }
        let size = d.object(forKey: "subSize") as? Double ?? 20
        let textOp = d.object(forKey: "sub_textOp") as? Double ?? 1
        let bgOp = d.object(forKey: "sub_bgOp") as? Double ?? 0
        let pos = d.object(forKey: "subPos") as? Double ?? 0.05
        set("sub-font-size", String(Int(size * 1.4)))     // 20 -> 28 (3.9 % of the screen height, like Android TV's 20 sp; 2.75 was far too big on a TV)
        set("sub-color", argb("sub_color", "FFFFFF", textOp))
        set("sub-bold", d.bool(forKey: "sub_bold") ? "yes" : "no")
        let outline = d.object(forKey: "sub_outline") as? Bool ?? true
        let shadow = d.object(forKey: "sub_shadow") as? Bool ?? true
        set("sub-border-size", outline ? "3" : "0")
        set("sub-shadow-offset", shadow ? "2" : "0")
        if bgOp > 0 { set("sub-border-style", "background-box"); set("sub-back-color", argb("sub_bg", "000000", bgOp)) }
        else { set("sub-border-style", "outline-and-shadow") }
        set("sub-pos", String(Int(max(0, min(100, 100 - pos * 100)))))
        switch d.string(forKey: "sub_font") ?? "default" {
        case "rounded": set("sub-font", "SF Pro Rounded")
        case "serif": set("sub-font", "Times New Roman")
        case "mono": set("sub-font", "Menlo")
        default: set("sub-font", "Helvetica")
        }
    }
    #endif

    func audioTracks() -> [AudioTrack] {
        guard let h = mpv else { return [] }
        func prop(_ n: String) -> String? { guard let c = mpv_get_property_string(h, n) else { return nil }; defer { mpv_free(c) }; return String(cString: c) }
        let n = Int(prop("track-list/count") ?? "0") ?? 0
        var out: [AudioTrack] = []
        for i in 0..<n where prop("track-list/\(i)/type") == "audio" {
            let id = prop("track-list/\(i)/id") ?? "\(i)"
            let parts = [prop("track-list/\(i)/lang")?.uppercased(), prop("track-list/\(i)/title"), prop("track-list/\(i)/codec")].compactMap { $0 }.filter { !$0.isEmpty }
            out.append(AudioTrack(id: id, title: parts.isEmpty ? "Track \(id)" : parts.joined(separator: " · "), selected: prop("track-list/\(i)/selected") == "yes", lang: prop("track-list/\(i)/lang") ?? ""))
        }
        return out
    }
    struct SubTrack { let id: String; let lang: String; let title: String; let codec: String; let forced: Bool
        var bitmap: Bool { ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "dvb_teletext", "xsub"].contains(codec) }
        var ass: Bool { ["ass", "ssa"].contains(codec) } }
    func subTracks() -> [SubTrack] {
        guard let h = mpv else { return [] }
        func prop(_ n: String) -> String? { guard let c = mpv_get_property_string(h, n) else { return nil }; defer { mpv_free(c) }; return String(cString: c) }
        let n = Int(prop("track-list/count") ?? "0") ?? 0
        var out: [SubTrack] = []
        for i in 0..<n where prop("track-list/\(i)/type") == "sub" && prop("track-list/\(i)/external") != "yes" {
            let id = prop("track-list/\(i)/id") ?? "\(i)"
            out.append(SubTrack(id: id, lang: prop("track-list/\(i)/lang") ?? "", title: prop("track-list/\(i)/title") ?? "", codec: prop("track-list/\(i)/codec") ?? "", forced: prop("track-list/\(i)/forced") == "yes"))
        }
        return out
    }
    /// Text tracks are read through sub-text and drawn by Orbo; picture tracks (PGS/VobSub) can't be, so mpv draws them itself.
    func setSub(_ id: String?, bitmap: Bool = false) {
        guard let h = mpv else { return }
        mpv_set_property_string(h, "sub-visibility", bitmap ? "yes" : "no")
        mpv_set_property_string(h, "sid", id ?? "no")
    }
    func setSubVisibility(_ v: Bool) { if let h = mpv { mpv_set_property_string(h, "sub-visibility", v ? "yes" : "no") } }
    /// Adds an external subtitle file without selecting it (second line of a bilingual pair) and reports the id mpv gave it.
    func addSubQuiet(_ url: String, _ done: @escaping (String?) -> Void) {
        run(["sub-add", url, "auto"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in done(self?.externalSubID(url)) }
    }
    private func externalSubID(_ url: String) -> String? {
        guard let h = mpv else { return nil }
        func prop(_ n: String) -> String? { guard let c = mpv_get_property_string(h, n) else { return nil }; defer { mpv_free(c) }; return String(cString: c) }
        let n = Int(prop("track-list/count") ?? "0") ?? 0
        var last: String?
        for i in 0..<n where prop("track-list/\(i)/type") == "sub" && prop("track-list/\(i)/external") == "yes" {
            last = prop("track-list/\(i)/id")
            if prop("track-list/\(i)/external-filename") == url { return last }
        }
        return last
    }
    func setSecondarySub(_ id: String?) {
        guard let h = mpv else { return }
        mpv_set_property_string(h, "secondary-sub-visibility", "no")
        mpv_set_property_string(h, "secondary-sid", id ?? "no")
    }
    /// Loads an external subtitle file and shows it (tvOS lets mpv draw subtitles itself).
    func addSub(_ url: String) { run(["sub-add", url, "select"]); applySubStyleIfTV(); if let h = mpv { mpv_set_property_string(h, "sub-visibility", "yes") } }
    private func applySubStyleIfTV() {
        #if os(tvOS)
        applySubStyle()
        #endif
    }
    func setSubDelay(_ d: Double) { if let h = mpv { mpv_set_property_string(h, "sub-delay", String(d)) } }
    func setAudio(_ id: String) { if let h = mpv { mpv_set_property_string(h, "aid", id) } }

    /// Playback speed (0.25–4); mpv keeps it across loadfile, and setup() applies it when the handle is created later.
    private var speed = 1.0
    func setSpeed(_ s: Double) { speed = s; if let h = mpv { mpv_set_property_string(h, "speed", String(s)) } }
    func setVolume(_ v: Double) { if let h = mpv { mpv_set_property_string(h, "volume", String(Int(v * 100))) } }
    func setFill(_ f: Bool) { if let h = mpv { mpv_set_property_string(h, "panscan", f ? "1.0" : "0.0") } }
    /// No GPU work is allowed in the background: the Vulkan/Metal output dies there and the stream had to be opened again.
    /// The video track is switched off while away and back on when the app returns (position, buffer and audio kept).
    private var savedVid: String?
    func videoOff() {
        guard let h = mpv, savedVid == nil else { return }
        let cur = mpv_get_property_string(h, "vid").map { s -> String in defer { mpv_free(s) }; return String(cString: s) } ?? "auto"
        savedVid = (cur == "no" || cur.isEmpty) ? "auto" : cur
        mpv_set_property_string(h, "vid", "no")
    }
    func videoOn() {
        guard let h = mpv, let v = savedVid else { return }
        savedVid = nil
        mpv_set_property_string(h, "vid", v)
    }
    func setPaused(_ p: Bool) { if let h = mpv { mpv_set_property_string(h, "pause", p ? "yes" : "no") } }
    func seek(to s: Double) { run(["seek", String(s), "absolute"]) }

    func stop() {
        stopped = true; pending = nil   // a load still waiting for the layout must never start after the player was closed
        guard let h = mpv else { return }
        mpv_set_wakeup_callback(h, nil, nil)
        mpv = nil
        queue.async { mpv_terminate_destroy(h) }
    }

    private func run(_ args: [String]) {
        guard let h = mpv else { return }
        var c: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
        mpv_command(h, &c)
        for p in c where p != nil { free(UnsafeMutablePointer(mutating: p!)) }
    }

    fileprivate func readEvents() {
        queue.async { [weak self] in
            while let self, let h = self.mpv {
                guard let ev = mpv_wait_event(h, 0), ev.pointee.event_id != MPV_EVENT_NONE else { break }
                switch ev.pointee.event_id {
                case MPV_EVENT_PROPERTY_CHANGE:
                    guard let pr = UnsafePointer<mpv_event_property>(OpaquePointer(ev.pointee.data))?.pointee else { break }
                    let name = String(cString: pr.name)
                    if name == "sub-text" {
                        var txt = ""
                        if pr.format == MPV_FORMAT_STRING, let dp = pr.data, let c = dp.load(as: UnsafePointer<CChar>?.self) { txt = String(cString: c) }
                        DispatchQueue.main.async { self.onSubText?(txt) }
                        break
                    }
                    if name == "secondary-sub-text" {
                        var txt = ""
                        if pr.format == MPV_FORMAT_STRING, let dp = pr.data, let c = dp.load(as: UnsafePointer<CChar>?.self) { txt = String(cString: c) }
                        DispatchQueue.main.async { self.onSecondaryText?(txt) }
                        break
                    }
                    guard let dp = pr.data else { break }
                    if name == "time-pos", pr.format == MPV_FORMAT_DOUBLE { let v = dp.load(as: Double.self); DispatchQueue.main.async { self.onTime?(v) } }
                    else if name == "duration", pr.format == MPV_FORMAT_DOUBLE { let v = dp.load(as: Double.self); DispatchQueue.main.async { self.onDuration?(v) } }
                    else if name == "pause", pr.format == MPV_FORMAT_FLAG { let v = dp.load(as: Int32.self) != 0; DispatchQueue.main.async { self.onPause?(v) } }
                case MPV_EVENT_PLAYBACK_RESTART:
                    DispatchQueue.main.async { self.onStarted?() }
                case MPV_EVENT_END_FILE:
                    if let e = UnsafePointer<mpv_event_end_file>(OpaquePointer(ev.pointee.data))?.pointee, e.reason == MPV_END_FILE_REASON_ERROR {
                        let msg = String(cString: mpv_error_string(e.error))
                        DispatchQueue.main.async { self.onFailed?(msg) }
                    }
                default: break
                }
            }
        }
    }
}

/// Stream cache for big remote files (APP_SPEC "Streaming speed"). The old setup (64 MiB in RAM, 20 s read-ahead) is what makes a
/// 4K remux (60-80 Mbit/s = 8-10 MB/s) buffer every few seconds on a line slower than the file: 64 MiB is only ~7 s of such a file.
/// Now the read-ahead goes to a file on disk (up to 1 GiB, deleted by mpv when playback ends) so it can grow to minutes without using RAM,
/// reads are done in big blocks, a dropped connection reconnects instead of failing, and after an underrun playback resumes only once a few
/// seconds are buffered (no stop-go every 2 s).
enum MPVCache {
    static func options() -> [(String, String)] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mpv-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(tvOS)
        let onDisk = false   // tvOS has no persistent scratch space: read-ahead stays in RAM
        #else
        let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        let onDisk = free > 4 << 30
        #endif   // keep at least ~3 GB free for the user
        let ram = ProcessInfo.processInfo.physicalMemory
        var o: [(String, String)] = [
            ("cache", "yes"),
            ("cache-pause-initial", "no"),          // start as soon as possible...
            ("cache-pause-wait", "4"),              // ...but after an underrun wait for 4 s of data, not 1 s
            ("demuxer-readahead-secs", "300"),
            ("cache-secs", "300"),
            ("demuxer-seekable-cache", "yes"),      // seeking inside what is already loaded does not download it again
            ("stream-buffer-size", "4MiB"),         // default 128 KiB: many tiny reads on a fast link
            ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=8,multiple_requests=1"),
        ]
        if onDisk {
            o += [("cache-on-disk", "yes"), ("demuxer-cache-dir", dir.path), ("demuxer-max-bytes", "1024MiB"), ("demuxer-max-back-bytes", "128MiB")]
        } else {
            let mb = ram >= 6 << 30 ? 256 : 128
            o += [("cache-on-disk", "no"), ("demuxer-max-bytes", "\(mb)MiB"), ("demuxer-max-back-bytes", "32MiB")]
        }
        return o
    }
}

struct MPVRepresentable: UIViewRepresentable {
    let host: MPVHostView
    func makeUIView(context: Context) -> MPVHostView { host }
    func updateUIView(_ uiView: MPVHostView, context: Context) {}
}
