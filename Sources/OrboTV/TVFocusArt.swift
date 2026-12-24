import SwiftUI

/// Landscape art cropped around its subject (faces first, then saliency; same Vision code as iOS `Focus`), so a face is never cut off.
/// The subject lands at (targetX, targetY) of the box when the image is wider than the box allows.
struct TVFocusArt: View {
    let url: String?
    var targetX: CGFloat = 0.5
    var targetY: CGFloat = 0.38
    var zoom: CGFloat = 1.0
    /// No face found: show the backdrop nearly whole like Android TV (Cane 24/12): no zoom, centred sideways, the unavoidable crop 1/4 off the top and 3/4 off the bottom.
    var wholeIfNoFace = false
    @State private var noFace = false
    @State private var loaded: (UIImage, CGPoint)?
    @State private var shown: String?
    var body: some View {
        ZStack {
            if let l = loaded, shown == url {
                GeometryReader { g in
                    let iw = l.0.size.width, ih = l.0.size.height
                    let whole = wholeIfNoFace && noFace
                    let sc = max(g.size.width / max(iw, 1), g.size.height / max(ih, 1)) * (whole ? 1 : zoom)
                    let sw = iw * sc, sh = ih * sc
                    let x = whole ? min(0, (g.size.width - sw) / 2) : min(0, max(g.size.width - sw, g.size.width * targetX - l.1.x * sw))
                    let y = whole ? min(0, (g.size.height - sh) * 0.25) : min(0, max(g.size.height - sh, g.size.height * targetY - l.1.y * sh))
                    Image(uiImage: l.0).resizable().frame(width: sw, height: sh).offset(x: x, y: y)
                }.clipped().transition(.opacity)
            } else { TVRemoteImage(url: url) }   // plain image until the subject is found
        }
        .task(id: url) {
            guard let url, let u = URL(string: url), let r = await FocusStore.shared.load(u) else { return }
            let face = wholeIfNoFace ? await Focus.hasFaceAsync(r.0) : true
            withAnimation(.easeInOut(duration: 0.3)) { loaded = r; noFace = !face; shown = url }
        }
    }
}
