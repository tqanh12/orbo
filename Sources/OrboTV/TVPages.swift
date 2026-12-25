import SwiftUI

// Search and My List. What is selected and what a key does: `TVSearchModel` / `TVListModel` (TVNav.swift); here it is only drawn.

/// Poster grid; the list glides so that the selected row sits at 30 % of its height.
struct TVPosterGrid: View {
    let items: [Meta]
    let i: Int
    let on: Bool
    let size: TVGridSize
    let width: CGFloat, radius: CGFloat
    var body: some View {
        let top = size.scroll(i, items.count), line = size.h + size.gapY
        let first = max(0, Int((top - size.top) / line) - 1) * size.cols, last = min(items.count, (Int((top + size.height) / line) + 2) * size.cols)
        ZStack(alignment: .topLeading) {
            ForEach(first..<max(first, last), id: \.self) { n in
                let f = on && n == i
                TVPosterFace(m: items[n], w: size.w, h: size.h, radius: radius, on: f).scaleEffect(f ? 1.07 : 1).animation(TV_ZOOM, value: f)
                    .offset(x: size.left + CGFloat(n % size.cols) * (size.w + size.gapX), y: size.top + CGFloat(n / size.cols) * line).zIndex(f ? 1 : 0)
            }
        }
        .frame(width: width, height: size.height, alignment: .topLeading)
        .animation(TV_ROWS) { $0.offset(y: -top) }
        .frame(width: width, height: size.height, alignment: .topLeading).clipped()
    }
}

struct TVListPage: View {
    @EnvironmentObject var tv: TVState
    @ObservedObject var p: TVListModel
    let cine: Bool
    var body: some View {
        ZStack(alignment: .topLeading) {
            if p.items.isEmpty { Text(tv.tr("Chưa có gì. Mở một phim và chọn \"Danh sách\".", "Nothing yet. Open a title and choose \"My List\".")).font(.system(size: 34)).foregroundColor(.white.opacity(0.65)).frame(width: cine ? 1768 : 1920, height: p.grid.height) }
            TVPosterGrid(items: p.items, i: p.i, on: p.live, size: p.grid, width: cine ? 1768 : 1920, radius: cine ? 16 : 20)
        }.offset(x: cine ? 152 : 0, y: cine ? 0 : 128)
    }
}

struct TVSearchPage: View {
    @EnvironmentObject var tv: TVState
    @ObservedObject var p: TVSearchModel
    let cine: Bool
    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 26) {
                keyboard
                words
            }.offset(x: cine ? 232 : 80, y: 40)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 20) {
                    if p.typing { Image(systemName: "magnifyingglass").font(.system(size: 40, weight: .semibold)) }
                    Text(p.title).font(.system(size: 48, weight: .semibold)).lineLimit(1).truncationMode(.head)
                    if p.busy { ProgressView() }
                }.frame(height: 68).padding(.leading, 16)
                ZStack(alignment: .topLeading) {
                    if p.none { Text(tv.tr("Không tìm thấy gì.", "Nothing found.")).font(.system(size: 32)).foregroundColor(.white.opacity(0.65)).padding(28) }
                    TVPosterGrid(items: p.posters, i: p.g, on: p.live && p.area == .grid, size: p.grid, width: cine ? 1000 : 1136, radius: 16)
                }
            }.frame(width: cine ? 1000 : 1136, alignment: .leading).offset(x: cine ? 884 : 736, y: 40)
        }.offset(y: cine ? 0 : 128)
    }

    private var keyboard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) { key(0, 297); key(1, 297) }
            ForEach(0..<6, id: \.self) { r in HStack(spacing: 6) { ForEach(0..<6, id: \.self) { c in key(2 + r * 6 + c, 95) } } }
        }.frame(width: 600, alignment: .leading)
    }
    private func key(_ i: Int, _ w: CGFloat) -> some View {
        let f = p.live && p.area == .keys && p.k == i, s = TVSearchModel.keys[i]
        return Group { if i < 2 { Image(systemName: s).font(.system(size: 36, weight: .medium)) } else { Text(s).font(.system(size: 38)) } }
            .frame(width: w, height: 80).foregroundColor(f ? .black : .white).background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(f ? 1 : 0.1)))
    }
    private var words: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(p.words.enumerated()), id: \.offset) { i, s in
                let f = p.live && p.area == .words && p.w == i, sel = p.selectedWord == i
                Text(s).font(.system(size: 34, weight: f || sel ? .bold : .regular)).lineLimit(1).foregroundColor(f ? .black : .white.opacity(sel ? 1 : 0.8))
                    .padding(.horizontal, 24).frame(width: 600, height: TVSearchModel.wordH, alignment: .leading).background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(f ? 1 : 0)))
                    .offset(y: CGFloat(i) * TVSearchModel.wordH)
            }
        }
        .frame(width: 600, height: p.wordsH, alignment: .topLeading)
        .animation(TV_ROWS) { $0.offset(y: -p.wordScroll) }
        .frame(width: 600, height: p.wordsH, alignment: .topLeading).clipped()
    }
}
