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

/// Live search (no "done" needed) with a recommended list when the box is empty.
struct SearchView: View {
    @EnvironmentObject var app: AppState
    @State private var q = ""
    @State private var results: [Meta] = []
    @State private var recommended: [Meta] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    private var shown: [Meta] { q.trimmingCharacters(in: .whitespaces).count >= 2 ? results : recommended }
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
                        if !isQuery { Text(app.t("recommended")).font(.headline).foregroundColor(Theme.text) }
                        else if searching && results.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                        else if results.isEmpty { Text(app.t("noResults")).foregroundColor(Theme.text.opacity(0.6)).frame(maxWidth: .infinity).padding(.top, 40) }
                        ForEach(shown) { m in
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
            .task(id: q) {
                let term = q.trimmingCharacters(in: .whitespaces)
                guard term.count >= 2 else { results = []; searching = false; return }
                searching = true
                try? await Task.sleep(nanoseconds: 180_000_000)
                if Task.isCancelled { return }
                let kid = app.current.flatMap { $0.kid ? $0.kidMaxAge : nil }
                let lang = app.lang
                var hot: [Meta] = []
                var byKey: [String: [Meta]] = [:]
                let order = app.searchCats.filter { app.searchEnabled($0.key) }
                func publish() {
                    // Keep each addon's own ranking (Cinesense already ranks by relevance/popularity); interleave the catalogs by
                    // position so movies and series both surface early. TMDB results come after the addons. No posterless entries.
                    let lists: [[Meta]] = order.map { byKey[$0.key] ?? [] }
                    var merged: [Meta] = []
                    var i = 0
                    while lists.contains(where: { i < $0.count }) { for l in lists.indices where i < lists[l].count { merged.append(lists[l][i]) }; i += 1 }
                    merged += hot
                    var seen = Set<String>()
                    let fresh = merged.filter { !($0.poster ?? "").isEmpty && seen.insert($0.id).inserted }
                    // Stable list: items already on screen never move; new ones are only appended.
                    let shown = Set(results.map { $0.id })
                    results = results.isEmpty ? fresh : results + fresh.filter { !shown.contains($0.id) }
                }
                await withTaskGroup(of: (String, [Meta]).self) { g in
                    g.addTask { ("tmdb", await Tmdb.search(term, lang: lang)) }
                    for c in order { let a = c.addon, cat = c.cat, k = c.key; g.addTask { (k, await AddonClient.catalog(a, cat, search: term)) } }
                    g.addTask { try? await Task.sleep(nanoseconds: 3_500_000_000); return ("__timeout", []) }
                    // Show the first list only once every addon catalog answered (or after 3.5 s), then only append.
                    var ready = false
                    var arrived = 0
                    for await (k, list) in g {
                        if Task.isCancelled { return }
                        if k == "__timeout" { ready = true }
                        else {
                            arrived += 1
                            if k == "tmdb" { hot = list } else { byKey[k] = list }
                            if byKey.count >= order.count { ready = true }
                        }
                        if ready { publish() }
                        if !results.isEmpty { searching = false }
                        if arrived >= order.count + 1 { g.cancelAll(); break }
                    }
                }
                if Task.isCancelled { return }
                if let age = kid { results = await Kids.filter(results, maxAge: age) }
                searching = false
            }
        }
    }
}
