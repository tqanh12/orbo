import SwiftUI

/// What was handed to an external player (Outplayer/VLC/Infuse); asked about when the user comes back to Orbo.
struct ExtPrompt: Identifiable {
    let id = UUID()
    var meta: Meta
    var videoID: String
    var title: String
    var start: Double
}

/// "Did you finish it?" – two pill buttons; "Not yet" shows a slider (real runtime) to say where you stopped.
struct ExtPromptView: View {
    @EnvironmentObject var app: AppState
    let p: ExtPrompt
    @State private var asking = false
    @State private var pos: Double = 0

    private var dur: Double {
        let r = Trackers.runtimeSeconds(p.meta.runtime)
        return r > 0 ? r : (p.meta.type == "series" ? 2700 : 6000)
    }
    private func clock(_ s: Double) -> String {
        let t = Int(s); let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
    private func close() { withAnimation(.easeOut(duration: 0.2)) { app.extPrompt = nil } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(app.tr("TRÌNH PHÁT NGOÀI", "EXTERNAL PLAYER")).font(.caption.weight(.bold)).tracking(2).foregroundColor(.white.opacity(0.6))
                Text(p.title).font(.title2.bold()).foregroundColor(.white).lineLimit(2)
                if !asking {
                    Text(app.tr("Bạn đã xem xong chưa?", "Did you finish watching?")).font(.subheadline).foregroundColor(.white.opacity(0.7))
                    HStack(spacing: 10) {
                        pill(app.tr("Chưa xong", "Not yet"), prominent: false) { pos = min(max(p.start, 0), dur); withAnimation { asking = true } }
                        pill(app.tr("Đã xong", "Finished"), prominent: true) {
                            app.record(meta: p.meta, videoID: p.videoID, position: dur, duration: dur); close()
                        }
                    }
                } else {
                    Text(app.tr("Bạn dừng ở đâu?", "Where did you stop?")).font(.subheadline).foregroundColor(.white.opacity(0.7))
                    VStack(spacing: 4) {
                        Slider(value: $pos, in: 0...dur).tint(.white)
                        HStack {
                            Text(clock(pos)).monospacedDigit(); Spacer()
                            Text(clock(dur)).monospacedDigit()
                        }.font(.footnote).foregroundColor(.white.opacity(0.7))
                    }
                    pill(app.tr("Lưu", "Save"), prominent: true) {
                        if pos > 5 { app.record(meta: p.meta, videoID: p.videoID, position: pos, duration: dur) }
                        close()
                    }
                }
            }
            .padding(22).frame(maxWidth: 420)
            .glassFill(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
    }

    private func pill(_ t: String, prominent: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(t).font(.body.weight(.semibold)).foregroundColor(prominent ? .black : .white)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(prominent ? Color.white.opacity(0.94) : Color.white.opacity(0.14), in: Capsule())
        }.buttonStyle(.plain)
    }
}
