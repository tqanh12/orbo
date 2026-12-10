import SwiftUI

extension AppState {
    func edit(_ id: UUID, _ f: (inout Profile) -> Void) {
        guard var p = profiles.first(where: { $0.id == id }) else { return }
        f(&p)
        update(p)
    }
}

struct ProfileSettingsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let profileID: UUID
    let standalone: Bool
    @State private var addonURL = ""
    @State private var addonError: String?
    @State private var linkService: String?
    @State private var linkingNow = false

    private var p: Profile? { app.profiles.first { $0.id == profileID } }

    private func bind<T>(_ get: @escaping (Profile) -> T, _ set: @escaping (inout Profile, T) -> Void, fallback: T) -> Binding<T> {
        Binding(get: { p.map(get) ?? fallback }, set: { v in app.edit(profileID) { set(&$0, v) } })
    }

    var body: some View {
        if let prof = p {
            Form {
                Section {
                    TextField(app.t("name"), text: bind({ $0.name }, { $0.name = $1 }, fallback: ""))
                    Picker(app.t("language"), selection: Binding(get: { prof.language }, set: { c in
                        app.edit(profileID) { $0.language = c }
                        if profileID == app.currentID { app.lastLang = c }
                        if let t = prof.cinesenseToken { Task { await Cinesense.saveLang(token: t, lang: c) } }
                    })) { ForEach(Langs.all) { Text($0.name).tag($0.code) } }
                }
                Section(app.t("subtitles")) {
                    Picker(app.t("primarySub"), selection: bind({ $0.primarySub }, { $0.primarySub = $1 }, fallback: "en")) {
                        ForEach(Langs.all) { Text($0.name).tag($0.code) }
                    }
                    Picker(app.t("secondarySub"), selection: bind({ $0.secondarySub ?? "" }, { $0.secondarySub = $1.isEmpty ? nil : $1 }, fallback: "")) {
                        Text(app.t("none")).tag("")
                        ForEach(Langs.all) { Text($0.name).tag($0.code) }
                    }
                    NavigationLink(app.t("preferredSubs")) {
                        List(Langs.all) { l in
                            Button {
                                app.edit(profileID) { x in
                                    if let i = x.preferredSubs.firstIndex(of: l.code) { x.preferredSubs.remove(at: i) } else { x.preferredSubs.append(l.code) }
                                }
                            } label: {
                                HStack { Text(l.name).foregroundColor(.primary); Spacer()
                                    if prof.preferredSubs.contains(l.code) { Image(systemName: "checkmark") } }
                            }
                        }
                    }
                }
                Section {
                    NavigationLink(app.t("homeRows")) { HomeRowsView(profileID: profileID) }
                }
                Section(app.t("kidProfile")) {
                    Toggle(app.t("kidProfile"), isOn: bind({ $0.kid }, { $0.kid = $1 }, fallback: false))
                    if prof.kid {
                        Picker(app.t("kidAge"), selection: bind({ $0.kidMaxAge }, { $0.kidMaxAge = $1 }, fallback: 12)) {
                            Text(app.t("age7")).tag(7); Text(app.t("age12")).tag(12); Text(app.t("age16")).tag(16)
                        }
                    }
                }
                Section(app.t("streamSelection")) {
                    Toggle(isOn: bind({ $0.stream.reuseLast }, { $0.stream.reuseLast = $1 }, fallback: false)) {
                        VStack(alignment: .leading) { Text(app.t("reuseLast")); Text(app.t("reuseLastDesc")).font(.caption).foregroundColor(.secondary) }
                    }
                    Picker(app.t("autoSelect"), selection: bind({ $0.stream.mode }, { $0.stream.mode = $1 }, fallback: "highest")) {
                        Text(app.t("modeManual")).tag("manual")
                        Text(app.t("modeFirst")).tag("first")
                        Text(app.t("modeHighest")).tag("highest")
                        Text(app.t("modeRegex")).tag("regex")
                    }
                    if prof.stream.mode == "regex" {
                        TextField(app.t("regexPattern"), text: bind({ $0.stream.regex }, { $0.stream.regex = $1 }, fallback: ""))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Toggle(app.t("fallbackOpt"), isOn: bind({ $0.stream.fallback }, { $0.stream.fallback = $1 }, fallback: true))
                    VStack(alignment: .leading) {
                        HStack { Text(app.t("selTimeout")); Spacer(); Text("\(Int(prof.stream.timeout))s").foregroundColor(.secondary) }
                        Slider(value: bind({ $0.stream.timeout }, { $0.stream.timeout = $1 }, fallback: 3), in: 1...15, step: 1)
                    }
                    Toggle(isOn: bind({ $0.stream.allowP2P }, { $0.stream.allowP2P = $1 }, fallback: false)) {
                        VStack(alignment: .leading) { Text(app.t("p2p")); Text(app.t("p2pDesc")).font(.caption).foregroundColor(.secondary) }
                    }
                    Picker(app.t("scopeOpt"), selection: bind({ $0.stream.scope }, { $0.stream.scope = $1 }, fallback: "all")) {
                        Text(app.t("scopeAll")).tag("all")
                        Text(app.t("scopeMovies")).tag("movies")
                        Text(app.t("scopeSeries")).tag("series")
                    }
                    NavigationLink {
                        List(prof.addons.filter { $0.has("stream") }) { a in
                            Button {
                                app.edit(profileID) { x in
                                    if let i = x.stream.allowedAddons.firstIndex(of: a.id) { x.stream.allowedAddons.remove(at: i) } else { x.stream.allowedAddons.append(a.id) }
                                }
                            } label: {
                                HStack { Text(a.name).foregroundColor(.primary); Spacer()
                                    if prof.stream.allowedAddons.isEmpty || prof.stream.allowedAddons.contains(a.id) { Image(systemName: "checkmark") } }
                            }
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(app.t("allowedAddons"))
                            Text(prof.stream.allowedAddons.isEmpty ? app.t("allAddons") : "\(prof.stream.allowedAddons.count)").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                Section("Cinesense") {
                    if prof.cinesenseToken != nil {
                        Label(app.t("cinesenseLinked"), systemImage: "checkmark.seal")
                        if let t = prof.cinesenseToken, let u = Cinesense.configURL(token: t, lang: prof.language) {
                            Link(destination: u) { Label(app.t("configure"), systemImage: "slider.horizontal.3") }
                        }
                        Button(app.t("linkTrakt")) { linkService = "trakt" }
                        Button(app.t("linkSimkl")) { linkService = "simkl" }
                    } else {
                        Label(app.t("cinesenseMissing"), systemImage: "exclamationmark.triangle")
                        if let n = prof.cinesenseNote, n != "no_secret" { Text(n).font(.caption).foregroundColor(.red) }
                        Button(app.t("retryLink")) {
                            linkingNow = true
                            Task {
                                if var x = app.profiles.first(where: { $0.id == profileID }) { await app.link(&x); app.update(x) }
                                linkingNow = false
                            }
                        }.disabled(app.backend.accessToken == nil || linkingNow)
                    }
                }
                Section(app.t("addons")) {
                    ForEach(prof.addons) { a in
                        VStack(alignment: .leading) {
                            Text(a.name)
                            Text(a.provides.joined(separator: ", ")).font(.caption).foregroundColor(.secondary)
                        }
                        .swipeActions {
                            if !a.builtin { Button(app.t("delete"), role: .destructive) { app.edit(profileID) { x in x.addons.removeAll { $0.id == a.id } } } }
                        }
                    }
                    TextField(app.t("addAddon"), text: $addonURL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let e = addonError { Text(e).font(.caption).foregroundColor(.red) }
                    Button(app.t("add")) {
                        Task {
                            do {
                                let a = try await AddonClient.loadAddon(url: addonURL)
                                app.edit(profileID) { x in x.addons.removeAll { $0.base == a.base }; x.addons.append(a) }
                                addonURL = ""; addonError = nil
                            } catch { addonError = error.localizedDescription }
                        }
                    }.disabled(addonURL.isEmpty)
                }
                Section {
                    if !standalone {
                        Button(app.t("switchProfile")) { app.currentID = nil }
                        Button(app.t("signOut"), role: .destructive) { Task { await app.signOut() } }
                    } else {
                        Button(app.t("delete"), role: .destructive) { app.deleteProfile(profileID); dismiss() }
                    }
                }
            }
            .onChange(of: prof.kid) { _ in syncKid(prof) }
            .onChange(of: prof.kidMaxAge) { _ in syncKid(prof) }
            .navigationTitle(prof.name)
            .toolbar {
                if standalone { ToolbarItem(placement: .confirmationAction) { Button(app.t("done")) { dismiss() } } }
            }
            .sheet(item: Binding(get: { linkService.map { LinkID(id: $0) } }, set: { if $0 == nil { linkService = nil } })) { s in
                NavigationStack { LinkServiceView(service: s.id, token: prof.cinesenseToken ?? "") }
            }
        }
    }

    private struct LinkID: Identifiable { let id: String }

    private func syncKid(_ p: Profile) {
        guard let t = p.cinesenseToken else { return }
        Task { await Cinesense.saveMaxAge(token: t, age: p.kid ? p.kidMaxAge : nil) }
    }
}

struct LinkServiceView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let service: String
    let token: String
    @State private var status = ""
    @State private var url: URL?
    @State private var userCode = ""
    @State private var finished = false

    var body: some View {
        VStack(spacing: 16) {
            Text(service.capitalized).font(.title2.bold())
            if !userCode.isEmpty { Text(userCode).font(.system(size: 34, weight: .bold, design: .monospaced)) }
            if let u = url { Link(destination: u) { Text("Open \(service.capitalized)").bold().padding().background(Theme.accent).foregroundColor(.white).cornerRadius(10) } }
            if !finished { ProgressView() }
            Text(status).font(.footnote).multilineTextAlignment(.center)
        }
        .padding()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("done")) { dismiss() } } }
        .task { await run() }
    }

    private func run() async {
        do {
            if service == "trakt" {
                url = try await Cinesense.traktStart(token: token)
                status = app.t("waiting")
                for _ in 0..<300 {
                    try await Task.sleep(nanoseconds: 3_000_000_000)
                    if let n = try await Cinesense.traktCheck(token: token) { done(n); return }
                }
            } else {
                let pin = try await Cinesense.simklStart(token: token)
                userCode = pin.userCode; url = pin.url
                status = app.t("waiting")
                for _ in 0..<300 {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    if let n = try await Cinesense.simklCheck(token: token, pin: pin) { done(n); return }
                }
            }
        } catch is CancellationError {
        } catch { status = error.localizedDescription; finished = true }
    }

    private func done(_ n: Int) { finished = true; status = "\(app.t("linked")) · \(n)" }
}

struct HomeRowsView: View {
    @EnvironmentObject var app: AppState
    let profileID: UUID

    private var rows: [HomeRow] { app.profiles.first { $0.id == profileID }?.homeRows ?? [] }

    private func label(_ r: HomeRow) -> String {
        switch r.key {
        case "topMovies": return app.t("top10MoviesToday")
        case "topSeries": return app.t("top10SeriesToday")
        case "addonRows": return app.t("rowAddons")
        case "netflixMovies": return app.t("top10Movies") + " (Netflix)"
        case "netflixSeries": return app.t("top10Series") + " (Netflix)"
        default:
            if let id = Int(r.key.dropFirst(5)), let p = Tmdb.providers.first(where: { $0.id == id }) { return String(format: app.t("topOn"), p.name) }
            return r.key
        }
    }

    var body: some View {
        List {
            ForEach(rows) { r in
                Toggle(label(r), isOn: Binding(get: { r.on }, set: { v in
                    app.edit(profileID) { p in if let i = p.homeRows.firstIndex(where: { $0.key == r.key }) { p.homeRows[i].on = v } }
                }))
            }
            .onMove { from, to in app.edit(profileID) { $0.homeRows.move(fromOffsets: from, toOffset: to) } }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(app.t("homeRows"))
    }
}
