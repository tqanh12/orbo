import Foundation

/// VieNeu-TTS v3 Turbo (Apache-2.0), offline, run by the C++ engine in native/vieneu (int8 backbone, ONNX Runtime).
/// One engine is shared by all the preset voices; the model files ship inside the app (vendor/vieneu, see scripts/fetch-tts.sh).
enum VieNeu {
    /// (id, label) of the preset voices bundled with the app: id = folder under vendor/vieneu/voices.
    static let voices: [(id: String, label: String)] = [
        ("thuc_doan", "Thục Đoan · nữ · Nam"),
        ("thai_son", "Thái Sơn · nam · Nam"),
        ("mai_anh", "Mai Anh · nữ · Bắc"),
        ("minh_duc", "Minh Đức · nam · Bắc"),
    ]
    static let defaultVoice = "thuc_doan"

    private static var engine: OpaquePointer?
    private static var openError = ""
    private static var loadSeconds = 0.0

    /// Called on QueuedDubVoice.queue only.
    static func open() -> OpaquePointer? {
        if let e = engine { return e }
        guard let dir = Bundle.main.path(forResource: "vieneu", ofType: nil) else { openError = "VieNeu model missing in the app"; return nil }
        var err = [CChar](repeating: 0, count: 512)
        let t0 = Date()
        engine = vn_open(dir, 3, &err, 512)
        loadSeconds = Date().timeIntervalSince(t0)
        if engine == nil { openError = String(cString: err) }
        return engine
    }
    static var engineLoaded: Bool { engine != nil }
    static var error: String { openError }
    static var loaded: String { String(format: "model loaded in %.1fs", loadSeconds) }

    /// Called on QueuedDubVoice.queue only. Returns 48 kHz mono samples.
    static func synth(_ text: String, voice: String) -> (samples: [Float], note: String)? {
        guard let e = open() else { return nil }
        var out: UnsafeMutablePointer<Float>?
        var err = [CChar](repeating: 0, count: 512)
        let n = Int(vn_synth(e, text, voice, 0, &out, &err, 512))
        guard n > 0, let p = out else { openError = String(cString: err); return nil }
        let samples = Array(UnsafeBufferPointer(start: p, count: n))
        vn_free(p)
        var g = 0.0, f = 0.0, c = 0.0; var nf: Int32 = 0
        vn_last_timing(e, &g, &f, &c, &nf)
        return (samples, String(format: "g2p %.2fs, %d frames %.2fs, codec %.2fs", g, Int(nf), f, c))
    }
}

final class VieNeuDubVoice: QueuedDubVoice {
    private let voice: String
    init(voice: String) { self.voice = voice }

    override func generate(_ text: String) -> (samples: [Float], rate: Double)? {
        let first = VieNeu.engineLoaded
        guard let r = VieNeu.synth(text, voice: voice) else { setNote("VieNeu: " + VieNeu.error); return nil }
        setNote((first ? "" : VieNeu.loaded + ", ") + r.note)
        return (r.samples, 48_000)
    }
}
