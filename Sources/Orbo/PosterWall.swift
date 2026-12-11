import SwiftUI

/// The drifting poster wall from Cinesense's configure page: tilted columns of posters scrolling in opposite directions
/// under a dark tinted veil. Used behind the login and profile screens.
struct PosterWall: View {
    @State private var posters: [URL] = []
    @State private var shown = false
    private let start = Date()

    var body: some View {
        GeometryReader { g in
            let cols = g.size.width < 640 ? 4 : 6
            ZStack {
                Theme.bg
                if !posters.isEmpty { wall(size: g.size, cols: cols).opacity(shown ? 0.55 : 0).animation(.easeIn(duration: 1.2), value: shown) }
                veil
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .task { await load() }
    }

    private func wall(size: CGSize, cols: Int) -> some View {
        let gap: CGFloat = 14
        let totalW = size.width * 1.4
        let w = (totalW - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let h = w * 1.5
        let perCol = 8
        let colH = (h + gap) * CGFloat(perCol)   // one repeat of a column
        return TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSince(start)
            HStack(alignment: .top, spacing: gap) {
                ForEach(0..<cols, id: \.self) { c in
                    let even = c % 2 == 1                      // like :nth-child(even)
                    let period = even ? 95.0 : 80.0
                    let phase = CGFloat((t.truncatingRemainder(dividingBy: period)) / period)
                    let off = even ? -colH * (1 - phase) : -colH * phase   // even columns drift the other way
                    VStack(spacing: gap) {
                        ForEach(0..<(perCol * 2), id: \.self) { i in
                            let u = posters[(c * 3 + (i % perCol)) % posters.count]
                            AsyncImage(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.05) }
                                .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }.offset(y: off)
                }
            }
            .frame(width: totalW, height: size.height * 1.4, alignment: .top)
            .clipped()
            .saturation(1.1)
            .blur(radius: 3)
            .rotationEffect(.degrees(-8))
            .scaleEffect(1.15)
            .position(x: size.width / 2, y: size.height / 2)
        }
    }

    private var veil: some View {
        ZStack {
            RadialGradient(colors: [Theme.accent.opacity(0.28), .clear], center: UnitPoint(x: 0.15, y: -0.1), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color(hex: 0x8A4DFF).opacity(0.22), .clear], center: UnitPoint(x: 1.1, y: 1.1), startRadius: 0, endRadius: 520)
            LinearGradient(stops: [.init(color: Theme.bg.opacity(0.72), location: 0), .init(color: Theme.bg.opacity(0.9), location: 0.55), .init(color: Theme.bg.opacity(0.97), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }.allowsHitTesting(false)
    }

    private func load() async {
        var urls: [URL] = []
        if !Config.tmdbKey.isEmpty {
            for page in 1...2 {
                if let d = await Tmdb.get("/trending/all/week", ["page=\(page)"]), let p = try? JSONDecoder().decode(Tmdb.Page.self, from: d) {
                    urls += p.results.compactMap { $0.value }.compactMap { $0.poster_path }.compactMap { URL(string: "https://image.tmdb.org/t/p/w342" + $0) }
                }
            }
        }
        if urls.count < 24 {
            for c in Addon.cinemeta.catalogs.prefix(2) {
                urls += (await AddonClient.catalog(Addon.cinemeta, c)).compactMap { $0.poster }.compactMap { URL(string: $0) }
            }
        }
        urls = Array(NSOrderedSet(array: urls).array as? [URL] ?? urls).shuffled()
        guard !urls.isEmpty else { return }
        posters = urls
        shown = true
    }
}
