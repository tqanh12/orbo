import SwiftUI

/// Netflix-style backdrop for the login / profile screens: one trending title, textless art if TMDB has it
/// (portrait poster on iPhone, landscape backdrop on iPad), zooming slowly around the detected subject so faces are never cut,
/// fading into the dark blue-violet background, with the title's logo at the bottom centre.
struct ProfileBackdrop: View {
    var showTitle = true
    @EnvironmentObject var app: AppState
    @State private var pick: Pick?
    @State private var zoom = false
    @State private var failed = false

    struct Pick { var poster: URL?; var backdrop: URL?; var logo: URL?; var subtitle: String }
    private static var cached: Pick?
    private static let base = Color(hex: 0x0E0B24)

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
            ZStack(alignment: .bottom) {
                Self.base
                if failed { PosterWall() }
                if let p = pick, let url = (wide ? p.backdrop ?? p.poster : p.poster ?? p.backdrop) {
                    FocusImage(url: url, targetY: wide ? 0.38 : 0.34)
                        .frame(width: g.size.width, height: g.size.height * (wide ? 0.78 : 0.82))
                        .scaleEffect(zoom ? 1.14 : 1.0, anchor: UnitPoint(x: 0.5, y: wide ? 0.38 : 0.34))
                        .clipped()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .animation(.easeInOut(duration: 32), value: zoom)
                    LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: Self.base.opacity(0.85), location: 0.78), .init(color: Self.base, location: 0.9)],
                                   startPoint: .top, endPoint: .bottom)
                    LinearGradient(colors: [Color.black.opacity(0.45), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.18))
                    if showTitle { titleBlock(p, height: g.size.height) }
                }
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
        }
        .ignoresSafeArea()
        .task { await load() }
    }

    private func titleBlock(_ p: Pick, height: CGFloat) -> some View {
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
        if let c = Self.cached { pick = c; zoom = true; return }
        let lang = app.lang
        guard let d = await Tmdb.get("/trending/all/week", ["language=\(lang)"]),
              let t = try? JSONDecoder().decode(Trend.self, from: d) else { failed = true; return }
        let items = t.results.filter { $0.media_type == "movie" || $0.media_type == "tv" }.prefix(10)
        guard let it = items.randomElement() else { failed = true; return }
        let kind = it.media_type ?? "movie"
        guard let id = await Tmdb.get("/\(kind)/\(it.id)/images", ["include_image_language=\(lang),en,null"]),
              let im = try? JSONDecoder().decode(Imgs.self, from: id) else { failed = true; return }
        func best(_ l: [Imgs.L]?, _ code: String??) -> String? {
            (l ?? []).filter { $0.file_path != nil && (code == nil || $0.iso_639_1 == code!) }
                .sorted { ($0.vote_average ?? 0) > ($1.vote_average ?? 0) }.first?.file_path
        }
        let img = "https://image.tmdb.org/t/p/"
        // textless art first (language == null), otherwise whatever TMDB ranks best
        let poster = best(im.posters, .some(nil)) ?? best(im.posters, nil)
        let back = best(im.backdrops, .some(nil)) ?? best(im.backdrops, nil)
        let logo = best(im.logos, .some(lang)) ?? best(im.logos, .some("en")) ?? best(im.logos, .some(nil))
        let year = String((it.release_date ?? it.first_air_date ?? "").prefix(4))
        let type = kind == "tv" ? app.t("series") : app.t("films")
        let p = Pick(poster: poster.flatMap { URL(string: img + "w780" + $0) }, backdrop: back.flatMap { URL(string: img + "w1280" + $0) },
                     logo: logo.flatMap { URL(string: img + "w500" + $0) }, subtitle: year.isEmpty ? type : "\(type)  •  \(year)")
        if p.poster == nil && p.backdrop == nil { failed = true; return }
        Self.cached = p
        pick = p
        zoom = true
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
