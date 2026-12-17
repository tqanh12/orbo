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

private struct SheetHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct GateView: View {
    @EnvironmentObject var app: AppState
    @State private var editing = false
    @State private var showCreate = false
    @State private var editTarget: Profile?
    @State private var pinTarget: Profile?
    @State private var sheetH: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
        let wide = geo.size.width > 700
        ZStack(alignment: app.email == nil ? .center : .bottom) {
            if app.email == nil { PosterWall() } else { ProfileBackdrop(showTitle: true, bottomInset: sheetH) }
            if app.email == nil {
                // fixed in the middle of the screen: the keyboard never covers it and the background never re-lays out
                ScrollView {
                    LoginCard().frame(maxWidth: 420).padding(.horizontal, 24)
                        .frame(minHeight: geo.size.height)
                }
                .scrollDismissesKeyboard(.interactively)
                .contentShape(Rectangle())
                .onTapGesture { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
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
                // a glass card that hugs only the profiles (not the whole screen width), floating above the bottom edge
                .padding(.horizontal, 24).padding(.vertical, 22)
                .background(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(LinearGradient(colors: [Color.black.opacity(0.15), Color.black.opacity(0.55)], startPoint: .top, endPoint: .bottom).clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous)))
                )
                .padding(.bottom, 30)
                .background(GeometryReader { r in Color.clear.preference(key: SheetHeightKey.self, value: r.size.height) })
                .onPreferenceChange(SheetHeightKey.self) { sheetH = $0 }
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

/// Password box with an eye button to show / hide the text.
struct PasswordField: View {
    let placeholder: String
    @Binding var text: String
    var type: UITextContentType = .password
    @State private var shown = false
    var body: some View {
        HStack(spacing: 8) {
            Group {
                if shown { TextField(placeholder, text: $text).textInputAutocapitalization(.never).autocorrectionDisabled() }
                else { SecureField(placeholder, text: $text) }
            }.textContentType(type)
            Button { shown.toggle() } label: {
                Image(systemName: shown ? "eye.slash" : "eye").foregroundColor(.white.opacity(0.7)).frame(width: 28, height: 24)
            }.buttonStyle(.plain)
        }
        .padding().background(Color.white.opacity(0.1)).cornerRadius(10)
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
                .submitLabel(.done)
                .textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled().textContentType(.emailAddress)
                .padding().background(Color.white.opacity(0.1)).cornerRadius(10)
            if mode != .forgot {
                PasswordField(placeholder: app.t("password"), text: $password, type: mode == .signUp ? .newPassword : .password)
            }
            if mode == .signUp {
                PasswordField(placeholder: app.t("confirmPassword"), text: $confirm, type: .newPassword)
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
        .onSubmit { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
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
    @State private var avatar = Mascot.pickerOrder.first ?? 12
    @State private var showAvatars = false
    @State private var pin = ""
    @State private var subs: [String] = []
    @State private var showLangPicker = false
    @State private var showPinFlow = false
    @State private var busy = false
    @State private var copyAddons = false

    private var chipItems: [String] {
        var out: [String] = [lang]
        for c in ["en", "vi", "de", "fr", "es", "ja", "ko", "zh"] where !out.contains(c) { out.append(c) }
        return out
    }
    private var effectiveSubs: [String] { subs.isEmpty ? [lang] : subs }

    private func card<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.footnote.weight(.semibold)).foregroundColor(Theme.text.opacity(0.6)).textCase(.uppercase)
            c()
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Button { showAvatars = true } label: {
                        ZStack(alignment: .bottomTrailing) {
                            MascotView(index: avatar, size: 104)
                            Image(systemName: "pencil.circle.fill").font(.title2).foregroundColor(.white).background(Circle().fill(Theme.bg)).offset(x: 4, y: 4)
                        }
                    }.buttonStyle(.plain).padding(.top, 8)
                    TextField(app.t("name"), text: $name)
                        .font(.title3.weight(.semibold)).multilineTextAlignment(.center).padding(14)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))

                    card(app.t("language")) {
                        Menu {
                            ForEach(Langs.sorted) { l in Button(l.name) { lang = l.code } }
                        } label: {
                            HStack { Text(Langs.name(lang)).foregroundColor(.white); Spacer(); Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundColor(.white.opacity(0.6)) }
                                .frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle())   // the whole row opens the menu
                        }
                    }
                    card(app.t("subLanguage")) {
                        Text(app.t("subOrderDesc")).font(.caption).foregroundColor(Theme.text.opacity(0.6))
                        ForEach(Array(subs.enumerated()), id: \.element) { i, c in
                            HStack(spacing: 10) {
                                Text("\(i + 1)").font(.caption.bold()).foregroundColor(.black).frame(width: 22, height: 22).background(Circle().fill(Color.white))
                                Text(Langs.name(c)).foregroundColor(.white)
                                Spacer()
                                Button { subs.removeAll { $0 == c } } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.5)) }.buttonStyle(.plain)
                            }.padding(10).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        }
                        if subs.count < Langs.all.count {
                            Button { showLangPicker = true } label: {
                                Image(systemName: "plus").font(.headline).foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
                                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain)
                        }
                    }
                    card(app.t("kidProfile")) {
                        Toggle(app.t("kidProfile"), isOn: $kid).tint(Theme.light)
                        if kid {
                            Picker(app.t("kidAge"), selection: $age) {
                                Text(app.t("age7")).tag(7); Text(app.t("age12")).tag(12); Text(app.t("age16")).tag(16)
                            }.pickerStyle(.segmented)
                        }
                    }
                    if let first = app.profiles.first {
                        // copies the add-on list (order, on/off) of the first profile; Cinesense stays personal
                        Button { copyAddons.toggle() } label: {
                            HStack(spacing: 12) {
                                Image(systemName: copyAddons ? "checkmark.square.fill" : "square").font(.title3).foregroundColor(copyAddons ? Theme.light : .white.opacity(0.6))
                                Text(app.tr("Sao chép add-on từ \(first.name)", "Copy add-ons from \(first.name)")).foregroundColor(.white)
                                Spacer()
                            }.padding(16).frame(maxWidth: .infinity).contentShape(Rectangle())
                                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                        }.buttonStyle(.plain)
                    }
                    card(app.t("setPin")) {
                        if pin.count == 4 {
                            HStack {
                                Label(app.t("pinSet"), systemImage: "lock.fill").foregroundColor(.white)
                                Spacer()
                                Button(app.t("change")) { showPinFlow = true }.buttonStyle(.bordered)
                            }
                        } else {
                            Button { showPinFlow = true } label: {
                                Label(app.t("setPin"), systemImage: "lock").foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
                                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain)
                        }
                    }
                    Button {
                        busy = true
                        Task { await app.createProfile(name: name, language: lang, kid: kid, kidMaxAge: age, avatar: avatar, pin: pin.count == 4 ? pin : nil, subs: effectiveSubs, copyAddons: copyAddons); dismiss() }
                    } label: {
                        Text(app.t("create")).font(.headline).foregroundColor(.black).frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Color.white.opacity(name.isEmpty || busy ? 0.4 : 1), in: Capsule())
                    }.disabled(name.isEmpty || busy)
                }.padding(.horizontal, 20).padding(.bottom, 30)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(app.t("addProfile")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { dismiss() } } }
            .sheet(isPresented: $showLangPicker) {
                NavigationStack {
                    List(Langs.sorted.filter { !subs.contains($0.code) }) { l in
                        Button(l.name) { subs.append(l.code); showLangPicker = false }.foregroundColor(.primary)
                    }
                    .navigationTitle(app.t("subLanguage")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { showLangPicker = false } } }
                }
            }
            .sheet(isPresented: $showPinFlow) { PinFlowSheet(existing: pin.count == 4 ? pin : nil) { pin = $0 } }
            .sheet(isPresented: $showAvatars) {
                NavigationStack {
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                            ForEach(Mascot.picker(email: app.email), id: \.self) { i in
                                Button { avatar = i; showAvatars = false } label: {
                                    MascotView(index: i, size: 74).overlay(Circle().stroke(Color.white, lineWidth: avatar == i ? 3 : 0))
                                }.buttonStyle(.plain)
                            }
                        }.padding()
                    }
                    .background(Theme.bg.ignoresSafeArea())
                    .navigationTitle(app.t("chooseAvatar")).navigationBarTitleDisplayMode(.inline)
                }
            }
        }
    }
}

/// PIN button flow: (old PIN or account password when changing) -> enter new 4-digit PIN -> confirm.
struct PinFlowSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let existing: String?
    let onSet: (String) -> Void
    @State private var verified = false
    @State private var forgot = false
    @State private var old = ""
    @State private var password = ""
    @State private var new = ""
    @State private var wrong = false
    @State private var busy = false

    private func digits(_ t: Binding<String>) -> some View {
        SecureField("••••", text: t).keyboardType(.numberPad).multilineTextAlignment(.center).font(.title.bold())
            .onChange(of: t.wrappedValue) { v in t.wrappedValue = String(v.filter { $0.isNumber }.prefix(4)) }
            .padding().background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if existing != nil && !verified {
                    if forgot {
                        Text(app.t("forgotPinDesc")).font(.footnote).foregroundColor(Theme.text.opacity(0.7)).multilineTextAlignment(.center)
                        SecureField(app.t("password"), text: $password).padding().background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                        if wrong { Text(app.t("wrongPassword")).font(.footnote).foregroundColor(.red) }
                        confirmButton(enabled: !password.isEmpty && !busy) {
                            busy = true
                            Task { if await app.verifyPassword(password) { verified = true; wrong = false } else { wrong = true }; busy = false }
                        }
                    } else {
                        Text(app.t("enterOldPin")).foregroundColor(Theme.text)
                        digits($old)
                        if wrong { Text(app.t("wrongPin")).font(.footnote).foregroundColor(.red) }
                        confirmButton(enabled: old.count == 4) { if old == existing { verified = true; wrong = false } else { wrong = true; old = "" } }
                        Button(app.t("forgotPin")) { forgot = true; wrong = false }.font(.footnote)
                    }
                } else {
                    Text(app.t("enterNewPin")).foregroundColor(Theme.text)
                    digits($new)
                    confirmButton(enabled: new.count == 4) { onSet(new); dismiss() }
                }
                Spacer()
            }
            .padding(24).background(Theme.bg.ignoresSafeArea())
            .navigationTitle(app.t("setPin")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("cancel")) { dismiss() } } }
        }
        .presentationDetents([.medium])
    }

    private func confirmButton(enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(app.t("confirm")).font(.headline).foregroundColor(.black).frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(Color.white.opacity(enabled ? 1 : 0.4), in: Capsule())
        }.disabled(!enabled)
    }
}

/// Wrapping row of language chips; the number shows the priority order.
struct FlowChips: View {
    let items: [String]
    let selected: [String]
    let tap: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { c in
                let i = selected.firstIndex(of: c)
                Button { tap(c) } label: {
                    HStack(spacing: 6) {
                        if let i { Text("\(i + 1)").font(.caption.bold()).foregroundColor(.black).frame(width: 18, height: 18).background(Circle().fill(Color.white)) }
                        Text(Langs.name(c)).font(.subheadline).lineLimit(1)
                    }.padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity)
                        .foregroundColor(.white)
                        .background(i != nil ? Theme.light.opacity(0.55) : Color.white.opacity(0.1), in: Capsule())
                }.buttonStyle(.plain)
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
