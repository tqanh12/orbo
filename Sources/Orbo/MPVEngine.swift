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
            else { DispatchQueue.main.sync { super.wantsExtendedDynamicRangeContent = newValue } }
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(metalLayer)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalLayer.frame = bounds
    }

    private func setup() {
        guard mpv == nil, let h = mpv_create() else { return }
        mpv = h
        mpv_request_log_messages(h, "no")
        var layerRef = metalLayer
        mpv_set_option(h, "wid", MPV_FORMAT_INT64, &layerRef)
        mpv_set_option_string(h, "vo", "gpu-next")
        mpv_set_option_string(h, "gpu-api", "vulkan")
        mpv_set_option_string(h, "gpu-context", "moltenvk")
        mpv_set_option_string(h, "hwdec", "videotoolbox-copy")
        mpv_set_option_string(h, "video-rotate", "no")
        mpv_set_option_string(h, "sid", "no")          // subtitles drawn by Orbo
        mpv_set_option_string(h, "sub-auto", "no")
        mpv_set_option_string(h, "keep-open", "yes")
        mpv_set_option_string(h, "network-timeout", "20")
        mpv_set_option_string(h, "cache", "yes")
        mpv_set_option_string(h, "demuxer-max-bytes", "64MiB")
        mpv_initialize(h)
        mpv_observe_property(h, 1, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(h, 2, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(h, 3, "pause", MPV_FORMAT_FLAG)
        mpv_set_wakeup_callback(h, { ctx in
            let me = Unmanaged<MPVHostView>.fromOpaque(ctx!).takeUnretainedValue()
            me.readEvents()
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    func load(_ url: URL, start: Double, headers: [String: String]? = nil) {
        setup()
        guard let h = mpv else { return }
        mpv_set_property_string(h, "http-header-fields", (headers ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: ","))
        mpv_set_property_string(h, "start", start > 1 ? String(Int(start)) : "0")
        mpv_set_property_string(h, "pause", "no")
        run(["loadfile", url.absoluteString, "replace"])
    }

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
                    guard let pr = UnsafePointer<mpv_event_property>(OpaquePointer(ev.pointee.data))?.pointee, let dp = pr.data else { break }
                    let name = String(cString: pr.name)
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
