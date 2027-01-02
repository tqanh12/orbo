import AVFoundation

/// One text-to-speech voice for the Vietnamese "thuyết minh" (narration). Apple's system voice today; neural offline voices plug in here.
protocol DubVoice: AnyObject {
    var name: String { get }
    var note: String { get }   // last load / speed figures, shown in the test build
    func speak(_ text: String, fitting seconds: Double, done: @escaping () -> Void)
    func stop()
}

final class SystemDubVoice: NSObject, DubVoice, AVSpeechSynthesizerDelegate {
    let name = "Apple vi-VN"
    let note = ""
    private let synth = AVSpeechSynthesizer()
    private var done: (() -> Void)?
    override init() {
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true   // mixes inside Orbo's own audio session instead of taking the output over
    }
    static var available: Bool { AVSpeechSynthesisVoice(language: "vi-VN") != nil }
    func speak(_ text: String, fitting seconds: Double, done: @escaping () -> Void) {
        stop()
        self.done = done
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "vi-VN")
        // speed up (never slow down) so a long line ends about when its cue ends
        let cps = Double(text.count) / max(seconds, 0.5)
        let ratio = min(max(cps / 13.0, 1.0), 1.5)
        u.rate = min(AVSpeechUtteranceDefaultSpeechRate * Float(ratio), AVSpeechUtteranceMaximumSpeechRate)
        synth.speak(u)
    }
    func stop() {
        done = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { let d = done; done = nil; d?() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { done = nil }
}

/// Vietnamese AI narration (test): reads the Vietnamese subtitle cue that is on screen and lowers the film's sound while it speaks.
@MainActor
final class Dubbing {
    static let key = "dubOn"
    private let system: DubVoice = SystemDubVoice()
    private var aiVoice: PiperDubVoice?
    private var ai: DubVoice { if let v = aiVoice { return v }; let v = PiperDubVoice(); aiVoice = v; return v }
    var info: String { voice.note }
    /// Settings key: "system" = the device voice, anything else (default) = the offline AI voice.
    static let engineKey = "dubEngine"
    private var voice: DubVoice { UserDefaults.standard.string(forKey: Self.engineKey) != "system" ? ai : system }
    private var spoken: Int?          // index of the cue being / last spoken
    private var speaking = false
    /// Lowers / restores the film's volume (0...1).
    var setFilmVolume: (Double) -> Void = { _ in }
    static let duck = 0.25

    /// Reason shown in the subtitle panel while narration is on but silent; "" = working.
    var onStatus: (String) -> Void = { _ in }
    private var status = "" { didSet { if status != oldValue { onStatus(status) } } }
    private var contentVi: [String: Bool] = [:]

    /// Loose subtitles from the stream addon have no language label: decide from the text (Vietnamese-only letters in most lines).
    static func textIsVietnamese(_ cues: [Cue]) -> Bool {
        let sample = cues.prefix(80)
        guard sample.count >= 5 else { return false }
        let hits = sample.filter { $0.text.range(of: "[ăâêôơưđĂÂÊÔƠƯĐạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ]", options: .regularExpression) != nil }.count
        return Double(hits) / Double(sample.count) >= 0.4
    }

    /// Whether the selected subtitle should be read: labelled Vietnamese, or unlabelled and Vietnamese by content.
    func shouldRead(id: String, lang: String, unlabelled: Bool, cues: [Cue]) -> Bool {
        if Self.isVietnamese(lang) { return true }
        guard unlabelled else { return false }
        if let c = contentVi[id] { return c }
        guard !cues.isEmpty else { return false }
        let v = Self.textIsVietnamese(cues)
        contentVi[id] = v
        return v
    }

    func setStatus(_ s: String) { status = s }

    static func isVietnamese(_ lang: String) -> Bool {
        let l = lang.lowercased()
        return l == "vi" || l == "vie" || l.hasPrefix("vi-") || l.contains("viet") || l.contains("tiếng việt")
    }

    /// Call on every player tick. `cues` must be the Vietnamese cues with the user's subtitle delay already applied.
    func update(time: Double, cues: [Cue], paused: Bool) {
        guard UserDefaults.standard.bool(forKey: Self.key), !paused else { if paused { silence() }; return }
        if UserDefaults.standard.string(forKey: Self.engineKey) == "system" && !SystemDubVoice.available { status = "novoice"; return }
        status = ""

        guard let i = cues.firstIndex(where: { time >= $0.start && time < $0.end }) else { return }   // between lines: a sentence still being read is left to finish
        if spoken == i { return }
        // a jump (seek) into the middle of a line: wait for the next line instead of starting late
        if time - cues[i].start > 1.2 { spoken = i; silence(); return }
        spoken = i
        read(cues[i].text, fitting: cues[i].end - time)
    }

    /// Subtitle built into an MKV: mpv hands over the text of the line on screen (no timings), so read it when it changes.
    func updateLive(text: String, paused: Bool) {
        guard UserDefaults.standard.bool(forKey: Self.key), !paused else { if paused { silence() }; return }
        if UserDefaults.standard.string(forKey: Self.engineKey) == "system" && !SystemDubVoice.available { status = "novoice"; return }
        status = ""
        if text == liveSpoken { return }
        // an empty text only ends the line; the voice is left to finish its sentence
        if text.isEmpty { liveSpoken = ""; return }
        liveSpoken = text
        let n = Self.plain(text).count
        read(text, fitting: max(2, Double(n) / 14))
    }
    private var liveSpoken = ""

    private static func plain(_ raw: String) -> String {
        StyledSub.normalize(raw).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    private func read(_ raw: String, fitting seconds: Double) {
        let text = Self.plain(raw)
        guard !text.isEmpty else { return }
        speaking = true
        setFilmVolume(Self.duck)
        voice.speak(text, fitting: seconds) { [weak self] in
            Task { @MainActor in
                guard let self, self.speaking else { return }
                self.speaking = false
                self.setFilmVolume(1)
            }
        }
    }

    func silence() {
        system.stop()
        aiVoice?.stop()
        if speaking { speaking = false; setFilmVolume(1) }
    }

    func reset() { spoken = nil; liveSpoken = ""; silence() }
}
