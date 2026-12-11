import SwiftUI

/// "My List" only – like Nuvio: sort + type filter, downloads behind an icon.
struct LibraryView: View {
    @EnvironmentObject var app: AppState
    @State private var typeFilter = "all"
    @State private var showDownloads = false
    private let cols = [GridItem(.adaptive(minimum: 105), spacing: 10)]

    private var items: [Meta] {
        var list = app.current?.watchlist ?? []
        if typeFilter != "all" { list = list.filter { $0.type == typeFilter } }
        switch app.current?.libSort ?? "added" {
        case "az": list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case "za": list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
        case "old": list.reverse()
        default: break
        }
        return list.map { $0.meta }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text(app.t("myList")).font(.largeTitle.bold()).foregroundColor(Theme.text)
                    Spacer()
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
                        LazyVGrid(columns: cols, spacing: 12) {
                            ForEach(items) { m in NavigationLink(value: m) { PosterCard(meta: m, width: 105) } }
                        }.padding(.horizontal).padding(.bottom, 100)
                    }
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Meta.self) { DetailView(meta: $0) }
            .sheet(isPresented: $showDownloads) { NavigationStack { DownloadsView() }.presentationDragIndicator(.visible) }
        }
    }

    private func chip(_ t: String, _ v: String) -> some View {
        Button { typeFilter = v } label: {
            Text(t).font(.footnote.weight(.medium)).foregroundColor(.white).padding(.horizontal, 16).padding(.vertical, 7)
                .background(typeFilter == v ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
        }
    }
    private func sortItem(_ t: String, _ v: String) -> some View {
        Button { app.mutateCurrent { $0.libSort = v } } label: { Label(t, systemImage: (app.current?.libSort ?? "added") == v ? "checkmark" : "") }
    }
}

/// Search like Nuvio / Stremio: the addon's own order, split into Series and Movies; streams-only addons (Google Drive …) last.
struct SearchView: View {
    @EnvironmentObject var app: AppState
    @State private var q = ""
    @State private var series: [Meta] = []
    @State private var movies: [Meta] = []
    @State private var hidden: [Meta] = []
    @State private var recommended: [Meta] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    private var isQuery: Bool { q.trimmingCharacters(in: .whitespaces).count >= 2 }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text(app.t("search")).font(.largeTitle.bold()).foregroundColor(Theme.text).padding(.horizontal).padding(.top, 8)
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.6))
                    TextField("", text: $q, prompt: Text(app.t("searchPlaceholder")).foregroundColor(.white.opacity(0.5)))
                        .focused($focused).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search).foregroundColor(.white)
                    if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.5)) } }
                }
                .padding(.horizontal, 14).padding(.vertical, 12).background(.ultraThinMaterial, in: Capsule()).padding(.horizontal)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if !isQuery {
                            Text(app.t("recommended")).font(.headline).foregroundColor(Theme.text)
                            ForEach(recommended) { row($0) }
                        } else if searching && series.isEmpty && movies.isEmpty && hidden.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                        } else if series.isEmpty && movies.isEmpty && hidden.isEmpty {
                            Text(app.t("noResults")).foregroundColor(Theme.text.opacity(0.6)).frame(maxWidth: .infinity).padding(.top, 40)
                        } else {
                            if !series.isEmpty { Text(app.t("series")).font(.title3.bold()).foregroundColor(Theme.text); ForEach(series) { row($0) } }
                            if !movies.isEmpty { Text(app.t("films")).font(.title3.bold()).foregroundColor(Theme.text).padding(.top, 8); ForEach(movies) { row($0) } }
                            if !hidden.isEmpty { Text(app.t("searchHiddenAddons")).font(.title3.bold()).foregroundColor(Theme.text).padding(.top, 8); ForEach(hidden) { row($0) } }
                        }
                    }.padding(.horizontal).padding(.bottom, 100)
                }.scrollDismissesKeyboard(.immediately)
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Meta.self) { DetailView(meta: $0) }
            .task {
                var r = await Tmdb.trending(lang: app.lang)
                if r.isEmpty { r = await AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0]) }
                recommended = r
            }
            .task(id: q) { await runSearch() }
        }
    }

    private func row(_ m: Meta) -> some View {
        NavigationLink(value: m) {
            HStack(spacing: 12) {
                FocusImage(url: URL(string: m.bgURL ?? ""), targetY: 0.4).background(Theme.surface)
                    .frame(width: 138, height: 78).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.name).font(.subheadline.weight(.semibold)).foregroundColor(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                    if let y = m.yearText { Text(y).font(.caption).foregroundColor(Theme.text.opacity(0.5)) }
                }
                Spacer()
                Image(systemName: "play.circle").font(.system(size: 28)).foregroundColor(.white.opacity(0.85))
            }
        }
    }

    /// Results of several catalogs, concatenated in catalog order (each addon's own ranking is kept), duplicates dropped.
    private func fetch(_ cats: [(key: String, addon: Addon, cat: CatalogDef)], term: String, needPoster: Bool) async -> [Meta] {
        let lists: [[Meta]] = await withTaskGroup(of: (Int, [Meta]).self) { g in
            for (i, c) in cats.enumerated() { let a = c.addon, cat = c.cat; g.addTask { (i, await AddonClient.catalog(a, cat, search: term)) } }
            var out = [[Meta]](repeating: [], count: cats.count)
            for await (i, l) in g { out[i] = l }
            return out
        }
        var seen = Set<String>()
        return lists.flatMap { $0 }.filter { (!needPoster || !($0.poster ?? "").isEmpty) && seen.insert($0.id).inserted }
    }

    private func runSearch() async {
        let term = q.trimmingCharacters(in: .whitespaces)
        guard term.count >= 2 else { series = []; movies = []; hidden = []; searching = false; return }
        searching = true
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }
        let cats = app.searchCats.filter { app.searchEnabled($0.key) }
        var main = cats.filter { $0.addon.base.hasPrefix(Cinesense.base) }
        if main.isEmpty { main = Addon.cinemeta.catalogs.filter { $0.searchable }.map { (AppState.catKey(Addon.cinemeta, $0), Addon.cinemeta, $0) } }
        let other = cats.filter { c in !c.addon.base.hasPrefix(Cinesense.base) && !c.addon.builtin }
        async let s = fetch(main.filter { $0.cat.type == "series" }, term: term, needPoster: true)
        async let m = fetch(main.filter { $0.cat.type != "series" }, term: term, needPoster: true)
        async let h = fetch(other, term: term, needPoster: false)
        var (sr, mr, hr) = await (s, m, h)
        if Task.isCancelled { return }
        if let age = app.current.flatMap({ $0.kid ? $0.kidMaxAge : nil }) {
            sr = await Kids.filter(sr, maxAge: age); mr = await Kids.filter(mr, maxAge: age); hr = await Kids.filter(hr, maxAge: age)
        }
        series = sr; movies = mr; hidden = hr
        searching = false
    }
}
