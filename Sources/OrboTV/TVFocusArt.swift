import SwiftUI

/// Landscape art cropped around its subject (faces first, then saliency; same Vision code as iOS `Focus`), so a face is never cut off.
/// The subject lands at (targetX, targetY) of the box when the image is wider than the box allows.
struct TVFocusArt: View {
    let url: String?
    var targetX: CGFloat = 0.5
    var targetY: CGFloat = 0.38
    var zoom: CGFloat = 1.0
    /// Keeps the picture's top edge (y = 0): following the subject up and down cut the heads off (Cane 24/12, same rule as Samsung/LG).
    var keepTop = false
    @State private var loaded: (UIImage, CGPoint)?
    @State private var shown: String?
    var body: some View {
        ZStack {
            if let l = loaded, shown == url {
                GeometryReader { g in
                    let iw = l.0.size.width, ih = l.0.size.height
                    let sc = max(g.size.width / max(iw, 1), g.size.height / max(ih, 1)) * zoom
                    let sw = iw * sc, sh = ih * sc
                    let x = min(0, max(g.size.width - sw, g.size.width * targetX - l.1.x * sw))
                    let y = keepTop ? 0 : min(0, max(g.size.height - sh, g.size.height * targetY - l.1.y * sh))
                    Image(uiImage: l.0).resizable().frame(width: sw, height: sh).offset(x: x, y: y)
                }.clipped().transition(.opacity)
            } else { TVRemoteImage(url: url) }   // plain image until the subject is found
        }
        .task(id: url) {
            guard let url, let u = URL(string: url), let r = await FocusStore.shared.load(u) else { return }
            withAnimation(.easeInOut(duration: 0.3)) { loaded = r; shown = url }
        }
    }
}
