import Foundation

/// A text-to-speech voice for the Vietnamese "thuyết minh" (narration). Lines are queued: a long line finishes before the next one starts.
protocol DubVoice: AnyObject {
    var note: String { get }   // last load / speed figures, shown in the test build
    /// `seconds` = how long the line's subtitle stays on screen; a voice that is running late may skip the line.
    func speak(_ text: String, fitting seconds: Double, done: @escaping () -> Void)
    func stop()
}

/// Vietnamese AI narration (test): reads the Vietnamese subtitle line on screen and lowers the film's sound while it speaks.
@MainActor
final class Dubbing {
    static let key = "dubOn"
    /// Seconds the voice waits after a line appears (subtitles often show a little before the words are said). Settings key, default 0.5.
    static let delayKey = "dubDelay"
    static let delayDefault = 0.5
    private var delay: Double { UserDefaults.standard.object(forKey: Self.delayKey) as? Double ?? Self.delayDefault }

    /// Settings key: "piper" = the light Piper voice, otherwise a VieNeu preset voice id (VieNeu.voices).
    static let voiceKey = "dubVoice"
    private var voices: [String: DubVoice] = [:]
    private var voice: DubVoice {
        let id = UserDefaults.standard.string(forKey: Self.voiceKey) ?? VieNeu.defaultVoice
        if let v = voices[id] { return v }
        let v: DubVoice = id == "piper" ? PiperDubVoice() : VieNeuDubVoice(voice: VieNeu.voices.contains { $0.id == id } ? id : VieNeu.defaultVoice)
        voices[id] = v
        return v
    }
    var info: String { voice.note }
    private var spoken: Int?          // index of the cue last started
    private var pending = 0           // lines handed to the voice and not finished
    private var ducked = false
    private var holdUntil = 0.0       // media time until which the film stays low (end of the last line's window)
    /// Lowers / restores the film's volume (0...1).
    var setFilmVolume: (Double) -> Void = { _ in }
    static let duck = 0.15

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

    /// Call on every player tick. `time` is the media time with the user's subtitle delay already taken off.
    func update(time: Double, cues: [Cue], paused: Bool) {
        guard UserDefaults.standard.bool(forKey: Self.key), !paused else { if paused { silence() }; return }
        status = ""
        restoreIfDone(time)
        let t = time - delay
        guard let i = cues.firstIndex(where: { t >= $0.start && t < $0.end }) else { return }   // between lines: a sentence still being read finishes
        if spoken == i { return }
        // a jump (seek) into the middle of a line: wait for the next line instead of starting late
        if t - cues[i].start > 1.2 { spoken = i; silence(); return }
        spoken = i
        read(cues[i].text, fitting: cues[i].end - t, holdUntil: cues[i].end + delay)
    }

    /// Subtitle built into an MKV: mpv hands over the text of the line on screen (no timings), so read it when it changes.
    func updateLive(time: Double, text: String, paused: Bool) {
        guard UserDefaults.standard.bool(forKey: Self.key), !paused else { if paused { silence() }; return }
        status = ""
        restoreIfDone(time)
        if text == liveSpoken { return }
        // an empty text only ends the line; the voice is left to finish its sentence
        if text.isEmpty { liveSpoken = ""; return }
        liveSpoken = text
        let secs = max(2, Double(Self.plain(text).count) / 14)
        read(text, fitting: secs, holdUntil: time + secs)
    }
    private var liveSpoken = ""

    private static func plain(_ raw: String) -> String {
        StyledSub.normalize(raw).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    private func read(_ raw: String, fitting seconds: Double, holdUntil end: Double) {
        let text = Self.plain(raw)
        guard !text.isEmpty else { return }
        pending += 1
        holdUntil = max(holdUntil, end)
        ducked = true
        setFilmVolume(Self.duck)
        voice.speak(text, fitting: seconds) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.pending = max(0, self.pending - 1)
            }
        }
    }

    /// The film comes back once the voice is idle and the last line's window is over.
    private func restoreIfDone(_ time: Double) {
        if ducked, pending == 0, time >= holdUntil || holdUntil - time > 20 { ducked = false; setFilmVolume(1) }
    }

    func silence() {
        for v in voices.values { v.stop() }
        pending = 0
        if ducked { ducked = false; setFilmVolume(1) }
    }

    func reset() { spoken = nil; liveSpoken = ""; holdUntil = 0; silence() }
}
