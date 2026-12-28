import SwiftUI
import UIKit

/// Android TV dp -> tvOS points (1080p: 1 dp = 2 pt). The Android TV app is the visual reference, so sizes are written in its dp.
let U: CGFloat = 2

/// Focus ids of the Settings page (the other pages of the main screen have no tvOS focus of their own, see TVRemote.swift).
enum TVFocus: Hashable { case item(String) }

/// Pictures of the whole app: kept decoded in memory, so a poster that slides back in or a page that is opened again never blinks.
enum TVImages {
    private static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 180 << 20; return c }()
    static func link(_ url: String?) -> String? { url.flatMap { $0.isEmpty ? nil : $0.replacingOccurrences(of: "http://", with: "https://") } }
    static func ready(_ link: String?) -> UIImage? { link.flatMap { cache.object(forKey: $0 as NSString) } }
    static func load(_ link: String) async -> UIImage? {
        if let i = ready(link) { return i }
        guard let u = URL(string: link), let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode ?? 200 < 400, let raw = UIImage(data: d) else { return nil }
        // never larger than the screen
        let k = min(1, 1920 / max(raw.size.width, 1))
        guard let i = await raw.byPreparingThumbnail(ofSize: CGSize(width: raw.size.width * k, height: raw.size.height * k)) else { return nil }
        cache.setObject(i, forKey: link as NSString, cost: Int(i.size.width * i.scale * i.size.height * i.scale) * 4)
        return i
    }
}

struct TVRemoteImage: View {
    let url: String?
    var fit = false
    @State private var got: (link: String, image: UIImage)?
    var body: some View {
        let link = TVImages.link(url)
        let now = got.flatMap { $0.link == link ? $0.image : nil } ?? TVImages.ready(link)
        ZStack {
            if let now { Image(uiImage: now).resizable().aspectRatio(contentMode: fit ? .fit : .fill).transition(.opacity) } else { Color.clear }
        }
        .task(id: link) {
            guard let link, TVImages.ready(link) == nil else { if let link, let i = TVImages.ready(link) { got = (link, i) }; return }
            guard let i = await TVImages.load(link), !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { got = (link, i) }
        }
    }
}

/// One picture fading into the next: the old one stays until the new one is there. `wait`: nil may still turn into a picture.
struct TVFadeImage: View {
    let url: String?
    let wait: Bool
    @State private var got: (link: String, image: UIImage)?
    var body: some View {
        ZStack {
            Color.clear
            if let g = got { Color.clear.overlay { Image(uiImage: g.image).resizable().aspectRatio(contentMode: .fill) }.clipped().id(g.link).transition(.opacity) }
        }
        .task(id: "\(url ?? "")|\(wait)") {
            guard let link = TVImages.link(url) else { if !wait { withAnimation(.easeInOut(duration: 0.5)) { got = nil } }; return }
            if got?.link == link { return }
            let i = await TVImages.load(link)
            if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.5)) { got = i.map { (link, $0) } } }
        }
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
    var round = false
    var body: some View {
        let n = index == Mascot.adminAvatar ? Mascot.photoCount : (index >= Mascot.photoBase ? index - Mascot.photoBase : index % Mascot.photoCount)
        Image("mascot\(min(n, Mascot.photoCount))").resizable().scaledToFill()
            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * (round ? 0.5 : 0.2), style: round ? .circular : .continuous))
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
    /// The logo is still being looked up: nothing is drawn yet, not the plain name first.
    var pending = false
    @State private var dark = false
    @State private var img: UIImage?
    var body: some View {
        if let l = logo ?? meta.logo, !l.isEmpty {
            // same rule as iOS (LogoTone): only a black / very dark logo is drawn white
            // LogoTone cuts the transparent margin, so every logo fills its box alike (Cane 25/12)
            Group { if let img { Image(uiImage: img).resizable().scaledToFit().brightness(dark ? 1 : 0) } else { Color.clear } }
                .frame(width: width, height: height, alignment: align)
                .task(id: l) {
                    let u = l.replacingOccurrences(of: "http://", with: "https://")
                    img = await LogoTone.image(u)
                    dark = await LogoTone.isDark(u)
                }
        } else if pending { Color.clear.frame(width: width, height: height)
        } else {
            Text(meta.name).font(.system(size: fontSize, weight: .bold)).foregroundColor(.white).lineLimit(2).frame(maxWidth: width, alignment: align == .center ? .center : .leading)
        }
    }
}

/// Hero text during a trailer (Android TV / Samsung / LG, Cane 24/12): a few seconds after the trailer really plays the summary fades out and the logo shrinks
/// while the block slides down, both in the same 800 ms cubic-bezier(0.333, 0, 0.667, 1); when the trailer ends or the title changes everything grows back the same way.
let TV_HERO_CURVE = Animation.timingCurve(0.3333, 0, 0.6667, 1, duration: 0.8)
struct TVHideDesc: ViewModifier {
    let id: String?
    let after: Double
    @Binding var hide: Bool
    @ObservedObject private var t = TVTrailers.shared
    func body(content: Content) -> some View {
        let on = t.playing && id != nil && t.forID == id
        content.task(id: on) {
            if on { try? await Task.sleep(nanoseconds: UInt64(after * 1e9)); if !Task.isCancelled { withAnimation(TV_HERO_CURVE) { hide = true } } }
            else if hide { withAnimation(TV_HERO_CURVE) { hide = false } }
        }
    }
}

/// "Series · Drama · 2023 · 2 h 10 min · IMDb 7.8"
struct TVInfoLine: View {
    @EnvironmentObject var tv: TVState
    let meta: Meta
    var size: CGFloat = 15 * U
    var body: some View {
        let parts = [meta.isSeries ? tv.t("series") : tv.tr("Phim", "Film"), meta.genres?.first, meta.yearText, meta.runtime].compactMap { $0 }.filter { !$0.isEmpty }
        HStack(spacing: 8 * U) {
            Text(parts.joined(separator: "  ·  ")).font(.system(size: size, weight: .semibold)).foregroundColor(.white).lineLimit(1)
            if let r = meta.imdbRating, !r.isEmpty {
                TVImdb(rating: r, size: size * 0.87)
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
