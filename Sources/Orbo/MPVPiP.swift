import UIKit
import AVKit
import CoreMedia
import Libmpv

/// Picture in Picture for the mpv path. The main mpv draws into a Metal layer, which PiP cannot use, so while PiP is
/// active a second mpv instance plays the same file with the software renderer; its frames go to an
/// AVSampleBufferDisplayLayer (no subtitles). Normal playback is untouched.
final class MPVPiPEngine: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    let displayLayer = AVSampleBufferDisplayLayer()
    private(set) var pip: AVPictureInPictureController?

    /// Supplied by the host view: what the main player is playing right now.
    var snapshot: (() -> (url: URL, headers: [String: String]?, time: Double, paused: Bool, aid: String?, sid: String?, delay: Double)?)?
    var onBegin: (() -> Void)?
    var onEnd: ((_ time: Double, _ paused: Bool, _ restore: Bool) -> Void)?
    var mainPaused: (() -> Bool)?

    private var mpv: OpaquePointer?
    private var rc: OpaquePointer?
    private let queue = DispatchQueue(label: "orbo.mpv.pip", qos: .userInitiated)
    private var active = false
    private var restoring = false
    private var tb: CMTimebase?

    override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        var t: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &t)
        if let t { CMTimebaseSetTime(t, time: CMClockGetTime(CMClockGetHostTimeClock())); CMTimebaseSetRate(t, rate: 1); displayLayer.controlTimebase = t; tb = t }
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let src = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
        let c = AVPictureInPictureController(contentSource: src)
        c.delegate = self
        c.canStartPictureInPictureAutomaticallyFromInline = true
        pip = c
        enqueueBlack()
    }

    deinit { teardown() }

    // MARK: - PiP lifecycle

    func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) {
        guard let s = snapshot?() else { return }
        active = true; restoring = false
        onBegin?()
        start(s)
    }

    func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        restoring = true; done(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        guard active else { return }
        active = false
        let (t, p) = current()
        teardown()
        onEnd?(t, p, restoring)
        restoring = false
    }

    // MARK: - Playback delegate

    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {
        guard let h = mpv else { return }
        mpv_set_property_string(h, "pause", playing ? "no" : "yes")
        DispatchQueue.main.async { c.invalidatePlaybackState() }
    }
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool {
        if let h = mpv { return flag(h, "pause") }
        return mainPaused?() ?? false
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion: @escaping () -> Void) {
        if let h = mpv {
            var a: [UnsafePointer<CChar>?] = ["seek", String(CMTimeGetSeconds(skipInterval)), "relative"].map { UnsafePointer(strdup($0)) } + [nil]
            mpv_command(h, &a)
            for p in a where p != nil { free(UnsafeMutablePointer(mutating: p!)) }
        }
        completion()
    }

    // MARK: - Second mpv instance

    private func flag(_ h: OpaquePointer, _ n: String) -> Bool {
        var v: Int32 = 0
        mpv_get_property(h, n, MPV_FORMAT_FLAG, &v)
        return v != 0
    }
    private func num(_ h: OpaquePointer, _ n: String) -> Double {
        var v: Double = 0
        mpv_get_property(h, n, MPV_FORMAT_DOUBLE, &v)
        return v
    }
    private func current() -> (Double, Bool) {
        guard let h = mpv else { return (0, false) }
        return (num(h, "time-pos"), flag(h, "pause"))
    }

    private func start(_ s: (url: URL, headers: [String: String]?, time: Double, paused: Bool, aid: String?, sid: String?, delay: Double)) {
        guard mpv == nil, let h = mpv_create() else { return }
        mpv = h
        mpv_set_option_string(h, "vo", "libmpv")
        mpv_set_option_string(h, "hwdec", "videotoolbox-copy")
        mpv_set_option_string(h, "hwdec-software-fallback", "300")
        mpv_set_option_string(h, "ao", "audiounit")
        mpv_set_option_string(h, "audio-fallback-to-null", "yes")
        mpv_set_option_string(h, "keep-open", "yes")
        mpv_set_option_string(h, "sub-auto", "no")
        mpv_set_option_string(h, "network-timeout", "12")
        mpv_set_option_string(h, "cache", "yes")
        mpv_set_option_string(h, "demuxer-max-bytes", "64MiB")
        mpv_set_option_string(h, "sid", "no")   // no subtitles in PiP (Cane's call)
        if let aid = s.aid { mpv_set_option_string(h, "aid", aid) }
        mpv_set_option_string(h, "http-header-fields", (s.headers ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: ","))
        mpv_set_option_string(h, "start", s.time > 1 ? String(Int(s.time)) : "0")
        mpv_set_option_string(h, "pause", s.paused ? "yes" : "no")
        guard mpv_initialize(h) >= 0 else { mpv = nil; mpv_terminate_destroy(h); return }

        let api = strdup("sw")
        var params = [mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(api)),
                      mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)]
        var ctx: OpaquePointer?
        let r = mpv_render_context_create(&ctx, h, &params)
        free(api)
        guard r >= 0, let ctx else { mpv = nil; mpv_terminate_destroy(h); return }
        rc = ctx
        mpv_render_context_set_update_callback(ctx, { p in
            let me = Unmanaged<MPVPiPEngine>.fromOpaque(p!).takeUnretainedValue()
            me.queue.async { me.renderIfNeeded() }
        }, Unmanaged.passUnretained(self).toOpaque())

        var a: [UnsafePointer<CChar>?] = ["loadfile", s.url.absoluteString, "replace"].map { UnsafePointer(strdup($0)) } + [nil]
        mpv_command(h, &a)
        for p in a where p != nil { free(UnsafeMutablePointer(mutating: p!)) }
    }

    private func teardown() {
        let ctx = rc, h = mpv
        rc = nil; mpv = nil
        queue.sync {}   // let a render in flight finish
        if let ctx { mpv_render_context_set_update_callback(ctx, nil, nil); mpv_render_context_free(ctx) }
        if let h { mpv_terminate_destroy(h) }
    }

    // MARK: - Frames

    private func renderIfNeeded() {
        guard let ctx = rc, let h = mpv else { return }
        let flags = mpv_render_context_update(ctx)
        guard flags & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0 else { return }
        var dw: Int64 = 0, dh: Int64 = 0
        mpv_get_property(h, "dwidth", MPV_FORMAT_INT64, &dw)
        mpv_get_property(h, "dheight", MPV_FORMAT_INT64, &dh)
        guard dw > 0, dh > 0 else { return }
        let w = Int(min(dw, 1280)) & ~1
        let hgt = Int(Double(w) * Double(dh) / Double(dw)) & ~1
        guard w > 1, hgt > 1 else { return }

        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        CVPixelBufferCreate(nil, w, hgt, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard let pb else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        var size: [Int32] = [Int32(w), Int32(hgt)]
        var stride = CVPixelBufferGetBytesPerRow(pb)
        let fmt = strdup("bgr0")
        size.withUnsafeMutableBufferPointer { sp in
            withUnsafeMutablePointer(to: &stride) { stp in
                var p = [mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: UnsafeMutableRawPointer(sp.baseAddress)),
                         mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(fmt)),
                         mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: UnsafeMutableRawPointer(stp)),
                         mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: base),
                         mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)]
                mpv_render_context_render(ctx, &p)
            }
        }
        free(fmt)
        enqueue(pb)
    }

    private func enqueue(_ pb: CVPixelBuffer) {
        var fd: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &fd)
        guard let fd else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: fd, sampleTiming: &timing, sampleBufferOut: &sb)
        guard let sb else { return }
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) as? [NSMutableDictionary], let d = arr.first {
            d[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        if displayLayer.status == .failed { displayLayer.flush() }
        displayLayer.enqueue(sb)
    }

    /// PiP needs a layer that already shows something before it can start.
    private func enqueueBlack() {
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        guard let pb else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let b = CVPixelBufferGetBaseAddress(pb) { memset(b, 0, CVPixelBufferGetBytesPerRow(pb) * 16) }
        CVPixelBufferUnlockBaseAddress(pb, [])
        enqueue(pb)
    }
}
