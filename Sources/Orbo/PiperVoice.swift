import AVFoundation

/// Offline AI Vietnamese voice: Piper (vi_VN vais1000, CC BY 4.0) run by sherpa-onnx. The model ships inside the app (vendor/piper-vi, see scripts/fetch-tts.sh).
final class PiperDubVoice: DubVoice {
    let name = "Piper vi_VN"
    private var tts: SherpaOnnxOfflineTtsWrapper?
    private let queue = DispatchQueue(label: "app.orbo.piper", qos: .userInitiated)
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private var attached = false
    private let lock = NSLock()
    private var token = 0
    private var audioEnd = Date()   // when everything already queued has been played
    /// Seconds the last model load / generation took, for the test build's diagnostics.
    private var lastNote = ""
    var note: String { lock.lock(); defer { lock.unlock() }; return lastNote }
    private func setNote(_ s: String) { lock.lock(); lastNote = s; lock.unlock() }

    private func currentToken() -> Int { lock.lock(); defer { lock.unlock() }; return token }
    private func bump() -> Int { lock.lock(); defer { lock.unlock() }; token += 1; audioEnd = Date(); return token }
    private func queuedSeconds() -> Double { lock.lock(); defer { lock.unlock() }; return max(0, audioEnd.timeIntervalSinceNow) }
    private func addQueued(_ s: Double) { lock.lock(); audioEnd = max(audioEnd, Date()).addingTimeInterval(s); lock.unlock() }

    private func loadModel() -> Bool {
        if tts != nil { return true }
        guard let dir = Bundle.main.path(forResource: "piper-vi", ofType: nil) else { setNote("model missing in the app"); return false }
        let t0 = Date()
        let vits = sherpaOnnxOfflineTtsVitsModelConfig(
            model: dir + "/vi_VN-vais1000-medium.onnx", lexicon: "", tokens: dir + "/tokens.txt", dataDir: dir + "/espeak-ng-data")
        let model = sherpaOnnxOfflineTtsModelConfig(vits: vits, numThreads: 2, debug: 0)
        var config = sherpaOnnxOfflineTtsConfig(model: model)
        tts = SherpaOnnxOfflineTtsWrapper(config: &config)
        setNote(String(format: "model loaded in %.1fs", Date().timeIntervalSince(t0)))
        return tts != nil
    }

    func speak(_ text: String, fitting seconds: Double, done: @escaping () -> Void) {
        let my = currentToken()
        // lines are queued behind the one being read; skip a line that would start long after its subtitle is gone
        if queuedSeconds() > seconds + 1.5 { done(); return }
        queue.async { [weak self] in
            guard let self, self.currentToken() == my, self.loadModel(), let tts = self.tts else { DispatchQueue.main.async { done() }; return }
            let t0 = Date()
            let audio = tts.generate(text: text, sid: 0, speed: 1.0)
            let samples = audio.samples
            let rate = Double(audio.sampleRate)
            guard !samples.isEmpty, rate > 0 else { DispatchQueue.main.async { done() }; return }
            let dur = Double(samples.count) / rate
            self.setNote(String(format: "%d chars -> %.1fs audio in %.2fs", text.count, dur, Date().timeIntervalSince(t0)))
            DispatchQueue.main.async {
                guard self.currentToken() == my else { return }
                guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
                      let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)) else { done(); return }
                buf.frameLength = AVAudioFrameCount(samples.count)
                samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
                if !self.attached {
                    self.engine.attach(self.node); self.engine.attach(self.pitch)
                    self.engine.connect(self.node, to: self.pitch, format: fmt)
                    self.engine.connect(self.pitch, to: self.engine.mainMixerNode, format: fmt)
                    self.attached = true
                }
                // a line longer than its subtitle window is played a little faster (pitch kept, at most 1.15x); never while other audio is queued
                let wait = self.queuedSeconds()
                if wait < 0.1 { self.pitch.rate = Float(min(max(dur / max(seconds - 0.3, 0.8), 1.0), 1.15)) }
                self.addQueued(dur / Double(self.pitch.rate))
                if !self.engine.isRunning { try? self.engine.start() }
                self.node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { _ in
                    DispatchQueue.main.async { if self.currentToken() == my { done() } }
                }
                self.node.play()
            }
        }
    }

    func stop() {
        _ = bump()
        node.stop()
    }
}
