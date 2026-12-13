import SwiftUI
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
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue } }   // sync would deadlock with the vo thread
        }
    }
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
    let pipEngine = MPVPiPEngine()
    private var curURL: URL?
    private var curHeaders: [String: String]?
    private var activeSid: String?
    private var activeDelay = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.masksToBounds = true
        metalLayer.contentsGravity = .resize
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        metalLayer.wantsExtendedDynamicRangeContent = true
        metalLayer.anchorPoint = CGPoint(x: 0, y: 0)
        metalLayer.position = .zero
        layer.insertSublayer(pipEngine.displayLayer, at: 0)
        layer.addSublayer(metalLayer)
        pipEngine.snapshot = { [weak self] in
            guard let self, let h = self.mpv, let url = self.curURL else { return nil }
            func prop(_ n: String) -> String? { guard let c = mpv_get_property_string(h, n) else { return nil }; defer { mpv_free(c) }; return String(cString: c) }
            let aid = prop("aid"); return (url, self.curHeaders, Double(prop("time-pos") ?? "0") ?? 0, prop("pause") == "yes",
                                           aid == "no" ? nil : aid, self.activeSid, self.activeDelay)
        }
        pipEngine.mainPaused = { [weak self] in
            guard let h = self?.mpv, let c = mpv_get_property_string(h, "pause") else { return true }
            defer { mpv_free(c) }; return String(cString: c) == "yes"
        }
        pipEngine.onBegin = { [weak self] in self?.setPaused(true) }
        pipEngine.onEnd = { [weak self] t, paused, restore in
            guard let self else { return }
            self.seek(to: t)
            self.setPaused(restore ? paused : true)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private var lastDrawable = CGSize.zero
    override func layoutSubviews() {
        super.layoutSubviews()
        pipEngine.displayLayer.frame = bounds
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
        mpv_set_option_string(h, "vo", "gpu-next")
        mpv_set_option_string(h, "gpu-api", "vulkan")
        mpv_set_option_string(h, "gpu-context", "moltenvk")
        mpv_set_option_string(h, "hwdec", "videotoolbox")
        mpv_set_option_string(h, "hwdec-software-fallback", "300")
        mpv_set_option_string(h, "ao", "audiounit")
        mpv_set_option_string(h, "audio-channels", "auto")
        mpv_set_option_string(h, "audio-fallback-to-null", "yes")
        mpv_set_option_string(h, "vulkan-swap-mode", "fifo")
        mpv_set_option_string(h, "vulkan-queue-count", "1")
        mpv_set_option_string(h, "vulkan-async-compute", "no")
        mpv_set_option_string(h, "vulkan-async-transfer", "no")
        mpv_set_option_string(h, "target-colorspace-hint", "yes")
        mpv_set_option_string(h, "tone-mapping", "auto")
        mpv_set_option_string(h, "hdr-compute-peak", "yes")
        mpv_set_option_string(h, "video-rotate", "no")
        mpv_set_option_string(h, "sid", "no")          // subtitles drawn by Orbo
        mpv_set_option_string(h, "sub-visibility", "no")   // embedded tracks are read through sub-text and drawn by Orbo too
        mpv_set_option_string(h, "sub-auto", "no")
        mpv_set_option_string(h, "keep-open", "yes")
        mpv_set_option_string(h, "network-timeout", "12")
        mpv_set_option_string(h, "demuxer-lavf-probesize", "2000000")
        mpv_set_option_string(h, "demuxer-lavf-analyzeduration", "1")
        mpv_set_option_string(h, "cache-pause-initial", "no")
        mpv_set_option_string(h, "demuxer-readahead-secs", "20")
        mpv_set_option_string(h, "cache", "yes")
        mpv_set_option_string(h, "demuxer-max-bytes", "64MiB")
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

    private var pending: (url: URL, start: Double, headers: [String: String]?)?

    /// mpv's Vulkan/Metal output needs a laid-out layer: starting it on a 0x0 layer gives audio but no picture.
    func load(_ url: URL, start: Double, headers: [String: String]? = nil) {
        pending = (url, start, headers)
        startIfReady()
    }

    private func startIfReady() {
        guard let p = pending, window != nil, bounds.width > 1, bounds.height > 1 else { return }
        pending = nil
        layoutIfNeeded()
        reallyLoad(p.url, start: p.start, headers: p.headers)
    }

    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { PiP.controller = pipEngine.pip }; startIfReady() }

    private func reallyLoad(_ url: URL, start: Double, headers: [String: String]?) {
        setup()
        guard let h = mpv else { return }
        curURL = url; curHeaders = headers
        mpv_set_property_string(h, "http-header-fields", (headers ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: ","))
        mpv_set_property_string(h, "start", start > 1 ? String(Int(start)) : "0")
        mpv_set_property_string(h, "pause", "no")
        run(["loadfile", url.absoluteString, "replace"])
    }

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
        var bitmap: Bool { ["hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "dvb_teletext", "xsub"].contains(codec) } }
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
        activeSid = id
        mpv_set_property_string(h, "sub-visibility", bitmap ? "yes" : "no")
        mpv_set_property_string(h, "sid", id ?? "no")
    }
    func setSecondarySub(_ id: String?) {
        guard let h = mpv else { return }
        mpv_set_property_string(h, "secondary-sub-visibility", "no")
        mpv_set_property_string(h, "secondary-sid", id ?? "no")
    }
    func setSubDelay(_ d: Double) { activeDelay = d; if let h = mpv { mpv_set_property_string(h, "sub-delay", String(d)) } }
    func setAudio(_ id: String) { if let h = mpv { mpv_set_property_string(h, "aid", id) } }

    func setFill(_ f: Bool) { if let h = mpv { mpv_set_property_string(h, "panscan", f ? "1.0" : "0.0") } }
    func setPaused(_ p: Bool) { if let h = mpv { mpv_set_property_string(h, "pause", p ? "yes" : "no") } }
    func seek(to s: Double) { run(["seek", String(s), "absolute"]) }

    func stop() {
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

struct MPVRepresentable: UIViewRepresentable {
    let host: MPVHostView
    func makeUIView(context: Context) -> MPVHostView { host }
    func updateUIView(_ uiView: MPVHostView, context: Context) {}
}
