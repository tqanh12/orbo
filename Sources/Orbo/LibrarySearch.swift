import SwiftUI

/// "My List" only – like Nuvio: sort + type filter, downloads behind an icon.
struct LibraryView: View {
    @Namespace private var zoomNS
    @EnvironmentObject var app: AppState
    @State private var typeFilter = "all"
    @State private var showDownloads = false
    @State private var showSources = false
    @StateObject private var scroll = ScrollState()
    private var posterW: CGFloat { AppState.isPad ? 100 * app.posterScale : 105 }   // iPad: same poster size as Home
    private var cols: [GridItem] { [GridItem(.adaptive(minimum: posterW), spacing: 10)] }

    private var items: [Meta] {
        var list = app.current?.watchlist ?? []
        if typeFilter != "all" { list = list.filter { $0.type == typeFilter } }
        switch app.current?.libSort ?? "added" {
        case "az": list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case "za": list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
        case "old": list.reverse()
        default: break
        }
        return app.unhidden(list.map { $0.meta })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text(app.t("myList")).font(.largeTitle.bold()).foregroundColor(Theme.text)
                    Spacer()
                    Button { showSources = true } label: { Image(systemName: "externaldrive.connected.to.line.below").font(.title3).foregroundColor(.white) }.padding(.trailing, 8)
                    Button { showDownloads = true } label: { Image(systemName: "arrow.down.to.line").font(.title3).foregroundColor(.white) }
                }.padding(.horizontal).padding(.top, 8)
                HStack(spacing: 8) {
                    chip(app.t("all"), "all"); chip(app.t("films"), "movie"); chip(app.t("series"), "series")
                    Spacer()
                    Menu {
                        sortItem(app.t("sortAdded"), "added"); sortItem(app.t("sortOld"), "old")
                        sortItem("A → Z", "az"); sortItem("Z → A", "za")
                    } label: {
                        Image(systemName: "arrow.up.arrow.down").foregroundColor(.white).padding(9).background(.ultraThinMaterial, in: Circle())
                    }
                }.padding(.horizontal).padding(.vertical, 10)
                if items.isEmpty {
                    Spacer(); Text(app.t("empty")).foregroundColor(Theme.text.opacity(0.6)); Spacer()
                } else {
                    ScrollView {
                        RefreshGap(scroll: scroll, height: 50)
                        LazyVGrid(columns: cols, spacing: 12) {
                            ForEach(items) { m in MetaLink(m) { PosterCard(meta: m, width: posterW) } }
                        }.padding(.horizontal).padding(.bottom, 100)
                        .background(ScrollObserver { y, t in scroll.update(y, t) })
                    }
                    .overlay(alignment: .top) { PullIndicator(scroll: scroll, finalY: 2).frame(maxWidth: .infinity, alignment: .top) }
                    .task { scroll.onRefresh = { await app.refreshFromAccount() } }
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .environment(\.zoomNS, zoomNS)
            .navigationDestination(for: Meta.self) { DetailView(meta: $0).zoomDest($0.zoomID ?? $0.id, zoomNS) }
            .sheet(isPresented: $showSources) { SourcesView() }
            .sheet(isPresented: $showDownloads) { NavigationStack { DownloadsView() }.presentationDragIndicator(.visible) }
        }
    }

    private func chip(_ t: String, _ v: String) -> some View {
        Button { typeFilter = v } label: {
            Text(t).font(.footnote.weight(.medium)).foregroundColor(typeFilter == v ? Theme.onAccent : .white).padding(.horizontal, 16).padding(.vertical, 7)
                .background(typeFilter == v ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
        }
    }
    private func sortItem(_ t: String, _ v: String) -> some View {
        Button { app.mutateCurrent { $0.libSort = v } } label: { Label(t, systemImage: (app.current?.libSort ?? "added") == v ? "checkmark" : "") }
    }
}

enum SearchFolder: String, Hashable { case movies, series, hidden, top }

/// Search like Nuvio / Stremio: type "folders" (Movies, Series) that open the results in the addon's own order;
/// streams-only addons (Google Drive …) sit behind a small underlined link.
struct SearchView: View {
    @Namespace private var zoomNS
    @EnvironmentObject var app: AppState
    @State private var q = ""
    @State private var series: [Meta] = []
    @State private var movies: [Meta] = []
    @State private var hidden: [Meta] = []
    @State private var diag: [String] = []
    @State private var recommended: [Meta] = []
    @State private var searching = false
    @State private var done = false
    @State private var suggestions: [Tmdb.Suggestion] = []
    @State private var resultFilter = "all"
    @State private var committed = ""   // the term whose full results are shown; set only by Search / "Show all"
    @State private var recentRaw = ""   // per profile: UserDefaults "recentSearches.<profile id>"
    private var recentKey: String { "recentSearches." + (app.currentID?.uuidString ?? "") }
    private func loadRecent() {
        UserDefaults.standard.removeObject(forKey: "recentSearches")   // old list was shared by all profiles
        recentRaw = UserDefaults.standard.string(forKey: recentKey) ?? ""
    }
    private func saveRecent(_ v: String) { recentRaw = v; UserDefaults.standard.set(v, forKey: recentKey) }
    @State private var openMeta: Meta?
    @State private var showOpen = false
    @State private var lastKey = ""
    @FocusState private var focused: Bool
    @ObservedObject private var nav = Nav.shared
    private func takeFocusRequest() {
        guard nav.focusSearch else { return }
        nav.focusSearch = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true }
    }

    private var isQuery: Bool { q.trimmingCharacters(in: .whitespaces).count >= 2 }
    private var recent: [String] { recentRaw.split(separator: "\n").map(String.init) }
    private var hasCommitted: Bool { committed.count >= 2 }
    /// iPad live search: the typed term has no results yet (debounce or request in flight) and nothing older to show.
    private var padWaiting: Bool {
        (committed != q.trimmingCharacters(in: .whitespaces) || (searching && !done)) && movies.isEmpty && series.isEmpty
    }
    /// Films and series interleaved, then ranked by how well the title matches the search term.
    private var mergedResults: [Meta] {
        var out: [Meta] = []; var seen = Set<String>()
        let a = resultFilter == "series" ? [] : movies, b = resultFilter == "movie" ? [] : series
        for i in 0..<max(a.count, b.count) {
            for m in [i < a.count ? a[i] : nil, i < b.count ? b[i] : nil].compactMap({ $0 }) where seen.insert(m.id).inserted { out.append(m) }
        }
        // best name match first; same match level -> higher IMDb rating; then the addon's own order
        let term = committed
        let scored = out.enumerated().map { (i, m) in (m, max(Relevance.score(m.name, term), m.originalName.map { Relevance.score($0, term) } ?? 0), Double(m.imdbRating ?? "") ?? 0, i) }
        return scored.sorted { l, r in l.1 != r.1 ? l.1 > r.1 : l.2 != r.2 ? l.2 > r.2 : l.3 < r.3 }.map { $0.0 }
    }
    private func filterChip(_ t: String, _ v: String) -> some View {
        Button { resultFilter = v } label: {
            Text(t).font(.footnote.weight(.medium)).foregroundColor(resultFilter == v ? Theme.onAccent : .white).padding(.horizontal, 16).padding(.vertical, 7)
                .background(resultFilter == v ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
        }
    }
    private func commit() {
        focused = false; suggestions = []
        committed = q.trimmingCharacters(in: .whitespaces)
        if committed.count >= 2 {
            var r = recent.filter { $0.caseInsensitiveCompare(committed) != .orderedSame }
            r.insert(committed, at: 0)
            saveRecent(r.prefix(8).joined(separator: "\n"))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text(app.t("search")).font(.largeTitle.bold()).foregroundColor(Theme.text).padding(.horizontal).padding(.top, 8)
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.6))
                    TextField("", text: $q, prompt: Text(app.t("searchPlaceholder")).foregroundColor(.white.opacity(0.5)))
                        .focused($focused).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).foregroundColor(.white)
                        .onSubmit { commit() }
                    if !q.isEmpty { Button { q = ""; committed = ""; focused = true } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.5)) } }
                }
                .padding(.horizontal, 14).padding(.vertical, 12).background(.ultraThinMaterial, in: Capsule()).padding(.horizontal)
                if hasCommitted, !(focused && isQuery), !AppState.isPad {
                    HStack(spacing: 8) {
                        filterChip(app.t("all"), "all"); filterChip(app.t("films"), "movie"); filterChip(app.t("series"), "series")
                        Spacer()
                    }.padding(.horizontal)
                }
                if focused, q.isEmpty, !hasCommitted, !recent.isEmpty {
                    // recent searches: only the words are tappable; any empty space (or a swipe) leaves this view
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(app.tr("Tìm gần đây", "Recent searches")).font(.headline).foregroundColor(Theme.text)
                            Spacer()
                            Button(app.tr("Xoá", "Clear")) { saveRecent("") }.font(.footnote).foregroundColor(Theme.light)
                        }
                        ForEach(recent, id: \.self) { t in
                            // the whole row, edge to edge, is the tap target
                            Button { q = t; commit() } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "clock.arrow.circlepath").foregroundColor(Theme.text.opacity(0.5))
                                    Text(t).foregroundColor(Theme.text)
                                    Spacer(minLength: 0)
                                }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture { focused = false }   // empty space below the list: close the keyboard, back to the normal page
                } else if focused, isQuery, !AppState.isPad {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(suggestions) { sg in
                                Button {
                                    focused = false; suggestions = []
                                    Task { if let m = await Tmdb.meta(for: sg) { if AppState.isPad { app.padDetail = m } else { openMeta = m; showOpen = true } } else { q = sg.title } }
                                } label: {
                                    HStack(spacing: 12) {
                                        AsyncImage(url: URL(string: sg.poster ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
                                            .frame(width: 34, height: 50).clipShape(RoundedRectangle(cornerRadius: 4))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(sg.title).font(.body.weight(.semibold)).foregroundColor(Theme.text).lineLimit(1)
                                            Text([sg.year, sg.kind == "tv" ? app.t("series") : app.t("films")].filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.caption).foregroundColor(Theme.text.opacity(0.6))
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "arrow.up.left").font(.footnote).foregroundColor(Theme.text.opacity(0.4))
                                    }.padding(.horizontal).padding(.vertical, 8).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                            Button { commit() } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "magnifyingglass").frame(width: 34)
                                    Text(app.trf("Hiện tất cả kết quả cho \"%@\"", "Show all results for \"%@\"", q)).font(.body.weight(.semibold)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }.foregroundColor(Theme.text).padding(.horizontal).padding(.vertical, 12).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.scrollDismissesKeyboard(.never)
                } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if AppState.isPad && isQuery && padWaiting {
                            SearchSkeletonRows()   // typing, results not here yet: the three rows already in place, shimmering
                        } else if !hasCommitted {
                            if false {
                                EmptyView()
                            } else {
                                Text(app.t("recommended")).font(.headline).foregroundColor(Theme.text)
                                ForEach(recommended) { row($0) }
                            }
                        } else if searching && !done && movies.isEmpty && series.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                        } else {
                            let shown = mergedResults
                            if shown.isEmpty { Text(app.t("noResults")).foregroundColor(Theme.text.opacity(0.6)).padding(.top, 20) }
                            else if AppState.isPad {
                                // iPad: results appear while typing, as three swipeable rows
                                padRow(app.tr("Kết quả hàng đầu", "Top results"), Array(shown.prefix(12)), .top)
                                padRow(app.t("films"), movies, .movies)
                                padRow(app.t("series"), series, .series)
                            } else {
                                let n = UIDevice.current.userInterfaceIdiom == .pad ? 6 : 3
                                let w = (UIScreen.main.bounds.width - 32 - CGFloat(n - 1) * 10) / CGFloat(n)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: n), spacing: 12) {
                                    ForEach(shown) { m in
                                        MetaLink(m) {
                                            PosterCard(meta: m, width: w)
                                                .overlay(alignment: .topLeading) {
                                                    Text(m.type == "series" ? app.t("series") : app.t("films")).font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
                                                        .padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule()).padding(5)
                                                }
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                            NavigationLink(value: SearchFolder.hidden) {
                                Text(app.t("searchHiddenAddons")).font(.footnote).underline().foregroundColor(.white)
                            }.padding(.top, 6)
                            
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.bottom, 100)
                }.scrollDismissesKeyboard(.immediately)
                .background(Color.black.opacity(0.001).onTapGesture { if focused && q.isEmpty { focused = false } })   // tap on empty space leaves the history view
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .environment(\.zoomNS, zoomNS)
            .navigationDestination(for: Meta.self) { DetailView(meta: $0).zoomDest($0.zoomID ?? $0.id, zoomNS) }
            .navigationDestination(isPresented: $showOpen) { if let m = openMeta { DetailView(meta: m) } }
            .onChange(of: nav.focusSearch) { _ in takeFocusRequest() }   // app-icon shortcut: keyboard up
            .onAppear { takeFocusRequest(); loadRecent() }
            .onChange(of: app.currentID) { _ in loadRecent() }
            .navigationDestination(for: SearchFolder.self) { f in
                SearchResultsList(title: f == .movies ? app.t("films") : f == .series ? app.t("series") : f == .top ? app.tr("Kết quả hàng đầu", "Top results") : app.t("searchHiddenAddons"),
                                  items: f == .movies ? movies : f == .series ? series : f == .top ? mergedResults : hidden)
            }
            .task {
                guard recommended.isEmpty else { return }   // tab re-appears: keep what is already loaded
                var r = await Tmdb.trending(lang: app.lang)
                if r.isEmpty { r = await AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0]) }
                recommended = app.unhidden(r)
            }
            .task(id: committed) { await runSearch() }
            .onChange(of: q) { v in if v.trimmingCharacters(in: .whitespaces).count < 2 { committed = "" } }
            .task(id: q) {
                let t = q.trimmingCharacters(in: .whitespaces)
                if AppState.isPad {   // no suggestion list: search for what is typed so far
                    guard t.count >= 2 else { return }
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if !Task.isCancelled, committed != t { committed = t }
                    return
                }
                guard t.count >= 2, focused else { suggestions = []; return }
                try? await Task.sleep(nanoseconds: 220_000_000)
                if Task.isCancelled { return }
                let r = await Tmdb.suggest(t, lang: app.lang)
                if !Task.isCancelled { suggestions = r }
            }
        }
    }

    /// A swipeable catalog row of results; the title opens the full list.
    private func catalogRow(_ title: String, _ items: [Meta], _ f: SearchFolder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink(value: f) {
                HStack(spacing: 6) { Text(title).font(.title3.bold()); Image(systemName: "chevron.right").font(.footnote.weight(.bold)) }
                    .foregroundColor(Theme.text)
            }.buttonStyle(.plain)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(items) { m in MetaLink(m) { PosterCard(meta: m) } }
                }
            }
        }
    }

    @ViewBuilder private func padRow(_ title: String, _ items: [Meta], _ f: SearchFolder) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title).font(.title2.bold()).foregroundColor(Theme.text)
                    Spacer()
                    NavigationLink(value: f) {
                        HStack(spacing: 4) { Text(app.tr("Xem tất cả", "See all")); Image(systemName: "chevron.right").font(.footnote.weight(.bold)) }
                            .font(.subheadline.weight(.semibold)).foregroundColor(Theme.light)
                    }.buttonStyle(.plain)
                }.padding(.horizontal)
                // the row scrolls edge to edge, but its first poster starts exactly under the search field's left edge
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(items) { m in MetaLink(m) { PosterCard(meta: m) } }
                    }.padding(.horizontal)
                }
            }
            .padding(.horizontal, -16)   // cancels the page's own side padding (the title and the posters add it back)
            .padding(.bottom, 26)
        }
    }

    private func row(_ m: Meta) -> some View { SearchRow(meta: m) }

    /// Results of several catalogs, concatenated in catalog order (each addon's own ranking is kept), duplicates dropped.
    private func fetch(_ cats: [(key: String, addon: Addon, cat: CatalogDef)], term: String, needPoster: Bool) async -> ([Meta], [String]) {
        let lists: [(metas: [Meta], note: String)] = await withTaskGroup(of: (Int, (metas: [Meta], note: String)).self) { g in
            for (i, c) in cats.enumerated() { let path = AddonClient.searchPath(c.addon, c.cat, term: term); g.addTask { (i, await AddonClient.searchCatalog(path)) } }
            var out = [(metas: [Meta], note: String)](repeating: ([], "?"), count: cats.count)
            for await (i, r) in g { out[i] = r }
            return out
        }.map { $0 }
        let notes = cats.enumerated().map { "\($1.addon.name) · \($1.cat.type)/\($1.cat.id) → \(lists[$0].metas.count) (\(lists[$0].note))" }
        var seen = Set<String>()
        return (lists.flatMap { $0.metas }.filter { (!needPoster || !($0.poster ?? "").isEmpty) && seen.insert($0.id).inserted }, notes)
    }

    private func runSearch() async {
        let term = committed
        guard term.count >= 2 else { series = []; movies = []; hidden = []; diag = []; searching = false; done = false; lastKey = ""; return }
        // the task restarts whenever the tab re-appears: same query and settings -> keep the results (and scroll position) as they are
        let key = "\(term)|\(app.currentID?.uuidString ?? "")|\(app.reloadTick)|\(app.lang)"
        if key == lastKey, done { return }
        searching = true; done = false
        try? await Task.sleep(nanoseconds: (AppState.isPad ? 50_000_000 : 300_000_000))
        if Task.isCancelled { return }
        let cats = app.searchCats.filter { app.searchEnabled($0.key) }
        // Plain ASCII (no diacritics, Latin only) -> Cinemeta: fast, and no Cinesense request. Diacritics or another script
        // (Vietnamese, German, Korean, Japanese …) -> Cinesense, which searches through TMDB and understands those names.
        // Opening a result always loads the detail through the meta addons, so Cinesense's metadata is merged in then (Meta.merged).
        let plain = term.unicodeScalars.allSatisfy { $0.isASCII }
        let cine = cats.filter { $0.addon.base.hasPrefix(Cinesense.base) }
        let main = plain || cine.isEmpty ? Addon.cinemeta.catalogs.filter { $0.searchable }.map { (AppState.catKey(Addon.cinemeta, $0), Addon.cinemeta, $0) } : cine
        let vi = term.unicodeScalars.contains { (0x1EA0...0x1EF9).contains($0.value) || "đĐơƠưƯăĂ".unicodeScalars.contains($0) }
        let searchLang: String? = vi ? "vi" : nil   // Vietnamese letters: always ask in Vietnamese, whatever the profile language is
        let other = cats.filter { c in !c.addon.base.hasPrefix(Cinesense.base) && !c.addon.builtin }
        async let h = fetch(other, term: term, needPoster: false)
        // every catalog shows up as soon as it answers (Cinemeta first, Cinesense joining later), kept in catalog order
        let age = app.current.flatMap { $0.kid ? $0.kidMaxAge : nil }
        var slots = [[Meta]](repeating: [], count: main.count)
        var notes = [String](repeating: "?", count: main.count)
        func merged(_ isSeries: Bool) -> [Meta] {
            var seen = Set<String>(), out: [Meta] = []
            for (i, c) in main.enumerated() where (c.cat.type == "series") == isSeries { for m in slots[i] where !(m.poster ?? "").isEmpty && seen.insert(m.id).inserted { out.append(m) } }
            return out
        }
        await withTaskGroup(of: (Int, [Meta], String).self) { g in
            for (i, c) in main.enumerated() {
                let path = AddonClient.searchPath(c.addon, c.cat, term: term, lang: searchLang)
                g.addTask { let r = await AddonClient.searchCatalog(path); return (i, r.metas.filter { !($0.poster ?? "").isEmpty }, "\(c.addon.name) · \(c.cat.type)/\(c.cat.id) → \(r.metas.count) (\(r.note))") }
            }
            for await (i, metas, note) in g {
                if Task.isCancelled { return }
                slots[i] = age == nil ? metas : await Kids.filter(metas, maxAge: age ?? 0)
                notes[i] = note
                series = app.unhidden(merged(true)); movies = app.unhidden(merged(false))
            }
        }
        if Task.isCancelled { return }
        var (hr, hn) = await h
        if let age = age { hr = await Kids.filter(hr, maxAge: age) }
        hidden = app.unhidden(hr)
        lastKey = key
        diag = ["lang \(AddonClient.cineLang)"] + notes + hn
        searching = false; done = true
    }
}

struct SearchRow: View {
    let meta: Meta
    var body: some View {
        MetaLink(meta) {
            HStack(spacing: 12) {
                FocusImage(url: URL(string: meta.bgURL ?? ""), targetY: 0.4).background(Theme.surface)
                    .frame(width: 138, height: 78).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(meta.name).font(.subheadline.weight(.semibold)).foregroundColor(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                    if let y = meta.yearText { Text(y).font(.caption).foregroundColor(Theme.text.opacity(0.5)) }
                }
                Spacer()
                Image(systemName: "play.circle").font(.system(size: 28)).foregroundColor(.white.opacity(0.85))
            }
        }
    }
}

struct SearchResultsList: View {
    let title: String
    let items: [Meta]
    @EnvironmentObject var app: AppState
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if items.isEmpty { Text(app.t("noResults")).foregroundColor(Theme.text.opacity(0.6)).padding(.top, 40) }
                ForEach(items) { SearchRow(meta: $0) }
            }.padding(.horizontal).padding(.bottom, 100)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(title)
    }
}


/// Three rows of grey, softly pulsing poster tiles: the layout of the live results before they arrive.
struct SearchSkeletonRows: View {
    @EnvironmentObject var app: AppState
    @State private var dim = false
    var body: some View {
        let w = 100 * app.posterScale
        VStack(alignment: .leading, spacing: 34) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.1)).frame(width: 170, height: 22)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(0..<8, id: \.self) { _ in RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)).frame(width: w, height: w * 1.5) }
                        }
                    }.disabled(true)
                }
            }
        }
        .opacity(dim ? 0.45 : 1)
        .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true } }
    }
}
