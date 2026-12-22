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
            Button(action: onAvatar) { row(AnyView(TVMascot(index: tv.current?.avatar ?? 0, size: 34 * U)), tv.current?.name ?? "", selected: false) }
                .buttonStyle(TVMenuStyle()).focused(focus, equals: .avatar)
            Spacer().frame(height: 14 * U)
            ForEach(0..<menuItems.count, id: \.self) { i in
                Button { onOpen(i) } label: {
                    row(AnyView(Image(systemName: menuItems[i].0).font(.system(size: 22 * U)).frame(width: 34 * U, height: 34 * U)), tv.t(menuItems[i].1), selected: tab == i)
                }.buttonStyle(TVMenuStyle()).focused(focus, equals: .tab(i))
            }
            Spacer()
        }
        .padding(.top, 40 * U).padding(.horizontal, 12 * U).frame(width: expanded ? 210 * U : 64 * U, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(LinearGradient(colors: [.black, .black.opacity(expanded ? 0.92 : 0)], startPoint: .leading, endPoint: .trailing))
        .animation(.easeOut(duration: 0.18), value: expanded)
        .focusSection()
    }
    private func row(_ icon: AnyView, _ label: String, selected: Bool) -> some View {
        HStack(spacing: 12 * U) {
            icon
            if expanded { Text(label).font(.system(size: 17 * U, weight: selected ? .bold : .medium)).lineLimit(1) }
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
    @State private var firstCard: TVFocus?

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
                .onChange(of: shown?.id) { _, _ in if tv.stack.isEmpty { TVTrailers.shared.focus(shown) } }
                .onChange(of: tv.stack.isEmpty) { _, empty in if empty { TVTrailers.shared.focus(shown) } }
                .onDisappear { TVTrailers.shared.stop() }

                // top left: logo + info + summary (+ Play / More info for the hero)
                if let m = shown {
                    VStack(alignment: .leading, spacing: 6 * U) {
                        Spacer(minLength: 0)
                        TVLogo(meta: m, logo: logo, width: 340 * U, height: 110 * U, fontSize: 34 * U)
                        HStack(spacing: 12 * U) {
                            if let y = m.yearText { Text(y) }; if let r = m.runtime { Text(r) }
                            if let r = m.imdbRating, !r.isEmpty { Text("IMDb \(r)").font(.system(size: 12 * U, weight: .bold)).foregroundColor(.black).padding(.horizontal, 5 * U).background(RoundedRectangle(cornerRadius: 3 * U).fill(Color(red: 0.96, green: 0.77, blue: 0.09))) }
                        }.font(.system(size: 15 * U, weight: .medium)).foregroundColor(.white.opacity(0.7))
                        if let gs = m.genres, !gs.isEmpty { Text(gs.prefix(3).joined(separator: " · ")).font(.system(size: 15 * U)).foregroundColor(.white.opacity(0.6)).lineLimit(1) }
                        if let d = m.description, !d.isEmpty { Text(d).font(.system(size: 14 * U)).lineSpacing(3 * U).foregroundColor(.white.opacity(0.85)).lineLimit(3) }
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
        VStack(spacing: 30 * U) {
            TVWordmark(size: 34 * U)
            Text("Chọn giao diện cho TV / Choose the TV layout").font(.system(size: 26 * U, weight: .bold))
            HStack(spacing: 30 * U) {
                card("Orbo Spotlight", tv.tr("Khuyên dùng", "Recommended"), ["Logo và thông tin bên trái, ảnh ở góc trên bên phải", "Logo and details on the left, picture top right"], .cine)
                card("Orbo Cinema", "", ["Giao diện kiểu Netflix: hero to, thẻ nở ngang khi chọn", "Netflix-style: big hero, card opens wide on focus"], .full)
            }.focusSection()
        }
        .defaultFocus($f, .cine).onAppear { f = .cine }
        .onExitCommand { }
    }
    private func card(_ title: String, _ badge: String, _ lines: [String], _ k: F) -> some View {
        Button { tv.setUI(k == .cine ? "cine" : "full") } label: {
            VStack(alignment: .leading, spacing: 10 * U) {
                Text(title).font(.system(size: 24 * U, weight: .bold))
                if !badge.isEmpty { Text(badge).font(.system(size: 14 * U, weight: .semibold)).foregroundColor(Color(red: 0.55, green: 0.65, blue: 1)) }
                ForEach(lines.prefix(2).enumerated().map { $0.offset }, id: \.self) { i in
                    if (tv.lang == "vi") == (i == 0) { Text(lines[i]).font(.system(size: 17 * U)).opacity(0.8) }
                }
            }.padding(24 * U).frame(width: 380 * U, height: 200 * U, alignment: .topLeading)
        }.buttonStyle(TVTileStyle(radius: 16 * U)).focused($f, equals: k)
    }
}
