import SwiftUI

struct PosterSlideshow: View {
    @State private var urls: [(poster: String, bg: String?)] = []
    @State private var idx = 0

    var body: some View {
        GeometryReader { g in
            ZStack {
                Theme.bg
                if !urls.isEmpty {
                    let u = urls[idx % urls.count]
                    let landscape = g.size.width > g.size.height
                    SlideImage(url: URL(string: landscape ? (u.bg ?? u.poster) : u.poster))
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped()
                        .id(idx)
                        .transition(.opacity)
                }
                LinearGradient(colors: [Theme.bg.opacity(0.55), .clear, Theme.bg.opacity(0.95)], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
        .task {
            let metas = await AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0])
            let list = metas.filter { $0.poster != nil }.shuffled().prefix(15).map { ($0.poster!, $0.background) }
            urls = Array(list)
            while !Task.isCancelled && !urls.isEmpty {
                try? await Task.sleep(nanoseconds: 6_500_000_000)
                withAnimation(.easeInOut(duration: 1.2)) { idx += 1 }
            }
        }
    }
}

private struct SlideImage: View {
    let url: URL?
    @State private var zoom: CGFloat = 1
    var body: some View {
        AsyncImage(url: url) { img in
            img.resizable().scaledToFill()
        } placeholder: { Color.clear }
        .scaleEffect(zoom)
        .onAppear { withAnimation(.linear(duration: 8)) { zoom = 1.15 } }
    }
}

struct GateView: View {
    @EnvironmentObject var app: AppState
    @State private var editing = false
    @State private var showCreate = false
    @State private var editTarget: Profile?

    var body: some View {
        ZStack(alignment: .bottom) {
            PosterSlideshow()
            if app.email == nil {
                LoginCard().padding(.bottom, 60)
            } else {
                VStack(spacing: 18) {
                    Text(app.t("whoIsWatching")).font(.headline).foregroundColor(Theme.text)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 22) {
                            ForEach(app.profiles) { p in
                                Button {
                                    if editing { editTarget = p } else { app.select(p.id) }
                                } label: { avatar(p) }
                            }
                            Button { showCreate = true } label: {
                                VStack {
                                    Circle().strokeBorder(Theme.light, lineWidth: 2).frame(width: 66, height: 66)
                                        .overlay(Image(systemName: "plus").foregroundColor(Theme.light))
                                    Text(app.t("addProfile")).font(.caption).foregroundColor(Theme.text)
                                }
                            }
                        }.padding(.horizontal, 24)
                    }
                    HStack(spacing: 24) {
                        Button(editing ? app.t("done") : app.t("edit")) { editing.toggle() }
                        Button(app.t("signOut")) { Task { await app.signOut() } }
                    }.font(.footnote).foregroundColor(Theme.light)
                }.padding(.bottom, 36)
            }
        }
        .sheet(isPresented: $showCreate) { NewProfileSheet() }
        .sheet(item: $editTarget) { p in
            NavigationStack { ProfileSettingsView(profileID: p.id, standalone: true) }
        }
    }

    private func avatar(_ p: Profile) -> some View {
        VStack {
            Circle().fill(Color(hue: p.hue, saturation: 0.6, brightness: 0.7)).frame(width: 66, height: 66)
                .overlay(Text(String(p.name.prefix(1)).uppercased()).font(.title.bold()).foregroundColor(.white))
                .overlay(alignment: .bottomTrailing) {
                    if editing { Image(systemName: "pencil.circle.fill").foregroundColor(.white) }
                }
            Text(p.name).font(.caption).foregroundColor(Theme.text)
        }
    }
}

struct LoginCard: View {
    @EnvironmentObject var app: AppState
    @State private var email = ""
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 12) {
            Text("ORBO").font(.system(size: 34, weight: .ultraLight)).tracking(6).foregroundColor(Theme.text)
            TextField(app.t("email"), text: $email)
                .textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled()
                .padding().background(Color.white.opacity(0.1)).cornerRadius(10)
            SecureField(app.t("password"), text: $password)
                .padding().background(Color.white.opacity(0.1)).cornerRadius(10)
            if let e = error { Text(e).font(.footnote).foregroundColor(.red) }
            Button {
                busy = true; error = nil
                Task {
                    do { try await app.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password) }
                    catch { self.error = app.t("wrongPassword") }
                    busy = false
                }
            } label: {
                Group { if busy { ProgressView() } else { Text(app.t("signIn")).bold() } }
                    .frame(maxWidth: .infinity).padding().background(Theme.accent).foregroundColor(.white).cornerRadius(10)
            }.disabled(email.isEmpty || password.count < 6 || busy)
        }
        .frame(maxWidth: 380).padding(24)
        .background(.ultraThinMaterial).cornerRadius(18).padding(.horizontal, 20)
    }
}

struct NewProfileSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var lang = Langs.deviceDefault()
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                TextField(app.t("name"), text: $name)
                Picker(app.t("language"), selection: $lang) {
                    ForEach(Langs.all) { Text($0.name).tag($0.code) }
                }
                if app.adminSecret.isEmpty {
                    SecureField(app.t("adminSecret"), text: $app.adminSecret)
                }
            }
            .navigationTitle(app.t("addProfile"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(app.t("create")) {
                        busy = true
                        Task { await app.createProfile(name: name, language: lang); dismiss() }
                    }.disabled(name.isEmpty || busy)
                }
            }
        }
    }
}
