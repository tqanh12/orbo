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
    static var memo: [String: String] = [:]   // imdb id -> url ("" = none)
    static func url(_ m: Meta) async -> String? {
        guard m.id.hasPrefix("tt") else { return nil }
        if let v = memo[m.id] { return v.isEmpty ? nil : v }
        let u = await TmdbDetail.textlessPoster(imdb: m.imdbID, series: m.isSeries)
        memo[m.id] = u ?? ""
        return u
    }
    static func cached(_ m: Meta) -> String? { memo[m.id].flatMap { $0.isEmpty ? nil : $0 } }
    /// iPhone held upright: tall portrait art. iPad / landscape: the wide art.
    static var portraitDevice: Bool { UIDevice.current.userInterfaceIdiom == .phone }
}

struct PortraitArt: View {
    let meta: Meta
    let size: CGSize
    @State private var url: String?
    init(meta: Meta, size: CGSize) { self.meta = meta; self.size = size; _url = State(initialValue: GlassArt.cached(meta)) }
    var body: some View {
        ZStack {
            Shimmer()   // grey with a light band while the picture loads (never a black screen)
            if GlassArt.portraitDevice, let u = url {
                CachedImage(url: u, maxPixel: 1400) { Color.clear }.frame(width: size.width, height: size.height).clipped()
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
    @State private var axis = 0   // 0 undecided, 1 horizontal, 2 vertical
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
        .simultaneousGesture(drag)
        .task(id: heroes.map { $0.id }) { reset(); await auto() }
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

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                guard n > 1, !busy else { return }
                if axis == 0 { axis = abs(v.translation.width) > abs(v.translation.height) ? 1 : 2 }
                guard axis == 1 else { return }
                dragging = true
                let dx = v.translation.width
                pdir = dx < 0 ? 1 : -1
                nk = ((cur + (dx < 0 ? 1 : -1)) % n + n) % n
                let t = min(1, abs(dx) / (size.width * 0.75))
                var tx = Transaction(); tx.disablesAnimations = true
                withTransaction(tx) { prog = t; infoAlpha = Double(max(0, 1 - t * 8)) }
            }
            .onEnded { v in
                defer { axis = 0; dragging = false }
                guard axis == 1, n > 1, !busy else { return }
                let fast = abs(v.predictedEndTranslation.width) > 160 && abs(v.translation.width) > 30
                if prog > 0.28 || fast { Haptic.select(); go(pdir) } else { back() }
            }
    }
}

/// Detail art: tall portrait poster without text; scrolls up at half speed, stretches when pulled down past the top.
struct DetailArt: View {
    let meta: Meta
    let width: CGFloat
    let height: CGFloat
    var body: some View {
        GeometryReader { g in
            let minY = g.frame(in: .named("dscroll")).minY
            let stretch = max(0, minY)
            PortraitArt(meta: meta, size: CGSize(width: width, height: height + stretch))
                .offset(y: minY > 0 ? -minY : -minY * 0.5)
        }
        .frame(width: width, height: height)
    }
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
