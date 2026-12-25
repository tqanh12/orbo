import SwiftUI
import CoreText

let ROW_PAD: CGFloat = 48 * U

extension String {
    /// TMDB backdrops at full size for the big hero (w1280/w780 -> original).
    var tvHQ: String { replacingOccurrences(of: #"/t/p/w\d+/"#, with: "/t/p/original/", options: .regularExpression) }
}

/// Movement curves of the Samsung / LG app (`style.css`): rows, posters inside a row, focus zoom.
let TV_ROWS = Animation.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.3 * tvSlow)
let TV_RAIL = Animation.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.24 * tvSlow)
/// The simulator test draws the slides slowly, so that a screenshot catches them half way.
private let tvSlow: Double = {
    #if DEBUG
    if let s = TVTest.env["ORBO_SLOW"], let n = Double(s) { return n }
    #endif
    return 1
}()
/// Slides a whole block of rows or posters as one picture. A plain `offset` gives every poster a new place instead,
/// and then only the posters that animate something of their own glide while the others jump (Apple TV, Cane 25/12).
private struct TVSlide: GeometryEffect {
    var animatableData: AnimatablePair<CGFloat, CGFloat>
    init(_ x: CGFloat, _ y: CGFloat) { animatableData = .init(x, y) }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: animatableData.first, y: animatableData.second)) }
}
extension View {
    func tvSlide(x: CGFloat = 0, y: CGFloat = 0, _ a: Animation) -> some View { modifier(TVSlide(x, y)).animation(a, value: x).animation(a, value: y) }
}
let TV_ZOOM = Animation.easeOut(duration: 0.16)

// MARK: Page tint behind the Home hero (Orbo Cinema; same as Samsung / LG and Android TV `TvGlow`, Cane 24/12)

/// The hero backdrop's main colour (never brighter than ~45 %) and a blurred copy of it, shown in the top part of the page and fading to black.
@MainActor final class TVGlow: ObservableObject {
    static let shared = TVGlow()
    @Published var color = Color.black
    @Published var url: String?
    func load(_ u: String?) async {
        url = u
        guard let u, let link = URL(string: u.replacingOccurrences(of: #"/t/p/(w\d+|original)/"#, with: "/t/p/w300/", options: .regularExpression)),
              let (d, _) = try? await URLSession.shared.data(from: link), let cg = UIImage(data: d)?.cgImage else { return }
        var px = [UInt8](repeating: 0, count: 16 * 16 * 4)
        px.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        var r = 0.0, g = 0.0, b = 0.0
        for i in 0..<256 { r += Double(px[i * 4]); g += Double(px[i * 4 + 1]); b += Double(px[i * 4 + 2]) }
        r /= 256 * 255; g /= 256 * 255; b /= 256 * 255
        let k = 0.45 / max(r, g, b, 0.45)
        color = Color(red: r * k, green: g * k, blue: b * k)
    }
}

struct TVGlowLayer: View {
    @ObservedObject private var glow = TVGlow.shared
    let visible: Bool
    var body: some View {
        GeometryReader { g in
            ZStack {
                if let u = glow.url { TVRemoteImage(url: u).frame(width: g.size.width, height: g.size.height * 0.8).clipped().blur(radius: 60) }
                Rectangle().fill(glow.color.opacity(0.72))
                LinearGradient(stops: [.init(color: .black.opacity(0.15), location: 0), .init(color: .black.opacity(0.55), location: 0.55), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
            }.frame(width: g.size.width, height: g.size.height * 0.8).clipped()
        }.ignoresSafeArea().opacity(visible ? 1 : 0).animation(.easeInOut(duration: 0.6), value: visible).animation(.easeInOut(duration: 0.8), value: glow.color).allowsHitTesting(false)
    }
}

// MARK: Main screen

/// Menu + page. `TVNav` holds what is selected and handles every key; the views below only draw it (no Button, no .focusable, see TVRemote.swift).
struct TVMain: View {
    @EnvironmentObject var tv: TVState
    @StateObject private var nav: TVNav
    init(tv: TVState) { _nav = StateObject(wrappedValue: TVNav(tv)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            Group {
                if let h = nav.homePage {
                    if nav.cine { TVSpotHomePage(p: h).id(h.filter ?? "home") } else { TVCinemaHomePage(p: h).id(h.filter ?? "home") }
                } else if nav.tab == .search { TVSearchPage(p: nav.search, cine: nav.cine)
                } else if nav.tab == .list { TVListPage(p: nav.list, cine: nav.cine) }
            }
            // Settings has the normal tvOS focus. It is only there while its tab is open: a page hidden with opacity 0 stays unknown to VoiceOver when it is shown again
            if nav.tab == .settings {
                TVSettingsPage(active: nav.settingsActive, covered: nav.covered, keep: nav.settings, cine: nav.cine, onLeave: { nav.toMenu() }).disabled(!nav.settingsActive)
            }
            if nav.cine { TVSideMenu(nav: nav) } else { TVTopBar(nav: nav) }
            if nav.zone == .avatar { TVAvatarMenu(row: nav.avatarRow).transition(.opacity) }
            TVRemoteCatcher(active: nav.remoteActive, onKey: { k, held in nav.key(k, held: held) }, spoken: { nav.spoken }, place: { nav.place }).frame(width: 2, height: 2)
            TVStackHost()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: nav.zone == .avatar)
        .onExitCommand { nav.key(.back, held: false) }   // title pages and Settings, further in, take their own
        .onChange(of: tv.stack.isEmpty) { _, empty in nav.cover(!empty) }
        .onChange(of: tv.reloadTick) { _, _ in nav.profileChanged() }
        .onReceive(tv.$current.dropFirst().debounce(for: .milliseconds(300), scheduler: RunLoop.main)) { _ in nav.profileChanged() }
        .onAppear { AddonClient.cineLang = tv.lang }
        .onDisappear { TVTrailers.shared.stop() }
    }
}

/// Orbo Cinema: avatar, centred tabs, wordmark.
struct TVTopBar: View {
    @EnvironmentObject var tv: TVState
    @ObservedObject var nav: TVNav
    var body: some View {
        let menu = nav.zone == .menu
        ZStack {
            HStack {
                let f = menu && nav.at == nil
                HStack(spacing: 8) {
                    TVMascot(index: tv.current?.avatar ?? 0, size: 68)
                    Image(systemName: "arrowtriangle.down.fill").font(.system(size: 13)).foregroundColor(.white.opacity(0.9)).frame(width: 36)
                }.padding(10).background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(f ? 0.22 : 0))).scaleEffect(f ? 1.08 : 1)
                Spacer()
                TVWordmark(size: 52)
            }.padding(.horizontal, 80)
            HStack(spacing: 12) {
                ForEach(nav.tabs, id: \.self) { t in
                    let f = menu && nav.at == t, sel = nav.tab == t
                    Group {
                        if t == .search || t == .settings { Image(systemName: t.icon).font(.system(size: 36, weight: .semibold)).padding(.horizontal, 28) }
                        else { Text(tv.t(t.label)).font(.system(size: 34, weight: f || sel ? .bold : .medium)).lineLimit(1).fixedSize().padding(.horizontal, 36) }
                    }
                    .frame(height: 76).foregroundColor(f ? .black : .white.opacity(sel ? 1 : 0.75))
                    .background(Capsule().fill(Color.white.opacity(f ? 1 : sel ? 0.2 : 0))).scaleEffect(f ? 1.04 : 1)
                }
            }
        }
        .frame(width: 1920, height: 128).animation(TV_ZOOM, value: nav.at).animation(TV_ZOOM, value: nav.zone)
    }
}

/// Avatar menu: switch profile, sign out. Back closes it.
struct TVAvatarMenu: View {
    @EnvironmentObject var tv: TVState
    let row: Int
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.6)
            VStack(spacing: 0) {
                item(0, AnyView(TVMascot(index: tv.current?.avatar ?? 0, size: 84)), tv.current?.name ?? "", tv.t("switchProfile"))
                item(1, AnyView(Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 44)).frame(width: 84, height: 84)), tv.t("signOut"), nil)
            }
            .padding(20).frame(width: 660).background(RoundedRectangle(cornerRadius: 32).fill(Color(red: 0.149, green: 0.157, blue: 0.2).opacity(0.97)))
            .offset(x: 68, y: 40)
        }
    }
    private func item(_ i: Int, _ icon: AnyView, _ title: String, _ sub: String?) -> some View {
        HStack(spacing: 28) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 38, weight: .semibold)).lineLimit(1)
                if let sub { Text(sub).font(.system(size: 30, weight: .medium)).opacity(0.7).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 24).padding(.vertical, 20).foregroundColor(row == i ? .black : .white).background(RoundedRectangle(cornerRadius: 24).fill(row == i ? Color.white : .clear))
    }
}

// MARK: Posters

/// What a poster shows; the row or grid that draws it decides size and place.
struct TVPosterFace: View {
    let m: Meta
    var progress: Double?
    var badge: String?
    let w: CGFloat, h: CGFloat, radius: CGFloat
    let on: Bool
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.11, green: 0.11, blue: 0.125)
            Text(m.name).font(.system(size: 26)).foregroundColor(.white).padding(12).frame(width: w, height: h, alignment: .topLeading)
            TVRemoteImage(url: m.tvPoster).frame(width: w, height: h).clipped()
            TVCardMarks(progress: progress, badge: badge, w: w, h: h)
        }
        .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Color.white, lineWidth: 6).opacity(on ? 1 : 0))
    }
}
/// Continue watching: episode at the top, how far at the bottom.
struct TVCardMarks: View {
    let progress: Double?, badge: String?
    let w: CGFloat, h: CGFloat
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let badge { Text(badge).font(.system(size: 22, weight: .bold)).foregroundColor(.white).padding(.horizontal, 12).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.6))).padding(12).frame(width: w, height: h, alignment: .topLeading) }
            if let progress {
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: w, height: 8)
                Rectangle().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: w * min(1, max(0, progress)), height: 8)
            }
        }
    }
}
extension Meta {
    var tvPoster: String? { poster?.replacingOccurrences(of: "/w342/", with: "/w500/") ?? (id.hasPrefix("tt") ? "https://images.metahub.space/poster/medium/\(imdbID)/img" : nil) }
}

/// Room left of a Top 10 poster for its number: the digits' real right edge, less the part that sits behind the poster (1 closer, 10 further under).
@MainActor enum TVRank {
    private static var cache: [String: CGFloat] = [:]
    static func slot(_ rank: Int, size: CGFloat, card: CGFloat) -> CGFloat {
        let key = "\(rank)|\(size)"
        if let c = cache[key] { return c }
        let font = CTFontCreateWithName("SFProDisplay-Bold" as CFString, size, nil)
        let text = NSAttributedString(string: "\(rank)", attributes: [.init(kCTFontAttributeName as String): font, .init(kCTKernAttributeName as String): rank >= 10 ? -0.09 * size : 0])
        let ink = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(text), .useGlyphPathBounds).maxX
        let w = max(28, ink - card * (rank >= 10 ? 0.10 : rank == 1 ? 0.025 : 0.07))
        cache[key] = w
        return w
    }
}

// MARK: Orbo Cinema: Home / Series / Films

struct TVCinemaHomePage: View {
    @EnvironmentObject var tv: TVState
    @ObservedObject var p: TVHomeModel
    static let heroH: CGFloat = 836, rowH: CGFloat = 760

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVGlowLayer(visible: p.r < 0)
            ZStack(alignment: .topLeading) {
                if p.r <= 0, let h = p.hero { TVHero(meta: p.heroNow ?? h, logo: p.heroLogo, ready: p.heroReady, btn: p.live && p.r < 0 ? p.btn : nil).offset(x: 96, y: 4) }
                ForEach(Array(p.rows.enumerated()), id: \.element.id) { i, row in
                    if abs(i - max(p.r, 0)) <= 1 { TVCinemaRow(p: p, row: row, on: p.live && p.r == i).offset(y: Self.heroH + CGFloat(i) * Self.rowH) }
                }
            }
            .frame(width: 1920, height: 952, alignment: .topLeading)
            .tvSlide(y: p.r < 0 ? 0 : -(Self.heroH + CGFloat(p.r) * Self.rowH), TV_ROWS)
            .frame(width: 1920, height: 952, alignment: .topLeading).clipped().offset(y: 128)
            if p.rows.isEmpty && p.hero == nil { TVPageWait(failed: p.failed, on: p.live) }
        }
        .task(id: p.heroNow?.background) { if let b = p.heroNow?.background { await TVGlow.shared.load(b) } }
    }
}

/// Spinner, or "Try again" when nothing could be loaded.
struct TVPageWait: View {
    @EnvironmentObject var tv: TVState
    let failed: Bool, on: Bool
    var body: some View {
        VStack(spacing: 28) {
            if failed { Text(tv.t("errNetwork")).font(.system(size: 32)); TVFlatPill(on: on) { Text(tv.tr("Thử lại", "Try again")) } } else { ProgressView().scaleEffect(1.6) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
/// The look of a page button; `TVNav` decides which one is selected.
struct TVFlatPill<L: View>: View {
    let on: Bool
    var primary = false
    @ViewBuilder let label: L
    var body: some View {
        label.font(.system(size: 34, weight: .semibold)).foregroundColor(on || primary ? .black : .white).lineLimit(1).fixedSize()
            .padding(.horizontal, 48).frame(height: 88).background(Capsule().fill(Color.white.opacity(on ? 1 : primary ? 0.85 : 0.3))).scaleEffect(on ? 1.06 : 1).animation(TV_ZOOM, value: on)
    }
}
struct TVHeroButtons: View {
    @EnvironmentObject var tv: TVState
    let btn: Int?
    let primary: Bool
    var body: some View {
        HStack(spacing: 24) {
            TVFlatPill(on: btn == 0, primary: primary) { HStack(spacing: 16) { Image(systemName: "play.fill"); Text(tv.t("play")) } }
            TVFlatPill(on: btn == 1) { Text(tv.tr("Thông tin", "More info")) }
        }
    }
}

struct TVHero: View {
    let meta: Meta
    let logo: String?
    let ready: Bool
    /// Selected button, nil while the remote is elsewhere.
    let btn: Int?
    @State private var hide = false
    @State private var descH: CGFloat = 0
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.11, green: 0.11, blue: 0.125)
            TVFocusArt(url: meta.background?.tvHQ, targetX: 0.68, targetY: 0.36, zoom: 1.08, wholeIfNoFace: true).frame(width: 1728, height: 812).clipped()
            TVTrailerOverlay(id: meta.id).frame(width: 1728, height: 812)
            LinearGradient(stops: [.init(color: .black.opacity(0.82), location: 0), .init(color: .black.opacity(0.35), location: 0.42), .init(color: .clear, location: 0.62)], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.7), location: 1)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    TVLogo(meta: meta, logo: logo, width: 720, height: 240, fontSize: 72, pending: !ready)
                    TVInfoLine(meta: meta, size: 30).frame(minHeight: 40).padding(.top, 20)
                }.offset(y: hide ? descH + 20 : 0)
                if let d = meta.description, !d.isEmpty {
                    Text(d).font(.system(size: 30)).lineSpacing(4).foregroundColor(.white.opacity(0.9)).lineLimit(3).padding(.top, 20)
                        .background(GeometryReader { g in Color.clear.onAppear { descH = g.size.height - 20 }.onChange(of: g.size.height) { _, h in descH = h - 20 } })
                        .opacity(hide ? 0 : 1)
                }
                TVHeroButtons(btn: btn, primary: true).padding(.top, 28)
            }.frame(width: 940, alignment: .leading).padding(.leading, 68).padding(.bottom, 56)
            .modifier(TVHideDesc(id: meta.id, after: 5, hide: $hide))
        }
        .frame(width: 1728, height: 812).clipShape(RoundedRectangle(cornerRadius: 36))
    }
}

/// One row. Every poster is drawn at its place on the screen; a move slides them all together while the old card closes and the new one opens.
struct TVCinemaRow: View {
    @ObservedObject var p: TVHomeModel
    let row: TVHomeRow
    let on: Bool
    private static let cw: CGFloat = 300, ch: CGFloat = 450, wide: CGFloat = 800, numSize: CGFloat = 236

    var body: some View {
        let lead: CGFloat = 96 + (row.ranked ? 112 : 0)
        let open = on && TVTrailers.on
        let place = places(lead, open)
        ZStack(alignment: .topLeading) {
            Text(row.title).font(.system(size: 38, weight: .semibold)).lineLimit(1).padding(.leading, 96).padding(.top, 16)
            ForEach(max(0, row.idx - 7)..<min(row.items.count, row.idx + 9), id: \.self) { i in
                let f = on && i == row.idx
                ZStack(alignment: .topLeading) {
                    if row.ranked {
                        let slot = TVRank.slot(i + 1, size: Self.numSize, card: Self.cw)
                        TVRankNumber(rank: i + 1, size: Self.numSize).frame(width: slot + 80, height: Self.ch, alignment: .bottomLeading).offset(x: -slot, y: 36)
                    }
                    TVCinemaCard(p: p, m: row.items[i], progress: row.progress[row.items[i].id], badge: row.badge[row.items[i].id], on: f, w: f && open ? Self.wide : Self.cw, h: Self.ch)
                        .scaleEffect(f ? 1.11 : 1, anchor: .leading)
                }
                .offset(x: place[i], y: 104).zIndex(f ? 1 : 0).transition(.identity)
            }
            if on {
                VStack(alignment: .leading, spacing: 10) {
                    if p.settled, let m = p.now {
                        TVInfoLine(meta: m, size: 28).frame(height: 40)
                        Text(m.description ?? "").font(.system(size: 30)).lineSpacing(4).foregroundColor(.white.opacity(0.85)).lineLimit(3).frame(width: 1280, height: 120, alignment: .topLeading)
                    }
                }.padding(.leading, lead).offset(y: 590).animation(nil, value: row.idx)
            }
        }
        .frame(width: 1920, height: TVCinemaHomePage.rowH, alignment: .topLeading)
        .animation(TV_RAIL, value: row.idx).animation(TV_RAIL, value: on)
    }

    /// Left edge of every poster on the screen: the selected one at `lead`, as long as the row can still slide.
    private func places(_ lead: CGFloat, _ open: Bool) -> [CGFloat] {
        var x: CGFloat = 96, pos: [CGFloat] = []
        for i in row.items.indices {
            x += row.ranked ? TVRank.slot(i + 1, size: Self.numSize, card: Self.cw) : 0
            pos.append(x); x += Self.cw + (row.ranked ? 20 : 24)
        }
        let w = open ? Self.wide : Self.cw, grow = on ? w - Self.cw + (open ? 88 : 33) : 0
        let end = (pos.last ?? 0) + w * 1.11 + 800 - 1920
        let shift = max(0, min(pos[min(row.idx, pos.count - 1)] - lead, end))
        return pos.enumerated().map { i, v in v - shift + (i > row.idx ? grow : 0) }
    }
}

/// Selected: opens into a 16:9 card of the same height with the backdrop, the title logo in its corner and the trailer.
struct TVCinemaCard: View {
    @ObservedObject var p: TVHomeModel
    @ObservedObject private var tr = TVTrailers.shared
    let m: Meta
    let progress: Double?, badge: String?
    let on: Bool
    let w: CGFloat, h: CGFloat
    var body: some View {
        let open = on && w > 300
        let full = p.now?.id == m.id ? p.now : nil
        let plays = tr.playing && tr.forID == m.id
        ZStack(alignment: .bottomLeading) {
            TVPosterFace(m: m, progress: open ? nil : progress, badge: open ? nil : badge, w: 300, h: h, radius: 20, on: false).frame(width: w, height: h, alignment: .leading)
            if open {
                ZStack(alignment: .bottomLeading) {
                    Color(red: 0.11, green: 0.11, blue: 0.125)
                    TVRemoteImage(url: full?.background ?? m.background).frame(width: w, height: h).clipped()
                    TVTrailerOverlay(id: m.id).frame(width: w, height: h)
                    LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: .black.opacity(0.6), location: 1)], startPoint: .top, endPoint: .bottom)
                    // while its trailer plays the logo shrinks into the corner
                    TVLogo(meta: full ?? m, logo: full == nil ? nil : p.logo, width: 340, height: 116, fontSize: 36, pending: !p.ready).padding(24)
                        .scaleEffect(plays ? 0.7 : 1, anchor: .bottomLeading).animation(TV_HERO_CURVE, value: plays)
                    TVCardMarks(progress: progress, badge: badge, w: w, h: h)
                }.transition(.opacity)
            }
        }
        .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white, lineWidth: 6).opacity(on ? 1 : 0))
    }
}
