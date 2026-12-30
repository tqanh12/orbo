import SwiftUI
import Vision

/// Finds the subject of an image (faces first, then attention saliency) so landscape art can be cropped for a portrait screen.
enum Focus {
    /// One Vision job at a time on a private queue (parallel saliency jobs on full-size art could exhaust memory on first launch).
    static let queue = DispatchQueue(label: "orbo.focus", qos: .userInitiated)

    static func pointAsync(_ img: UIImage) async -> CGPoint {
        await withCheckedContinuation { c in
            queue.async { autoreleasepool { c.resume(returning: point(img)) } }
        }
    }

    private static func small(_ img: UIImage) -> CGImage? {
        let maxSide: CGFloat = 480
        let s = min(1, maxSide / max(img.size.width, img.size.height, 1))
        let size = CGSize(width: max(1, img.size.width * s), height: max(1, img.size.height * s))
        let fmt = UIGraphicsImageRendererFormat.default(); fmt.scale = 1; fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }

    /// Whether Vision finds a face (tvOS hero: a picture without a face is shown nearly whole instead of being cropped around a guess).
    static func hasFaceAsync(_ img: UIImage) async -> Bool {
        await withCheckedContinuation { c in
            queue.async { autoreleasepool {
                guard let cg = small(img) else { c.resume(returning: false); return }
                let r = VNDetectFaceRectanglesRequest()
                try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([r])
                c.resume(returning: !(r.results ?? []).isEmpty)
            } }
        }
    }

    /// Normalised point, origin top-left.
    static func point(_ img: UIImage) -> CGPoint {
        guard let cg = small(img) else { return CGPoint(x: 0.5, y: 0.4) }
        let faces = VNDetectFaceRectanglesRequest()
        let sal = VNGenerateAttentionBasedSaliencyImageRequest()
        let h = VNImageRequestHandler(cgImage: cg, options: [:])
        try? h.perform([faces, sal])
        if let f = faces.results, !f.isEmpty {
            let big = f.sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }.prefix(2)
            let r = big.map { $0.boundingBox }.reduce(CGRect.null) { $0.union($1) }
            return CGPoint(x: r.midX, y: 1 - r.midY)
        }
        if let o = (sal.results?.first as? VNSaliencyImageObservation)?.salientObjects?.first {
            return CGPoint(x: o.boundingBox.midX, y: 1 - o.boundingBox.midY)
        }
        return CGPoint(x: 0.5, y: 0.4)
    }
}

actor FocusStore {
    static let shared = FocusStore()
    private var cache: [URL: (UIImage, CGPoint)] = [:]
    func load(_ url: URL) async -> (UIImage, CGPoint)? {
        if let c = cache[url] { return c }
        guard let (d, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: d) else { return nil }
        let p = await Focus.pointAsync(img)
        cache[url] = (img, p)
        if cache.count > 40 { cache.removeValue(forKey: cache.keys.first!) }
        return (img, p)
    }
}

/// Fills its frame with the image, placing the detected subject at (centre, targetY).
struct FocusLayout: View {
    let image: UIImage
    let focal: CGPoint
    var targetY: CGFloat = 0.4
    var targetX: CGFloat = 0.5
    var body: some View {
        GeometryReader { g in
            let iw = image.size.width, ih = image.size.height
            let scale = max(g.size.width / max(iw, 1), g.size.height / max(ih, 1))
            let sw = iw * scale, sh = ih * scale
            let x = min(0, max(g.size.width - sw, g.size.width * targetX - focal.x * sw))
            let y = min(0, max(g.size.height - sh, g.size.height * targetY - focal.y * sh))
            Image(uiImage: image).resizable().frame(width: sw, height: sh).offset(x: x, y: y)
        }.clipped()
    }
}

struct FocusImage: View {
    let url: URL?
    /// Tried in order only when the url before it fails (a failed or missing picture no longer leaves the card empty for good); a better url arriving later replaces the shown one without flashing.
    var fallbacks: [String?] = []
    var targetY: CGFloat = 0.4
    var targetX: CGFloat = 0.5
    @State private var loaded: (UIImage, CGPoint)?
    var body: some View {
        ZStack {
            if let l = loaded { FocusLayout(image: l.0, focal: l.1, targetY: targetY, targetX: targetX).transition(.opacity) }
        }
        .task(id: ([url?.absoluteString] + fallbacks).compactMap { $0 }.joined(separator: "|")) {
            let list = ([url] + fallbacks.map { $0.flatMap { URL(string: $0) } }).compactMap { $0 }
            for u in list {
                if let r = await FocusStore.shared.load(u) { withAnimation(.easeIn(duration: 0.3)) { loaded = r }; return }
            }
        }
    }
}

extension Meta {
    /// Landscape art (no title text): the addon's background, else metahub's background for IMDb ids, else the poster.
    var bgURL: String? {
        if let b = background, !b.isEmpty { return b.hiRes }
        if id.hasPrefix("tt") { return "https://images.metahub.space/background/medium/\(imdbID)/img" }
        return poster
    }
}
