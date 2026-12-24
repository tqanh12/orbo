import SwiftUI

// Orbo Spotlight ("UI 3", APP_SPEC 16.11): left icon menu, logo + info top-left, the focused title's picture top-right fading into black,
// poster rows in the lower half that never move. Same data and focus rules as Orbo Cinema.

/// UI 3 poster scale for a page of height `h` (dp): the focused row whole + the next row's title fit (Android `cineScale`).
func cineScale(_ hDp: CGFloat) -> CGFloat { min(0.95, max(0.6, (hDp * 0.46 - 2 * 38 - 2) / 212)) }

private let menuItems: [(String, String)] = [("magnifyingglass", "search"), ("house", "home"), ("tv", "series"), ("film", "films"), ("rectangle.stack", "myList"), ("gearshape", "settings")]

/// Left icon menu: icons only, expands with labels over the page while it has focus.
struct TVSideMenu: View {
    @EnvironmentObject var tv: TVState
    let tab: Int
    var focus: FocusState<TVFocus?>.Binding
    let onAvatar: () -> Void
    let onOpen: (Int) -> Void
    private var expanded: Bool { switch focus.wrappedValue { case .tab?, .avatar?: return true; default: return false } }
    var body: some View {
        VStack(alignment: .leading, spacing: 6 * U) {
            Button(action: onAvatar) { row(AnyView(TVMascot(index: tv.current?.avatar ?? 0, size: 34 * U)), tv.current?.name ?? "", selected: false, caption: tv.t("switchProfile")) }
                .buttonStyle(TVMenuStyle()).focused(focus, equals: .avatar)
            Spacer().frame(height: 14 * U)
            ForEach(0..<menuItems.count, id: \.self) { i in
                Button { onOpen(i) } label: {
                    row(AnyView(Image(systemName: menuItems[i].0).font(.system(size: 22 * U)).frame(width: 34 * U, height: 34 * U)), tv.t(menuItems[i].1), selected: tab == i)
                }.buttonStyle(TVMenuStyle()).focused(focus, equals: .tab(i))
                .onMoveCommand { if $0 == .right { onOpen(i) } }   // ▶ = OK: into the page's first item
            }
            Spacer()
        }
        .padding(.top, 40 * U).padding(.horizontal, 12 * U).frame(width: expanded ? 210 * U : 64 * U, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(LinearGradient(colors: [Color(white: 0.2, opacity: 0.85), Color(white: 0.16, opacity: expanded ? 0.8 : 0.0)], startPoint: .leading, endPoint: .trailing))
        .animation(.easeOut(duration: 0.18), value: expanded)
        .focusSection()
    }
    private func row(_ icon: AnyView, _ label: String, selected: Bool, caption: String? = nil) -> some View {
        HStack(spacing: 12 * U) {
            icon
            if expanded {
                VStack(alignment: .leading, spacing: 1 * U) {
                    Text(label).font(.system(size: 17 * U, weight: selected ? .bold : .medium)).lineLimit(1)
                    if let caption { Text(caption).font(.system(size: 11 * U)).opacity(0.65).lineLimit(1) }
                }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 8 * U).padding(.vertical, 6 * U).opacity(selected ? 1 : 0.8)
    }
}

struct TVMenuStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label) }
    struct Body<L: View>: View {
        let label: L
        @Environment(\.isFocused) private var f
        var body: some View { label.foregroundColor(f ? .black : .white).background(RoundedRectangle(cornerRadius: 10 * U).fill(f ? Color.white : .clear)).animation(.easeOut(duration: 0.1), value: f) }
    }
}

/// Plain poster (focus: ring + grow), Top 10 number behind it, progress bar for Continue watching. `sc` = Spotlight poster scale.
struct TVPosterButton: View {
    let m: Meta
    var rank: Int?
    var progress: Double?
    let sc: CGFloat
    let onFocus: () -> Void
    let action: () -> Void
    var body: some View { Button(action: action) { Tile(m: m, rank: rank, progress: progress, sc: sc, onFocus: onFocus) }.buttonStyle(TVCardTapStyle()) }
    struct Tile: View {
        let m: Meta; let rank: Int?; let progress: Double?; let sc: CGFloat; let onFocus: () -> Void
        @Environment(\.isFocused) private var f
        var body: some View {
            let w = 128 * U * sc, h = w * 1.5
            let size = 118 * U * (w / POSTER_W)
            let r = rank ?? 0
            let textW = CGFloat(String(r).count) * 0.62 * size - (r >= 10 ? 0.09 * size : 0)
            let slot = rank == nil ? 0 : max(14 * U, textW - w * (r >= 10 ? 0.20 : 0.14)) + 10 * U
            ZStack(alignment: .bottomLeading) {
                if let rk = rank { TVRankNumber(rank: rk, size: size).offset(y: 18 * U * sc).frame(width: slot + 40 * U, alignment: .leading) }
                ZStack(alignment: .bottomLeading) {
                    Theme.surface
                    Text(m.name).font(.system(size: 12 * U)).foregroundColor(Theme.text).padding(6 * U).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    TVRemoteImage(url: m.poster?.replacingOccurrences(of: "/w342/", with: "/w500/") ?? (m.id.hasPrefix("tt") ? "https://images.metahub.space/poster/medium/\(m.imdbID)/img" : nil))
                    if let p = progress { Rectangle().fill(LinearGradient(colors: Theme.heritageBar, startPoint: .leading, endPoint: .trailing)).frame(width: w * p, height: 4 * U) }
                }
                .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 8 * U))
                .overlay(RoundedRectangle(cornerRadius: 8 * U).stroke(Color.white, lineWidth: f ? 3 * U : 0))
                .scaleEffect(f ? 1.1 : 1, anchor: .leading)
                .padding(.leading, slot)
            }
            .animation(.easeOut(duration: 0.14), value: f)
            .onChange(of: f) { _, now in if now { onFocus() } }
        }
    }
}
struct TVCardTapStyle: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label } }

struct TVSpotRow: View {
    @EnvironmentObject var tv: TVState
    let spec: TVRowSpec
    let sc: CGFloat
    var focus: FocusState<TVFocus?>.Binding
    let onFocus: (Meta) -> Void
    let onFirst: (TVFocus) -> Void
    var onUp: (() -> Void)? = nil
    @State private var items: [Meta] = []
    @State private var loaded = false
    var body: some View {
        if loaded && items.count < (spec.ranked || spec.key == "continue" ? 1 : 5) { EmptyView() } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(spec.title).font(.system(size: 16 * U, weight: .semibold)).padding(.leading, ROW_PAD).frame(height: 38 * U, alignment: .bottomLeading).padding(.bottom, 2 * U)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: (spec.ranked ? 10 : 12) * U * sc) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                                let fid = TVFocus.card("\(spec.key)|\(m.id)")
                                TVPosterButton(m: m, rank: spec.ranked ? i + 1 : nil, progress: spec.key == "continue" ? tv.continueItems().first { $0.imdb == m.imdbID }?.progress : nil, sc: sc,
                                               onFocus: { onFocus(m) }, action: { tv.open(m, from: fid, autoPlay: spec.key == "continue") })
                                    .focused(focus, equals: fid).id(m.id)
                            }
                        }.padding(.vertical, 12 * U)
                    }
                    .padding(.leading, ROW_PAD).scrollClipDisabled()
                    .onChange(of: tv.restoreReq) { _, r in
                        guard let s = r?.split(separator: "#", maxSplits: 1).last.map(String.init), s.hasPrefix(spec.key + "|") else { return }
                        proxy.scrollTo(String(s.dropFirst(spec.key.count + 1)), anchor: .leading)
                    }
                    .onChange(of: focus.wrappedValue) { _, f in
                        guard case .card(let s) = f, s.hasPrefix(spec.key + "|") else { return }
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(String(s.dropFirst(spec.key.count + 1)), anchor: .leading) }
                    }
                }.focusSection()
            }
            .onMoveCommand { d in if d == .up { onUp?() } }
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

struct TVSpotHomePage: View {
    @EnvironmentObject var tv: TVState
    let filter: String?
    var focus: FocusState<TVFocus?>.Binding
    let enter: Int
    @State private var specs: [TVRowSpec] = []
    @State private var hero: Meta?
    @State private var heroLogo: String?
    @State private var fm: Meta?
    @State private var ffull: Meta?
    @State private var flogo: String?
    @State private var heroMode = true
    @State private var hideDesc = false
    @State private var firstCard: TVFocus?
    private var onPage: Bool { switch focus.wrappedValue { case .tab?, .avatar?, nil: return false; default: return true } }

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let topH = h * 0.54
            let picH = topH + 34 * U
            let sc = cineScale(h / U)
            let viewH = min(h - topH, (2 * 38 + 2 + 212 * sc) * U)
            let shown: Meta? = heroMode ? hero : ((ffull?.id == fm?.id ? ffull : fm) ?? hero)
            let logo: String? = heroMode ? heroLogo : (ffull?.id == fm?.id ? flogo : nil)
            ZStack(alignment: .topLeading) {
                // picture top right: left and bottom edges fade to black, no edge is ever visible
                ZStack {
                    if let u = shown?.background { TVRemoteImage(url: u).id(u).transition(.opacity) }
                    if let sid = shown?.id { TVTrailerOverlay(id: sid) }
                }
                .frame(width: picH * 16 / 9, height: picH).clipped()
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2)], startPoint: .leading, endPoint: .trailing))
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.78), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .animation(.easeInOut(duration: 0.7), value: shown?.background)
                .onChange(of: shown?.id) { _, _ in if tv.stack.isEmpty && onPage { TVTrailers.shared.focus(shown) } }
                .onChange(of: tv.stack.isEmpty) { _, empty in if empty && onPage { TVTrailers.shared.focus(shown) } }
                // the side menu only previews the page: its trailer starts once focus really enters the page (Cane 24/12)
                .onChange(of: onPage) { _, on in if on { if tv.stack.isEmpty { TVTrailers.shared.focus(shown) } } else { TVTrailers.shared.stop() } }
                .onDisappear { TVTrailers.shared.stop() }

                // top left: logo + info + summary (+ Play / More info for the hero)
                if let m = shown {
                    VStack(alignment: .leading, spacing: 6 * U) {
                        Spacer(minLength: 0)
                        TVLogo(meta: m, logo: logo, width: 340 * U, height: 110 * U, fontSize: 34 * U).scaleEffect(hideDesc ? 0.7 : 1, anchor: .bottomLeading)
                        HStack(spacing: 12 * U) {
                            if let y = m.yearText { Text(y) }; if let r = m.runtime { Text(r) }
                            if let r = m.imdbRating, !r.isEmpty { Text("IMDb \(r)").font(.system(size: 12 * U, weight: .bold)).foregroundColor(.black).padding(.horizontal, 5 * U).background(RoundedRectangle(cornerRadius: 3 * U).fill(Color(red: 0.96, green: 0.77, blue: 0.09))) }
                        }.font(.system(size: 15 * U, weight: .medium)).foregroundColor(.white.opacity(0.7))
                        if let gs = m.genres, !gs.isEmpty { Text(gs.prefix(3).joined(separator: " · ")).font(.system(size: 15 * U)).foregroundColor(.white.opacity(0.6)).lineLimit(1) }
                        if let d = m.description, !d.isEmpty { Text(d).font(.system(size: 14 * U)).lineSpacing(3 * U).foregroundColor(.white.opacity(0.85)).lineLimit(3).opacity(hideDesc ? 0 : 1).frame(maxHeight: hideDesc ? 0 : nil).clipped() }
                        if heroMode, let hm = hero {
                            HStack(spacing: 12 * U) {
                                Button { tv.open(hm, from: .play, autoPlay: true) } label: { HStack(spacing: 8 * U) { Image(systemName: "play.fill"); Text(tv.t("play")) } }
                                    .buttonStyle(TVPillStyle()).focused(focus, equals: .play)
                                Button { tv.open(hm, from: .info) } label: { Text(tv.tr("Thông tin", "More info")) }
                                    .buttonStyle(TVPillStyle()).focused(focus, equals: .info)
                            }.padding(.top, 2 * U).focusSection()
                        }
                    }
                    .frame(width: 440 * U, height: topH, alignment: .bottomLeading).padding(.leading, 40 * U).padding(.bottom, 10 * U)
                    .animation(.easeInOut(duration: 0.4), value: heroMode)
                    .modifier(TVHideDesc(id: m.id, hide: $hideDesc))
                }

                // lower half: the rows, fixed in place
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 2 * U) {
                            ForEach(Array(specs.enumerated()), id: \.element.id) { i, s in
                                TVSpotRow(spec: s, sc: sc, focus: focus, onFocus: { fm = $0 }, onFirst: { if i == 0 { firstCard = $0 } },
                                          onUp: i == 0 ? { heroMode = true; Task { try? await Task.sleep(nanoseconds: 150_000_000); focus.wrappedValue = .play } } : nil).id(s.key)
                            }
                            Color.clear.frame(height: 420 * U)
                        }
                    }
                    .frame(height: viewH).clipped().offset(y: topH)
                    .onChange(of: tv.restoreReq) { _, r in
                        if let k = r?.split(separator: "#", maxSplits: 1).last?.components(separatedBy: "|").first { heroMode = false; proxy.scrollTo(k, anchor: .top) }
                    }
                    .onChange(of: focus.wrappedValue) { _, f in
                        switch f {
                        case .card(let s)?: heroMode = false; if let k = s.components(separatedBy: "|").first { withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(k, anchor: .top) } }
                        case .play?, .info?: heroMode = true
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
        .task(id: fm?.id) {
            guard let m = fm else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let full = await tv.fullMeta(m); let lg = await tv.logo(m)
            if !Task.isCancelled { ffull = full; flogo = lg }
        }
        .onChange(of: enter) { _, _ in
            heroMode = true
            if hero != nil { Task { try? await Task.sleep(nanoseconds: 120_000_000); focus.wrappedValue = .play } } else if let f = firstCard { focus.wrappedValue = f }
        }
    }
}

// MARK: First-launch interface chooser

struct TVUIChooser: View {
    @EnvironmentObject var tv: TVState
    private enum F: Hashable { case cine, full }
    @FocusState private var f: F?
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.082, green: 0.094, blue: 0.165), .black], center: .top, startRadius: 0, endRadius: 1400 * 2).ignoresSafeArea()
            VStack(spacing: 0) {
                TVWordmark(size: 28 * U)
                Text(tv.tr("Chọn giao diện cho TV", "Choose your TV layout")).font(.system(size: 30 * U, weight: .bold)).padding(.top, 10 * U)
                Text(tv.tr("Đổi lại lúc nào cũng được trong Cài đặt", "You can change it any time in Settings")).font(.system(size: 15 * U)).foregroundColor(.white.opacity(0.6)).padding(.top, 6 * U)
                TVUIPicker(focus: $f, ids: (F.cine, F.full), current: nil) { tv.setUI($0) }.padding(.top, 30 * U).focusSection()
                Spacer(minLength: 0)
            }.padding(.top, 34 * U)
        }
        .defaultFocus($f, .cine).onAppear { f = .cine }
        .onExitCommand { }
    }
}

/// The two layout cards (picture + three lines), shared by the first-launch chooser and Settings > Appearance; `current` is marked.
struct TVUIPicker<V: Hashable>: View {
    @EnvironmentObject var tv: TVState
    var focus: FocusState<V?>.Binding
    let ids: (V, V)
    let current: String?
    let onPick: (String) -> Void
    var body: some View {
                HStack(spacing: 24 * U) {
                    card("Orbo Spotlight", tv.tr("Khuyên dùng", "Recommended"), [
                        tv.tr("Logo và thông tin bên trái, ảnh và trailer ở góc trên bên phải", "Logo and details on the left, picture and trailer top right"),
                        tv.tr("Hàng poster đứng yên ở nửa dưới màn hình", "Poster rows stay put in the lower half"),
                        tv.tr("Trailer 21:9 hiện đủ, không bị cắt", "21:9 trailers show whole, never cropped")], "cine", ids.0, AnyView(CineSketch()))
                    card("Orbo Cinema", "", [
                        tv.tr("Ảnh lớn đầu trang, phim đang chọn nở thành thẻ ngang", "Big banner on top, the focused title opens into a wide card"),
                        tv.tr("Trailer phát ngay trong thẻ đang chọn", "Its trailer plays right inside the card"),
                        tv.tr("Như rạp chiếu tại nhà", "Feels like a cinema at home")], "full", ids.1, AnyView(FullSketch()))
                }.focusSection()
    }
    private func card(_ title: String, _ badge: String, _ lines: [String], _ key: String, _ id: V, _ sketch: AnyView) -> some View {
        Button { onPick(key) } label: {
            VStack(alignment: .leading, spacing: 0) {
                sketch.padding(11 * U).frame(maxWidth: .infinity).frame(height: 150 * U, alignment: .topLeading)
                    .background(Color(red: 0.043, green: 0.047, blue: 0.071)).clipShape(RoundedRectangle(cornerRadius: 10 * U))
                HStack(spacing: 8 * U) {
                    Text(title).font(.system(size: 20 * U, weight: .heavy))
                    if current == key { Label(tv.tr("Đang dùng", "In use"), systemImage: "checkmark").font(.system(size: 10 * U, weight: .bold)).padding(.horizontal, 7 * U).padding(.vertical, 3 * U).background(Capsule().fill(Color(red: 0.19, green: 0.82, blue: 0.35))).foregroundColor(.black) }
                    else if !badge.isEmpty { Text(badge).font(.system(size: 10 * U, weight: .bold)).padding(.horizontal, 7 * U).padding(.vertical, 3 * U).background(Capsule().fill(Color(red: 0.275, green: 0.345, blue: 0.941))) }
                }.padding(.top, 14 * U)
                VStack(alignment: .leading, spacing: 5 * U) {
                    ForEach(lines, id: \.self) { l in
                        HStack(alignment: .top, spacing: 8 * U) {
                            Circle().fill(Color.white.opacity(0.55)).frame(width: 5 * U, height: 5 * U).padding(.top, 6 * U)
                            Text(l).font(.system(size: 12 * U)).foregroundColor(.white.opacity(0.82)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.padding(.top, 8 * U)
                Spacer(minLength: 0)
            }.padding(18 * U).frame(width: 280 * U, height: 340 * U, alignment: .topLeading)
                .overlay(RoundedRectangle(cornerRadius: 16 * U).stroke(Color.white.opacity(current == key ? 0.7 : 0), lineWidth: 2 * U))
        }.buttonStyle(TVTileStyle(radius: 16 * U)).focused(focus, equals: id)
    }
}

private let sketchColors: [Color] = [Color(hex: 0x4A5A7A), Color(hex: 0x7A4A4A), Color(hex: 0x4A7A5A), Color(hex: 0x7A6A3A), Color(hex: 0x5A4A7A)]
private let sketchBg = Color(hex: 0x0B0C12)

/// Picture of Orbo Cinema: big hero with logo/lines/buttons, a row whose first card is wide.
private struct FullSketch: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8 * U) {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(hex: 0x3A4A7A), Color(hex: 0x8A5A6A), Color(hex: 0xC99A6A)], startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(stops: [.init(color: sketchBg, location: 0), .init(color: .clear, location: 0.6)], startPoint: .leading, endPoint: .trailing)
                VStack(alignment: .leading, spacing: 4 * U) {
                    RoundedRectangle(cornerRadius: 3 * U).fill(Color.white).frame(width: 62 * U, height: 12 * U)
                    RoundedRectangle(cornerRadius: 2 * U).fill(Color.white.opacity(0.55)).frame(width: 80 * U, height: 4 * U)
                    HStack(spacing: 4 * U) {
                        Capsule().fill(Color.white).frame(width: 32 * U, height: 11 * U)
                        Capsule().fill(Color.white.opacity(0.35)).frame(width: 32 * U, height: 11 * U)
                    }
                }.padding(.leading, 9 * U).padding(.top, 20 * U)
            }.frame(height: 80 * U).clipShape(RoundedRectangle(cornerRadius: 6 * U))
            HStack(spacing: 5 * U) {
                RoundedRectangle(cornerRadius: 4 * U).fill(Color(hex: 0x4A5A8A)).frame(width: 72 * U, height: 40 * U)
                    .overlay(RoundedRectangle(cornerRadius: 4 * U).stroke(Color.white, lineWidth: 1.5 * U))
                ForEach(0..<5, id: \.self) { i in RoundedRectangle(cornerRadius: 3 * U).fill(sketchColors[i]).frame(width: 27 * U, height: 40 * U) }
            }
        }
    }
}

/// Picture of Orbo Spotlight: picture top right fading into black, logo + details top left, poster rows in the lower half.
private struct CineSketch: View {
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                sketchBg
                ZStack {
                    LinearGradient(colors: [Color(hex: 0x6A3A2A), Color(hex: 0xC9703A), Color(hex: 0x2A2A3A)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    LinearGradient(stops: [.init(color: sketchBg, location: 0), .init(color: .clear, location: 0.3)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(stops: [.init(color: .clear, location: 0.7), .init(color: sketchBg, location: 1)], startPoint: .top, endPoint: .bottom)
                }.frame(width: g.size.width * 0.62, height: g.size.height * 0.58).position(x: g.size.width * 0.69, y: g.size.height * 0.29)
                VStack(alignment: .leading, spacing: 4 * U) {
                    RoundedRectangle(cornerRadius: 3 * U).fill(Color.white).frame(width: 54 * U, height: 12 * U)
                    RoundedRectangle(cornerRadius: 2 * U).fill(Color.white.opacity(0.5)).frame(width: 70 * U, height: 4 * U)
                    RoundedRectangle(cornerRadius: 2 * U).fill(Color.white.opacity(0.35)).frame(width: 62 * U, height: 4 * U)
                }.padding(.leading, 9 * U).padding(.top, 22 * U)
                HStack(spacing: 5 * U) {
                    ForEach(0..<9, id: \.self) { i in RoundedRectangle(cornerRadius: 3 * U).fill(sketchColors[i % 5]).frame(width: 22 * U, height: 33 * U) }
                }.padding(.leading, 9 * U).offset(y: g.size.height - 23 * U)
            }.clipShape(RoundedRectangle(cornerRadius: 6 * U))
        }
    }
}
