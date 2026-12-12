import SwiftUI

/// Netflix-style backdrop for the login / profile screens: a few trending titles, textless art if TMDB has it
/// (portrait poster on iPhone, landscape backdrop on iPad), always slowly zooming around the detected subject (faces are never
/// cut), cross-fading into the next one without ever showing an empty frame, fading into the dark blue-violet background,
/// with the current title's logo at the bottom centre.
struct ProfileBackdrop: View {
    var showTitle = true
    @EnvironmentObject var app: AppState
    @State private var slides: [Slide] = []
    @State private var failed = false
    @State private var t0 = Date()

    struct Slide: Identifiable {
        let id = UUID()
        var image: UIImage; var focal: CGPoint
        var logo: URL?; var subtitle: String
    }
    private static var cached: [Slide] = []
    private static let base = Color(hex: 0x0E0B24)
    private let period = 9.0, fade = 1.4, maxZoom = 0.16

    private struct Trend: Decodable {
        struct I: Decodable { var id: Int; var media_type: String?; var title: String?; var name: String?; var release_date: String?; var first_air_date: String? }
        var results: [I]
    }
    private struct Imgs: Decodable {
        struct L: Decodable { var file_path: String?; var iso_639_1: String?; var vote_average: Double? }
        var posters: [L]?; var backdrops: [L]?; var logos: [L]?
    }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            let ty: CGFloat = wide ? 0.38 : 0.34
            ZStack(alignment: .bottom) {
                Self.base
                if failed { PosterWall() }
                if !slides.isEmpty {
                    TimelineView(.animation) { tl in
                        let t = tl.date.timeIntervalSince(t0)
                        let n = slides.count
                        let cycle = period * Double(n)
                        ZStack {
                            ForEach(Array(slides.enumerated()), id: \.element.id) { i, s in
                                let local = (t - Double(i) * period).truncatingRemainder(dividingBy: cycle)
                                let l = local < 0 ? local + cycle : local
                                // newer slide fades in on top of the older one, which stays fully opaque underneath: no dark frame
                                let firstRound = t < cycle && i == 0
                                let visible = l < period + fade || (n == 1)
                                if visible {
                                    let z = 1 + maxZoom * min(1, (firstRound ? t : l) / (period + fade))
                                    FocusLayout(image: s.image, focal: s.focal, targetY: ty)
                                        .frame(width: g.size.width, height: g.size.height * (wide ? 0.78 : 0.82))
                                        .scaleEffect(z, anchor: UnitPoint(x: 0.5, y: ty))
                                        .clipped()
                                        .frame(width: g.size.width, height: g.size.height, alignment: .top)
                                        .opacity(firstRound || n == 1 ? 1 : min(1, l / fade))
                                        .zIndex(-l)
                                }
                            }
                        }
                    }
                    LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: Self.base.opacity(0.85), location: 0.78), .init(color: Self.base, location: 0.9)],
                                   startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: [Color.black.opacity(0.45), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.18))
                    if showTitle {
                        TimelineView(.periodic(from: t0, by: 0.5)) { tl in
                            // the logo changes only once the new picture has fully faded in
                            let idx = Int(max(0, tl.date.timeIntervalSince(t0) - fade) / period) % max(1, slides.count)
                            ZStack { titleBlock(slides[idx], height: g.size.height).id(slides[idx].id).transition(.opacity) }
                                .animation(.easeInOut(duration: 0.6), value: idx)
                        }
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
        }
        .ignoresSafeArea(.all)
        .ignoresSafeArea(.keyboard)
        .allowsHitTesting(false)
        .task { await load() }
    }

    private func titleBlock(_ p: Slide, height: CGFloat) -> some View {
        VStack(spacing: 10) {
            if let l = p.logo {
                AsyncImage(url: l) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                    .frame(maxWidth: 260, maxHeight: 84)
            }
            Text(p.subtitle).font(.subheadline).foregroundColor(.white.opacity(0.9))
        }
        .padding(.bottom, height * 0.30)
    }

    private func load() async {
        if !Self.cached.isEmpty { slides = Self.cached; t0 = Date(); return }
        let lang = app.lang
        guard let d = await Tmdb.get("/trending/all/week", ["language=\(lang)"]),
              let t = try? JSONDecoder().decode(Trend.self, from: d) else { failed = true; return }
        let items = Array(t.results.filter { $0.media_type == "movie" || $0.media_type == "tv" }.prefix(12).shuffled().prefix(5))
        let wide = UIDevice.current.userInterfaceIdiom == .pad
        // fetch every slide (image decoded + subject found) before the show starts, so a cross-fade never meets an unloaded image
        let seriesLabel = app.t("series"), filmLabel = app.t("films")
        var out: [Int: Slide] = [:]
        await withTaskGroup(of: (Int, Slide?).self) { g in
            for (i, it) in items.enumerated() {
                g.addTask { (i, await Self.makeSlide(it.id, it.media_type ?? "movie", lang: lang, wide: wide,
                                                     year: String((it.release_date ?? it.first_air_date ?? "").prefix(4)), tv: it.media_type == "tv",
                                                     seriesLabel: seriesLabel, filmLabel: filmLabel)) }
            }
            for await (i, s) in g { if let s { out[i] = s } }
        }
        let list = out.keys.sorted().compactMap { out[$0] }
        if list.isEmpty { failed = true; return }
        Self.cached = list
        slides = list
        t0 = Date()
    }

    private static func makeSlide(_ id: Int, _ kind: String, lang: String, wide: Bool, year: String, tv: Bool, seriesLabel: String, filmLabel: String) async -> Slide? {
        guard let d = await Tmdb.get("/\(kind)/\(id)/images", ["include_image_language=\(lang),en,null"]),
              let im = try? JSONDecoder().decode(Imgs.self, from: d) else { return nil }
        func best(_ l: [Imgs.L]?, _ code: String??) -> String? {
            (l ?? []).filter { $0.file_path != nil && (code == nil || $0.iso_639_1 == code!) }
                .sorted { ($0.vote_average ?? 0) > ($1.vote_average ?? 0) }.first?.file_path
        }
        let base = "https://image.tmdb.org/t/p/"
        // textless art first (language == null), otherwise whatever TMDB ranks best
        let poster = best(im.posters, .some(nil)) ?? best(im.posters, nil)
        let back = best(im.backdrops, .some(nil)) ?? best(im.backdrops, nil)
        let logo = best(im.logos, .some(lang)) ?? best(im.logos, .some("en")) ?? best(im.logos, .some(nil))
        let posterURL: String? = poster.map { base + "w780" + $0 }
        let backURL: String? = back.map { base + "w1280" + $0 }
        let pick: String? = wide ? (backURL ?? posterURL) : (posterURL ?? backURL)
        guard let u = pick.flatMap({ URL(string: $0) }), let (img, focal) = await FocusStore.shared.load(u) else { return nil }
        let type = tv ? seriesLabel : filmLabel
        return Slide(image: img, focal: focal, logo: logo.flatMap { URL(string: base + "w500" + $0) }, subtitle: year.isEmpty ? type : "\(type)  •  \(year)")
    }
}

/// Rounded-square avatar tile like Netflix's profile picker.
struct MascotTile: View {
    let index: Int
    var size: CGFloat = 96
    var body: some View {
        let n = index >= Mascot.photoBase ? index - Mascot.photoBase : index % Mascot.photoCount
        Image("mascot\(min(n, Mascot.photoCount - 1))").resizable().scaledToFill()
            .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))
    }
}
