import SwiftUI

struct RootTabView: View {
    let profile: String

    var body: some View {
        TabView {
            HomeView().tabItem { Label("Home", systemImage: "house.fill") }
            PlaceholderView(title: "Library").tabItem { Label("Library", systemImage: "books.vertical.fill") }
            PlaceholderView(title: "Search").tabItem { Label("Search", systemImage: "magnifyingglass") }
            PlaceholderView(title: "Profile: \(profile)").tabItem { Label("Profile", systemImage: "person.crop.circle") }
        }
        .tint(.white)
    }
}

struct PlaceholderView: View {
    let title: String
    var body: some View {
        ZStack { Theme.bg.ignoresSafeArea(); Text(title).foregroundColor(.white).font(.title2) }
    }
}
