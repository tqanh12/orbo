import SwiftUI

struct RootTabView: View {
    @EnvironmentObject var app: AppState
    @State private var tab = 0

    private var profilePage: some View {
        Group {
            if app.current?.kid == true {
                ZStack { Theme.bg.ignoresSafeArea(); Button(app.t("switchProfile")) { app.currentID = nil }.buttonStyle(.borderedProminent) }
            } else {
                NavigationStack { ProfileSettingsView(profileID: app.currentID ?? UUID(), standalone: false) }
            }
        }
    }

    /// iPadOS puts a TabView's bar at the top; Orbo wants the same floating bar at the bottom as on iPhone.
    private var padBody: some View {
        ZStack {
            HomeView().opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0)
            LibraryView().opacity(tab == 1 ? 1 : 0).allowsHitTesting(tab == 1)
            SearchView().opacity(tab == 2 ? 1 : 0).allowsHitTesting(tab == 2)
            profilePage.opacity(tab == 3 ? 1 : 0).allowsHitTesting(tab == 3)
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 0) {
                padItem(0, "house.fill", app.t("home")); padItem(1, "books.vertical.fill", app.t("library"))
                padItem(2, "magnifyingglass", app.t("search")); padItem(3, "person.crop.circle.fill", app.t("profile"))
            }
            .padding(4).background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().stroke(Color.white.opacity(0.12)))
            .fixedSize().padding(.bottom, 6)
        }
    }

    private func padItem(_ i: Int, _ icon: String, _ title: String) -> some View {
        Button { if tab != i { Haptic.select() }; tab = i } label: {
            VStack(spacing: 1) { Image(systemName: icon).font(.system(size: 16)); Text(title).font(.system(size: 9.5)) }
                .foregroundColor(tab == i ? Theme.light : .white.opacity(0.75)).frame(width: 66).padding(.vertical, 5)
                .background(tab == i ? Color.black.opacity(0.35) : .clear, in: Capsule())
        }.buttonStyle(.plain)
    }

    var body: some View {
        Group { if UIDevice.current.userInterfaceIdiom == .pad { padBody.tint(Theme.light) } else { phoneBody } }
            .overlay { ToastOverlay() }
    }

    private var phoneBody: some View {
        TabView(selection: $tab) {
            HomeView().tag(0).tabItem { Label(app.t("home"), systemImage: "house.fill") }
            LibraryView().tag(1).tabItem { Label(app.t("library"), systemImage: "books.vertical.fill") }
            SearchView().tag(2).tabItem { Label(app.t("search"), systemImage: "magnifyingglass") }
            Group {
                if app.current?.kid == true {
                    ZStack { Theme.bg.ignoresSafeArea(); Button(app.t("switchProfile")) { app.currentID = nil }.buttonStyle(.borderedProminent) }
                } else {
                    NavigationStack { ProfileSettingsView(profileID: app.currentID ?? UUID(), standalone: false) }
                }
            }
                .tag(3).tabItem { Label(app.t("profile"), systemImage: "person.crop.circle") }
        }
        .onChange(of: tab) { _ in Haptic.select() }
        .tint(Theme.light)
    }
}

private struct ZoomNSKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues { var zoomNS: Namespace.ID? { get { self[ZoomNSKey.self] } set { self[ZoomNSKey.self] = newValue } } }

extension View {
    /// Netflix-style: the poster zooms from where it sits to the detail page (iOS 18+), and shrinks back to the same place.
    @ViewBuilder func zoomSource(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.matchedTransitionSource(id: id, in: ns) } else { self }
    }
    @ViewBuilder func zoomDest(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
}

struct PosterCard: View {
    @EnvironmentObject var app: AppState
    @Environment(\.zoomNS) private var zns
    @AppStorage("showTitles") private var showTitles = false
    let meta: Meta
    var width: CGFloat? = nil
    var hideTitle = false
    var body: some View {
        let w = width ?? 100 * (app.current?.posterScale ?? 1.2)
        VStack(alignment: .leading, spacing: 5) {
            AsyncImage(url: URL(string: meta.poster ?? "")) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                ZStack { Theme.surface; Text(meta.name).font(.caption2).foregroundColor(Theme.text).padding(4) }
            }
            .frame(width: w, height: w * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .zoomSource(meta.id, zns)
            if showTitles && !hideTitle { Text(meta.name).font(.footnote).foregroundColor(Theme.text.opacity(0.85)).lineLimit(1).frame(width: w, alignment: .leading) }
        }
        .contextMenu {
            Button { app.toggleWatchlist(meta) } label: { Label(app.inWatchlist(meta) ? app.t("removeFromList") : app.t("addToList"), systemImage: app.inWatchlist(meta) ? "minus.circle" : "plus.circle") }
            if !app.isWatched(meta) { Button { app.markWatched(meta) } label: { Label(app.t("markWatched"), systemImage: "checkmark.circle") } }
            Button(role: .destructive) { app.hide(meta) } label: { Label(app.t("hideTitle"), systemImage: "eye.slash") }
        }
    }
}

/// Title logo image (falls back to metahub's logo for IMDb ids, then to the plain text title).
struct LogoView: View {
    @EnvironmentObject var app: AppState
    let meta: Meta
    var maxWidth: CGFloat = 260
    var maxHeight: CGFloat = 90
    var font: Font = .system(size: 30, weight: .heavy)
    @State private var tmdbLogo: String?
    @State private var logoDark = false
    @State private var resolved = false
    @State private var toneURL: String?
    @State private var shown: UIImage?
    @State private var shownURL: String?
    @State private var failedURL: String?

    private var useTmdb: Bool { !Config.tmdbKey.isEmpty && meta.id.hasPrefix("tt") && !(meta.fromCinesense && !(meta.logo ?? "").isEmpty) }
    private var url: String? {
        let metahub = meta.id.hasPrefix("tt") ? "https://images.metahub.space/logo/medium/\(meta.imdbID)/img" : nil
        if useTmdb { return tmdbLogo ?? (resolved ? metahub : nil) }   // addon logos may be in any language, so TMDB decides
        return (meta.logo?.isEmpty == false ? meta.logo : nil) ?? metahub
    }
    var body: some View {
        Group {
            if let u = url {
                Group {
                    if let img = shown, shownURL == u, toneURL == u || LogoTone.cached(u) != nil {
                        Group { if LogoTone.cached(u) ?? logoDark { Image(uiImage: img).renderingMode(.template).resizable().scaledToFit().foregroundColor(.white) } else { Image(uiImage: img).resizable().scaledToFit() } }
                            .frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .leading)
                            .shadow(color: .black.opacity(0.45), radius: 4)
                    }
                    else if failedURL == u { Text(meta.name).font(font).foregroundColor(.white).shadow(radius: 4) }
                    else { Color.clear.frame(width: 10, height: maxHeight) }
                }
            } else if useTmdb && !resolved { Color.clear.frame(width: 10, height: maxHeight) }
            else { Text(meta.name).font(font).foregroundColor(.white).shadow(radius: 4) }
        }
        .task(id: url ?? "") {
            guard let u = url else { logoDark = false; toneURL = nil; return }
            if let i = LogoTone.cachedImage(u) { shown = i; shownURL = u }
            else if let i = await LogoTone.image(u) { shown = i; shownURL = u }
            else { failedURL = u; return }
            if let c = LogoTone.cached(u) { logoDark = c; toneURL = u; return }
            // never leave the logo blank: after 2.5 s show it as it is
            Task { try? await Task.sleep(nanoseconds: 2_500_000_000); if toneURL != u { toneURL = u } }
            let d = await LogoTone.isDark(u)
            logoDark = d; toneURL = u
        }
        .task(id: meta.id + app.lang) {
            guard useTmdb else { return }
            resolved = false
            // prefer a logo that is readable on the dark fade; if every candidate is dark, draw the first one in white
            let cands = await TmdbDetail.logos(imdb: meta.imdbID, series: meta.type == "series", lang: app.lang)
            var pick: String?
            for c in cands.prefix(4) { if !(await LogoTone.isDark(c)) { pick = c; break } }
            tmdbLogo = pick ?? cands.first
            resolved = true
        }
    }
}
