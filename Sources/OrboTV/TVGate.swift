import SwiftUI

// MARK: QR block (shared by login and Settings): shows the code, polls, calls back once.

struct TVPairQR: View {
    let kind: String
    var meta: [String: String] = [:]
    var size: CGFloat = 280 * U
    let onResult: ([String: Any]) async -> Void
    @State private var session: TVPair.Session?
    @State private var img: UIImage?
    @State private var err: String?
    @State private var round = 0
    var body: some View {
        VStack(spacing: 12 * U) {
            ZStack {
                RoundedRectangle(cornerRadius: 14 * U).fill(Color.white).frame(width: size, height: size)
                if let img { Image(uiImage: img).interpolation(.none).resizable().frame(width: size - 20 * U, height: size - 20 * U) } else { ProgressView() }
            }
            if let s = session {
                Text("orbo-tv.pages.dev/tv.html").font(.system(size: 15 * U)).foregroundColor(.white.opacity(0.7))
                Text(TVPair.pretty(s.code)).font(.system(size: 26 * U, weight: .bold, design: .monospaced)).tracking(3 * U).foregroundColor(.white)
            }
            if let err { Text(err).font(.system(size: 14 * U)).foregroundColor(Color(red: 1, green: 0.54, blue: 0.48)) }
        }
        .task(id: round) {
            err = nil; session = nil; img = nil
            guard let s = await TVPair.start(kind: kind, meta: meta) else { try? await Task.sleep(nanoseconds: 5_000_000_000); round += 1; return }
            session = s; img = tvQR(s.url)
            let until = Date().addingTimeInterval(14 * 60)
            while Date() < until, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                do { if let r = try await TVPair.poll(s) { await onResult(r); return } } catch { break }
            }
            if !Task.isCancelled { round += 1 }
        }
    }
}

// MARK: Login (QR by default, email + password below)

struct TVLogin: View {
    @EnvironmentObject var tv: TVState
    @State private var manual = false
    @State private var email = ""
    @State private var pw = ""
    @State private var busy = false
    private enum F: Hashable { case manualBtn, email, pw, go, qrBtn }
    @FocusState private var focus: F?

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.04, green: 0.06, blue: 0.2), .black], center: .topTrailing, startRadius: 100, endRadius: 1600).ignoresSafeArea()
            if !manual {
                HStack(alignment: .center, spacing: 70 * U) {
                    VStack(alignment: .leading, spacing: 18 * U) {
                        TVWordmark(size: 44 * U)
                        Text(tv.tr("Đăng nhập bằng điện thoại", "Sign in with your phone")).font(.system(size: 30 * U, weight: .bold))
                        step(1, tv.tr("Quét mã QR bằng camera điện thoại.", "Scan the QR code with your phone camera."))
                        step(2, tv.tr("Đăng nhập (hoặc xác nhận) tài khoản Orbo trên điện thoại.", "Sign in to (or confirm) your Orbo account on the phone."))
                        step(3, tv.tr("TV tự đăng nhập, hồ sơ và cài đặt được đồng bộ.", "The TV signs in by itself; profiles and settings sync."))
                        Button(tv.tr("Đăng nhập bằng email và mật khẩu", "Sign in with email and password")) { manual = true; tv.error = nil }
                            .buttonStyle(TVPillStyle()).focused($focus, equals: .manualBtn).padding(.top, 10 * U)
                        if busy { ProgressView() }
                        if let e = tv.error { Text(e).font(.system(size: 15 * U)).foregroundColor(Color(red: 1, green: 0.54, blue: 0.48)) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    TVPairQR(kind: "login", size: 280 * U) { p in
                        busy = true; defer { busy = false }
                        if let h = p["token_hash"] as? String, !h.isEmpty { await tv.signIn(tokenHash: h) }
                    }
                }.padding(.horizontal, 80 * U).padding(.vertical, 50 * U)
                .onAppear { focus = .manualBtn }
                .onChange(of: manual) { _, m in if !m { focus = .manualBtn } }
            } else {
                VStack(spacing: 16 * U) {
                    Text(tv.tr("Đăng nhập Orbo", "Sign in to Orbo")).font(.system(size: 32 * U, weight: .bold))
                    TextField("Email", text: $email).textContentType(.emailAddress).autocorrectionDisabled()
                        .focused($focus, equals: .email)
                    SecureField(tv.tr("Mật khẩu", "Password"), text: $pw).focused($focus, equals: .pw).onSubmit { go() }
                    Button(busy ? "…" : tv.t("signIn")) { go() }.focused($focus, equals: .go)
                    Button(tv.tr("Dùng mã QR", "Use QR code")) { manual = false; tv.error = nil }.focused($focus, equals: .qrBtn)
                    if let e = tv.error { Text(e).font(.system(size: 15 * U)).foregroundColor(Color(red: 1, green: 0.54, blue: 0.48)) }
                }.frame(width: 460 * U)
                .onAppear { focus = .email }
                .onExitCommand { manual = false; tv.error = nil }   // Back = back to the QR, never out of the app
            }
        }
    }
    private func go() {
        guard !busy, email.contains("@"), pw.count >= 6 else { return }
        busy = true; Task { await tv.signIn(email.trimmingCharacters(in: .whitespaces), pw); busy = false }
    }
    private func step(_ n: Int, _ s: String) -> some View {
        HStack(spacing: 14 * U) {
            Text("\(n)").font(.system(size: 17 * U, weight: .bold)).frame(width: 34 * U, height: 34 * U).background(Circle().fill(Color.white.opacity(0.14)))
            Text(s).font(.system(size: 19 * U)).foregroundColor(.white.opacity(0.85))
        }
    }
}

// MARK: "Who's watching?" (Netflix TV): profile column left, key art right

struct TVProfiles: View {
    @EnvironmentObject var tv: TVState
    private enum PF: Hashable { case p(UUID), edit(UUID), add }
    @FocusState private var focus: PF?
    @State private var pinFor: Profile?
    @State private var editing: UUID?
    @State private var adding = false
    @State private var listTick = 0
    @State private var active: UUID?
    @State private var slides: [Meta] = []
    @State private var logos: [String: String] = [:]
    @State private var textless: [String: String] = [:]   // text-free backdrop per title (the title logo is drawn on top, never twice)
    @State private var idx = 0
    @State private var globalSlides: [Meta] = []
    @State private var perProfile: [UUID: [Meta]] = [:]

    var body: some View {
        ZStack(alignment: .leading) {
            Color.black.ignoresSafeArea()
            art.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 5) {   // centred over the avatars, like Samsung / LG (pencil 120 + avatars 200)
                    TVWordmark(size: 68)
                    Text(tv.t("whoIsWatching")).font(.system(size: 32)).foregroundColor(.white.opacity(0.85))
                }.frame(width: 440).padding(.bottom, 36)
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(tv.profiles) { p in
                        HStack(spacing: 0) {
                            // pencil on the left of the focused profile (◀ then OK = edit)
                            Button { editing = p.id } label: { Image(systemName: "pencil").font(.system(size: 22 * U)).frame(width: 40 * U, height: 40 * U) }
                                .buttonStyle(TVPencilStyle()).opacity(active == p.id ? 1 : 0).disabled(active != p.id).focused($focus, equals: .edit(p.id)).accessibilityIdentifier("pencil.\(p.name)").frame(width: 120)
                            Button { if p.pin != nil { pinFor = p } else { tv.pick(p) } } label: { PickRow(p: p, on: active == p.id) }
                                .buttonStyle(PickStyle()).focused($focus, equals: .p(p.id)).accessibilityIdentifier("profile.\(p.name)")
                        }
                    }
                    if tv.profiles.count < TVState.maxProfiles && !tv.profiles.isEmpty {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: 120, height: 1)   // a height: without one it fills the page and pushes + away from the profiles
                            Button { adding = true } label: { PickRow(p: nil, on: focus == .add) }.buttonStyle(PickStyle()).focused($focus, equals: .add).accessibilityIdentifier("profile.add")
                        }
                    }
                }.focusSection().disabled(pinFor != nil || adding || editing != nil).id(listTick)   // nothing underneath an overlay can take focus; built anew when it closes (a button that was disabled with the focus on it holds on to it)
                if tv.profiles.isEmpty {
                    Text(tv.tr("Chưa có hồ sơ. Tạo trên app Orbo (điện thoại).", "No profiles yet. Create one in the Orbo phone app.")).font(.system(size: 17 * U)).foregroundColor(.white.opacity(0.7)).frame(width: 300 * U)
                }
            }.padding(.leading, 140).frame(maxHeight: .infinity, alignment: .center)
            if let p = pinFor { TVPin(p: p, onClose: { pinFor = nil; refocus(.p(p.id)) }) { pinFor = nil; tv.pick(p) } }
            if adding { TVNewProfile { made in adding = false; refocus(made ? tv.profiles.last.map { .p($0.id) } : .add) } }
            if let e = editing { TVProfileEditor(id: e, onSignOut: { editing = nil; Task { await tv.signOut() } }) { editing = nil; refocus(.p(e)) } }
        }
        .defaultFocus($focus, firstProfile.map { PF.p($0) })
        .onChange(of: focus) { _, f in switch f { case .p(let i)?, .edit(let i)?: active = i; case .add?: active = nil; default: break } }
        .task { await loadArt() }
        .task {   // a slow start can miss the default focus: never leave the remote without a place
            try? await Task.sleep(nanoseconds: 700_000_000)
            if focus == nil, pinFor == nil, !adding, editing == nil, let f = firstProfile { tvFocus($focus, .p(f)) }
        }
        .task(id: active) { await profileArt(active) }
        .task(id: slides.count) { while slides.count > 1, !Task.isCancelled { try? await Task.sleep(nanoseconds: 9_000_000_000); withAnimation(.easeInOut(duration: 1.4)) { idx = (idx + 1) % slides.count } } }
        .onExitCommand { if let p = pinFor { pinFor = nil; refocus(.p(p.id)) } }
    }

    /// Where the picker opens: the profile used last.
    private var firstProfile: UUID? { tv.profiles.first { $0.id.uuidString == UserDefaults.standard.string(forKey: "tv.lastProfile") }?.id ?? tv.profiles.first?.id }
    private func refocus(_ f: PF?) { listTick += 1; if let f { tvFocus($focus, f) } }

    @ViewBuilder private var art: some View {
        if slides.indices.contains(idx) {
            let m = slides[idx]
            GeometryReader { g in
                ZStack(alignment: .bottomTrailing) {
                    TVFocusArt(url: textless[m.id] ?? m.background, targetX: 0.55, targetY: 0.4).frame(width: g.size.width * 0.85, height: g.size.height).clipped()
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.72), location: 0.08), .init(color: .black.opacity(0.18), location: 0.25), .init(color: .clear, location: 0.45)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(stops: [.init(color: .clear, location: 0.6), .init(color: .black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom)
                    // logo centred on its own box (no Film / Series label); a black logo is drawn white
                    TVLogo(meta: m, logo: logos[m.id], width: 360 * U, height: 110 * U, fontSize: 30 * U, align: .center)
                        .padding(.trailing, 56 * U).padding(.bottom, 48 * U)
                }.frame(width: g.size.width * 0.85, height: g.size.height).position(x: g.size.width * 0.575, y: g.size.height / 2)
            }.id(m.id).transition(.opacity)
        }
    }

    /// Keeps only titles that have a text-free backdrop: the picker draws the title logo itself, so a backdrop with the title printed in
    /// some other language (Cane 24/12: Vietnamese key art on an English profile) is never shown.
    private func withTextless(_ ms: [Meta], limit: Int, first: ((Meta) async -> Void)? = nil) async -> [Meta] {
        var out: [Meta] = []
        for m in ms {
            if textless[m.id] == nil, let u = await TmdbDetail.textlessBackdrop(imdb: m.imdbID, series: m.isSeries) { textless[m.id] = u }
            if textless[m.id] != nil { out.append(m); if out.count == 1 { await first?(m) } }
            if out.count >= limit { break }
        }
        return out
    }

    /// Nobody has picked a profile yet: the device language decides (not whichever profile happens to be first).
    private var deviceLang: String {
        let c = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        return ["vi", "en", "de", "fr", "es"].contains(c) ? c : "en"
    }

    private func loadArt() async {
        let lang = deviceLang
        let bearer = tv.backend.accessToken
        let a = await TVTop10.load(series: false, kidMaxAge: nil, onlyReleased: false, lang: lang, bearer: bearer)
        let b = await TVTop10.load(series: true, kidMaxAge: nil, onlyReleased: false, lang: lang, bearer: bearer)
        let pool = Array((a.prefix(10) + b.prefix(10)).filter { $0.background != nil }.shuffled())
        globalSlides = await withTextless(pool, limit: 6) { m in
            // the first picture shows as soon as it is known, the others join later
            if let l = await TmdbDetail.logo(imdb: m.imdbID, series: m.isSeries, lang: lang) { logos[m.id] = l }
            if slides.isEmpty { withAnimation(.easeInOut(duration: 0.6)) { slides = [m]; idx = 0 } }
        }
        if slides.isEmpty || slides.first?.id == globalSlides.first?.id { slides = globalSlides }
        for m in globalSlides where logos[m.id] == nil { if let l = await TmdbDetail.logo(imdb: m.imdbID, series: m.isSeries, lang: lang) { logos[m.id] = l } }
    }

    /// Picker art follows the focused profile: what it watched last (backdrops), else the shared Top 10 key art.
    private func profileArt(_ id: UUID?) async {
        guard let id, let p = tv.profiles.first(where: { $0.id == id }) else { if !globalSlides.isEmpty { slides = globalSlides; idx = 0 }; return }
        if perProfile[id] == nil {
            var seen = Set<String>(); var out: [Meta] = []; var shown = false
            for h in p.history.sorted(by: { $0.watchedAt > $1.watchedAt }) where seen.insert(h.imdb).inserted {
                if let m = await AddonClient.meta([Addon.cinemeta], type: h.type, id: h.imdb), m.background != nil {
                    out.append(m)
                    if !shown, !(await withTextless([m], limit: 1)).isEmpty {   // the first one that can be shown doesn't wait for the rest
                        shown = true
                        if let l = await TmdbDetail.logo(imdb: m.imdbID, series: m.isSeries, lang: p.language) { logos[m.id] = l }
                        if active == id { withAnimation(.easeInOut(duration: 0.6)) { slides = [m]; idx = 0 } }
                    }
                }
                if out.count >= 10 { break }
            }
            out = await withTextless(out, limit: 6)
            guard !Task.isCancelled else { return }   // the focus went on: what is missing here only wasn't loaded
            perProfile[id] = out
            for m in out where logos[m.id] == nil { if let l = await TmdbDetail.logo(imdb: m.imdbID, series: m.isSeries, lang: p.language) { logos[m.id] = l } }
        }
        let list = perProfile[id] ?? []
        guard active == id, !list.isEmpty || !globalSlides.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.6)) { slides = list.isEmpty ? globalSlides : list; idx = 0 }
    }

    struct PickRow: View {
        @EnvironmentObject var tv: TVState
        let p: Profile?
        /// This row is the open one: its avatar stays large while the pencil beside it has the focus; only the ring moves there.
        let on: Bool
        @Environment(\.isFocused) private var f
        var body: some View {
            let size: CGFloat = on || f ? 176 : 112
            HStack(spacing: 28) {
                Group {
                    if let p { TVMascot(index: p.avatar, size: size) }
                    else { RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).fill(Color.white.opacity(0.12)).frame(width: size, height: size).overlay(Image(systemName: "plus").font(.system(size: size * 0.36, weight: .medium))) }
                }
                .overlay(RoundedRectangle(cornerRadius: size * 0.2 + 6, style: .continuous).stroke(Color.white, lineWidth: 6).padding(-3).opacity(f ? 1 : 0))
                .frame(width: 200)
                if on || f { HStack(spacing: 6 * U) { Text(p?.name ?? tv.t("addProfile")).font(.system(size: 22 * U, weight: .bold)).lineLimit(1); if p?.pin != nil { Image(systemName: "lock.fill").font(.system(size: 18 * U)).opacity(0.7) } } }
            }.frame(width: 860, height: size, alignment: .leading).animation(.easeOut(duration: 0.18), value: size)
        }
    }
    struct TVPencilStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label) }
        struct Body<L: View>: View { let label: L; @Environment(\.isFocused) private var f
            var body: some View { label.foregroundColor(f ? .black : .white.opacity(0.85)).background(Circle().fill(f ? Color.white : .clear)).scaleEffect(f ? 1.1 : 1) } }
    }
    struct PickStyle: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.foregroundColor(.white) } }
}

struct TVPin: View {
    @EnvironmentObject var tv: TVState
    let p: Profile
    let onClose: () -> Void
    let onOK: () -> Void
    @State private var code = ""
    @State private var wrong = false
    @FocusState private var focus: String?
    var body: some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 18 * U) {
                TVMascot(index: p.avatar, size: 90 * U)
                Text(wrong ? tv.t("wrongPin") : tv.t("enterPin")).font(.system(size: 22 * U)).foregroundColor(wrong ? Color(red: 1, green: 0.54, blue: 0.48) : .white)
                HStack(spacing: 14 * U) { ForEach(0..<4, id: \.self) { i in Circle().fill(i < code.count ? Color.white : Color.white.opacity(0.2)).frame(width: 18 * U, height: 18 * U) } }
                VStack(spacing: 10 * U) {
                    ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]], id: \.self) { row in
                        HStack(spacing: 10 * U) {
                            ForEach(row, id: \.self) { k in
                                if k.isEmpty { Color.clear.frame(width: 64 * U, height: 64 * U) }
                                else { Button { press(k) } label: { Text(k).font(.system(size: 24 * U, weight: .semibold)).frame(width: 64 * U, height: 64 * U) }
                                    .buttonStyle(TVTileStyle(radius: 32 * U)).focused($focus, equals: k).accessibilityIdentifier("key.\(k)") }
                            }
                        }
                    }
                }.focusSection()
            }
        }
        .defaultFocus($focus, "1").onAppear { tvFocus($focus, "1") }
        .onExitCommand { onClose() }
    }
    private func press(_ k: String) {
        if k == "⌫" { code = String(code.dropLast()); return }
        guard code.count < 4 else { return }
        code += k; wrong = false
        if code.count == 4 { if code == p.pin { onOK() } else { wrong = true; code = "" } }
    }
}
