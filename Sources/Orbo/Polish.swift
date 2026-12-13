import SwiftUI
import UIKit

/// Small tactile / visual touches.
enum Haptic {
    static func tap(_ s: UIImpactFeedbackGenerator.FeedbackStyle = .light) { UIImpactFeedbackGenerator(style: s).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

/// Gentle breathing for loading placeholders.
struct Pulse: ViewModifier {
    @State private var on = false
    func body(content: Content) -> some View {
        content.opacity(on ? 0.45 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true } }
    }
}
extension View { func pulse() -> some View { modifier(Pulse()) } }

/// Short confirmation banner at the top of the screen.
struct ToastOverlay: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        VStack {
            if let t = app.toast {
                Text(t).font(.footnote.weight(.semibold)).foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.15)))
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 8)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: app.toast)
    }
}
