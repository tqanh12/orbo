import SwiftUI

struct ArcTop: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let dip: CGFloat = 46
        p.move(to: CGPoint(x: 0, y: r.minY + dip))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + dip), control: CGPoint(x: r.midX, y: r.minY - dip))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: 0, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

struct SlideItem: Identifiable { let id = UUID(); var image: UIImage; var focal: CGPoint; var logo: URL? }

private struct SlideLayer: View {
    let item: SlideItem
    let size: CGSize
    @State private var zoom: CGFloat = 1
    var body: some View {
        FocusLayout(image: item.image, focal: item.focal, targetY: 0.4)
            .frame(width: size.width, height: size.height)
            .scaleEffect(zoom, anchor: UnitPoint(x: 0.5, y: 0.4))
            .clipped()
            .onAppear { withAnimation(.linear(duration: 9)) { zoom = 1.14 } }
    }
}

/// Full-screen posters, slow zoom anchored on the upper third (keeps faces in frame), crossfade only after the next image is loaded.
struct PosterSlideshow: View {
    @State private var current: SlideItem?
    @State private var previous: SlideItem?
    @State private var tick = 0
    var body: some View {
        GeometryReader { g in
            ZStack {
                Theme.bg
                if let p = previous { SlideLayer(item: p, size: g.size).id(p.id) }
                if let c = current { SlideLayer(item: c, size: g.size).id(c.id).transition(.opacity) }
                LinearGradient(stops: [.init(color: Theme.bg.opacity(0.35), location: 0), .init(color: .clear, location: 0.25),
                                       .init(color: .clear, location: 0.55), .init(color: Theme.bg.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom)
                if let l = current?.logo {
                    AsyncImage(url: l) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                        .frame(width: min(g.size.width * 0.6, 260), height: 90)
                        .shadow(color: .black.opacity(0.6), radius: 8)
                        .position(x: g.size.width / 2, y: g.size.height * 0.5)
                        .id("logo\(tick)").transition(.opacity)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
        .task { await run() }
    }

    private func fetch(_ m: Meta) async -> SlideItem? {
        guard let u = m.bgURL, let url = URL(string: u), let r = await FocusStore.shared.load(url) else { return nil }
        let logo = URL(string: m.logo ?? "https://images.metahub.space/logo/medium/\(m.id)/img")
        return SlideItem(image: r.0, focal: r.1, logo: logo)
    }

    private func run() async {
        let metas = (await AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0])).filter { $0.poster != nil || $0.background != nil }.shuffled().prefix(20)
        var first = true
        for m in metas {
            if Task.isCancelled { return }
            guard let item = await fetch(m) else { continue }
            if first {
                current = item; first = false
            } else {
                previous = current
                withAnimation(.easeInOut(duration: 1.2)) { current = item; tick += 1 }
            }
            try? await Task.sleep(nanoseconds: 6_500_000_000)
        }
    }
}

struct GateView: View {
    @EnvironmentObject var app: AppState
    @State private var editing = false
    @State private var showCreate = false
    @State private var editTarget: Profile?
    @State private var pinTarget: Profile?

    var body: some View {
        GeometryReader { geo in
        let wide = geo.size.width > 700
        ZStack(alignment: app.email == nil ? .center : .bottom) {
            if app.email == nil { PosterWall() } else { ProfileBackdrop(showTitle: true) }
            if app.email == nil {
                // fixed in the middle of the screen: the keyboard never covers it and the background never re-lays out
                LoginCard().frame(maxWidth: 420).padding(.horizontal, 24)
            } else {
                VStack(spacing: 16) {
                    Text(app.t("chooseProfile")).font(.headline).foregroundColor(Theme.light)
                    let tile: CGFloat = wide ? 74 : min(90, (geo.size.width - 40 - 36) / 3) - 10
                    let items = tiles()
                    if wide {
                        HStack(alignment: .top, spacing: 22) { ForEach(items.indices, id: \.self) { items[$0].view(tile) } }
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(tile), spacing: 18, alignment: .top), count: 3), spacing: 18) {
                            ForEach(items.indices, id: \.self) { items[$0].view(tile) }
                        }
                    }
                    Button(app.t("signOut")) { Task { await app.signOut() } }.font(.footnote).foregroundColor(.white.opacity(0.6))
                }
                .padding(.horizontal, 20).padding(.top, 34).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
                .background(
                    UnevenRoundedRectangle(topLeadingRadius: 44, topTrailingRadius: 44)
                        .fill(.ultraThinMaterial)
                        .overlay(LinearGradient(colors: [Color.black.opacity(0.15), Color.black.opacity(0.55)], startPoint: .top, endPoint: .bottom).clipShape(UnevenRoundedRectangle(topLeadingRadius: 44, topTrailingRadius: 44)))
                        .ignoresSafeArea(edges: .bottom)
                )
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .ignoresSafeArea(.keyboard)
        .sheet(isPresented: $showCreate) { NewProfileSheet() }
        .sheet(item: $pinTarget) { p in PinGate(profile: p) { pinTarget = nil; app.select(p.id) } }
        .sheet(item: $editTarget) { p in
            NavigationStack { ProfileSettingsView(profileID: p.id, standalone: true) }
        }
    }

    private struct Tile { let view: (CGFloat) -> AnyView }

    /// Profiles, then "add" (while under the limit), then "edit": at most 6 tiles = 3 + 3 on iPhone.
    private func tiles() -> [Tile] {
        var out: [Tile] = app.profiles.map { p in
            Tile { size in AnyView(
                Button {
                    if editing { editTarget = p } else if p.pin != nil { pinTarget = p } else { app.select(p.id) }
                } label: {
                    VStack(spacing: 6) {
                        MascotTile(index: p.avatar, size: size)
                            .overlay(alignment: .bottomTrailing) {
                                if editing { Image(systemName: "pencil.circle.fill").foregroundColor(.white).padding(6) }
                                else if p.pin != nil { Image(systemName: "lock.fill").font(.caption2).padding(5).background(Circle().fill(Theme.bg)).foregroundColor(.white).padding(4) }
                            }
                        Text(p.name).font(.footnote).foregroundColor(.white).lineLimit(1)
                    }.frame(width: size)
                }.buttonStyle(.plain)) }
        }
        if app.profiles.count < AppState.maxProfiles {
            out.append(Tile { size in AnyView(
                Button { showCreate = true } label: {
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).fill(Color.white.opacity(0.12)).frame(width: size, height: size)
                            .overlay(Image(systemName: "plus").font(.system(size: size * 0.32, weight: .semibold)).foregroundColor(.white))
                        Text(app.t("addProfile")).font(.footnote).foregroundColor(.white).lineLimit(1)
                    }.frame(width: size)
                }.buttonStyle(.plain)) })
        }
        out.append(Tile { size in AnyView(
            Button { editing.toggle() } label: {
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).fill(Color(hex: 0x3A3A66)).frame(width: size, height: size)
                        .overlay(Image(systemName: editing ? "checkmark" : "pencil").font(.system(size: size * 0.32, weight: .semibold)).foregroundColor(.white))
                    Text(editing ? app.t("done") : app.t("edit")).font(.footnote).foregroundColor(.white).lineLimit(1)
                }.frame(width: size)
            }.buttonStyle(.plain)) })
        return out
    }
}

struct LoginCard: View {
    @EnvironmentObject var app: AppState
    enum Mode { case signIn, signUp, forgot }
    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var message: String?
    @State private var isError = false
    @State private var busy = false

    var body: some View {
        VStack(spacing: 12) {
            Text("ORBO").font(.system(size: 34, weight: .ultraLight)).tracking(6).foregroundColor(Theme.text)
            TextField(app.t("email"), text: $email)
                .textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled().textContentType(.emailAddress)
                .padding().background(Color.white.opacity(0.1)).cornerRadius(10)
            if mode != .forgot {
                SecureField(app.t("password"), text: $password)
                    .textContentType(mode == .signUp ? .newPassword : .password)
                    .padding().background(Color.white.opacity(0.1)).cornerRadius(10)
            }
            if mode == .signUp {
                SecureField(app.t("confirmPassword"), text: $confirm)
                    .padding().background(Color.white.opacity(0.1)).cornerRadius(10)
            }
            if let m = message { Text(m).font(.footnote).foregroundColor(isError ? .red : Theme.light).multilineTextAlignment(.center) }
            Button(action: submit) {
                Group { if busy { ProgressView() } else { Text(title).bold() } }
                    .frame(maxWidth: .infinity).padding().background(Theme.accent).foregroundColor(.white).cornerRadius(10)
            }.disabled(!valid || busy)
            if mode != .forgot && app.backend.isRemote {
                Button {
                    Task {
                        busy = true; defer { busy = false }
                        do { try await GoogleAuth.signIn(app: app) }
                        catch { let ns = error as NSError; if ns.code != 1 { message = app.authMessage(error); isError = true } }   // -5 = user cancelled
                    }
                } label: {
                    HStack(spacing: 10) { Image("googleG").resizable().scaledToFit().frame(width: 20, height: 20); Text(app.t("continueGoogle")).bold() }
                        .frame(maxWidth: .infinity).padding().background(Color.white.opacity(0.14)).foregroundColor(.white).cornerRadius(10)
                }
            }
            VStack(spacing: 8) {
                switch mode {
                case .signIn:
                    Button(app.t("forgotPassword")) { go(.forgot) }
                    Button(app.t("noAccount")) { go(.signUp) }
                case .signUp:
                    Button(app.t("haveAccount")) { go(.signIn) }
                case .forgot:
                    Button(app.t("back")) { go(.signIn) }
                }
            }.font(.footnote).foregroundColor(Theme.light)
        }
        .frame(maxWidth: 380).padding(24)
        .background(.ultraThinMaterial).cornerRadius(18).padding(.horizontal, 20)
    }

    private var title: String {
        switch mode { case .signIn: return app.t("signIn"); case .signUp: return app.t("signUp"); case .forgot: return app.t("sendReset") }
    }
    private var valid: Bool {
        let e = email.contains("@") && email.contains(".")
        switch mode {
        case .forgot: return e
        case .signIn: return e && password.count >= 6
        case .signUp: return e && password.count >= 6 && !confirm.isEmpty
        }
    }
    private func go(_ m: Mode) { mode = m; message = nil; password = ""; confirm = "" }

    private func submit() {
        let e = email.trimmingCharacters(in: .whitespaces)
        message = nil; busy = true
        Task {
            defer { busy = false }
            do {
                switch mode {
                case .signIn: try await app.signIn(email: e, password: password)
                case .signUp:
                    guard password == confirm else { isError = true; message = app.t("passwordsDiffer"); return }
                    if try await app.signUp(email: e, password: password) == false { isError = false; message = app.t("confirmSent"); mode = .signIn; password = ""; confirm = "" }
                case .forgot:
                    try await app.resetPassword(email: e); isError = false; message = app.t("resetSent")
                }
            } catch { isError = true; message = app.authMessage(error) }
        }
    }
}

struct NewPasswordSheet: View {
    @EnvironmentObject var app: AppState
    @State private var pw = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                SecureField(app.t("newPassword"), text: $pw)
                if let e = error { Text(e).foregroundColor(.red).font(.footnote) }
                Button(app.t("setPassword")) {
                    busy = true
                    Task {
                        do { try await app.updatePassword(pw) } catch { self.error = app.authMessage(error) }
                        busy = false
                    }
                }.disabled(pw.count < 6 || busy)
            }
            .navigationTitle(app.t("setPassword"))
        }
    }
}

struct NewProfileSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var lang = Langs.deviceDefault()
    @State private var kid = false
    @State private var age = 12
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                TextField(app.t("name"), text: $name)
                Picker(app.t("language"), selection: $lang) {
                    ForEach(Langs.all) { Text($0.name).tag($0.code) }
                }
                Toggle(app.t("kidProfile"), isOn: $kid)
                if kid {
                    Picker(app.t("kidAge"), selection: $age) {
                        Text(app.t("age7")).tag(7)
                        Text(app.t("age12")).tag(12)
                        Text(app.t("age16")).tag(16)
                    }
                }
            }
            .navigationTitle(app.t("addProfile"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(app.t("create")) {
                        busy = true
                        Task { await app.createProfile(name: name, language: lang, kid: kid, kidMaxAge: age); dismiss() }
                    }.disabled(name.isEmpty || busy)
                }
            }
        }
    }
}


/// Enter the 4-digit profile PIN; "forgot" asks for the account password and then shows the PIN.
struct PinGate: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let profile: Profile
    let onOK: () -> Void
    @State private var forgot = false
    @State private var password = ""
    @State private var shown: String?
    @State private var wrong = false
    @State private var busy = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 10) {
                MascotView(index: profile.avatar, size: 64)
                if forgot {
                    Text(app.t("forgotPin")).font(.title3.bold()).foregroundColor(Theme.text)
                    Text(app.t("forgotPinDesc")).font(.footnote).foregroundColor(Theme.text.opacity(0.7)).multilineTextAlignment(.center)
                    SecureField(app.t("password"), text: $password).padding().background(Color.white.opacity(0.1)).cornerRadius(12).padding(.horizontal, 30)
                    if wrong { Text(app.t("errInvalid")).font(.footnote).foregroundColor(.red) }
                    if let p = shown {
                        Text(p).font(.system(size: 44, weight: .bold, design: .monospaced)).foregroundColor(.white).tracking(8)
                    } else {
                        Button { busy = true; Task { if await app.verifyPassword(password) { shown = profile.pin; wrong = false } else { wrong = true }; busy = false } } label: {
                            Text(app.t("showPin")).bold().frame(maxWidth: 260).padding().background(Theme.accent).foregroundColor(.white).clipShape(Capsule())
                        }.disabled(password.isEmpty || busy)
                    }
                    Button(app.t("back")) { forgot = false; shown = nil; password = "" }.foregroundColor(Theme.light)
                } else {
                    PinPad(title: profile.name, subtitle: app.t("enterPin"), onDone: { c in
                        if c == profile.pin { onOK(); return true }
                        return false
                    }, onCancel: { dismiss() }, extra: AnyView(Button(app.t("forgotPin")) { forgot = true }.font(.footnote).foregroundColor(Theme.light)))
                }
            }.padding()
        }
        .presentationDetents([.large])
    }
}
