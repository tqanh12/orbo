import SwiftUI

let ROW_PAD: CGFloat = 48 * U
let POSTER_W: CGFloat = 150 * U
let POSTER_H: CGFloat = 225 * U
let INFO_H: CGFloat = 85 * U

extension String {
    /// TMDB backdrops at full size for the big hero (w1280/w780 -> original).
    var tvHQ: String { replacingOccurrences(of: #"/t/p/w\d+/"#, with: "/t/p/original/", options: .regularExpression) }
}

// MARK: Page tint behind the Home hero (Orbo Cinema; same as Android TV `TvGlow`, Cane 24/12)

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

// MARK: Main screen: top bar + page

struct TVMain: View {
    @EnvironmentObject var tv: TVState
    @State private var tab = 1                       // 0 search, 1 home, 2 series, 3 films, 4 my list, 5 settings
    @State private var pending: Int?
    @State private var enter = 0                      // bumped to ask the open page to put focus on its entry point
    @State private var memo: [Int: TVFocus] = [:]     // each tab keeps its own last focus (Back / bar round trips don't lose the place)
    @State private var menu = false
    @FocusState private var focus: TVFocus?

    private var labels: [(String?, String)] { [("magnifyingglass", tv.t("search")), (nil, tv.t("home")), (nil, tv.t("series")), (nil, tv.t("films")), (nil, tv.t("myList")), ("gearshape", tv.t("settings"))] }
    private func isBar(_ f: TVFocus?) -> Bool { if case .tab = f { return true }; return f == .avatar }

    var body: some View {
        let covered = !tv.stack.isEmpty
        let cine = tv.ui == "cine"
        ZStack {
            if !cine {
                let heroShown: Bool = { switch focus { case .play?, .info?, .tab?, .avatar?, nil: return true; default: return false } }()
                TVGlowLayer(visible: heroShown && (1...3).contains(tab) && tv.stack.isEmpty)
            }
            Group {
                if cine {
                    ZStack(alignment: .leading) {
                        pages.padding(.leading, 64 * U)
                        TVSideMenu(tab: tab, focus: $focus, onAvatar: { menu = true }, onOpen: { i in pending = nil; tab = i; enterPage() })
                    }
                } else {
                    VStack(spacing: 0) { bar.frame(height: 64 * U); pages.focusSection() }   // a section: ▼ from the centred tabs reaches the page even when nothing sits straight below
                }
            }
            .disabled(covered || menu)
            if menu { TVAvatarMenu { menu = false; focus = .tab(tab) } }
            TVStackHost()
        }
        .onChange(of: focus) { old, new in
            if case .tab(let i) = new {
                // coming up from a page: always land on the OPEN tab (fixed entry), never on the tab above where focus was
                if !isBar(old) && old != nil && i != tab { focus = .tab(tab); return }
                pending = i
            } else { pending = nil }
            // entering a page from the bar: the focus engine's own pick must NOT overwrite the remembered spot (that was why Home always started from
            // the top again: memo[tab] became the hero button before it was read below)
            let entering = isBar(old) && new != nil && !isBar(new)
            if !isBar(new), let n = new, !entering { memo[tab] = n }
            // going down from the bar enters the page at its remembered / default entry; the page was rebuilt by the tab change,
            // so its row may not exist yet: scroll it into view and retry until focus really sits there (else Home started from the top again)
            if isBar(old), new != nil, !isBar(new) {
                if let m = memo[tab] { if m != new { restoreFocus(m) } } else { enter += 1 }
            }
        }
        .task(id: pending) {
            guard let i = pending, i != tab else { return }
            try? await Task.sleep(nanoseconds: 300_000_000)   // pause on a tab = preview the page; focus stays on the bar
            if !Task.isCancelled, pending == i { tab = i }
        }
        .onChange(of: tv.stack.count) { old, new in
            // back from a title page / the player: focus returns to exactly the poster it came from
            if new == 0, old > 0, let f = tv.lastFocus {
                Task { for _ in 0..<10 { try? await Task.sleep(nanoseconds: 150_000_000); if focus == f { return }; tv.requestRestore(f); focus = f } }
            }
        }
        .onExitCommand {
            // Back: from anywhere on a page -> the open tab in the bar; on the bar nothing (never leaves the app)
            if menu { menu = false; focus = .tab(tab) } else if !isBar(focus) { focus = .tab(tab) }
        }
        .onAppear { focus = .tab(tab); pending = nil; AddonClient.cineLang = tv.lang }
    }

    @ViewBuilder private var pages: some View {
        ZStack {
            switch tab {
            case 0: TVSearchPage(focus: $focus, enter: enter)
            case 1: if tv.ui == "cine" { TVSpotHomePage(filter: nil, focus: $focus, enter: enter).id("home|\(tv.current?.id.uuidString ?? "")") } else { TVHomePage(filter: nil, focus: $focus, enter: enter).id("home|\(tv.current?.id.uuidString ?? "")") }
            case 2: if tv.ui == "cine" { TVSpotHomePage(filter: "series", focus: $focus, enter: enter).id("series") } else { TVHomePage(filter: "series", focus: $focus, enter: enter).id("series") }
            case 3: if tv.ui == "cine" { TVSpotHomePage(filter: "movie", focus: $focus, enter: enter).id("movie") } else { TVHomePage(filter: "movie", focus: $focus, enter: enter).id("movie") }
            case 4: TVListPage(focus: $focus, enter: enter)
            default: TVSettingsPage(focus: $focus, enter: enter)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bar: some View {
        ZStack {
            HStack {
                Button { menu = true } label: {
                    HStack(spacing: 4 * U) {
                        TVMascot(index: tv.current?.avatar ?? 0, size: 34 * U)
                        Image(systemName: "arrowtriangle.down.fill").font(.system(size: 10 * U)).foregroundColor(.white.opacity(0.8))
                    }.padding(5 * U)
                }.buttonStyle(TVBarIconStyle()).focused($focus, equals: .avatar)
                Spacer()
                TVWordmark(size: 26 * U)
            }.padding(.horizontal, 40 * U)
            HStack(spacing: 6 * U) {
                ForEach(0..<6, id: \.self) { i in
                    Button { pending = nil; tab = i; enterPage() } label: {
                        if let ic = labels[i].0 { Image(systemName: ic).font(.system(size: 20 * U)).padding(.horizontal, -4 * U) } else { Text(labels[i].1).lineLimit(1) }
                    }.buttonStyle(TVPillStyle(selected: tab == i)).focused($focus, equals: .tab(i))
                }
            }.padding(5 * U).background(Capsule().fill(Color.white.opacity(0.14)))   // light, see-through plate so the bar reads on black pages
            .onMoveCommand { if $0 == .down, case .tab = focus { enterPage() } }   // ▼ opens the page exactly like OK (Cane 24/12)
        }.padding(.top, 12 * U).background(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom)).focusSection()
    }

    private func restoreFocus(_ m: TVFocus) {
        Task {
            for _ in 0..<12 {
                tv.requestRestore(m); focus = m
                try? await Task.sleep(nanoseconds: 200_000_000)
                if focus == m || isBar(focus) { return }
            }
        }
    }

    /// OK (or ▶ on the side menu) opens the tab's page: its remembered focus, else its top-left entry. Delayed a beat so the focus engine's own move does not override it.
    private func enterPage() {
        Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            // back on the spot where the page was left: its row may still be building, so try again for ~1.5 s before falling back to the top entry
            if let m = memo[tab] {
                // the page was rebuilt (tab change): ask it to scroll the remembered card into view first, the lazy rows may not have built it yet
                for _ in 0..<12 { tv.requestRestore(m); focus = m; try? await Task.sleep(nanoseconds: 200_000_000); if focus == m { return } }
                if isBar(focus) { enter += 1 }
            } else { enter += 1 }
        }
    }
}

struct TVBarIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label) }
    struct Body<L: View>: View {
        let label: L
        @Environment(\.isFocused) private var f
        var body: some View { label.background(RoundedRectangle(cornerRadius: 10 * U).fill(f ? Color.white.opacity(0.22) : .clear)).scaleEffect(f ? 1.08 : 1).animation(.easeOut(duration: 0.12), value: f) }
    }
}

/// Avatar menu (top-left like Netflix): switch profile, sign out. Back closes it.
struct TVAvatarMenu: View {
    @EnvironmentObject var tv: TVState
    let onClose: () -> Void
    @FocusState private var f: Int?
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 4 * U) {
                Button { tv.switchProfile() } label: {
                    HStack(spacing: 14 * U) { TVMascot(index: tv.current?.avatar ?? 0, size: 46 * U)
                        VStack(alignment: .leading) { Text(tv.current?.name ?? "").font(.system(size: 19 * U, weight: .semibold)); Text(tv.t("switchProfile")).font(.system(size: 15 * U)).opacity(0.7) } }
                }.buttonStyle(TVRowStyle()).focused($f, equals: 0)
                Button { Task { await tv.signOut() } } label: {
                    HStack(spacing: 14 * U) { Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 22 * U)).frame(width: 46 * U); Text(tv.t("signOut")).font(.system(size: 19 * U, weight: .semibold)) }
                }.buttonStyle(TVRowStyle()).focused($f, equals: 1)
            }.padding(10 * U).frame(width: 330 * U).background(RoundedRectangle(cornerRadius: 16 * U).fill(Color(red: 0.15, green: 0.16, blue: 0.2))).padding(.leading, 34 * U).padding(.top, 10 * U)
            .focusSection()
        }
        .defaultFocus($f, 0)
        .onAppear { f = 0 }
        .onExitCommand { onClose() }
    }
}

// MARK: Home / Series / Films page

struct TVHomePage: View {
    @EnvironmentObject var tv: TVState
    let filter: String?
    var focus: FocusState<TVFocus?>.Binding
    let enter: Int
    @State private var specs: [TVRowSpec] = []
    @State private var hero: Meta?
    @State private var heroLogo: String?
    @State private var fm: Meta?            // title the remote rests on
    @State private var ffull: Meta?
    @State private var flogo: String?
    @State private var firstCard: TVFocus?

    var body: some View {
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        TVHero(meta: hero, logo: heroLogo, focus: focus, h: g.size.height - 58 * U).id("hero")
                        ForEach(specs) { s in
                            TVCardRow(spec: s, focus: focus, fm: fm, ffull: ffull, flogo: flogo, onFocus: { m in fm = m }, onFirst: { if s.key == specs.first?.key { firstCard = $0 } }).id(s.key)
                        }
                        Color.clear.frame(height: g.size.height)
                    }
                }
                .onChange(of: tv.restoreReq) { _, r in
                    if let k = r?.split(separator: "#", maxSplits: 1).last?.components(separatedBy: "|").first { proxy.scrollTo(k, anchor: .top) }
                }
                .onChange(of: focus.wrappedValue) { _, f in
                    guard let f else { return }
                    withAnimation(.easeInOut(duration: 0.3)) {
                        switch f {
                        case .play, .info: proxy.scrollTo("hero", anchor: .top)
                        case .card(let s): if let k = s.components(separatedBy: "|").first { proxy.scrollTo(k, anchor: .top) }
                        default: break
                        }
                    }
                }
            }
        }
        .task(id: tv.current?.id) {
            specs = tv.rowSpecs(filter: filter)
            hero = await tv.heroMeta(filter: filter)
            if let h = hero { heroLogo = await tv.logo(h) }
        }
        .task(id: hero?.id) { if let h = hero { await TVGlow.shared.load(h.background) } }
        .task(id: fm?.id) {
            guard let m = fm else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)   // focus only passing through: nothing is requested
            if Task.isCancelled { return }
            let full = await tv.fullMeta(m)
            let lg = await tv.logo(m)
            if !Task.isCancelled { ffull = full; flogo = lg }
        }
        .onChange(of: enter) { _, _ in
            if hero != nil { focus.wrappedValue = .play } else if let f = firstCard { focus.wrappedValue = f }
        }
    }
}

struct TVHero: View {
    @EnvironmentObject var tv: TVState
    let meta: Meta?
    let logo: String?
    var focus: FocusState<TVFocus?>.Binding
    let h: CGFloat
    @State private var hideDesc = false
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 18 * U).fill(Theme.surface)
            if let m = meta {
                GeometryReader { g in
                    TVFocusArt(url: m.background, targetX: 0.68, targetY: 0.36, zoom: 1.08, wholeIfNoFace: true).frame(width: g.size.width, height: g.size.height).clipped()
                }
                TVTrailerOverlay(id: m.id)
                LinearGradient(stops: [.init(color: .black.opacity(0.82), location: 0), .init(color: .black.opacity(0.35), location: 0.42), .init(color: .clear, location: 0.62)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.7), location: 1)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 10 * U) {
                    TVLogo(meta: m, logo: logo, width: 360 * U, height: 120 * U).scaleEffect(hideDesc ? 0.7 : 1, anchor: .bottomLeading)
                    TVInfoLine(meta: m)
                    if let d = m.description, !d.isEmpty { Text(d).font(.system(size: 15 * U)).lineSpacing(3 * U).foregroundColor(.white.opacity(0.9)).lineLimit(3).opacity(hideDesc ? 0 : 1).frame(maxHeight: hideDesc ? 0 : nil).clipped() }
                    HStack(spacing: 12 * U) {
                        Button { tv.open(m, from: .play, autoPlay: true) } label: { HStack(spacing: 8 * U) { Image(systemName: "play.fill"); Text(tv.t("play")) } }
                            .buttonStyle(TVPillStyle(primary: true)).focused(focus, equals: .play)
                        Button { tv.open(m, from: .info) } label: { Text(tv.tr("Thông tin", "More info")) }
                            .buttonStyle(TVPillStyle(primary: false)).focused(focus, equals: .info)
                    }.padding(.top, 4 * U)
                }.frame(maxWidth: 470 * U, alignment: .leading).padding(.leading, 34 * U).padding(.bottom, 28 * U)
                .modifier(TVHideDesc(id: m.id, hide: $hideDesc))
            }
        }
        .frame(height: h).clipShape(RoundedRectangle(cornerRadius: 18 * U))
        .padding(.horizontal, ROW_PAD).padding(.top, 2 * U).padding(.bottom, 10 * U)
        // the hero plays its trailer like the cards below it, but only while the remote rests on Play / More info (never while the tab bar is only previewing the page)
        .onChange(of: focus.wrappedValue) { _, f in
            guard let m = meta else { return }
            if f == .play || f == .info { TVTrailers.shared.focus(m) } else if TVTrailers.shared.forID == m.id { TVTrailers.shared.stop() }
        }
        .onDisappear { if let m = meta, TVTrailers.shared.forID == m.id { TVTrailers.shared.stop() } }
    }
}

// MARK: A row of cards (Netflix TV)

struct TVCardRow: View {
    @EnvironmentObject var tv: TVState
    let spec: TVRowSpec
    var focus: FocusState<TVFocus?>.Binding
    let fm: Meta?
    let ffull: Meta?
    let flogo: String?
    let onFocus: (Meta) -> Void
    let onFirst: (TVFocus) -> Void
    @State private var items: [Meta] = []
    @State private var loaded = false

    private var rowHasFocus: Bool { if case .card(let s) = focus.wrappedValue { return s.hasPrefix(spec.key + "|") }; return false }

    var body: some View {
        if loaded && items.count < (spec.ranked || spec.key == "continue" ? 1 : 5) { EmptyView() } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(spec.title).font(.system(size: 19 * U, weight: .semibold)).padding(.leading, ROW_PAD).padding(.bottom, 6 * U).padding(.top, 8 * U)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: (spec.ranked ? 10 : 12) * U) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                                let fid = TVFocus.card("\(spec.key)|\(m.id)")
                                TVCardButton(m: m, rank: spec.ranked ? i + 1 : nil, progress: spec.key == "continue" ? tv.continueItems().first { $0.imdb == m.imdbID }?.progress : nil,
                                             full: (ffull?.id == m.id ? ffull : nil), logo: (ffull?.id == m.id ? flogo : nil),
                                             onFocus: { onFocus(m) }, action: { tv.open(m, from: fid, autoPlay: spec.key == "continue") })
                                    .focused(focus, equals: fid).id(m.id)
                            }
                        }.padding(.vertical, 14 * U)
                    }
                    .padding(.leading, ROW_PAD).scrollClipDisabled()
                    .onChange(of: tv.restoreReq) { _, r in
                        guard let s = r?.split(separator: "#", maxSplits: 1).last.map(String.init), s.hasPrefix(spec.key + "|") else { return }
                        proxy.scrollTo(String(s.dropFirst(spec.key.count + 1)), anchor: .leading)
                    }
                    .onChange(of: focus.wrappedValue) { _, f in
                        // Netflix: the focused card stays at the fixed place on the left, the row slides
                        guard case .card(let s) = f, s.hasPrefix(spec.key + "|") else { return }
                        let id = String(s.dropFirst(spec.key.count + 1))
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .leading) }
                    }
                }
                .focusSection()
                // fixed block under every row: info line + exactly 3 lines of description, so rows below never jump
                VStack(alignment: .leading, spacing: 5 * U) {
                    if rowHasFocus, let m = (ffull?.id == fm?.id ? ffull : fm) {
                        TVInfoLine(meta: m, size: 14 * U).frame(height: 20 * U)
                        Text(m.description ?? "").font(.system(size: 15 * U)).lineSpacing(3 * U).foregroundColor(.white.opacity(0.85)).lineLimit(3).frame(height: 60 * U, alignment: .topLeading)
                    }
                }.frame(height: INFO_H, alignment: .topLeading).padding(.leading, ROW_PAD + (spec.ranked ? 56 * U : 0)).padding(.trailing, ROW_PAD).frame(maxWidth: 640 * U + ROW_PAD * 2, alignment: .leading).padding(.top, 4 * U)
            }
            .task(id: tv.current?.id) {
                if let c = tv.memoRow(spec.key) { items = c; loaded = true }
                let r = await tv.loadRow(spec.key)
                if !r.isEmpty || items.isEmpty { items = r }
                loaded = true
                if let f = items.first { onFirst(.card("\(spec.key)|\(f.id)")) }
            }
        }
    }
}

/// Card in a row. Focused: opens into a 16:9 card of the same height with the backdrop and the title logo in its corner.
/// Top 10 rows draw the hollow rank number behind the poster.
struct TVCardButton: View {
    let m: Meta
    var rank: Int?
    var progress: Double?
    let full: Meta?
    let logo: String?
    let onFocus: () -> Void
    let action: () -> Void
    var body: some View {
        Button(action: action) { Card(m: m, rank: rank, progress: progress, full: full, logo: logo, onFocus: onFocus) }.buttonStyle(CardStyle())
    }
    struct CardStyle: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label } }
    struct Card: View {
        let m: Meta; let rank: Int?; let progress: Double?; let full: Meta?; let logo: String?; let onFocus: () -> Void
        @Environment(\.isFocused) private var f
        @ObservedObject private var tr = TVTrailers.shared
        var body: some View {
            let wide = f && (full?.background ?? m.background) != nil
            let w = wide ? POSTER_H * 16 / 9 : POSTER_W
            let size = 118 * U
            let digits = CGFloat(String(rank ?? 0).count)
            let textW = digits * 0.62 * size - (rank ?? 0 >= 10 ? 0.09 * size : 0)
            let tuck = POSTER_W * ((rank ?? 0) >= 10 ? 0.20 : 0.14)
            let slot = max(14 * U, textW - tuck)
            ZStack(alignment: .bottomLeading) {
                if let r = rank { TVRankNumber(rank: r, size: size).offset(y: 18 * U).frame(width: slot + 40 * U, alignment: .leading) }
                ZStack(alignment: .bottomLeading) {
                    Theme.surface
                    Text(m.name).font(.system(size: 12 * U)).foregroundColor(Theme.text).padding(6 * U).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if wide {
                        TVRemoteImage(url: (full?.background ?? m.background)?.replacingOccurrences(of: "/w1280/", with: "/w780/"))
                        TVTrailerOverlay(id: m.id)
                        LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                        // while its trailer plays the logo shrinks into the corner (Android TV, same 800 ms curve)
                        TVLogo(meta: full ?? m, logo: logo, width: 170 * U, height: 58 * U, fontSize: 18 * U).padding(12 * U)
                            .scaleEffect(tr.playing && tr.forID == m.id ? 0.7 : 1, anchor: .bottomLeading).animation(TV_HERO_CURVE, value: tr.playing && tr.forID == m.id)
                    } else {
                        TVRemoteImage(url: m.poster?.replacingOccurrences(of: "/w342/", with: "/w500/") ?? (m.id.hasPrefix("tt") ? "https://images.metahub.space/poster/medium/\(m.imdbID)/img" : nil))
                    }
                    if let p = progress { GeometryReader { g in Rectangle().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: g.size.width * p, height: 4 * U).frame(maxHeight: .infinity, alignment: .bottom) } }
                }
                .frame(width: w, height: POSTER_H).clipShape(RoundedRectangle(cornerRadius: 10 * U))
                .overlay(RoundedRectangle(cornerRadius: 10 * U).stroke(Color.white, lineWidth: f ? 3 * U : 0))
                .padding(.leading, rank != nil ? slot : 0)
                .scaleEffect(f ? 1.11 : 1, anchor: .leading)
                .padding(.trailing, f ? w * 0.11 : 0)
            }
            .onChange(of: f) { _, now in if now { onFocus(); TVTrailers.shared.focus(m) } else if TVTrailers.shared.forID == m.id { TVTrailers.shared.stop() } }
        }
    }
}
