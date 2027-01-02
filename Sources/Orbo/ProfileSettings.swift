import SwiftUI
import UserNotifications
import AuthenticationServices

extension AppState {
    func edit(_ id: UUID, _ f: (inout Profile) -> Void) {
        guard var p = profiles.first(where: { $0.id == id }) else { return }
        f(&p)
        update(p)
    }
}

private struct SettingsRow: View {
    let icon: String
    let title: String
    var subtitle: String?
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 20)).foregroundColor(.white).frame(width: 30)   // plain white icon, no coloured tile (Glass, 21/12)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(Theme.text)
                if let s = subtitle { Text(s).font(.caption).foregroundColor(Theme.text.opacity(0.55)) }
            }
        }
    }
}

struct ProfileSettingsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let profileID: UUID
    let standalone: Bool
    @AppStorage(ExternalPlayer.key) private var playerChoice = "internal"
    @AppStorage("hideSubStreams") private var hideSubStreams = true
    @AppStorage("askDownloadSubs") private var askDownloadSubs = false
    @AppStorage(SmartDownloads.key) private var smartDownloads = false
    @State private var subOrder: [String] = []
    @State private var addonURL = ""
    @State private var addonError: String?
    @State private var linkService: String?
    @State private var linkingNow = false
    @State private var confirmDelete = false
    @State private var notifStatus = ""
    @State private var pinMode: PinMode?
    @State private var showAvatars = false
    @State private var showSources = false
    @AppStorage("sub_autoSync") private var subAutoSync = true
    @AppStorage("sub_stripSDH") private var subStripSDH = false
    @AppStorage("sub_forced") private var subForced = false
    @AppStorage("sub_syncTol") private var subSyncTol = 300
    @State private var confirmSignOut = false
    @State private var mdbKey = UserDefaults.standard.string(forKey: "mdblistKey") ?? ""
    @State private var mdbChecking = false
    @State private var mdbCheckTask: Task<Void, Never>?
    @State private var mdbValidKey = UserDefaults.standard.string(forKey: "mdblistValidKey") ?? ""
    enum PinMode: Identifiable { case set, remove; var id: Int { self == .set ? 0 : 1 } }

    private var p: Profile? { app.profiles.first { $0.id == profileID } }

    private func bind<T>(_ get: @escaping (Profile) -> T, _ set: @escaping (inout Profile, T) -> Void, fallback: T) -> Binding<T> {
        Binding(get: { p.map(get) ?? fallback }, set: { v in app.edit(profileID) { set(&$0, v) } })
    }

    var body: some View {
        if let prof = p {
            Group {
                if standalone {
                    Form { profilePage(prof); dangerSection }
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(app.t("done")) { dismiss() } } }
                } else {
                    profileHome(prof)
                }
            }
            .navigationTitle(standalone ? prof.name : app.t("profile"))
            .navigationBarTitleDisplayMode(.large)
            .sheet(item: $pinMode) { m in PinSetSheet(profileID: profileID, mode: m == .set ? .set : .remove) }
            .onChange(of: prof.kid) { _ in syncKid(prof) }
            .onChange(of: prof.kidMaxAge) { _ in syncKid(prof) }
            .sheet(item: Binding(get: { linkService.map { LinkID(id: $0) } }, set: { if $0 == nil { linkService = nil } })) { s in
                NavigationStack { LinkServiceView(service: s.id, token: prof.cinesenseToken ?? "", profileID: profileID) }
            }
        }
    }

    // MARK: profile page (the tab): avatar, name, email, switch link, then shortcuts

    private func profileHome(_ prof: Profile) -> some View {
        let linked = Trackers.services.filter { Trackers.isLinked($0, profileID) }.count
        return List {
            Section {
                HStack(spacing: 14) {
                    MascotView(index: prof.avatar, size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(prof.name).font(.title3.bold()).foregroundColor(Theme.text)
                        if let e = app.email { Text(e).font(.footnote).foregroundColor(Theme.text.opacity(0.6)).lineLimit(1) }
                        Button { app.currentID = nil } label: { Text(app.tr("Đổi hồ sơ", "Switch profile")).font(.subheadline.weight(.semibold)).foregroundColor(Color(hex: 0x4C8DFF)) }.buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, 4)
            }
            Section {
                NavigationLink { settingsHub(prof).navigationTitle(app.t("settings")) } label: {
                    SettingsRow(icon: "gearshape.fill", title: app.t("settings"), subtitle: app.tr("Hồ sơ, giao diện, phát video, theo dõi", "Profile, appearance, playback, tracking"))
                }
                NavigationLink { AddonsView(profileID: profileID) } label: {
                    SettingsRow(icon: "square.grid.2x2.fill", title: app.t("addons"), subtitle: "\(prof.addons.count) addon · " + app.tr("nguồn phim, phụ đề, danh mục", "sources, subtitles, catalogs"))
                }
                NavigationLink { TrackingView(profileID: profileID) } label: {
                    SettingsRow(icon: "arrow.triangle.2.circlepath", title: app.tr("Theo dõi và đồng bộ", "Tracking and sync"), subtitle: app.tr("Đã kết nối \(linked)/\(Trackers.services.count)", "Connected \(linked)/\(Trackers.services.count)") + " · Trakt, Simkl, MDBList, WeTrakr")
                }
            }
            Section {
                NavigationLink { WatchHistoryView(profileID: profileID) } label: {
                    SettingsRow(icon: "clock.fill", title: app.tr("Lịch sử xem", "Watch history"), subtitle: app.tr("\(prof.history.count) mục", "\(prof.history.count) items"))
                }
                NavigationLink { HiddenTitlesView(profileID: profileID) } label: {
                    SettingsRow(icon: "eye.slash.fill", title: app.t("hiddenTitles"), subtitle: "\(prof.hidden.count)")
                }
            }
            Section {
                Button { confirmSignOut = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 20)).foregroundColor(.red).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.t("signOut")).foregroundColor(.red)
                            if let e = app.email { Text(e).font(.caption).foregroundColor(Theme.text.opacity(0.55)) }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .confirmationDialog(app.t("signOut"), isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(app.t("signOut"), role: .destructive) { Task { await app.signOut() } }
        }
    }

    // MARK: settings list

    private func settingsHub(_ prof: Profile) -> some View {
        List {
            Section {
                NavigationLink { Form { accountSection }.navigationTitle(app.t("account")) } label: {
                    SettingsRow(icon: "person.fill", title: app.t("account"), subtitle: app.email ?? app.t("accountSub"))
                }
                NavigationLink { Form { profilePage(prof); dangerSection }.navigationTitle(app.t("profile")) } label: {
                    SettingsRow(icon: "person.crop.square", title: app.t("profile"), subtitle: app.t("profileSub"))
                }
            }
            Section {
                NavigationLink { contentPage } label: {
                    SettingsRow(icon: "safari.fill", title: app.t("contentDiscovery"), subtitle: app.tr("Addon, nguồn ngoài, danh mục, tìm kiếm, bộ lọc", "Addons, external sources, catalogs, search, filters"))
                }
                NavigationLink { Form { appearanceSection; ratingsSection }.navigationTitle(app.tr("Giao diện", "Appearance")) } label: {
                    SettingsRow(icon: "paintpalette.fill", title: app.tr("Giao diện", "Appearance"), subtitle: app.tr("Cỡ poster, kiểu thẻ, điểm đánh giá", "Poster size, card style, ratings"))
                }
                NavigationLink { Form { playerExtraSection; subtitlesSection(prof); Section { NavigationLink { SubtitleStyleView() } label: { Label(app.tr("Giao diện phụ đề", "Subtitle appearance"), systemImage: "textformat.size") } }; streamSection(prof) }.navigationTitle(app.t("playback")) } label: {
                    SettingsRow(icon: "play.fill", title: app.t("playback"), subtitle: app.t("playbackSub"))
                }
            }
            Section {
                NavigationLink { TrackingView(profileID: profileID) } label: {
                    SettingsRow(icon: "arrow.triangle.2.circlepath", title: app.tr("Theo dõi và đồng bộ", "Tracking and sync"), subtitle: app.tr("Trakt, Simkl, MDBList, WeTrakr", "Trakt, Simkl, MDBList, WeTrakr"))
                }
                NavigationLink { Form { notificationsSection }.navigationTitle(app.t("notifications")) } label: {
                    SettingsRow(icon: "bell.fill", title: app.t("notifications"), subtitle: app.t("notificationsSub"))
                }
            }
            Section {
                NavigationLink { Form { advancedSection(prof) }.navigationTitle(app.tr("Tải xuống và bộ nhớ", "Downloads and storage")) } label: {
                    SettingsRow(icon: "arrow.down.circle.fill", title: app.tr("Tải xuống và bộ nhớ", "Downloads and storage"), subtitle: app.tr("Tải xuống, xoá bộ nhớ đệm, đặt lại trang chủ", "Downloads, clear cache, reset home"))
                }
                NavigationLink { Form { aboutSection }.navigationTitle(app.t("about")) } label: {
                    SettingsRow(icon: "info.circle.fill", title: app.t("about"))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
    }

    private var contentPage: some View {
        Form {
            Section {
                NavigationLink { AddonsView(profileID: profileID) } label: { Label(app.t("addons"), systemImage: "puzzlepiece.extension") }
                Button { showSources = true } label: { Label(app.tr("Nguồn ngoài (Jellyfin, Emby, Plex, file)", "External sources (Jellyfin, Emby, Plex, files)"), systemImage: "externaldrive.connected.to.line.below") }
                NavigationLink { DebridSettingsView() } label: { Label("Debrid", systemImage: "bolt.horizontal.circle") }
                NavigationLink { HomeRowsView(profileID: profileID) } label: { Label(app.t("catalogs"), systemImage: "square.grid.2x2") }
                NavigationLink { SearchRowsView(profileID: profileID) } label: { Label(app.t("searchSources"), systemImage: "magnifyingglass") }
            }
            contentFiltersSection
        }
        .navigationTitle(app.t("contentDiscovery"))
        .sheet(isPresented: $showSources) { SourcesView() }
    }

    @ViewBuilder private var appearanceSection: some View {
        Section(app.t("posterSize")) {
            Picker(app.t("posterSize"), selection: Binding(get: { p?.posterScale ?? 1.2 }, set: { v in app.edit(profileID) { $0.posterScale = v } })) {
                Text("S").tag(1.05); Text("M").tag(1.2); Text("L").tag(1.4)
            }.pickerStyle(.segmented)
        }
        Section {
            Toggle(app.t("showTitles"), isOn: Binding(get: { UserDefaults.standard.bool(forKey: "showTitles") }, set: { UserDefaults.standard.set($0, forKey: "showTitles") }))
            Toggle(app.t("showType"), isOn: Binding(get: { p?.showTypeSuffix ?? false }, set: { v in app.edit(profileID) { $0.showTypeSuffix = v } }))
        }
    }

    @ViewBuilder private var contentFiltersSection: some View {
        Section(app.t("contentFilters")) {
            Toggle(isOn: Binding(get: { p?.onlyReleased ?? false }, set: { v in
                app.edit(profileID) { $0.onlyReleased = v }
                if let pr = p, let t = pr.cinesenseToken { Task { await Cinesense.saveFlags(token: t, releasedOnly: pr.onlyReleased, streamableOnly: false) } }
            })) {
                VStack(alignment: .leading) { Text(app.t("onlyReleased")); Text(app.t("onlyReleasedDesc")).font(.caption).foregroundColor(.secondary) }
            }
        }
        Section {
            NavigationLink { HiddenTitlesView(profileID: profileID) } label: {
                HStack { Text(app.t("hiddenTitles")); Spacer(); Text("\(p?.hidden.count ?? 0)").foregroundColor(.secondary) }
            }
            NavigationLink { WatchHistoryView(profileID: profileID) } label: {
                HStack { Text(app.tr("Lịch sử xem", "Watch history")); Spacer(); Text("\(p?.history.count ?? 0)").foregroundColor(.secondary) }
            }
        }
    }

    // MARK: pages

    @ViewBuilder private var accountSection: some View {
        Section {
            LabeledContent(app.t("email"), value: app.email ?? "-")
            LabeledContent("Sync", value: app.backend.isRemote ? "Supabase" : app.t("localOnly"))
            LabeledContent(app.t("profile"), value: "\(app.profiles.count)/\(AppState.maxProfiles)")
        }
        if app.backend.isRemote {
            Section {
                NavigationLink { DevicesView() } label: { Label(app.tr("Thiết bị đã đăng nhập", "Signed-in devices"), systemImage: "laptopcomputer.and.iphone") }
                NavigationLink { ChangePasswordView() } label: { Label(app.tr("Đổi mật khẩu", "Change password"), systemImage: "key.fill") }
            }
        }
        Section { Button(app.t("signOut"), role: .destructive) { Task { await app.signOut() } } }
    }

    @ViewBuilder private func profilePage(_ prof: Profile) -> some View {
        Section {
            VStack(spacing: 10) {
                MascotView(index: prof.avatar, size: 86)
                Button { showAvatars = true } label: {
                    Label(app.t("edit"), systemImage: "pencil").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 7).background(Color.white.opacity(0.14), in: Capsule())
                }.buttonStyle(.plain)
            }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
        }
        .sheet(isPresented: $showAvatars) {
            NavigationStack {
                ScrollView {
                    AvatarGrid(selected: prof.avatar, email: app.email, lang: app.lang) { i in app.edit(profileID) { $0.avatar = i }; showAvatars = false }
                }
                .background(Theme.bg.ignoresSafeArea())
                .navigationTitle(app.t("chooseAvatar")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(app.t("done")) { showAvatars = false } } }
            }
            .presentationDetents([.medium, .large])
        }
        Section {
            Button { pinMode = prof.pin == nil ? .set : .remove } label: {
                Label(prof.pin == nil ? app.t("setPin") : app.t("removePin"), systemImage: prof.pin == nil ? "lock" : "lock.open")
            }
            if prof.pin != nil { Button { pinMode = .set } label: { Label(app.t("changePin"), systemImage: "arrow.triangle.2.circlepath") } }
        } footer: { Text(app.t("pinNote")) }
        Section {
            TextField(app.t("name"), text: bind({ $0.name }, { $0.name = $1 }, fallback: ""))
            Picker(app.t("language"), selection: Binding(get: { prof.language }, set: { c in
                app.changeLanguage(profileID, to: c)
            })) { ForEach(Langs.sorted) { Text($0.name).tag($0.code) } }
                .pickerStyle(.navigationLink)
        }
        Section(app.t("kidProfile")) {
            Toggle(app.t("kidProfile"), isOn: bind({ $0.kid }, { $0.kid = $1 }, fallback: false))
            if prof.kid {
                Picker(app.t("kidAge"), selection: bind({ $0.kidMaxAge }, { $0.kidMaxAge = $1 }, fallback: 12)) {
                    Text(app.t("age7")).tag(7); Text(app.t("age12")).tag(12); Text(app.t("age16")).tag(16)
                }
                    .pickerStyle(.navigationLink)
            }
        }
    }

    private func saveSubOrder() { let l = subOrder; app.edit(profileID) { $0.preferredSubs = l; $0.primarySub = l.first ?? ""; $0.secondarySub = l.count > 1 ? l[1] : nil } }

    @ViewBuilder private func subtitlesSection(_ prof: Profile) -> some View {
        Section(app.t("subPriority")) {
            ForEach(Array(subOrder.enumerated()), id: \.element) { i, c in
                HStack { Text("\(i + 1)").foregroundColor(.secondary).frame(width: 22); Text(Langs.name(c)) }
            }
            .onMove { from, to in subOrder.move(fromOffsets: from, toOffset: to); saveSubOrder() }
            .onDelete { idx in subOrder.remove(atOffsets: idx); saveSubOrder() }
            Menu(app.t("addLanguage")) {
                ForEach(Langs.sorted.filter { l in !subOrder.contains(l.code) }) { l in
                    Button(l.name) { subOrder.append(l.code); saveSubOrder() }
                }
            }
        }
        .onAppear { if subOrder.isEmpty { subOrder = prof.subPriority.filter { $0 != "unknown" } } }
        .environment(\.editMode, .constant(.active))
        Section(app.t("subtitles")) {
            subToggle(app.t("autoSubs"), app.tr("Chọn ngôn ngữ ưu tiên cao nhất có phụ đề.", "Picks the top-priority language that has subtitles."), bind({ $0.autoSubs }, { $0.autoSubs = $1 }, fallback: true))
            subToggle(app.t("preferLoose"), app.tr("Tự chọn phụ đề do addon của luồng cung cấp.", "Use subtitles supplied by the stream's addon."), bind({ $0.preferLooseSubs }, { $0.preferLooseSubs = $1 }, fallback: true))
            subToggle(app.t("onlyPreferredSubs"), app.tr("Danh sách chỉ hiện ngôn ngữ ưu tiên.", "Only list your preferred languages."), bind({ $0.onlyPreferredSubs }, { $0.onlyPreferredSubs = $1 }, fallback: false))
            subToggle(app.tr("Tự đồng bộ", "Auto sync"), app.tr("Khớp thời gian phụ đề rời với phụ đề trong file.", "Match addon subtitle timing to the file's own track."), $subAutoSync)
            subToggle(app.tr("Ẩn mô tả âm thanh (SDH)", "Hide sound descriptions (SDH)"), app.tr("Bỏ [tiếng động], (thở dài) và nhãn người nói.", "Removes [noises], (sighs) and speaker labels."), $subStripSDH)
            subToggle(app.tr("Phụ đề forced", "Forced subtitles"), app.tr("Khi tiếng trùng ngôn ngữ phụ đề: chỉ dùng track forced, không có thì tắt.", "When audio matches the subtitle language: forced track only, else off."), $subForced)
            NavigationLink { Form { Section(footer: Text(app.tr("Giữ nguyên thời gian gốc nếu độ lệch không quá giá trị này.", "Keep the original timing if the shift is no more than this."))) {
                Stepper(value: $subSyncTol, in: 100...1000, step: 100) { HStack { Text(app.tr("Dung sai đồng bộ", "Sync tolerance")); Spacer(); Text("\(subSyncTol) ms").foregroundColor(.secondary) } }
            } }.navigationTitle(app.tr("Nâng cao", "Advanced")) } label: { Text(app.tr("Nâng cao", "Advanced")) }
        }
    }

    private func subToggle(_ title: String, _ desc: String, _ b: Binding<Bool>) -> some View {
        Toggle(isOn: b) { VStack(alignment: .leading, spacing: 2) { Text(title); Text(desc).font(.caption).foregroundColor(.secondary) } }
    }

    @ViewBuilder private var playerExtraSection: some View {
        Section(footer: Text(app.t("audioLangDesc"))) {
            Toggle(app.t("autoNext"), isOn: Binding(get: { UserDefaults.standard.bool(forKey: "autoNext") }, set: { UserDefaults.standard.set($0, forKey: "autoNext") }))
            Toggle(app.t("autoSkipIntro"), isOn: Binding(get: { UserDefaults.standard.bool(forKey: "autoSkipIntro") }, set: { UserDefaults.standard.set($0, forKey: "autoSkipIntro") }))
            Toggle(app.t("downmixStereo"), isOn: Binding(get: { UserDefaults.standard.bool(forKey: "downmixStereo") }, set: { UserDefaults.standard.set($0, forKey: "downmixStereo") }))
            Picker(app.t("audioLang"), selection: Binding(get: { UserDefaults.standard.string(forKey: "audioLang") ?? "original" }, set: { UserDefaults.standard.set($0, forKey: "audioLang") })) {
                Text(app.t("audioOriginal")).tag("original")
                ForEach(Langs.sorted) { Text($0.name).tag($0.code) }
            }
                .pickerStyle(.navigationLink)
        }
    }

    @ViewBuilder private var ratingsSection: some View {
        Section(header: Text(app.t("ratingsShown")), footer: Text(app.t("ratingsFreeDesc"))) {
            ratingToggle("imdb", "IMDb", defaultOn: true)
        }
        Section(header: Text(app.t("ratingsKeyHeader")), footer: Text(app.t("moreRatingsDesc"))) {
            HStack {
                SecureField("MDBList API key", text: $mdbKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if mdbChecking { ProgressView() }
                else if mdbKeyValid { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
                else if !mdbKey.isEmpty { Image(systemName: "xmark.circle.fill").foregroundColor(.red) }
            }
            .onChange(of: mdbKey) { v in
                UserDefaults.standard.set(v, forKey: "mdblistKey")
                mdbCheckTask?.cancel()
                let k = v.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.isEmpty else { mdbChecking = false; return }
                if k == mdbValidKey { return }
                mdbChecking = true
                mdbCheckTask = Task {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    if Task.isCancelled { return }
                    let ok = await ProfileSettingsView.checkMDBKey(k)
                    if Task.isCancelled { return }
                    mdbChecking = false
                    if ok { mdbValidKey = k; UserDefaults.standard.set(k, forKey: "mdblistValidKey") }
                }
            }
            .task {
                let k = mdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.isEmpty, k != mdbValidKey else { return }
                mdbChecking = true
                let ok = await ProfileSettingsView.checkMDBKey(k)
                mdbChecking = false
                if ok { mdbValidKey = k; UserDefaults.standard.set(k, forKey: "mdblistValidKey") }
            }
            Group {
                ratingToggle("tomatoes", "Rotten Tomatoes (critics)")
                ratingToggle("tomatoesaudience", "Rotten Tomatoes (audience)")
                ratingToggle("metacritic", "Metacritic")
                ratingToggle("trakt", "Trakt")
                ratingToggle("letterboxd", "Letterboxd")
                ratingToggle("tmdb", "TMDB")
            }.disabled(!mdbKeyValid).opacity(mdbKeyValid ? 1 : 0.4)
        }
    }

    private var mdbKeyValid: Bool {
        let k = mdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !k.isEmpty && k == mdbValidKey
    }

    static func checkMDBKey(_ key: String) async -> Bool {
        let enc = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        guard let d = try? await Net.data("https://api.mdblist.com/imdb/movie/tt0111161?apikey=\(enc)", timeout: 15, fresh: true),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        return j["error"] == nil && j["ratings"] != nil
    }

    private func ratingToggle(_ key: String, _ title: String, defaultOn: Bool = false) -> some View {
        Toggle(title, isOn: Binding(get: { UserDefaults.standard.object(forKey: "rate_" + key) as? Bool ?? defaultOn },
                                    set: { UserDefaults.standard.set($0, forKey: "rate_" + key) }))
    }

    @ViewBuilder private func streamSection(_ prof: Profile) -> some View {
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
                .pickerStyle(.navigationLink)
            if prof.stream.mode == "regex" {
                TextField(app.t("regexPattern"), text: bind({ $0.stream.regex }, { $0.stream.regex = $1 }, fallback: ""))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Toggle(app.t("fallbackOpt"), isOn: bind({ $0.stream.fallback }, { $0.stream.fallback = $1 }, fallback: true))
            VStack(alignment: .leading) {
                HStack { Text(app.t("selTimeout")); Spacer(); Text("\(Int(prof.stream.timeout))s").foregroundColor(.secondary) }
                Slider(value: bind({ $0.stream.timeout }, { $0.stream.timeout = $1 }, fallback: 3), in: 1...15, step: 1)
            }
            Toggle(isOn: $hideSubStreams) {
                VStack(alignment: .leading) { Text(app.tr("Tự động ẩn file phụ đề trong danh sách luồng", "Hide subtitle files in the stream list")); Text(app.tr("Một số addon trả cả file .srt như một luồng. Bật: ẩn chúng khỏi danh sách (vẫn dùng làm phụ đề). Tắt: hiện tất cả.", "Some addons return .srt files as streams. On: hide them from the list (still used as subtitles). Off: show everything.")).font(.caption).foregroundColor(.secondary) }
            }
            Picker(app.tr("Trình phát", "Player"), selection: $playerChoice) {
                ForEach(ExternalPlayer.all, id: \.id) { Text($0.name).tag($0.id) }
            }
                .pickerStyle(.navigationLink)
            Text(app.tr("Orbo là trình phát tích hợp. Chọn ứng dụng khác thì link http(s) sẽ mở bằng ứng dụng đó (không ghi lịch sử xem, không dùng phụ đề của Orbo). File trên máy luôn dùng Orbo.", "Orbo is the built-in player. Pick another app and http(s) links open there (no watch history, Orbo subtitles not used). Local files always use Orbo.")).font(.caption).foregroundColor(.secondary)
            Toggle(isOn: bind({ $0.stream.onlyDebrid }, { $0.stream.onlyDebrid = $1 }, fallback: false)) {
                VStack(alignment: .leading) { Text(app.tr("Chỉ hiện link debrid", "Only debrid links")); Text(app.tr("Bật: danh sách nguồn chỉ giữ link qua dịch vụ debrid (TorBox, Real-Debrid...). Tắt: hiện mọi nguồn.", "On: the stream list keeps only links that go through a debrid service (TorBox, Real-Debrid…). Off: show every source.")).font(.caption).foregroundColor(.secondary) }
            }
            Picker(app.t("scopeOpt"), selection: bind({ $0.stream.scope }, { $0.stream.scope = $1 }, fallback: "all")) {
                Text(app.t("scopeAll")).tag("all")
                Text(app.t("scopeMovies")).tag("movies")
                Text(app.t("scopeSeries")).tag("series")
            }
                .pickerStyle(.navigationLink)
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
    }

    @ViewBuilder private func addonsSection(_ prof: Profile) -> some View {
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
        if prof.cinesenseToken != nil {
            Section("Cinesense") {
                NavigationLink { SeedsView(profileID: profileID) } label: { Label(app.tr("Phim yêu thích", "Favourite titles"), systemImage: "heart.text.square") }
            }
        }
    }

    @ViewBuilder private func integrationsSection(_ prof: Profile) -> some View {
        Section("Cinesense") {
            if prof.cinesenseToken != nil {
                Label(app.t("cinesenseLinked"), systemImage: "checkmark.seal")
            } else {
                Label(app.t("cinesenseMissing"), systemImage: "exclamationmark.triangle")
                if let n = prof.cinesenseNote, n != "no_account" { Text(n).font(.caption).foregroundColor(.red) }
                Button(app.t("retryLink")) {
                    linkingNow = true
                    Task {
                        if var x = app.profiles.first(where: { $0.id == profileID }) { await app.link(&x); app.update(x) }
                        linkingNow = false
                    }
                }.disabled(app.backend.accessToken == nil || linkingNow)
            }
        }
        Section {
            LabeledContent("Supabase", value: app.backend.isRemote ? app.t("linked") : app.t("localOnly"))
            LabeledContent("TMDB", value: Config.tmdbKey.isEmpty ? app.t("off") : app.t("linked"))
        }
    }

    @ViewBuilder private var notificationsSection: some View {
        Section {
            Toggle(app.t("notifyNew"), isOn: Binding(get: { UserDefaults.standard.object(forKey: "notifEnabled") as? Bool ?? true },
                                                   set: { v in UserDefaults.standard.set(v, forKey: "notifEnabled"); if v { Task { _ = await Notifier.requestAuth(); Notifier.schedule() } } }))
            Toggle(app.t("notifyHot"), isOn: Binding(get: { UserDefaults.standard.bool(forKey: "notifHot") },
                                                   set: { v in UserDefaults.standard.set(v, forKey: "notifHot"); if v { Task { _ = await Notifier.requestAuth(); Notifier.schedule() } } }))
        } footer: { Text(app.t("notifyNote")) }
        Section {
            Button(app.t("scanNow")) {
                notifStatus = app.t("scanning")
                Task {
                    guard await Notifier.requestAuth() else { notifStatus = app.t("notifDenied"); return }
                    if let p = app.current { await Notifier.scan(p) }
                    notifStatus = app.t("scanDone")
                }
            }
            Button(app.t("testNotification")) {
                Task {
                    guard await Notifier.requestAuth() else { notifStatus = app.t("notifDenied"); return }
                    Notifier.post(title: "Orbo", body: app.t("testNotificationBody"), delay: 2)
                    notifStatus = app.t("testSent")
                }
            }
            if !notifStatus.isEmpty { Text(notifStatus).font(.caption).foregroundColor(.secondary) }
        }
    }

    @ViewBuilder private func advancedSection(_ prof: Profile) -> some View {
        Section {
            NavigationLink(app.t("downloads")) { DownloadsView() }
            Toggle(isOn: $askDownloadSubs) {
                VStack(alignment: .leading) { Text(app.tr("Hỏi tải phụ đề khi tải phim", "Ask which subtitles to download")); Text(app.tr("Bật: bấm tải sẽ hiện bảng phụ đề (theo thứ tự và ngôn ngữ trong cài đặt phụ đề) để chọn. Tắt: tự tải 2 ngôn ngữ ưu tiên đầu. Phụ đề đã tải dùng được khi xem offline.", "On: tapping download shows a subtitle picker (languages and order from the subtitle settings). Off: the top two languages are downloaded automatically. Downloaded subtitles work offline.")).font(.caption).foregroundColor(.secondary) }
            }
            Toggle(isOn: $smartDownloads) {
                VStack(alignment: .leading) { Text(app.tr("Tải thông minh", "Smart downloads")); Text(app.tr("Với series đã tải trên máy này: xem xong một tập thì tự tải tập kế khi có Wi-Fi, và tự xoá tập đã xem khi đóng trình phát.", "For series downloaded on this device: after you finish an episode, the next one downloads on Wi-Fi and the watched one is deleted when the player closes.")).font(.caption).foregroundColor(.secondary) }
            }
            Button(app.t("clearCache")) { URLCache.shared.removeAllCachedResponses(); Task { await ResponseCache.shared.clear() }; app.showToast(app.tr("Đã xoá bộ nhớ đệm", "Cache cleared")) }
            Button(app.t("resetHomeRows")) { app.edit(profileID) { $0.homeRows = HomeRow.defaults; $0.rowsCustom = false }; app.syncCatalogRows() }
        }
    }

    private var dangerSection: some View { Section { dangerButton } }

    private var dangerButton: some View {
        Button(app.t("deleteProfile"), role: .destructive) { confirmDelete = true }
            .confirmationDialog(app.t("deleteProfile"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(app.t("delete"), role: .destructive) {
                    let wasCurrent = profileID == app.currentID
                    app.deleteProfile(profileID)
                    if wasCurrent { app.currentID = nil }
                    if standalone { dismiss() }
                }
            } message: { Text(app.t("deleteProfileNote")) }
    }

    @ViewBuilder private var aboutSection: some View {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        Section {
            LabeledContent("Orbo", value: "\(v) (\(b))")
            LabeledContent(app.t("player"), value: "AVPlayer")
            Link("GitHub", destination: URL(string: "https://github.com/tqanh12/orbo")!)
        }
        // CC BY 4.0 attribution for the Vietnamese narration voice (APP_SPEC 6.16)
        Section("Vietnamese voice") {
            Text("Piper voice vi_VN-vais1000 (model trained on the VAIS-1000 corpus, CC BY 4.0), run with sherpa-onnx and Piper. Narration is AI-generated speech.")
                .font(.footnote).foregroundColor(.secondary)
            Link("VAIS-1000 (CC BY 4.0)", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            Text("VieNeu-TTS v3 Turbo by Phạm Nguyễn Ngọc Bảo (Apache-2.0), audio codec MOSS-Audio-Tokenizer-Nano by OpenMOSS, phonemizer sea-g2p (Apache-2.0).")
                .font(.footnote).foregroundColor(.secondary)
            Link("VieNeu-TTS", destination: URL(string: "https://github.com/pnnbao97/VieNeu-TTS")!)
        }
    }

    private struct LinkID: Identifiable { let id: String }

    private func syncKid(_ pr: Profile) {
        guard let t = pr.cinesenseToken else { return }
        Task { await Cinesense.saveMaxAge(token: t, age: pr.kid ? pr.kidMaxAge : nil) }
    }
}

struct LinkServiceView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let service: String
    let token: String
    var profileID: UUID? = nil
    @State private var status = ""
    @State private var url: URL?
    @State private var userCode = ""
    @State private var finished = false

    var body: some View {
        VStack(spacing: 16) {
            Text(service.capitalized).font(.title2.bold())
            if !userCode.isEmpty { Text(userCode).font(.system(size: 34, weight: .bold, design: .monospaced)) }
            if let u = url { Link(destination: u) { Text(String(format: app.t("openService"), service.capitalized)).bold().padding().background(Theme.accent).foregroundColor(Theme.onAccent).cornerRadius(10) } }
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
                    if let n = await retrying({ try await Cinesense.traktCheck(token: token) }) { done(n); return }
                }
            } else {
                let pin = try await Cinesense.simklStart(token: token)
                userCode = pin.userCode; url = pin.url
                status = app.t("waiting")
                for _ in 0..<300 {
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                    if let n = await retrying({ try await Cinesense.simklCheck(token: token, pin: pin) }) { done(n); return }
                }
            }
        } catch is CancellationError {
        } catch { status = error.localizedDescription; finished = true }
    }

    /// Network errors (e.g. the connection dropped while the app was in the background) are retried, not fatal.
    private func retrying(_ f: () async throws -> Int?) async -> Int? {
        for i in 0..<4 {
            if let r = try? await f() { return r }
            if Task.isCancelled { return nil }
            try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 * (i + 1)))
        }
        return nil
    }

    private func done(_ n: Int) {
        if let id = profileID { app.edit(id) { if !$0.linkedServices.contains(service) { $0.linkedServices.append(service) } } }
        finished = true; status = "\(app.t("linked")) · \(n)" }
}

struct HomeRowsView: View {
    @EnvironmentObject var app: AppState
    let profileID: UUID

    private var prof: Profile? { app.profiles.first { $0.id == profileID } }
    private var rows: [HomeRow] { prof?.homeRows ?? [] }

    private func syncFlags() {
        guard let p = prof, let t = p.cinesenseToken else { return }
        Task { await Cinesense.saveFlags(token: t, releasedOnly: p.onlyReleased, streamableOnly: false) }
    }

    private func label(_ r: HomeRow) -> String {
        switch r.key {
        case "continue": return app.t("history")
        case "topMovies": return app.t("top10MoviesToday")
        case "topSeries": return app.t("top10SeriesToday")
        case "netflixMovies": return app.t("top10Movies") + " (Netflix)"
        case "netflixSeries": return app.t("top10Series") + " (Netflix)"
        default:
            if r.key.hasPrefix("cat:"), let c = app.catalogRows.first(where: { $0.key == r.key }) {
                return app.catalogLabel(c.addon, c.cat, suffix: prof?.showTypeSuffix ?? false) + "  ·  " + c.addon.name
            }
            if let id = Int(r.key.dropFirst(5)), let p = Tmdb.providers.first(where: { $0.id == id }) { return String(format: app.t("topOn"), p.name) }
            return r.key
        }
    }

    var body: some View {
        List {
            Section { ForEach(rows) { r in
                HStack {
                    Toggle(isOn: Binding(get: { r.on }, set: { v in
                        app.edit(profileID) { p in if let i = p.homeRows.firstIndex(where: { $0.key == r.key }) { p.homeRows[i].on = v; p.rowsCustom = true } }
                    })) {
                        Text(label(r))
                        if r.on, profileID == app.currentID, app.rowIsEmpty(r.key) {
                            Text(app.tr("Đang trống nên chưa hiện ở trang chủ", "Empty for now, so not on Home")).font(.caption).foregroundColor(.gray)
                        }
                    }
                    if r.key.hasPrefix("cat:") || r.key == "topMovies" || r.key == "topSeries" {
                        let hero = prof?.heroKeys.contains(r.key) ?? false
                        Button {
                            app.edit(profileID) { p in if let i = p.heroKeys.firstIndex(of: r.key) { p.heroKeys.remove(at: i) } else { p.heroKeys.append(r.key) } }
                        } label: { Image(systemName: hero ? "star.fill" : "star").foregroundColor(hero ? .yellow : .gray) }.buttonStyle(.plain)
                    }
                }
            }
            .onMove { from, to in app.edit(profileID) { $0.homeRows.move(fromOffsets: from, toOffset: to); $0.rowsCustom = true } }
            } header: { Text(app.t("catalogsHeader")) } footer: { Text(app.t("heroNote")) }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(app.t("catalogs"))
        .task { app.syncCatalogRows() }
    }
}

/// Addons: description, on/off, config (gear), reorder (also Cinesense, so own metadata can win).
struct AddonsView: View {
    @EnvironmentObject var app: AppState
    let profileID: UUID
    @State private var url = ""
    @State private var error: String?
    @State private var showSeeds = false
    @State private var delAddon: Addon?

    private var prof: Profile? { app.profiles.first { $0.id == profileID } }

    private func configURL(_ a: Addon) -> URL? {
        URL(string: a.base + "/configure")
    }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField(app.t("addAddon"), text: $url).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(app.t("add")) {
                        Task {
                            do {
                                let a = try await AddonClient.loadAddon(url: url)
                                app.edit(profileID) { x in x.addons.removeAll { $0.base == a.base }; x.addons.append(a) }
                                url = ""; error = nil
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(url.isEmpty)
                }
                if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            }
            Section(footer: Text(app.t("addonOrderNote"))) {
                ForEach(prof?.addons ?? []) { a in
                    HStack(alignment: .top, spacing: 12) {
                        AddonLogo(addon: a)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.name).font(.headline).lineLimit(2)
                            let desc = (a.about?.isEmpty == false ? a.about! : a.provides.joined(separator: ", "))
                            Text(desc).font(.caption).foregroundColor(Theme.text.opacity(0.7)).lineLimit(4)
                            Text(a.provides.joined(separator: " · ")).font(.system(size: 10)).foregroundColor(Theme.text.opacity(0.4))
                        }
                        Spacer(minLength: 4)
                        VStack(spacing: 12) {
                            Toggle("", isOn: Binding(get: { a.disabled != true }, set: { on in
                                app.edit(profileID) { p in if let i = p.addons.firstIndex(where: { $0.id == a.id }) { p.addons[i].disabled = on ? nil : true } }
                            })).labelsHidden()
                            if a.base.hasPrefix(Cinesense.base) {
                                if prof?.cinesenseToken != nil { Button { showSeeds = true } label: { Image(systemName: "gearshape.fill").foregroundColor(Theme.light) }.buttonStyle(.plain) }
                            } else if let u = configURL(a) { Link(destination: u) { Image(systemName: "gearshape.fill").foregroundColor(Theme.light) } }
                            // uninstall (Cane 18/12): visible trash button, since swipe-to-delete is off while the list is in edit mode; built-ins (Cinesense, OpenSubtitles) stay
                            if !(a.builtin || a.base.hasPrefix(Cinesense.base) || a.base == Addon.openSubtitles.base) { Button { delAddon = a } label: { Image(systemName: "trash").foregroundColor(.red.opacity(0.85)) }.buttonStyle(.plain) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onMove { from, to in app.edit(profileID) { $0.addons.move(fromOffsets: from, toOffset: to) } }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(app.t("addons"))
        .sheet(isPresented: $showSeeds) { NavigationStack { SeedsView(profileID: profileID) } }
        .confirmationDialog(delAddon?.name ?? "", isPresented: Binding(get: { delAddon != nil }, set: { if !$0 { delAddon = nil } }), titleVisibility: .visible) {
            Button(app.t("delete"), role: .destructive) {
                if let d = delAddon { app.edit(profileID) { x in x.addons.removeAll { $0.base == d.base } } }
                delAddon = nil
            }
            Button(app.t("cancel"), role: .cancel) { delAddon = nil }
        } message: { Text(app.tr("Gỡ addon này khỏi profile?", "Remove this addon from the profile?")) }
    }
}

struct PinSetSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    enum Mode { case set, remove }
    let profileID: UUID
    let mode: Mode
    @State private var first: String?
    @State private var verified = false

    private var current: String? { app.profiles.first { $0.id == profileID }?.pin }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if let cur = current, !verified {
                PinPad(title: app.t("enterPin"), onDone: { c in if c == cur { verified = true; if mode == .remove { app.edit(profileID) { $0.pin = nil }; dismiss() }; return true }; return false }, onCancel: { dismiss() })
            } else if mode == .set {
                if let f = first {
                    PinPad(title: app.t("confirmPin"), onDone: { c in
                        if c == f { app.edit(profileID) { $0.pin = c }; dismiss(); return true }
                        return false
                    }, onCancel: { dismiss() }).id("b")
                } else {
                    PinPad(title: app.t("newPin"), onDone: { c in first = c; return true }, onCancel: { dismiss() }).id("a")
                }
            }
        }
    }
}

/// Which addon catalogs are used for search, and in which order (higher = preferred when results duplicate).
struct SearchRowsView: View {
    @EnvironmentObject var app: AppState
    let profileID: UUID
    var body: some View {
        let cats = app.searchCats
        List {
            Section { ForEach(cats, id: \.key) { c in
                Toggle(isOn: Binding(get: { app.searchEnabled(c.key) }, set: { v in save(cats, toggle: c.key, v) })) {
                    VStack(alignment: .leading) {
                        Text(app.catalogLabel(c.addon, c.cat, suffix: true)); Text(c.addon.name).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .onMove { from, to in
                var keys = cats.map { $0.key }; keys.move(fromOffsets: from, toOffset: to)
                app.edit(profileID) { p in p.searchRows = keys.map { k in HomeRow(key: k, on: p.searchRows.first { $0.key == k }?.on ?? true) } }
            }
            } footer: { Text(app.t("searchSourcesNote")) }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(app.t("searchSources"))
    }
    private func save(_ cats: [(key: String, addon: Addon, cat: CatalogDef)], toggle key: String, _ v: Bool) {
        app.edit(profileID) { p in p.searchRows = cats.map { c in HomeRow(key: c.key, on: c.key == key ? v : (p.searchRows.first { $0.key == c.key }?.on ?? true)) } }
    }
}


/// Tracking cards: Trakt / Simkl / MDBList. Linking happens here (not on the Cinesense server): the history is sent to
/// Cinesense once, then Orbo pushes watched titles and ratings to the linked services.
struct TrackingView: View {
    @EnvironmentObject var app: AppState
    let profileID: UUID
    @State private var busy: String?
    @State private var message: [String: String] = [:]
    @State private var simklFor: String?
    @State private var mdbFor: String?
    @State private var tick = 0
    private struct SheetID: Identifiable { let id: String }
    private var prof: Profile? { app.profiles.first { $0.id == profileID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if prof?.cinesenseToken == nil { Text(app.t("cinesenseMissing")).foregroundColor(.secondary) }
                // official logos (Cane 18/12): service mark + name, WeTrakr its own wordmark; card colours follow each brand
                card("trakt", colors: [Color(red: 0.55, green: 0.17, blue: 0.6), Color(red: 0.93, green: 0.12, blue: 0.2)])
                card("simkl", colors: [Color(white: 0.12), Color(white: 0.18)])
                card("wetrakr", colors: [Color(red: 0.27, green: 0.2, blue: 0.9), Color(red: 0.4, green: 0.4, blue: 1.0)])
                card("mdblist", colors: [Color(red: 0.1, green: 0.3, blue: 0.55), Color(red: 0.16, green: 0.45, blue: 0.75)])
            }.padding()
        }
        .id(tick)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(app.t("tracking"))
        .sheet(item: Binding(get: { simklFor.map { SheetID(id: $0) } }, set: { if $0 == nil { simklFor = nil } })) { _ in
            NavigationStack { if let p = prof, let svc = simklFor { SimklLinkView(profile: p, service: svc) { Task { await finish(svc) } } } }
        }
        .sheet(item: Binding(get: { mdbFor.map { SheetID(id: $0) } }, set: { if $0 == nil { mdbFor = nil } })) { _ in
            NavigationStack { if let p = prof { MDBLinkView(profile: p) { Task { await finish("mdblist") } } } }
        }
    }

    /// After linking: send the history to Cinesense once.
    private func finish(_ svc: String) async {
        guard let p = prof else { return }
        tick += 1; busy = svc; message[svc] = nil
        do {
            let n = try await Trackers.importOnce(svc, p)
            message[svc] = p.cinesenseToken == nil ? nil : String(format: app.tr("Đã gửi %@ mục cho Cinesense", "Sent %@ titles to Cinesense"), "\(n)")
        } catch { message[svc] = error.localizedDescription }
        busy = nil; tick += 1
        if p.id == app.current?.id { await app.pullTrackers(force: true) }   // paused/recent titles from other apps -> Continue watching
    }

    private func connect(_ svc: String) {
        guard let p = prof else { return }
        switch svc {
        case "trakt":
            busy = svc; message[svc] = nil
            Task {
                do { try await Trackers.connectTrakt(p); await finish(svc) }
                catch { if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin { message[svc] = error.localizedDescription }; busy = nil; tick += 1 }
            }
        case "simkl", "wetrakr": simklFor = svc   // both are device-code logins (same sheet)
        default: mdbFor = svc
        }
    }

    @ViewBuilder private func logo(_ svc: String) -> some View {
        if svc == "wetrakr" { Image("trackerWetrakr").resizable().scaledToFit().frame(height: 36) }
        else {
            HStack(spacing: 12) {
                Image("tracker" + svc.capitalized).resizable().scaledToFit().frame(width: 40, height: 40)
                Text(["trakt": "Trakt", "simkl": "Simkl", "mdblist": "MDBList"][svc] ?? svc).font(.system(size: 28, weight: .bold)).foregroundColor(.white)
            }
        }
    }

    private func card(_ svc: String, colors: [Color]) -> some View {
        let on = Trackers.isLinked(svc, profileID)
        let reauth = Trackers.needsReauth(svc, profileID)
        return VStack(alignment: .leading, spacing: 10) {
            logo(svc).padding(.bottom, 2)
            Text(on ? (reauth ? app.t("needsReauth") : (Trackers.username(svc, profileID).map { app.t("connectedAs") + " " + $0 } ?? app.t("connected"))) : app.t("notConnected"))
                .font(.subheadline).foregroundColor(.white.opacity(0.9))
            Text(app.t(svc + "Desc")).font(.footnote).foregroundColor(.white.opacity(0.8))
            if let m = message[svc] { Text(m).font(.footnote.weight(.semibold)).foregroundColor(.white) }
            if busy == svc {
                HStack { ProgressView().tint(.black); Text(app.tr("Đang xử lý…", "Working…")) }
                    .font(.body.weight(.semibold)).foregroundColor(.black).frame(maxWidth: .infinity).padding(.vertical, 13).background(Color.white, in: Capsule())
            } else if on && !reauth {
                Button {
                    Trackers.disconnect(svc, profileID); message[svc] = nil; tick += 1
                } label: {
                    Text(app.t("disconnect")).font(.body.weight(.semibold)).foregroundColor(.black).frame(maxWidth: .infinity).padding(.vertical, 13).background(Color.white, in: Capsule())
                }
            } else {
                Button { connect(svc) } label: {
                    Text(on ? app.t("relink") : app.t("connect")).font(.body.weight(.semibold)).foregroundColor(.black).frame(maxWidth: .infinity).padding(.vertical, 13).background(Color.white, in: Capsule())
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
    }
}

/// Device-code login (Simkl, WeTrakr): shows the code + a button to the service's page, polls until approved.
struct SimklLinkView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let profile: Profile
    var service = "simkl"
    let onLinked: () -> Void
    private var title: String { service == "wetrakr" ? "WeTrakr" : "Simkl" }
    @State private var pin: Trackers.SimklPin?
    @State private var status = ""
    var body: some View {
        VStack(spacing: 16) {
            Text(title).font(.title2.bold())
            if let pin {
                Text(pin.userCode).font(.system(size: 34, weight: .bold, design: .monospaced))
                Link(destination: pin.url) { Text(String(format: app.t("openService"), title)).bold().padding().background(Theme.accent).foregroundColor(Theme.onAccent).cornerRadius(10) }
            } else { ProgressView() }
            Text(status).font(.footnote).multilineTextAlignment(.center)
        }
        .padding()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("done")) { dismiss() } } }
        .task {
            do {
                let p = try await (service == "wetrakr" ? Trackers.wetrakrStart(profile) : Trackers.simklStart(profile))
                pin = p; status = app.t("waiting")
                for _ in 0..<150 {
                    try await Task.sleep(nanoseconds: UInt64(max(3, p.interval)) * 1_000_000_000)
                    let ok = try await (service == "wetrakr" ? Trackers.wetrakrCheck(profile, p) : Trackers.simklCheck(profile, p))
                    if ok { dismiss(); onLinked(); return }
                }
            } catch is CancellationError {
            } catch { status = error.localizedDescription }
        }
    }
}

struct MDBLinkView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let profile: Profile
    let onLinked: () -> Void
    @State private var key = UserDefaults.standard.string(forKey: "mdblistKey") ?? ""
    @State private var status = ""
    @State private var working = false
    var body: some View {
        Form {
            Section(footer: Text(app.tr("Lấy API key ở mdblist.com, mục Preferences.", "Get your API key at mdblist.com under Preferences."))) {
                SecureField("MDBList API key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    working = true; status = ""
                    Task {
                        do { try await Trackers.connectMDB(profile, key: key); dismiss(); onLinked() }
                        catch { status = error.localizedDescription }
                        working = false
                    }
                } label: { HStack { if working { ProgressView() }; Text(app.t("connect")) } }.disabled(key.isEmpty || working)
                if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.red) }
            }
        }
        .navigationTitle("MDBList")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(app.t("done")) { dismiss() } } }
    }
}

/// The only Cinesense setting left: up to 20 favourite titles that seed the recommendations.
struct SeedsView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let profileID: UUID
    @State private var seeds: [Cinesense.Seed] = []
    @State private var loaded: [Cinesense.Seed] = []
    @State private var q = ""
    @State private var results: [Meta] = []
    @State private var ready = false
    private var prof: Profile? { app.profiles.first { $0.id == profileID } }

    var body: some View {
        List {
            Section(header: Text(app.tr("Phim bạn yêu thích (\(seeds.count)/20)", "Your favourite titles (\(seeds.count)/20)")),
                    footer: Text(app.tr("Cinesense dựa vào các phim này để gợi ý. Tối đa 20.", "Cinesense uses these to tailor recommendations. Up to 20."))) {
                ForEach(seeds) { s in
                    HStack { Text(s.name); Spacer(); Image(systemName: s.type == "series" ? "tv" : "film").foregroundColor(.secondary) }
                }.onDelete { seeds.remove(atOffsets: $0) }
            }
            if !results.isEmpty {
                Section(app.t("search")) {
                    ForEach(results) { m in
                        let on = seeds.contains { $0.id == m.imdbID }
                        Button { toggle(m) } label: {
                            HStack {
                                Text(m.name + (m.yearText.map { " (\($0))" } ?? "")).foregroundColor(Theme.text)
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle").foregroundColor(on ? Theme.light : .secondary)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always))
        .onSubmit(of: .search) { Task { results = await Tmdb.search(q, lang: prof?.language ?? "en") } }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .navigationTitle(app.tr("Phim yêu thích", "Favourite titles"))
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(app.t("done")) { save(); dismiss() } } }
        .task {
            guard !ready, let p = prof, let t = p.cinesenseToken, let a = p.appKey else { return }
            if let s = await Cinesense.seeds(token: t, appKey: a) { seeds = s; loaded = s }
            ready = true
        }
        .onDisappear { save() }
    }

    private func toggle(_ m: Meta) {
        Haptic.select()
        if let i = seeds.firstIndex(where: { $0.id == m.imdbID }) { seeds.remove(at: i); return }
        guard seeds.count < 20 else { Haptic.tap(); return }
        seeds.append(Cinesense.Seed(id: m.imdbID, type: m.type == "series" ? "series" : "movie", name: m.name))
    }

    /// One request when the screen closes, and only if the list changed (the server re-tunes the recommendations on every change).
    private func save() {
        guard ready, seeds != loaded, let p = prof, let t = p.cinesenseToken, let a = p.appKey else { return }
        let items = seeds; loaded = items
        Task { _ = await Cinesense.putSeeds(token: t, appKey: a, items: items) }
    }
}


struct AddonLogo: View {
    let addon: Addon
    var body: some View {
        Group {
            if let l = addon.logo, let u = URL(string: l) {
                AsyncImage(url: u) { ph in
                    if let i = ph.image { i.resizable().scaledToFit().padding(6) } else { fallback }
                }
            } else { fallback }
        }
        .frame(width: 54, height: 54)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
    private var fallback: some View {
        Text(String(addon.name.prefix(1)).uppercased()).font(.title2.bold()).foregroundColor(Theme.light)
    }
}


/// Everything played on this profile (newest first). Swipe a row to take it off the list (and out of Continue Watching).
struct WatchHistoryView: View {
    @EnvironmentObject var app: AppState
    let profileID: UUID
    private var items: [HistItem] { app.profiles.first { $0.id == profileID }?.history ?? [] }

    private func subtitle(_ h: HistItem) -> String {
        var parts: [String] = []
        if h.type == "series" {
            let p = h.videoID.split(separator: ":")
            if p.count >= 3 { parts.append("S\(p[p.count - 2]) E\(p[p.count - 1])") }
        }
        parts.append(h.completed ? app.tr("Đã xem xong", "Watched") : "\(Int(h.progress * 100))%")
        parts.append(Date(timeIntervalSince1970: h.watchedAt / 1000).formatted(date: .abbreviated, time: .shortened))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        List {
            if items.isEmpty { Text(app.tr("Chưa có lịch sử xem.", "No watch history yet.")).foregroundColor(.secondary) }
            ForEach(items, id: \.videoID) { h in
                HStack(spacing: 12) {
                    CachedImage(url: h.poster, maxPixel: 180) { Theme.surface }
                        .frame(width: 40, height: 60).clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(h.name.isEmpty ? h.imdb : h.name).lineLimit(2)
                        Text(subtitle(h)).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .swipeActions { Button(role: .destructive) { app.edit(profileID) { p in p.history.removeAll { $0.videoID == h.videoID }; p.histDel = HistSync.mergeDel(p.histDel, [h.videoID: Date().timeIntervalSince1970 * 1000]) } } label: { Label(app.t("delete"), systemImage: "trash") } }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .navigationTitle(app.tr("Lịch sử xem", "Watch history"))
    }
}

struct HiddenTitlesView: View {
    @EnvironmentObject var app: AppState
    let profileID: UUID
    private var items: [Saved] { app.profiles.first { $0.id == profileID }?.hidden ?? [] }
    var body: some View {
        List {
            if items.isEmpty { Text(app.t("noHidden")).foregroundColor(.secondary) }
            ForEach(items) { s in
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: s.poster ?? "")) { $0.resizable().scaledToFill() } placeholder: { Theme.surface }
                        .frame(width: 40, height: 60).clipShape(RoundedRectangle(cornerRadius: 6))
                    Text(s.name).lineLimit(2)
                    Spacer()
                    Button(app.t("unhide")) { app.unhide(s.id) }.buttonStyle(.bordered)
                }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .navigationTitle(app.t("hiddenTitles"))
    }
}
