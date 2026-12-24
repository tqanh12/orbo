import SwiftUI

/// Android TV dp -> tvOS points (1080p: 1 dp = 2 pt). The Android TV app is the visual reference, so sizes are written in its dp.
let U: CGFloat = 2

/// Every focusable thing on the main screen. One FocusState holds it, so focus can be put back exactly where it was
/// (after a title page, Back, a tab preview) instead of being left to the system.
enum TVFocus: Hashable {
    case avatar
    case tab(Int)
    case play, info
    case card(String)      // "<rowKey>|<metaID>"
    case key(Int)          // search keyboard
    case word(Int)         // search genre / prediction list
    case grid(String)      // search / list poster
    case item(String)      // settings and other lists
}

struct TVRemoteImage: View {
    let url: String?
    var fit = false
    var body: some View {
        if let s = url?.replacingOccurrences(of: "http://", with: "https://"), let u = URL(string: s) {
            AsyncImage(url: u, transaction: Transaction(animation: .easeOut(duration: 0.25))) { ph in
                if let i = ph.image { i.resizable().aspectRatio(contentMode: fit ? .fit : .fill) } else { Color.clear }
            }
        } else { Color.clear }
    }
}

/// "ORBO" in the thin brand weight.
struct TVWordmark: View {
    var size: CGFloat = 26 * U
    var body: some View { Text("ORBO").font(.custom("SFProDisplay-Ultralight", size: size)).tracking(size * 0.2).foregroundColor(.white) }
}

/// Pill used by the top bar, Play / More info, and menus: white when focused, grey when selected.
struct TVPillStyle: ButtonStyle {
    var selected = false
    var primary = false
    var icon: String? = nil
    func makeBody(configuration: Configuration) -> some View { PillBody(label: configuration.label, selected: selected, primary: primary) }
    struct PillBody<L: View>: View {
        let label: L; let selected: Bool; let primary: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            label.font(.system(size: 17 * U, weight: f || selected ? .bold : .medium))
                .foregroundColor(f || primary ? .black : (selected ? .white : .white.opacity(0.75)))
                .padding(.horizontal, 18 * U).padding(.vertical, 7 * U)
                .background(Capsule().fill(f ? Color.white : (primary ? Color.white.opacity(0.85) : (selected ? Color.white.opacity(0.2) : Color.white.opacity(0.0)))))
                .scaleEffect(f ? 1.04 : 1)
                .animation(.easeOut(duration: 0.12), value: f)
        }
    }
}

/// Plain focus look for rows of settings / lists: white row when focused.
struct TVRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowBody(label: configuration.label) }
    struct RowBody<L: View>: View {
        let label: L
        @Environment(\.isFocused) private var f
        var body: some View {
            label.foregroundColor(f ? .black : .white)
                .padding(.horizontal, 14 * U).padding(.vertical, 9 * U)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10 * U).fill(f ? Color.white : Color.white.opacity(0.08)))
                .animation(.easeOut(duration: 0.1), value: f)
        }
    }
}

/// Focus ring + slight grow for poster tiles in grids.
struct TVTileStyle: ButtonStyle {
    var radius: CGFloat = 8 * U
    func makeBody(configuration: Configuration) -> some View { TileBody(label: configuration.label, radius: radius) }
    struct TileBody<L: View>: View {
        let label: L; let radius: CGFloat
        @Environment(\.isFocused) private var f
        var body: some View {
            label.clipShape(RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color.white, lineWidth: f ? 3 * U : 0))
                .scaleEffect(f ? 1.07 : 1)
                .animation(.easeOut(duration: 0.12), value: f)
        }
    }
}

struct TVMascot: View {
    let index: Int
    var size: CGFloat
    var body: some View {
        let n = index == Mascot.adminAvatar ? Mascot.photoCount : (index >= Mascot.photoBase ? index - Mascot.photoBase : index % Mascot.photoCount)
        Image("mascot\(min(n, Mascot.photoCount))").resizable().scaledToFill()
            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    }
}

/// Title logo (TMDB, in the profile's language) or the plain name when there is none.
struct TVLogo: View {
    let meta: Meta
    let logo: String?
    var width: CGFloat
    var height: CGFloat
    var fontSize: CGFloat = 36 * U
    var align: Alignment = .bottomLeading
    @State private var dark = false
    var body: some View {
        if let l = logo ?? meta.logo, !l.isEmpty {
            // same rule as iOS (LogoTone): only a black / very dark logo is drawn white
            TVRemoteImage(url: l, fit: true).brightness(dark ? 1 : 0)
                .frame(width: width, height: height, alignment: align)
                .task(id: l) { dark = await LogoTone.isDark(l.replacingOccurrences(of: "http://", with: "https://")) }
        } else {
            Text(meta.name).font(.system(size: fontSize, weight: .bold)).foregroundColor(.white).lineLimit(2).frame(maxWidth: width, alignment: align == .center ? .center : .leading)
        }
    }
}

/// Hero text during a trailer (Android TV / Samsung / LG, Cane 24/12): 5 s after the trailer really plays the summary fades out and the logo shrinks
/// while the block slides down, both in the same 800 ms cubic-bezier(0.333, 0, 0.667, 1); when the trailer ends or the title changes everything grows back the same way.
let TV_HERO_CURVE = Animation.timingCurve(0.3333, 0, 0.6667, 1, duration: 0.8)
struct TVHideDesc: ViewModifier {
    let id: String?
    @Binding var hide: Bool
    @ObservedObject private var t = TVTrailers.shared
    func body(content: Content) -> some View {
        let on = t.playing && id != nil && t.forID == id
        content.task(id: on) {
            if on { try? await Task.sleep(nanoseconds: 5_000_000_000); if !Task.isCancelled { withAnimation(TV_HERO_CURVE) { hide = true } } }
            else if hide { withAnimation(TV_HERO_CURVE) { hide = false } }
        }
    }
}

/// "Series · Drama · 2023 · 2 h 10 min · IMDb 7.8"
struct TVInfoLine: View {
    let meta: Meta
    var size: CGFloat = 15 * U
    var body: some View {
        let parts = [meta.isSeries ? "Series" : "Film", meta.genres?.first, meta.yearText, meta.runtime].compactMap { $0 }.filter { !$0.isEmpty }
        HStack(spacing: 8 * U) {
            Text(parts.joined(separator: "  ·  ")).font(.system(size: size, weight: .semibold)).foregroundColor(.white).lineLimit(1)
            if let r = meta.imdbRating, !r.isEmpty {
                Text("IMDb \(r)").font(.system(size: size * 0.8, weight: .bold)).foregroundColor(.black)
                    .padding(.horizontal, 5 * U).padding(.vertical, 1 * U).background(RoundedRectangle(cornerRadius: 3 * U).fill(Color(red: 0.96, green: 0.77, blue: 0.09)))
            }
        }
    }
}

/// Hollow Top 10 number (white outline, Cinesense font) drawn behind the poster.
struct TVRankNumber: View {
    let rank: Int
    var size: CGFloat
    var body: some View {
        let f = Font.custom("SFProDisplay-Bold", size: size)
        let t = Text("\(rank)").font(f).tracking(rank >= 10 ? -0.09 * size : 0)
        ZStack {
            ForEach(Array([(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0), (0.0, -1.5), (0.0, 1.5), (-1.5, 0.0), (1.5, 0.0)].enumerated()), id: \.offset) { _, o in
                t.foregroundColor(.white).offset(x: o.0 * 2.5 * U / 2, y: o.1 * 2.5 * U / 2)
            }
            t.foregroundColor(.black)
        }.fixedSize()
    }
}
