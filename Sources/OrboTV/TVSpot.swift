import SwiftUI

// Orbo Spotlight ("UI 3", APP_SPEC 16.11): left icon menu, logo + info top-left, the selected title's picture top-right fading into black,
// poster rows in the lower half that never move. Sizes: `tv-common/src/style.css` (1 px there = 1 pt here).

/// Left icon menu: icons only, opens with labels over the page while the remote is in it.
struct TVSideMenu: View {
    @EnvironmentObject var tv: TVState
    @ObservedObject var nav: TVNav
    var body: some View {
        let open = nav.zone == .menu
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 28) {
                TVMascot(index: tv.current?.avatar ?? 0, size: 80, round: true)
                VStack(alignment: .leading, spacing: 0) { Text(tv.current?.name ?? "").font(.system(size: 36, weight: .semibold)); Text(tv.t("switchProfile")).font(.system(size: 24)).opacity(0.6) }.lineLimit(1).fixedSize().opacity(open ? 1 : 0)
            }.padding(.horizontal, 8).frame(width: open ? 424 : 96, height: 96, alignment: .leading).foregroundColor(open && nav.at == nil ? .black : .white)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(open && nav.at == nil ? 1 : 0))).clipShape(RoundedRectangle(cornerRadius: 20))
            Spacer().frame(height: 109)
            ForEach(nav.tabs, id: \.self) { t in
                let f = open && nav.at == t, sel = nav.tab == t
                HStack(spacing: 28) {
                    Image(systemName: t.icon).font(.system(size: 38, weight: sel ? .bold : .medium)).frame(width: 52, height: 52)
                    Text(tv.t(t.label)).font(.system(size: 36, weight: sel ? .bold : .medium)).lineLimit(1).fixedSize().opacity(open ? 1 : 0)
                }.padding(.horizontal, 20).frame(width: open ? 424 : 96, height: 92, alignment: .leading).foregroundColor(f ? .black : .white.opacity(sel ? 1 : 0.6))
                .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(f ? 1 : 0))).clipShape(RoundedRectangle(cornerRadius: 20)).padding(.bottom, 12)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 52).padding(.horizontal, 28).frame(width: open ? 480 : 152, height: 1080, alignment: .topLeading)
        .background(LinearGradient(colors: [.black.opacity(open ? 0.97 : 0.85), .black.opacity(open ? 0.85 : 0)], startPoint: .leading, endPoint: .trailing))
        .animation(.easeOut(duration: 0.18), value: open)
    }
}

struct TVSpotHomePage: View {
    @EnvironmentObject var tv: TVState
    @ObservedObject var p: TVHomeModel
    static let rowH: CGFloat = 417

    var body: some View {
        let hero = p.r < 0
        ZStack(alignment: .topLeading) {
            TVSpotPicture(meta: hero ? p.heroNow : p.now, wait: hero ? !p.heroReady : !p.ready)
            if let m = hero ? p.heroNow : p.now {
                TVSpotText(m: m, logo: hero ? p.heroLogo : p.logo, ready: hero ? p.heroReady : p.ready, hero: hero, btn: p.live && hero ? p.btn : nil)
            }
            ZStack(alignment: .topLeading) {
                ForEach(Array(p.rows.enumerated()), id: \.element.id) { i, row in
                    if abs(i - max(p.r, 0)) <= 2 { TVSpotRow(row: row, on: p.live && p.r == i).offset(y: CGFloat(i) * Self.rowH) }
                }
            }
            .frame(width: 1768, height: 497, alignment: .topLeading)
            .tvSlide(y: -CGFloat(max(p.r, 0)) * Self.rowH, TV_ROWS)
            .frame(width: 1768, height: 497, alignment: .topLeading).clipped().offset(x: 152, y: 583)
            if p.rows.isEmpty && p.hero == nil { TVPageWait(failed: p.failed, on: p.live) }
        }
    }
}

/// Picture and trailer top right: the left and bottom edges fade to black, so no edge is ever visible. A wide trailer shows whole.
private struct TVSpotPicture: View {
    let meta: Meta?
    let wait: Bool
    @ObservedObject private var tr = TVTrailers.shared
    var body: some View {
        let plays = tr.playing && meta != nil && tr.forID == meta?.id
        ZStack(alignment: .topTrailing) {
            faded(TVFadeImage(url: meta?.background, wait: wait), 1157).opacity(plays ? 0 : 1)
            if let id = meta?.id { faded(TVTrailerOverlay(id: id), min(1688, 651 * tr.ratio)) }
        }
        .frame(width: 1920, height: 651, alignment: .topTrailing).animation(.easeInOut(duration: 0.7), value: plays)
    }
    private func faded<V: View>(_ v: V, _ w: CGFloat) -> some View {
        v.frame(width: w, height: 651).clipped()
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2)], startPoint: .leading, endPoint: .trailing))
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.78), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

/// Top left: logo, facts, summary (+ Play / More info on the page's own title). The facts fade while a trailer plays and the logo slides down into their place.
private struct TVSpotText: View {
    let m: Meta
    let logo: String?
    let ready: Bool, hero: Bool
    let btn: Int?
    @State private var hide = false
    @State private var factsH: CGFloat = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TVLogo(meta: m, logo: logo, width: 680, height: 220, fontSize: 68, pending: !ready).frame(height: 220, alignment: .bottomLeading)
                .scaleEffect(hide ? 0.8 : 1, anchor: .bottomLeading).offset(y: hide ? factsH + 12 : 0)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 24) {
                    if let y = m.yearText { Text(y) }
                    if let r = m.runtime { Text(r) }
                    if let r = m.imdbRating, !r.isEmpty { TVImdb(rating: r) }
                }.font(.system(size: 32)).foregroundColor(.white.opacity(0.65)).frame(minHeight: 54).lineLimit(1)
                if let g = m.genres, !g.isEmpty { Text(g.prefix(3).joined(separator: " · ")).font(.system(size: 30)).foregroundColor(.white.opacity(0.6)).lineLimit(1) }
                if let d = m.description, !d.isEmpty { Text(d).font(.system(size: 28)).lineSpacing(5).padding(.top, 4).foregroundColor(.white.opacity(0.85)).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            }
            .background(GeometryReader { g in Color.clear.onAppear { factsH = g.size.height }.onChange(of: g.size.height) { _, h in factsH = h } })
            .padding(.top, 12).opacity(hide ? 0 : 1)
            if hero { TVHeroButtons(btn: btn, primary: false).padding(.top, 16).transition(.opacity) }
        }
        .frame(width: 880, height: 563, alignment: .bottomLeading).offset(x: 232)
        .animation(.easeInOut(duration: 0.35), value: hero)
        .modifier(TVHideDesc(id: m.id, after: 3.5, hide: $hide))
    }
}
struct TVImdb: View {
    let rating: String
    var size: CGFloat = 26
    @AppStorage("rate_imdb") private var shown = true   // the profile's IMDb switch, the same key as the phone (synced by SettingsSync)
    var body: some View {
        if shown { badge }
    }
    private var badge: some View {
        HStack(spacing: 8) {
            Text("IMDb").font(.system(size: size * 0.77, weight: .black)).foregroundColor(.black).padding(.horizontal, 8).padding(.vertical, 3).background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.96, green: 0.77, blue: 0.09)))
            Text(rating).font(.system(size: size, weight: .semibold)).foregroundColor(.white)
        }.lineLimit(1).fixedSize()   // else the row above shortens it to "IM…"
    }
}

struct TVSpotRow: View {
    let row: TVHomeRow
    let on: Bool
    private static let cw: CGFloat = 206, ch: CGFloat = 309, numSize: CGFloat = 162
    var body: some View {
        let pos = places
        let n = min(row.idx, pos.count - 1)
        let shift = max(0, pos[n] - 80 - (row.ranked ? TVRank.slot(n + 1, size: Self.numSize, card: Self.cw) : 0))   // a Top 10 row stops with the number, not the poster, at the margin
        ZStack(alignment: .topLeading) {
            Text(row.title).font(.system(size: 32, weight: .semibold)).lineLimit(1).padding(.leading, 80).padding(.top, 18)
            ZStack(alignment: .topLeading) {
                ForEach(max(0, row.idx - 3)..<min(row.items.count, row.idx + 10), id: \.self) { i in
                    let m = row.items[i], f = on && i == row.idx
                    ZStack(alignment: .topLeading) {
                        if row.ranked {
                            let slot = TVRank.slot(i + 1, size: Self.numSize, card: Self.cw)
                            TVRankNumber(rank: i + 1, size: Self.numSize).frame(width: slot + 80, height: Self.ch, alignment: .bottomLeading).offset(x: -slot, y: 25)
                        }
                        TVPosterFace(m: m, progress: row.progress[m.id], badge: row.badge[m.id], w: Self.cw, h: Self.ch, radius: 16, on: f).scaleEffect(f ? 1.1 : 1).animation(TV_ZOOM, value: f)
                    }.offset(x: pos[i], y: 92).zIndex(f ? 1 : 0)
                }
            }
            .frame(width: 1768, height: TVSpotHomePage.rowH, alignment: .topLeading)
            .tvSlide(x: -shift, TV_RAIL)
        }
        .frame(width: 1768, height: TVSpotHomePage.rowH, alignment: .topLeading)
    }
    private var places: [CGFloat] {
        var x: CGFloat = 80, out: [CGFloat] = []
        for i in row.items.indices { x += row.ranked ? TVRank.slot(i + 1, size: Self.numSize, card: Self.cw) : 0; out.append(x); x += Self.cw + (row.ranked ? 10 : 22) }
        return out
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
    var names = ("ui.cine", "ui.full")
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
                    if current == key { Text(tv.tr("Đang dùng", "In use")).font(.system(size: 10 * U, weight: .heavy)).padding(.horizontal, 8 * U).padding(.vertical, 3 * U).background(Capsule().fill(Color.white)).foregroundColor(.black) }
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
                .overlay(RoundedRectangle(cornerRadius: 16 * U).stroke(Color(red: 0.275, green: 0.345, blue: 0.941).opacity(current == key ? 1 : 0), lineWidth: 2 * U))
        }.buttonStyle(TVTileStyle(radius: 16 * U)).focused(focus, equals: id).accessibilityIdentifier(key == "cine" ? names.0 : names.1)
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
