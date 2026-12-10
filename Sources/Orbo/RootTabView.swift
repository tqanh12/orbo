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
    let meta: Meta
    var width: CGFloat = 110
    var body: some View {
        AsyncImage(url: URL(string: meta.poster ?? "")) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            ZStack { Theme.surface; Text(meta.name).font(.caption2).foregroundColor(Theme.text).padding(4) }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
