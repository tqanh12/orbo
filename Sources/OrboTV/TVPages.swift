import SwiftUI

// MARK: Search (Netflix TV: keyboard grid top-left, genres / predictions under it, query + posters on the right; no history)

private let tvGenres: [(id: String, vi: String, en: String)] = [("Action", "Hành động", "Action"), ("Comedy", "Hài", "Comedies"), ("Drama", "Chính kịch", "Drama"),
    ("Thriller", "Giật gân", "Thrillers"), ("Horror", "Kinh dị", "Horror"), ("Romance", "Lãng mạn", "Romance"), ("Sci-Fi", "Khoa học viễn tưởng", "Sci-Fi"),
    ("Fantasy", "Giả tưởng", "Fantasy"), ("Crime", "Hình sự", "Crime"), ("Mystery", "Bí ẩn", "Mystery"), ("Adventure", "Phiêu lưu", "Adventure"),
    ("Animation", "Hoạt hình", "Animation"), ("Family", "Gia đình", "Kids & Family"), ("Documentary", "Tài liệu", "Documentaries")]

struct TVSearchPage: View {
    @EnvironmentObject var tv: TVState
    var focus: FocusState<TVFocus?>.Binding
    let enter: Int
    @State private var q = ""
    @State private var genre: Int?
    @State private var results: [Meta] = []
    @State private var recommended: [Meta] = []
    @State private var genreItems: [Meta] = []
    @State private var searching = false
    @State private var lastKey = 2
    private let keys: [String] = (97...122).map { String(UnicodeScalar($0)!) } + (1...9).map { String($0) } + ["0"]

    private var typing: Bool { !q.trimmingCharacters(in: .whitespaces).isEmpty }
    private var predictions: [String] { var seen = Set<String>(); return results.map { $0.name }.filter { seen.insert($0.lowercased()).inserted }.prefix(8).map { $0 } }
    private var list: [Meta] { typing ? results : (genre != nil ? genreItems : recommended) }

    var body: some View {
        HStack(alignment: .top, spacing: 28 * U) {
            VStack(alignment: .leading, spacing: 16 * U) {
                VStack(spacing: 3 * U) {
                    HStack(spacing: 3 * U) {
                        key(label: nil, icon: "space", idx: 0) { q += " "; genre = nil }
                        key(label: nil, icon: "delete.left", idx: 1) { q = String(q.dropLast()) }
                    }
                    ForEach(0..<6, id: \.self) { r in
                        HStack(spacing: 3 * U) {
                            ForEach(0..<6, id: \.self) { c in
                                let i = r * 6 + c
                                if i < keys.count { key(label: keys[i], icon: nil, idx: 2 + i) { q += keys[i]; genre = nil } }
                                else { Color.clear.frame(maxWidth: .infinity) }
                            }
                        }
                    }
                }.focusSection().frame(width: 300 * U)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2 * U) {
                        if typing {
                            ForEach(Array(predictions.enumerated()), id: \.offset) { i, w in word(w, i, selected: w.lowercased() == q.trimmingCharacters(in: .whitespaces).lowercased()) { q = w; genre = nil } }
                        } else {
                            ForEach(Array(tvGenres.enumerated()), id: \.offset) { i, g in word(tv.tr(g.vi, g.en), i, selected: genre == i) { genre = i } }
                        }
                    }.padding(.bottom, 40 * U)
                }.focusSection().frame(width: 300 * U)
            }
            VStack(alignment: .leading, spacing: 12 * U) {
                HStack(spacing: 10 * U) {
                    if typing { Image(systemName: "magnifyingglass").font(.system(size: 24 * U)); Text(q).font(.system(size: 24 * U, weight: .semibold)).lineLimit(1); if searching { ProgressView() } }
                    else { Text(genre.map { tv.tr(tvGenres[$0].vi, tvGenres[$0].en) } ?? tv.tr("Đề xuất cho bạn", "Search suggestions for you")).font(.system(size: 24 * U, weight: .semibold)) }
                }.frame(height: 34 * U)
                if q.trimmingCharacters(in: .whitespaces).count >= 2, !searching, results.isEmpty { Text(tv.tr("Không tìm thấy gì.", "Nothing found.")).foregroundColor(.white.opacity(0.6)) }
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16 * U), count: 4), spacing: 16 * U) {
                        ForEach(list) { m in
                            Button { tv.open(m, from: .grid(m.id)) } label: { TVRemoteImage(url: m.poster).aspectRatio(2.0 / 3.0, contentMode: .fit).background(Theme.surface) }
                                .buttonStyle(TVTileStyle()).focused(focus, equals: .grid(m.id))
                        }
                    }.padding(.horizontal, 8 * U).padding(.vertical, 14 * U).padding(.bottom, 40 * U)
                }.focusSection()
            }.frame(maxWidth: .infinity)
        }
        .padding(.leading, 40 * U).padding(.trailing, 24 * U).padding(.top, 20 * U)
        .task(id: q) {
            let term = q.trimmingCharacters(in: .whitespaces)
            guard term.count >= 2 else { results = []; searching = false; return }
            try? await Task.sleep(nanoseconds: 450_000_000); if Task.isCancelled { return }
            searching = true; let r = await search(term); if !Task.isCancelled { results = r; searching = false }
        }
        .task(id: genre) {
            guard let g = genre else { return }
            genreItems = []
            var lists: [[Meta]] = []
            for c in Addon.cinemeta.catalogs { lists.append(await AddonClient.catalog(Addon.cinemeta, c, genre: tvGenres[g].id).filter { $0.poster != nil }) }
            var all: [Meta] = []
            for i in 0..<(lists.map { $0.count }.max() ?? 0) { for l in lists where i < l.count { all.append(l[i]) } }
            if let p = tv.current, p.kid { all = await Kids.filter(all, maxAge: p.kidMaxAge) }
            genreItems = tv.unhidden(all)
        }
        .task {
            let a = await tv.top10(series: false), b = await tv.top10(series: true)
            recommended = tv.unhidden((0..<max(a.count, b.count)).flatMap { i in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap { $0 } })
        }
        .onChange(of: enter) { _, _ in focus.wrappedValue = .key(lastKey) }
    }

    private func key(label: String?, icon: String?, idx: Int, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Group { if let icon { Image(systemName: icon == "space" ? "space" : icon).font(.system(size: 22 * U)) } else { Text(label ?? "").font(.system(size: 20 * U, weight: .medium)) } }
                .frame(maxWidth: .infinity).frame(height: 40 * U)
        }.buttonStyle(TVKeyStyle()).focused(focus, equals: .key(idx)).onChange(of: focus.wrappedValue) { _, f in if f == .key(idx) { lastKey = idx } }
    }
    private func word(_ w: String, _ i: Int, selected: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(w).font(.system(size: 17 * U, weight: selected ? .bold : .medium)).lineLimit(1) }.buttonStyle(TVRowStyle()).focused(focus, equals: .word(i))
    }

    /// Same routing as the phone (APP_SPEC 7.2): plain ASCII -> Cinemeta only; diacritics / non-Latin -> Cinesense only (lang=vi for Vietnamese letters).
    private func search(_ term: String) async -> [Meta] {
        guard let p = tv.current else { return [] }
        let plain = term.unicodeScalars.allSatisfy { $0.value < 128 }
        let cine = tv.addons.filter { $0.base.hasPrefix(Cinesense.base) }
        var jobs: [(Addon, CatalogDef)] = []
        if plain || cine.isEmpty { jobs = Addon.cinemeta.catalogs.filter { $0.searchable }.map { (Addon.cinemeta, $0) } }
        else { for a in cine { for c in a.catalogs where c.searchable { jobs.append((a, c)) } } }
        let vi = term.unicodeScalars.contains { (0x1EA0...0x1EF9).contains($0.value) || "đĐơƠưƯăĂ".unicodeScalars.contains($0) }
        var res: [[Meta]] = Array(repeating: [], count: jobs.count)
        await withTaskGroup(of: (Int, [Meta]).self) { g in
            for (i, j) in jobs.enumerated() { g.addTask { (i, await AddonClient.searchCatalog(AddonClient.searchPath(j.0, j.1, term: term, lang: vi ? "vi" : nil)).metas.filter { $0.poster != nil }) } }
            for await (i, r) in g { res[i] = r }
        }
        var seen = Set<String>()
        var all = res.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        if p.kid { all = await Kids.filter(all, maxAge: p.kidMaxAge) }
        return tv.unhidden(all)
    }
}

struct TVKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label) }
    struct Body<L: View>: View {
        let label: L
        @Environment(\.isFocused) private var f
        var body: some View { label.foregroundColor(f ? .black : .white).background(RoundedRectangle(cornerRadius: 4 * U).fill(f ? Color.white : Color.white.opacity(0.1))).scaleEffect(f ? 1.08 : 1).animation(.easeOut(duration: 0.1), value: f) }
    }
}

// MARK: My List (grid, no wide card)

struct TVListPage: View {
    @EnvironmentObject var tv: TVState
    var focus: FocusState<TVFocus?>.Binding
    let enter: Int
    var body: some View {
        let hid = tv.hidden
        let items = (tv.current?.watchlist ?? []).filter { !hid.contains($0.id) }.map { $0.meta }
        VStack(alignment: .leading) {
            if items.isEmpty { Text(tv.tr("Chưa có gì. Mở một phim và chọn \"Danh sách\".", "Nothing yet. Open a title and choose \"My List\".")).foregroundColor(.white.opacity(0.6)).padding(.leading, ROW_PAD).padding(.top, 20 * U) }
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: POSTER_W), spacing: 16 * U)], spacing: 18 * U) {
                    ForEach(items) { m in
                        Button { tv.open(m, from: .grid(m.id)) } label: { TVRemoteImage(url: m.poster).frame(width: POSTER_W, height: POSTER_H).background(Theme.surface) }
                            .buttonStyle(TVTileStyle()).focused(focus, equals: .grid(m.id))
                    }
                }.padding(.horizontal, ROW_PAD).padding(.vertical, 14 * U)
            }.focusSection()
        }
        .onChange(of: enter) { _, _ in if let f = items.first { focus.wrappedValue = .grid(f.id) } }
    }
}

// MARK: Settings (short version; the rest is edited on the phone and syncs through the account)

struct TVSettingsPage: View {
    @EnvironmentObject var tv: TVState
    var focus: FocusState<TVFocus?>.Binding
    let enter: Int
    var body: some View {
        let p = tv.current
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8 * U) {
                Text(tv.t("settings")).font(.system(size: 28 * U, weight: .bold)).padding(.bottom, 8 * U)
                row("account", tv.email ?? "", tv.tr("Tài khoản", "Account")) {}
                row("profile", p?.name ?? "", tv.tr("Đổi hồ sơ", "Switch profile")) { tv.switchProfile() }
                row("lang", Langs.name(tv.lang), tv.t("language")) {}
                row("ui", tv.ui == "cine" ? "Orbo Spotlight" : "Orbo Cinema", tv.tr("Giao diện ứng dụng", "App layout")) { tv.setUI(tv.ui == "cine" ? "full" : "cine") }
                row("released", (p?.onlyReleased ?? false) ? tv.tr("Bật", "On") : tv.tr("Tắt", "Off"), tv.tr("Chỉ phim đã ra", "Released only")) {}
                row("signout", "", tv.t("signOut")) { Task { await tv.signOut() } }
                Text(tv.tr("Phụ đề, hàng Home, add-on, debrid, theo dõi: chỉnh trên điện thoại, tự đồng bộ qua tài khoản.", "Subtitles, home rows, add-ons, debrid, trackers: edit on your phone; they sync through the account.")).font(.system(size: 14 * U)).foregroundColor(.white.opacity(0.6)).padding(.top, 14 * U)
                Text("Orbo tvOS").font(.system(size: 14 * U)).foregroundColor(.white.opacity(0.4)).padding(.top, 6 * U)
            }.frame(maxWidth: 640 * U, alignment: .leading).padding(.horizontal, ROW_PAD).padding(.top, 12 * U)
        }.focusSection()
        .onChange(of: enter) { _, _ in focus.wrappedValue = .item("account") }
    }
    private func row(_ id: String, _ value: String, _ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { HStack { Text(title).font(.system(size: 19 * U, weight: .semibold)); Spacer(); Text(value).font(.system(size: 17 * U)).opacity(0.7) } }
            .buttonStyle(TVRowStyle()).focused(focus, equals: .item(id))
    }
}
