import SwiftUI

struct RootTabView: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        TabView {
            HomeView().tabItem { Label(app.t("home"), systemImage: "house.fill") }
            LibraryView().tabItem { Label(app.t("library"), systemImage: "books.vertical.fill") }
            SearchView().tabItem { Label(app.t("search"), systemImage: "magnifyingglass") }
            Group {
                if app.current?.kid == true {
                    ZStack { Theme.bg.ignoresSafeArea(); Button(app.t("switchProfile")) { app.currentID = nil }.buttonStyle(.borderedProminent) }
                } else {
                    NavigationStack { ProfileSettingsView(profileID: app.currentID ?? UUID(), standalone: false) }
                }
            }
                .tabItem { Label(app.t("profile"), systemImage: "person.crop.circle") }
        }
        .tint(Theme.light)
    }
}

struct PosterCard: View {
    @EnvironmentObject var app: AppState
    let meta: Meta
    var width: CGFloat? = nil
    var body: some View {
        let w = width ?? 100 * (app.current?.posterScale ?? 1.2)
        AsyncImage(url: URL(string: meta.poster ?? "")) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            ZStack { Theme.surface; Text(meta.name).font(.caption2).foregroundColor(Theme.text).padding(4) }
        }
        .frame(width: w, height: w * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// Title logo image (falls back to metahub's logo for IMDb ids, then to the plain text title).
struct LogoView: View {
    let meta: Meta
    var maxWidth: CGFloat = 260
    var maxHeight: CGFloat = 90
    var font: Font = .system(size: 30, weight: .heavy)
    var body: some View {
        let url = (meta.logo?.isEmpty == false ? meta.logo : nil) ?? (meta.id.hasPrefix("tt") ? "https://images.metahub.space/logo/medium/\(meta.imdbID)/img" : nil)
        AsyncImage(url: URL(string: url ?? "")) { phase in
            if let img = phase.image { img.resizable().scaledToFit().frame(maxWidth: maxWidth, maxHeight: maxHeight, alignment: .leading) }
            else if phase.error != nil || url == nil { Text(meta.name).font(font).foregroundColor(.white).shadow(radius: 4) }
            else { Color.clear.frame(width: 10, height: maxHeight) }
        }
    }
}
