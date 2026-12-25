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
    @State private var got: (link: String, art: Art)?

    /// A picture ready to draw, with where its subject is.
    final class Art {
        let image: UIImage, point: CGPoint, face: Bool
        init(image: UIImage, point: CGPoint, face: Bool) { self.image = image; self.point = point; self.face = face }
    }
    /// The last pictures. A page is built anew every time its tab is opened, so its picture has to be in place from the first frame.
    private static let ready: NSCache<NSString, Art> = { let c = NSCache<NSString, Art>(); c.totalCostLimit = 140 << 20; return c }()

    private static func load(_ link: String) async -> Art? {
        if let a = ready.object(forKey: link as NSString) { return a }
        #if DEBUG
        if let s = TVTest.env["ORBO_ARTWAIT"], let n = Double(s) { try? await Task.sleep(nanoseconds: UInt64(n * 1e9)) }
        #endif
        guard let u = URL(string: link), let (raw, point) = await FocusStore.shared.load(u) else { return nil }
        let face = await Focus.hasFaceAsync(raw)
        // decoded here, not while the page is being drawn; never larger than the screen
        let k = await min(1, 1920 * UIScreen.main.scale / max(raw.size.width, 1))
        let image = await raw.byPreparingThumbnail(ofSize: CGSize(width: raw.size.width * k, height: raw.size.height * k)) ?? raw
        let a = Art(image: image, point: point, face: face)
        ready.setObject(a, forKey: link as NSString, cost: Int(image.size.width * image.scale * image.size.height * image.scale) * 4)
        return a
    }

    var body: some View {
        let link = TVImages.link(url)
        // Never the plain picture first: it is cropped differently, so it would jump when the subject is found (Cane 25/12)
        let now = link.flatMap { l in Self.ready.object(forKey: l as NSString).map { (link: l, art: $0) } } ?? got
        ZStack {
            Color.clear
            if let now { picture(now.art).id(now.link).transition(.opacity) }
        }
        .task(id: link) {
            guard let link else { got = nil; return }
            guard let a = await Self.load(link), !Task.isCancelled else { return }
            if got == nil, now?.link == link { got = (link, a) } else { withAnimation(.easeInOut(duration: 0.3)) { got = (link, a) } }
        }
    }

    private func picture(_ a: Art) -> some View {
        GeometryReader { g in
            let iw = a.image.size.width, ih = a.image.size.height
            let whole = wholeIfNoFace && !a.face
            let sc = max(g.size.width / max(iw, 1), g.size.height / max(ih, 1)) * (whole ? 1 : zoom)
            let sw = iw * sc, sh = ih * sc
            let x = whole ? min(0, (g.size.width - sw) / 2) : min(0, max(g.size.width - sw, g.size.width * targetX - a.point.x * sw))
            let y = whole ? min(0, (g.size.height - sh) * 0.25) : min(0, max(g.size.height - sh, g.size.height * targetY - a.point.y * sh))
            Image(uiImage: a.image).resizable().frame(width: sw, height: sh).offset(x: x, y: y)
        }.clipped()
    }
}
