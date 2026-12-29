import SwiftUI
import SafariServices

// "Orbo Glass" look (Cane 21/12): the web's Glass UI on iOS, with the system Liquid Glass on iOS 26+ (APP_SPEC 4.4a).

extension View {
    /// System Liquid Glass (iOS 26+), a frosted shape with a thin light edge before that.
    @ViewBuilder func glassFill<S: Shape>(_ shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape).overlay(shape.stroke(Color.white.opacity(0.2), lineWidth: 1))
        }
        #else
        self.background(.ultraThinMaterial, in: shape).overlay(shape.stroke(Color.white.opacity(0.2), lineWidth: 1))
        #endif
    }
    /// The 1 px white 20% glass edge of posters, episode cards and trailer cards (Cane picked "style 2" on 20/12).
    func glassEdge(_ radius: CGFloat = 16) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
    }
}

/// Round glass button (+ / check, ⋯).
struct GlassCircleButton: View {
    let icon: String
    var size: CGFloat = 50
    let action: () -> Void
    var body: some View {
        Button { Haptic.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: size * 0.4, weight: .semibold)).foregroundColor(.white)
                .frame(width: size, height: size).contentShape(Circle()).glassFill(Circle())
        }.buttonStyle(.plain)
    }
}

/// White pill "Play" (50 pt high).
struct GlassPlayPill: View {
    let title: String
    var wide = false
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "play.fill").font(.system(size: 16))
            Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
        }
        .foregroundColor(.black).padding(.horizontal, 28).frame(height: 50)
        .frame(minWidth: wide ? 240 : 190, maxWidth: wide ? .infinity : nil)
        .background(Color(white: 0.97), in: Capsule())
    }
}

/// Grey placeholder with a light band sweeping across (instead of a black screen while loading).
struct Shimmer: View {
    @State private var on = false
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.white.opacity(0.07)
                LinearGradient(colors: [.clear, Color.white.opacity(0.10), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.6).offset(x: on ? g.size.width : -g.size.width * 0.6)
            }.clipped()
        }
        .onAppear { withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { on = true } }
    }
}

/// Portrait poster without text (TMDB, language-less). Until it is known (or when there is none) the landscape art is used.
enum GlassArt {
    private static var memo: [String: String] = [:]   // imdb id -> url ("" = none)
    private static let lock = NSLock()   // url() runs on several tasks at once (hero art + background prefetch): the dictionary must never be mutated concurrently
    private static func get(_ k: String) -> String? { lock.lock(); defer { lock.unlock() }; return memo[k] }
    private static func put(_ k: String, _ v: String) { lock.lock(); memo[k] = v; lock.unlock() }
    static func url(_ m: Meta) async -> String? {
        guard m.id.hasPrefix("tt") else { return nil }
        if let v = get(m.id) { return v.isEmpty ? nil : v }
        let u = await TmdbDetail.textlessPoster(imdb: m.imdbID, series: m.isSeries)
        put(m.id, u ?? "")
        return u
    }
    static func cached(_ m: Meta) -> String? { get(m.id).flatMap { $0.isEmpty ? nil : $0 } }
    /// iPhone held upright: tall portrait art. iPad / landscape: the wide art.
    static var portraitDevice: Bool { UIDevice.current.userInterfaceIdiom == .phone }
}

struct PortraitArt: View {
    let meta: Meta
    let size: CGSize
    /// iPad detail: show the whole landscape picture (no zoom/crop) at the top, over a blurred copy of itself.
    var fit = false
    var stretch: CGFloat = 0
    @State private var url: String?
    init(meta: Meta, size: CGSize, fit: Bool = false, stretch: CGFloat = 0) { self.meta = meta; self.size = size; self.fit = fit; self.stretch = stretch; _url = State(initialValue: GlassArt.cached(meta)) }
    var body: some View {
        ZStack {
            Shimmer()   // grey with a light band while the picture loads (never a black screen)
            if GlassArt.portraitDevice, let u = url {
                CachedImage(url: u, maxPixel: 1400) { Color.clear }.frame(width: size.width, height: size.height).clipped()
            } else if fit {
                FitImage(url: meta.bgURL ?? "", size: size, stretch: stretch)
            } else {
                FocusImage(url: URL(string: meta.bgURL ?? ""), targetY: 0.38).frame(width: size.width, height: size.height).clipped()
            }
        }
        .frame(width: size.width, height: size.height).clipped()
        .task(id: meta.id) {
            guard GlassArt.portraitDevice, url == nil, let u = await GlassArt.url(meta) else { return }
            withAnimation(.easeIn(duration: 0.3)) { url = u }
        }
    }
}

/// Pull down past the top: the art stretches with the finger (no black above it); scrolling up: it moves up slower than the page.
struct HeroStretch: ViewModifier {
    @ObservedObject var scroll: ScrollState
    let height: CGFloat
    func body(content: Content) -> some View {
        let y = scroll.y
        content.scaleEffect(y < 0 ? 1 + (-y / max(1, height)) : 1, anchor: .top).offset(y: y < 0 ? y : y * 0.45)
    }
}

/// Home hero. Pages are stacked, not side by side: the next picture waits under the current one, 46 pt to the side. Swiping moves the
/// current picture away and fades it out while the next one slides in and fades in; logo, text and buttons don't move, they fade out in
/// place and the new ones fade in (same as the web's Orbo Glass).
struct GlassHeroPager: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var scroll: ScrollState
    let heroes: [Meta]
    let size: CGSize
    let height: CGFloat
    @State private var cur = 0
    @State private var nk = 1
    @State private var prog: CGFloat = 0
    @State private var pdir: CGFloat = 1
    @State private var busy = false
    @State private var dragging = false
    @State private var infoIdx = 0
    @State private var infoAlpha = 1.0
    @State private var dotIdx = 0
    @State private var fill: CGFloat = 0
    private let slide = 8.0
    private var n: Int { heroes.count }
    private var center: Bool { GlassArt.portraitDevice && size.height > size.width }

    private func open(_ m: Meta) {
        Haptic.select()
        if AppState.isPad { app.padDetail = m } else { Nav.shared.homePath.append(m) }
    }

    private func hero(_ i: Int) -> Meta { heroes[((i % n) + n) % n] }

    var body: some View {
        ZStack(alignment: .bottom) {
            if n == 0 {
                Shimmer()
            } else {
                Group {
                    ZStack {
                        Color.black
                        ForEach(layers, id: \.self) { i in artLayer(i) }
                        // like the web's backdrop-filter: a system blur of whatever is behind (the picture) that grows over the lower 54 %
                        Rectangle().fill(.regularMaterial).environment(\.colorScheme, .dark)
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0.46), .init(color: .black, location: 0.78)], startPoint: .top, endPoint: .bottom))
                            .allowsHitTesting(false)
                            .zIndex(3)   // above the art layers (they use zIndex 1-2), otherwise the picture covers blur + scrim
                        LinearGradient(stops: [
                            .init(color: .black.opacity(0.42), location: 0), .init(color: .clear, location: 0.2), .init(color: .clear, location: 0.38),
                            .init(color: .black.opacity(0.6), location: 0.6), .init(color: .black.opacity(0.86), location: 0.8), .init(color: .black, location: 1),
                        ], startPoint: .top, endPoint: .bottom).allowsHitTesting(false).zIndex(4)
                    }
                    .frame(width: size.width, height: height)
                    .contentShape(Rectangle())
                    .onTapGesture { open(hero(cur)) }   // a plain tap only: a swipe (even a short one) never opens the page
                }
                .modifier(HeroStretch(scroll: scroll, height: height))
                info(hero(infoIdx)).id(hero(infoIdx).id).opacity(infoAlpha)
                if n > 1 { dots.padding(.bottom, 14).allowsHitTesting(false) }
            }
        }
        .frame(width: size.width, height: height)
        .overlay(HeroPan(onChanged: { dragChanged($0) }, onEnded: { dragEnded($0, $1) }).allowsHitTesting(false))
        .task(id: heroes.map { $0.id }) { reset(); await auto() }
        // the first hero is already loading; the others are fetched quietly one by one afterwards so a swipe never meets an empty picture
        .task(id: heroes.map { $0.id }) {
            guard GlassArt.portraitDevice, n > 1 else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            for m in heroes.dropFirst() {
                if Task.isCancelled { return }
                if let u = await GlassArt.url(m) { _ = await ImageLoader.load(u, maxPixel: 1400) }
            }
        }
    }

    private var layers: [Int] { n > 1 && nk != cur ? [cur, nk] : [cur] }

    private func artLayer(_ i: Int) -> some View {
        let isCur = i == cur
        let o: Double = isCur ? Double(max(0, 1 - prog * 2.2)) : Double(min(1, prog * 1.15))
        let x: CGFloat = isCur ? -pdir * prog * 0.38 * size.width : pdir * (1 - prog) * 46
        return PortraitArt(meta: hero(i), size: CGSize(width: size.width, height: height))
            .opacity(o).offset(x: x).zIndex(isCur ? 2 : 1)
    }

    private func info(_ m: Meta) -> some View {
        VStack(alignment: center ? .center : .leading, spacing: 10) {
            LogoView(meta: m, maxWidth: center ? 290 : 320, maxHeight: center ? 110 : 120, font: .system(size: 34, weight: .heavy), alignment: center ? .center : .leading)
            HStack(spacing: 6) {
                Text(([m.isSeries ? app.tr("Phim bộ", "TV Show") : app.tr("Phim", "Movie")] + (m.genres ?? []).prefix(2)).joined(separator: " · "))
                    .font(.system(size: 16)).foregroundColor(.white.opacity(0.92))
                if let r = m.imdbRating { IMDbBadge(rating: r) }
            }
            if let d = m.description, !d.isEmpty {
                Text(d).font(.system(size: 15)).foregroundColor(.white.opacity(0.94)).shadow(color: .black.opacity(0.75), radius: 5, y: 1).shadow(color: .black.opacity(0.5), radius: 1).lineLimit(2).multilineTextAlignment(center ? .center : .leading)
                    .frame(maxWidth: 520, alignment: center ? .center : .leading)
            }
            HStack(spacing: 12) {
                Button { open(m) } label: { GlassPlayPill(title: app.t("play")) }.buttonStyle(.plain)
                GlassCircleButton(icon: app.inWatchlist(m) ? "checkmark" : "plus") { app.toggleWatchlist(m) }
            }.padding(.top, 2)
        }
        .padding(.horizontal, 22).padding(.bottom, 46)
        .frame(maxWidth: .infinity, alignment: center ? .center : .leading)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<n, id: \.self) { i in
                let d = abs(i - dotIdx)
                if i == dotIdx {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.3))
                        Capsule().fill(Color.white).frame(width: 28 * fill)
                    }.frame(width: 28, height: 6)
                } else {
                    Circle().fill(Color.white.opacity(0.4)).frame(width: d > 3 ? 3.5 : 6, height: d > 3 ? 3.5 : 6)
                }
            }
        }.animation(.easeInOut(duration: 0.25), value: dotIdx)
    }

    // MARK: motion

    private func reset() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { cur = 0; nk = n > 1 ? 1 : 0; prog = 0; busy = false; infoIdx = 0; infoAlpha = 1; dotIdx = 0 }
        restartFill()
    }

    private func restartFill() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { fill = 0 }
        DispatchQueue.main.async { withAnimation(.linear(duration: slide)) { fill = 1 } }
    }

    private func auto() async {
        guard n > 1 else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(slide * 1_000_000_000))
            if Task.isCancelled { return }
            if !dragging && !busy { go(1) }
        }
    }

    /// Finish a change to the next (dir +1) / previous (dir -1) page from wherever the swipe left it.
    private func go(_ dir: CGFloat) {
        guard n > 1, !busy else { return }
        busy = true
        pdir = dir
        nk = ((cur + (dir > 0 ? 1 : -1)) % n + n) % n
        dotIdx = nk; restartFill()
        let target = nk
        withAnimation(.easeOut(duration: 0.1)) { infoAlpha = 0 }
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.52)) { prog = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { infoIdx = target; withAnimation(.easeOut(duration: 0.22)) { infoAlpha = 1 } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.54) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { cur = target; nk = (target + 1) % n; prog = 0; pdir = 1 }
            busy = false
        }
    }

    private func back() {
        busy = true
        withAnimation(.easeOut(duration: 0.32)) { prog = 0; infoAlpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { nk = (cur + 1) % n; pdir = 1 }
            busy = false
        }
    }

    private func dragChanged(_ dx: CGFloat) {
        guard n > 1, !busy else { return }
        dragging = true
        pdir = dx < 0 ? 1 : -1
        nk = ((cur + (dx < 0 ? 1 : -1)) % n + n) % n
        let t = min(1, abs(dx) / (size.width * 0.75))
        var tx = Transaction(); tx.disablesAnimations = true
        withTransaction(tx) { prog = t; infoAlpha = Double(max(0, 1 - t * 8)) }
    }

    private func dragEnded(_ dx: CGFloat, _ predicted: CGFloat) {
        defer { dragging = false }
        guard dragging, n > 1, !busy else { return }
        let fast = abs(predicted) > 160 && abs(dx) > 30
        if prog > 0.28 || fast { Haptic.select(); go(pdir) } else { back() }
    }
}

/// Horizontal pan for the hero pager. It lives in UIKit on the enclosing scroll view and only begins when the finger moves mostly sideways,
/// so a vertical swipe on the hero always scrolls the page (a SwiftUI DragGesture there swallowed it).
struct HeroPan: UIViewRepresentable {
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat) -> Void   // translation x, predicted end x

    func makeCoordinator() -> Coord { Coord(self) }
    func makeUIView(context: Context) -> Host { let v = Host(); v.coord = context.coordinator; v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: Host, context: Context) { context.coordinator.parent = self }

    final class Host: UIView {
        weak var coord: Coord?
        private weak var attached: UIView?
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let c = coord else { return }
            if window == nil { if let a = attached, let p = c.pan { a.removeGestureRecognizer(p) }; attached = nil; return }
            guard attached == nil else { return }
            var v: UIView? = superview
            while let x = v, !(x is UIScrollView) { v = x.superview }
            guard let target = v ?? superview else { return }
            let pan = UIPanGestureRecognizer(target: c, action: #selector(Coord.handle(_:)))
            pan.delegate = c; pan.cancelsTouchesInView = false
            c.host = self; c.pan = pan
            target.addGestureRecognizer(pan); attached = target
        }
    }

    final class Coord: NSObject, UIGestureRecognizerDelegate {
        var parent: HeroPan
        weak var host: UIView?
        var pan: UIPanGestureRecognizer?
        init(_ p: HeroPan) { parent = p }
        @objc func handle(_ g: UIPanGestureRecognizer) {
            let dx = g.translation(in: g.view).x
            switch g.state {
            case .began, .changed: parent.onChanged(dx)
            case .ended: parent.onEnded(dx, dx + g.velocity(in: g.view).x * 0.25)
            case .cancelled, .failed: parent.onEnded(0, 0)
            default: break
            }
        }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer, let h = host else { return false }
            let v = p.velocity(in: h)
            return abs(v.x) > abs(v.y) * 1.2 && h.bounds.contains(p.location(in: h))
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Detail art: tall portrait poster without text; scrolls up at half speed, stretches when pulled down past the top.
struct DetailArt: View {
    let meta: Meta
    let width: CGFloat
    let height: CGFloat
    var patch: CGRect? = nil   // iPad: the logo's blur ellipse in the block's own space (see LogoPatchKey)
    var body: some View {
        GeometryReader { g in
            let minY = g.frame(in: .named("dscroll")).minY
            let stretch = max(0, minY)
            let dy: CGFloat = minY > 0 ? -minY : -minY * 0.5   // the art's own drift (half speed): the blurred copy lives inside the art, so the ellipse is moved back by it and ends up exactly behind the logo
            Group {
                if AppState.isPad { WideDetailArt(meta: meta, size: CGSize(width: width, height: height + stretch), patch: patch?.offsetBy(dx: 0, dy: -dy), stretch: stretch, fadeBottom: height - dy) }
                else { PortraitArt(meta: meta, size: CGSize(width: width, height: height + stretch), fit: !GlassArt.portraitDevice, stretch: stretch) }
            }
            .offset(y: minY > 0 ? -minY : -minY * 0.5)
        }
        .frame(width: width, height: height)
    }
}

/// iPad detail: landscape art in the right ~74 % (30 pt of its right edge off screen), cropped sideways around the subject (faces, else saliency),
/// fading to the page colour on its left edge and at the bottom, so the text column never covers a face. Same as the Android tablet page.
struct WideDetailArt: View {
    let meta: Meta
    let size: CGSize
    var patch: CGRect? = nil   // blur ellipse (art space); the picture itself is blurred inside it, like Android (no material = no grey tint)
    var stretch: CGFloat = 0   // pulled down past the top: `size` is the resting size + this
    var fadeBottom: CGFloat? = nil   // where the visible slot ends in this view's own space: the art drifts at half speed, so the fade to the page colour must end there (not at the art's own bottom, which sinks under the next section and left a hard line)
    @State private var scrim: CGFloat = 0.4
    /// The picture is laid out at the RESTING size (subject placement, crop) and the whole thing is then scaled about the top-centre by the pull,
    /// so a pull zooms it straight down: the horizontal centre never moves (laying it out again at the taller size shifted it sideways) and no edge shows a gap.
    @ViewBuilder private var art: some View {
        let rest = CGSize(width: size.width, height: max(1, size.height - stretch))
        let k = size.height / rest.height
        ZStack { Shimmer(); FocusImage(url: URL(string: meta.bgURL ?? ""), targetY: 0.38, targetX: 0.58) }
            .frame(width: rest.width, height: rest.height).clipped()
            .scaleEffect(k, anchor: .top)
            .frame(width: size.width, height: size.height, alignment: .top).clipped()
    }
    var body: some View {
        art
            .overlay {
                if let p = patch {
                    art.blur(radius: 22)
                        .mask {
                            ZStack {
                                RadialGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.55), .init(color: .clear, location: 1)], center: .center, startRadius: 0, endRadius: p.width / 2)
                                    .frame(width: p.width, height: p.width).scaleEffect(x: 1, y: p.height / p.width).frame(width: p.width, height: p.height)
                                    .position(x: p.midX, y: p.midY)
                            }
                            .frame(width: size.width, height: size.height)
                        }
                }
            }
            // Apple TV style: only a gentle dark fade at the bottom, plus a soft scrim behind the text whose strength follows how bright the picture is there
            .overlay(alignment: .top) { LinearGradient(stops: [.init(color: .clear, location: 0.48), .init(color: .black.opacity(0.55), location: 0.78), .init(color: Theme.bg, location: 1)], startPoint: .top, endPoint: .bottom).frame(height: fadeBottom ?? size.height) }
            .overlay(alignment: .top) { RadialGradient(colors: [.black.opacity(scrim), .clear], center: .bottomLeading, startRadius: 0, endRadius: size.width * 0.62).frame(height: fadeBottom ?? size.height) }   // same radius as Android
            .background(Theme.bg).clipped()
            .task(id: meta.bgURL) {
                guard let s = meta.bgURL, let u = URL(string: s), let (img, _) = await FocusStore.shared.load(u) else { return }
                let c = ArtLumCalc.region(img)
                scrim = min(0.62, max(0.18, 0.12 + (0.299 * c.r + 0.587 * c.g + 0.114 * c.b) * 0.85))
                let l0 = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
                ArtLum.shared.set(meta.id, l0 * (1 - min(0.62, max(0.18, 0.12 + l0 * 0.85)) * 0.9))   // brightness the text really sits on, after the scrim
            }
    }
}

/// Brightness (0...1) of the picture behind the text (bottom left); the logo compares its own brightness with it.
struct RGB { var r: CGFloat, g: CGFloat, b: CGFloat }
final class ArtLum: ObservableObject {
    static let shared = ArtLum()
    @Published var lum: [String: CGFloat] = [:]
    func set(_ id: String, _ v: CGFloat) { DispatchQueue.main.async { self.lum[id] = v } }
}
enum ArtLumCalc {
    private static func mean(_ cg: CGImage, alphaOnly: Bool) -> RGB? {
        let w = 24, h = 12
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sr: CGFloat = 0, sg: CGFloat = 0, sb: CGFloat = 0, n: CGFloat = 0
        for i in 0..<(w * h) {
            let a = CGFloat(px[i * 4 + 3]) / 255
            if alphaOnly && a < 0.5 { continue }
            let k = alphaOnly ? max(a, 0.001) : 1   // premultiplied: undo for logos
            sr += CGFloat(px[i * 4]) / 255 / k; sg += CGFloat(px[i * 4 + 1]) / 255 / k; sb += CGFloat(px[i * 4 + 2]) / 255 / k; n += 1
        }
        return n > 0 ? RGB(r: sr / n, g: sg / n, b: sb / n) : nil
    }
    /// bottom-left part of a picture (x 5-50 %, y 45-100 %)
    static func region(_ img: UIImage) -> RGB {
        let fallback = RGB(r: 0.4, g: 0.4, b: 0.4)
        guard let cg = img.cgImage else { return fallback }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        guard let c = cg.cropping(to: CGRect(x: w * 0.05, y: h * 0.45, width: w * 0.45, height: h * 0.55)) else { return fallback }
        return mean(c, alphaOnly: false) ?? fallback
    }
    /// brightness of the visible pixels of a logo
    static func logo(_ img: UIImage) -> RGB? { img.cgImage.flatMap { mean($0, alphaOnly: true) } }
}

/// Trailer opened full screen (Safari view on the YouTube page).
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ v: SFSafariViewController, context: Context) {}
}

/// Filter chip: the chosen one white with black text, the others glass.
@ViewBuilder func glassChip(_ title: String, on: Bool) -> some View {
    if on {
        Text(title).font(.footnote.weight(.semibold)).foregroundColor(.black).padding(.horizontal, 16).padding(.vertical, 7).background(Color.white, in: Capsule())
    } else {
        Text(title).font(.footnote.weight(.medium)).foregroundColor(.white).padding(.horizontal, 16).padding(.vertical, 7).glassFill(Capsule())
    }
}


/// The whole picture, not cropped: fitted to the width at the top, a blurred copy of it fills the rest (iPad detail art).
struct FitImage: View {
    let url: String
    let size: CGSize
    var stretch: CGFloat = 0
    @State private var img: UIImage?
    var body: some View {
        ZStack(alignment: .top) {
            if let img {
                let h = size.width * img.size.height / max(1, img.size.width)
                let k = 1 + stretch / max(1, h)   // pulled down: the picture grows like before (anchored at the top)
                Image(uiImage: img).resizable().scaledToFill().frame(width: size.width, height: size.height).blur(radius: 40).overlay(Color.black.opacity(0.35)).clipped()
                Image(uiImage: img).resizable().scaledToFit().frame(width: size.width)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .scaleEffect(k, anchor: .top)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top).clipped()
        .task(id: url) {
            guard !url.isEmpty else { return }
            if let c = ImageLoader.cached(url, 1800) { img = c; return }
            if let l = await ImageLoader.load(url, maxPixel: 1800) { withAnimation(.easeIn(duration: 0.3)) { img = l } }
        }
    }
}
