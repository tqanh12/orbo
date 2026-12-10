import SwiftUI

struct LibraryView: View {
    @EnvironmentObject var app: AppState
    @State private var tab = 0
    private let cols = [GridItem(.adaptive(minimum: 105), spacing: 10)]

    var body: some View {
        NavigationStack {
            VStack {
                Picker("", selection: $tab) {
                    Text(app.t("watchlist")).tag(0)
                    Text(app.t("favorites")).tag(1)
                    Text(app.t("history")).tag(2)
                    Text(app.t("downloads")).tag(3)
                }.pickerStyle(.segmented).padding()
                if tab == 3 {
                    DownloadsView(embedded: true)
                } else {
                    let items: [Meta] = tab == 0
                        ? (app.current?.watchlist.map { $0.meta } ?? [])
                        : tab == 1 ? (app.current?.favorites.map { $0.meta } ?? []) : uniqueHistory()
                    if items.isEmpty {
                        Spacer(); Text(app.t("empty")).foregroundColor(Theme.text.opacity(0.6)); Spacer()
                    } else {
                        ScrollView {
                            LazyVGrid(columns: cols, spacing: 12) {
                                ForEach(items) { m in NavigationLink(value: m) { PosterCard(meta: m, width: 105) } }
                            }.padding(.horizontal)
                        }
                    }
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(app.t("library"))
            .navigationDestination(for: Meta.self) { DetailView(meta: $0) }
        }
    }

    private func uniqueHistory() -> [Meta] {
        var seen = Set<String>()
        var out: [Meta] = []
        for h in app.current?.history ?? [] where !seen.contains(h.imdb) {
            seen.insert(h.imdb)
            out.append(Meta(id: h.imdb, type: h.type, name: h.name, poster: h.poster))
        }
        return out
    }
}

struct SearchView: View {
    @EnvironmentObject var app: AppState
    @State private var q = ""
    @State private var results: [Meta] = []
    @State private var searched = false
    private let cols = [GridItem(.adaptive(minimum: 105), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if results.isEmpty && searched {
                    Text(app.t("noResults")).foregroundColor(Theme.text.opacity(0.6)).padding(.top, 60)
                }
                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(results) { m in NavigationLink(value: m) { PosterCard(meta: m, width: 105) } }
                }.padding()
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(app.t("search"))
            .searchable(text: $q, prompt: app.t("searchPlaceholder"))
            .navigationDestination(for: Meta.self) { DetailView(meta: $0) }
            .task(id: q) {
                let term = q.trimmingCharacters(in: .whitespaces)
                guard term.count >= 2 else { results = []; searched = false; return }
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { return }
                var out: [Meta] = []
                var seen = Set<String>()
                for a in app.addons {
                    for c in a.catalogs where c.searchable {
                        for m in await AddonClient.catalog(a, c, search: term) where !seen.contains(m.id) {
                            seen.insert(m.id); out.append(m)
                        }
                    }
                }
                if Task.isCancelled { return }
                if let p = app.current, p.kid { out = await Kids.filter(out, maxAge: p.kidMaxAge) }
                results = out; searched = true
            }
        }
    }
}
