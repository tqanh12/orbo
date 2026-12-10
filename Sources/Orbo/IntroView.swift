import SwiftUI

struct IntroView: View {
    var done: () -> Void
    @State private var glow = false

    var body: some View {
        VStack(spacing: 16) {
            Circle()
                .fill(RadialGradient(colors: [Theme.accent, Theme.accent2, Theme.bg], center: .center, startRadius: 2, endRadius: 70))
                .frame(width: 120, height: 120)
                .scaleEffect(glow ? 1.1 : 0.85)
                .shadow(color: Theme.accent.opacity(0.8), radius: glow ? 40 : 10)
            Text("Orbo").font(.system(size: 34, weight: .bold)).foregroundColor(.white)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4)) { glow = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { done() }
        }
    }
}
