import SwiftUI

/// Port of the approved intro (artifact "Orbo – logo và intro"): 600x300 canvas.
private struct SlotKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { let n = nextValue(); if n != .zero { value = n } }
}

struct IntroView: View {
    var done: () -> Void

    @State private var orbScale: CGFloat = 0.03
    @State private var orbX: CGFloat = 0
    @State private var orbY: CGFloat = 0
    @State private var slot: CGRect = .zero
    @State private var orbOpacity = 0.0
    @State private var pulse = false
    @State private var rippleOn = false
    @State private var rippleEnd = false
    @State private var letters = [false, false, false]
    @State private var fadeOut = false

    private var orbGradient: RadialGradient {
        RadialGradient(stops: [
            .init(color: Theme.Intro.orbCore, location: 0),
            .init(color: Theme.Intro.orbMid, location: 0.55),
            .init(color: Theme.Intro.orbEdge, location: 0.86),
            .init(color: Theme.Intro.rim, location: 1),
        ], center: .center, startRadius: 0, endRadius: 70)
    }

    private func letter(_ s: String, i: Int) -> some View {
        Text(s)
            .font(.custom("SFProDisplay-Ultralight", size: 96))
            .foregroundColor(Theme.Intro.text)
            .opacity(letters[i] ? 1 : 0)
            .offset(x: letters[i] ? 0 : -14)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // original dark-blue centre, screen edges a bit darker than before (fade to black, Cane 18/12)
                RadialGradient(stops: [
                    .init(color: Theme.Intro.deep, location: 0),
                    .init(color: Color(hex: 0x060820), location: 0.45),
                    .init(color: Theme.Intro.bg, location: 0.72),
                    .init(color: .black, location: 1),
                ], center: .center, startRadius: 0, endRadius: max(geo.size.width, geo.size.height) * 0.75)
                    .ignoresSafeArea()
                ZStack {
                    Circle().stroke(Theme.Intro.light, lineWidth: 3).frame(width: 140, height: 140)
                        .scaleEffect(rippleEnd ? 2.3 : 1)
                        .opacity(!rippleOn ? 0 : (rippleEnd ? 0 : 0.7))
                        .position(x: 300, y: 150)
                    ZStack {
                        Circle()
                            .fill(RadialGradient(colors: [Theme.Intro.glow.opacity(0.7), Theme.Intro.glow.opacity(0)], center: .center, startRadius: 0, endRadius: 130))
                            .frame(width: 260, height: 260)
                            .opacity(pulse ? 0.55 : 1)
                        Circle().fill(orbGradient).frame(width: 140, height: 140)
                        Circle().stroke(Theme.Intro.rim.opacity(0.6), lineWidth: 2).frame(width: 138, height: 138)
                    }
                    .scaleEffect(orbScale)
                    .opacity(orbOpacity)
                    .offset(x: orbX, y: orbY)
                    .position(x: 300, y: 150)
                    // Word layout is measured, not guessed: the orb slides into the first slot of ORBO.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Color.clear.frame(width: 72, height: 72)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2.5 }
                            .background(GeometryReader { g in Color.clear.preference(key: SlotKey.self, value: g.frame(in: .named("canvas"))) })
                        letter("R", i: 0)
                        letter("B", i: 1)
                        letter("O", i: 2)
                    }
                    .position(x: 300, y: 150)
                }
                .coordinateSpace(name: "canvas")
                .onPreferenceChange(SlotKey.self) { slot = $0 }
                .frame(width: 600, height: 300)
                .scaleEffect(min(geo.size.width * 0.96 / 600, geo.size.height / 300, 1.0))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .opacity(fadeOut ? 0 : 1)
        }
        .onAppear(perform: run)
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f)
    }

    private func run() {
        after(0.3) {
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 1)) { orbScale = 1 }
            withAnimation(.easeOut(duration: 0.15)) { orbOpacity = 1 }
        }
        after(1.6) { withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { pulse = true } }
        after(1.2) {
            rippleOn = true
            withAnimation(.easeOut(duration: 1)) { rippleEnd = true }
        }
        after(2.0) {
            withAnimation(.timingCurve(0.6, 0, 0.2, 1, duration: 0.9)) { orbScale = 0.514; orbX = slot.midX - 300; orbY = slot.midY - 150 }
        }
        for i in 0..<3 {
            after(2.5 + Double(i) * 0.18) { withAnimation(.easeOut(duration: 0.55)) { letters[i] = true } }
        }
        after(4.3) { withAnimation(.easeIn(duration: 0.4)) { fadeOut = true } }
        after(4.7) { done() }
    }
}
