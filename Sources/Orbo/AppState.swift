import SwiftUI

@MainActor
final class AppState: ObservableObject {
    @Published var email: String?
    @Published var profiles: [Profile] = [] { didSet { Debrid.onlyDebrid = current?.stream.onlyDebrid ?? false } }
    @Published var currentID: UUID? { didSet { if oldValue != currentID { CatalogMemo.reset() }; Debrid.onlyDebrid = current?.stream.onlyDebrid ?? false } }
    /// iPad: the title shown in the centred detail sheet (nil = closed).
    @Published var padDetail: Meta?
    /// Where the tapped poster was (screen coordinates), so the iPad detail panel can fly out of it and shrink back into it.
    var padDetailFrom: CGRect = .zero
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
    /// Poster scale as drawn: on iPad every size is one step larger (so M is the bigger size).
    var posterScale: Double { (current?.posterScale ?? 1.2) + (Self.isPad ? 0.2 : 0) }
    @Published var recoveryToken: String?
    @Published var lastLang: String { didSet { UserDefaults.standard.set(lastLang, forKey: "lastLang") } }
    @Published var booting = true
    @Published var reloadTick = 0
    /// The open player, presented by the root view: a page or row that rebuilds (history sync on return, Continue Watching
    /// reordering) can never tear the player down and make it open the stream again (APP_SPEC 6.12).
    @Published var playing: PlayRequest?
    @Published var extPrompt: ExtPrompt?   // asked after handing a stream to an external player
    /// Bumped once a language switch has saved the new language and dropped every cache: Home reloads its hero from scratch.
    @Published var langTick = 0
    @Published var toast: String?
    private var toastTask: Task<Void, Never>?
    func showToast(_ s: String) {
        toast = s; Haptic.success()
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(nanoseconds: 2_200_000_000); if !Task.isCancelled { toast = nil } }
    }
    @Published var switchingLanguage = false
    /// App colour preset (per device). Publishing it re-renders every view that reads Theme.*.
    @Published var langError: String?
    @Published var pendingDownload: String?

    let backend: Backend = Config.supabaseURL.isEmpty ? LocalBackend() : SupabaseBackend()
    private let d = UserDefaults.standard

    init() {
        Keychain.set(nil, "adminSecret")
        UserDefaults.standard.removeObject(forKey: "adminSecret")
        lastLang = UserDefaults.standard.string(forKey: "lastLang") ?? Langs.deviceDefault()
        if let data = d.data(forKey: "profiles"), let p = try? JSONDecoder().decode([Profile].self, from: data) { profiles = p.byCreation() }
        Trackers.onChange = { [weak self] pid, svc, secret in
            self?.edit(pid) { $0.setTracker(svc, secret) }
            if svc == "mdblist", let c = self?.current, c.id == pid { SettingsSync.apply(c.prefs); SettingsSync.applyRatingsKey(c) }   // the ratings badge uses the same key
        }
        // a synced setting changed on this device (any screen writes UserDefaults): copy it into the current profile (APP_SPEC 9.11)
        prefsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.captureSettings() }
        }
    }
    private var prefsObserver: NSObjectProtocol?
    func captureSettings() {
        guard let p = current, let merged = SettingsSync.captured(p.prefs) else { return }
        edit(p.id) { $0.prefs = merged }
    }

    var lang: String { current?.language ?? lastLang }
    func t(_ key: String) -> String { Strings.t(key, lang) }
    var current: Profile? { profiles.first { $0.id == currentID } }
    var addons: [Addon] { (current?.addons ?? [Addon.openSubtitles]).filter { $0.disabled != true } + [Addon.cinemeta] }

    // MARK: session
    @Published var remote: RemoteConfig? = RemoteConfig.saved
    @Published var showNotice: RemoteConfig.Notice?
    func refreshRemote() async {
        guard let c = await RemoteConfig.fetch() else { return }
        remote = c
        if let n = c.notice, let id = n.id, !id.isEmpty, (n.title ?? "").count + (n.body ?? "").count > 0,
           d.string(forKey: "seenNotice") != id || n.force == true { showNotice = n }
    }
    func boot() async {
        Task { await refreshRemote() }
        if let e = await backend.restore() { email = e; await pull() }
        booting = false
    }
    func signIn(email e: String, password: String) async throws {
        email = try await backend.signIn(email: e, password: password)
        await pull()
    }
    /// true = signed in, false = email confirmation required.
    func signUp(email e: String, password: String) async throws -> Bool {
        if let got = try await backend.signUp(email: e, password: password) { email = got; await pull(); return true }
        return false
    }
    func resetPassword(email e: String) async throws { try await backend.resetPassword(email: e) }
    func updatePassword(_ pw: String) async throws {
        guard let t = recoveryToken else { return }
        try await backend.updatePassword(access: t, newPassword: pw)
        if let e = await backend.adopt(access: t, refresh: nil) { email = e; await pull() }
        recoveryToken = nil
    }
    /// orbo://auth#access_token=...&refresh_token=...&type=recovery|signup
    func handleAuthURL(_ url: URL) {
        guard url.scheme == "orbo", let frag = url.fragment else { return }
        var p: [String: String] = [:]
        for kv in frag.split(separator: "&") {
            let parts = kv.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { p[parts[0]] = parts[1].removingPercentEncoding ?? parts[1] }
        }
        guard let a = p["access_token"] else { return }
        if p["type"] == "recovery" { recoveryToken = a; return }
        Task { if let e = await backend.adopt(access: a, refresh: p["refresh_token"]) { email = e; await pull() } }
    }
    func authMessage(_ error: Error) -> String {
        switch error as? AuthFailure {
        case .invalidCredentials: return t("errInvalid")
        case .notConfirmed: return t("errNotConfirmed")
        case .exists: return t("errExists")
        case .weakPassword: return t("errWeak")
        case .rateLimited: return t("errRate")
        case .network: return t("errNetwork")
        case .unavailable: return t("errUnavailable")
        case .other(let m): return t("errGeneric") + " (" + m + ")"
        case nil: return t("errGeneric")
        }
    }
    func signOut() async {
        await backend.signOut()
        email = nil; currentID = nil
    }
    /// Pull-to-refresh in the library: fetch the account's profiles again (skipped while local edits are still waiting to upload).

    /// Coming back to the app: fetch the account's profiles again so changes made on another device (add-on order, settings…)
    /// show here without a restart. One Supabase read (not Cinesense), at most every 30 s, skipped while local edits wait to upload.
    func refreshOnForeground() async {
        guard email != nil, backend.isRemote, saveTasks.isEmpty, savesInFlight == 0, Date().timeIntervalSince(lastPull) > 30 else { return }
        let before = current
        await pull(ifIdle: true)
        if let b = before, let now = current, b.addons != now.addons || b.homeRows != now.homeRows || b.heroKeys != now.heroKeys || b.searchRows != now.searchRows {
            syncCatalogRows(); reloadTick += 1
        }
    }
    private var lastPull = Date.distantPast

    /// The open profile's language was changed on another device: switch this one live (texts, Cinesense language, every language-dependent cache).
    private func applyAccountLanguage(_ code: String) {
        guard let id = currentID else { return }
        lastLang = code; AddonClient.cineLang = code
        d.set(code, forKey: "dataLang.\(id.uuidString)")
        Task {
            await ResponseCache.shared.clear()
            URLCache.shared.removeAllCachedResponses()
            ProfileBackdrop.resetForLanguage()
            await refreshAddons(); syncCatalogRows()
            reloadTick += 1; langTick += 1
        }
    }

    private func pull(ifIdle: Bool = false) async {
        guard backend.isRemote, let loaded = try? await backend.loadProfiles() else { return }
        if ifIdle && (!saveTasks.isEmpty || savesInFlight > 0) { return }   // edited while the read was on the wire: keep the edit
        lastPull = Date()
        let old = profiles
        var remote = loaded.byCreation()
        // watch history is merged, not replaced (APP_SPEC 9.12): what only this device has goes back up to the account
        var push: [UUID] = []
        for i in remote.indices {
            guard let mine = old.first(where: { $0.id == remote[i].id }) else { continue }
            let del = HistSync.mergeDel(mine.histDel, remote[i].histDel)
            let h = HistSync.merge(local: mine.history, remote: remote[i].history, deleted: del)
            if h != remote[i].history || del != remote[i].histDel { remote[i].history = h; remote[i].histDel = del; push.append(remote[i].id) }
        }
        // the language belongs to the PROFILE and comes from the account (Cane 21/12): changed on another device → follow it here
        let langChanged = currentID.flatMap { id in old.first(where: { $0.id == id })?.language != remote.first(where: { $0.id == id })?.language && old.contains(where: { $0.id == id }) } ?? false
        profiles = remote
        if langChanged, let c = current { applyAccountLanguage(c.language) }
        if let c = current { SettingsSync.apply(c.prefs); SettingsSync.applyRatingsKey(c) }
        persistLocal()
        for id in push { scheduleSave(id) }
        // older profiles get their creation time written once, so every device and platform agrees on the order
        for p in remote where p.createdAt == 0 { edit(p.id) { $0.createdAt = $0.createdKey } }
        syncTrackerSecrets()
        applyDebridKeys()
        if let id = d.string(forKey: "lastProfileID"), let p = remote.first(where: { $0.id.uuidString == id }) { lastLang = p.language }
        Task { await Devices.hello(backend) }
    }

    /// Trakt / Simkl / MDBList logins travel with the account: install the ones other devices made, upload the ones only this device has.
    func syncTrackerSecrets() {
        for p in profiles {
            for svc in Trackers.services {
                if let x = p.trackerSecrets[svc] {
                    if svc == "mdblist", p.id == currentID, Trackers.token(svc, p.id) != x.token { d.set(x.token, forKey: "mdblistKey") }
                    Trackers.adopt(svc, p.id, x); if !p.linkedServices.contains(svc) { edit(p.id) { $0.linkedServices.append(svc) } }
                } else if let x = Trackers.local(svc, p.id) {
                    if d.string(forKey: Trackers.synced(svc, p.id)) == x.token {   // was in step before, now gone from the account: removed elsewhere
                        Trackers.disconnect(svc, p.id, quiet: true)
                        if p.linkedServices.contains(svc) { edit(p.id) { $0.linkedServices.removeAll { $0 == svc } } }
                    } else { d.set(x.token, forKey: Trackers.synced(svc, p.id)); edit(p.id) { $0.trackerSecrets[svc] = x } }
                }
            }
        }
    }

    private static let debridSlots = Debrid.services.map { ($0.id, $0.slot) }
    /// Debrid keys belong to the PROFILE (Cane 15/12): saved in the profile (so they follow the account to every device) and loaded into the
    /// Keychain slot the player reads whenever that profile is the current one.
    func shareDebridKey(_ svc: String, _ key: String) {
        guard let id = currentID else { return }
        edit(id) { if key.isEmpty { $0.debridKeys.removeValue(forKey: svc) } else { $0.debridKeys[svc] = key } }
    }
    func applyDebridKeys() {
        guard let id = currentID, profiles.contains(where: { $0.id == id }) else { return }
        if !d.bool(forKey: "debridMigrated") {   // one time: the old device-wide keys go to the first profile used afterwards
            d.set(true, forKey: "debridMigrated")
            for (svc, slot) in Self.debridSlots {
                if let k = Keychain.get(slot), !k.isEmpty, profiles.first(where: { $0.id == id })?.debridKeys[svc] == nil { edit(id) { $0.debridKeys[svc] = k } }
            }
        }
        let keys = profiles.first(where: { $0.id == id })?.debridKeys ?? [:]
        var changed = false
        for (svc, slot) in Self.debridSlots {
            let k = keys[svc] ?? ""
            if (Keychain.get(slot) ?? "") != k { Keychain.set(k.isEmpty ? nil : k, slot); changed = true }
        }
        if changed { Task { await StreamMemo.shared.clear() } }
    }

    // MARK: profiles
    private func persistLocal() {
        if let data = try? JSONEncoder().encode(profiles) { d.set(data, forKey: "profiles") }
    }
    func update(_ p: Profile) {
        if let i = profiles.firstIndex(where: { $0.id == p.id }) { profiles[i] = p } else { profiles.append(p) }
        persistLocal()
        scheduleSave(p.id)
    }

    /// Account sync is batched: many quick edits (toggles, progress, ratings) become one Supabase write a few seconds later.
    private var saveTasks: [UUID: Task<Void, Never>] = [:]
    private func scheduleSave(_ id: UUID) {
        saveTasks[id]?.cancel()
        saveTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.flushSave(id)
        }
    }
    private func flushSave(_ id: UUID) async {
        saveTasks[id] = nil
        guard let p = profiles.first(where: { $0.id == id }) else { return }
        savesInFlight += 1; defer { savesInFlight -= 1 }
        try? await backend.save(p)
    }
    /// Uploads still on the wire: a pull now would bring back the old copy and undo the edit.
    private var savesInFlight = 0
    /// Called when the app goes to the background so nothing waits in the debounce queue.
    func flushSaves() async {
        for id in Array(saveTasks.keys) { saveTasks[id]?.cancel(); await flushSave(id) }
    }
    func mutateCurrent(_ f: (inout Profile) -> Void) {
        guard var p = current else { return }
        f(&p)
        update(p)
    }
    func select(_ id: UUID) {
        currentID = id
        let before = d.string(forKey: "lastProfileID")
        d.set(id.uuidString, forKey: "lastProfileID")
        settleRatingsKey()
        if let before, before != id.uuidString, let p = current { SettingsSync.clearOthers(p.prefs) }
        applyDebridKeys()
        // the profile's settings first, then anything set only on this device so far goes up (APP_SPEC 9.11)
        if let p = current { SettingsSync.apply(p.prefs); SettingsSync.applyRatingsKey(p); captureSettings() }
        if let p = current { lastLang = p.language; AddonClient.cineLang = p.language }
        // the profile's language may have been changed on another device: data cached here in another language is dropped (Cane 18/12)
        let lang = current?.language
        let was = d.string(forKey: "dataLang.\(id.uuidString)")
        let stale = lang != nil && was != nil && was != lang
        if let lang { d.set(lang, forKey: "dataLang.\(id.uuidString)") }
        Task {
            if stale { await ResponseCache.shared.clear() }
            await refreshAddons(); syncCatalogRows(); await flushHistory(); await pullTrackers()
            if let p = current, let t = p.cinesenseToken { await Cinesense.saveFlags(token: t, releasedOnly: p.onlyReleased, streamableOnly: false); await Cinesense.saveMaxAge(token: t, age: p.kid ? p.kidMaxAge : nil) }
        }
    }
    /// One time: the MDBList key and the rating switches used to be one per device, shown in every profile. They go to the profile that
    /// has the key as its login, else to the first profile, never to whichever profile happens to be opened now.
    private func settleRatingsKey() {
        guard !d.bool(forKey: "mdbKeyPerProfile") else { return }
        d.set(true, forKey: "mdbKeyPerProfile")
        let k = d.string(forKey: "mdblistKey") ?? ""
        let login = k.isEmpty ? nil : profiles.first { $0.trackerSecrets["mdblist"]?.token == k }
        var found: [String: PrefVal] = [:]
        if !k.isEmpty { found["mdblistKey"] = .s(k) }
        for x in SettingsSync.bools where x.hasPrefix("rate_") && d.object(forKey: x) != nil { found[x] = .b(d.bool(forKey: x)); d.removeObject(forKey: x) }
        d.removeObject(forKey: "mdblistKey")
        guard !found.isEmpty, let owner = login ?? profiles.first else { return }
        edit(owner.id) { $0.prefs.merge(found) { old, _ in old } }
    }
    static let maxProfiles = 5

    func deleteProfile(_ id: UUID) {
        if let t = profiles.first(where: { $0.id == id })?.cinesenseToken, let b = backend.accessToken {
            Task { await Cinesense.deleteProfile(token: t, bearer: b) }
        }
        saveTasks[id]?.cancel(); saveTasks[id] = nil
        profiles.removeAll { $0.id == id }
        persistLocal()
        let b = backend
        Task { try? await b.remove(id) }
    }

    func createProfile(name: String, language: String, kid: Bool = false, kidMaxAge: Int = 12, avatar: Int? = nil, pin: String? = nil, subs: [String]? = nil, copyAddons: Bool = false) async {
        guard profiles.count < Self.maxProfiles else { return }
        var p = Profile(name: name, language: language)
        // "Copy add-ons from <first profile>": same list, order and on/off state; Cinesense is personal, so the new profile gets its own link (below)
        if copyAddons, let first = profiles.first {
            let copied = first.addons.filter { !$0.base.hasPrefix(Cinesense.base) }
            if !copied.isEmpty { p.addons = copied }
        }
        p.kid = kid; p.kidMaxAge = kidMaxAge
        if let avatar { p.avatar = avatar }
        if let pin, pin.count == 4 { p.pin = pin }
        if let subs, !subs.isEmpty { p.preferredSubs = subs; p.primarySub = subs[0]; p.secondarySub = subs.count > 1 ? subs[1] : nil; p.onlyPreferredSubs = true }
        await link(&p)
        if p.kid, let t = p.cinesenseToken { await Cinesense.saveMaxAge(token: t, age: p.kidMaxAge) }
        update(p)
    }

    /// Create the linked Cinesense config for a profile (needs the admin secret).
    func link(_ p: inout Profile) async {
        guard p.cinesenseToken == nil else { return }
        guard backend.accessToken != nil else { p.cinesenseNote = "no_account"; return }
        do {
            var res: (token: String, appKey: String)?
            for attempt in 0..<2 {
                guard let bearer = backend.accessToken else { break }
                do { res = try await Cinesense.createProfile(name: p.name, lang: p.language, bearer: bearer); break }
                catch where attempt == 0 { _ = await backend.restore() }   // expired token: refresh once
            }
            guard let r = res else { throw CinesenseError(message: "auth") }
            p.cinesenseToken = r.token; p.appKey = r.appKey; p.cinesenseNote = nil
            if let a = try? await AddonClient.loadAddon(url: Cinesense.base + "/" + r.token, builtin: true) {
                p.addons.removeAll { $0.base.hasPrefix(Cinesense.base) }
                p.addons.insert(a, at: 0)
            }
        } catch { p.cinesenseNote = error.localizedDescription }
    }
    func retryLink() async {
        guard var p = current else { return }
        await link(&p)
        update(p)
    }

    func setLanguage(_ code: String) {
        mutateCurrent { $0.language = code }
        lastLang = code
        if let t = current?.cinesenseToken { Task { await Cinesense.saveLang(token: t, lang: code) } }
    }

    /// Switching a profile's language: shows a loading screen while Cinesense is updated, every cache is dropped and Home reloads.
    func changeLanguage(_ id: UUID, to code: String) {
        edit(id) { $0.language = code }
        if id == currentID { lastLang = code; AddonClient.cineLang = code }
        d.set(code, forKey: "dataLang.\(id.uuidString)")
        guard let p = profiles.first(where: { $0.id == id }) else { return }
        langError = nil
        switchingLanguage = true
        Task {
            if let tok = p.cinesenseToken {
                var ok = await Cinesense.saveLang(token: tok, lang: code)
                if !ok { try? await Task.sleep(nanoseconds: 1_000_000_000); ok = await Cinesense.saveLang(token: tok, lang: code) }
                if !ok { langError = self.t("langSyncFailed") }
            }
            await ResponseCache.shared.clear()
            URLCache.shared.removeAllCachedResponses()
            ProfileBackdrop.resetForLanguage()
            if id == currentID { await refreshAddons() }
            reloadTick += 1
            if id == currentID { langTick += 1 }
            try? await Task.sleep(nanoseconds: langError == nil ? 900_000_000 : 2_500_000_000)
            switchingLanguage = false
        }
    }

    func signInWithGoogle(idToken: String) async throws {
        email = try await backend.signInWithIdToken(provider: "google", idToken: idToken)
        await pull()
    }

    func refreshAddons() async {
        guard var p = current else { return }
        var changed = false
        for (i, a) in p.addons.enumerated() where !a.builtin || a.base.hasPrefix(Cinesense.base) {
            if var n = try? await AddonClient.loadAddon(url: a.base, builtin: a.builtin) { n.disabled = a.disabled; if n != a { p.addons[i] = n; changed = true } }
        }
        if changed { update(p) }
    }

    func addAddon(url: String) async throws {
        let a = try await AddonClient.loadAddon(url: url)
        mutateCurrent { p in
            p.addons.removeAll { $0.base == a.base }
            p.addons.append(a)
        }
    }

    // MARK: library & history
    func toggleWatchlist(_ m: Meta) {
        Haptic.tap()
        let adding = !inWatchlist(m)
        if let p = current { Task { await Trackers.watchlist(m, add: adding, profile: p) } }
        mutateCurrent { p in
            if let i = p.watchlist.firstIndex(where: { $0.id == m.id }) { p.watchlist.remove(at: i) }
            else { p.watchlist.insert(Saved(id: m.id, type: m.type, name: m.name, poster: m.poster), at: 0) }
        }
    }
    func inWatchlist(_ m: Meta) -> Bool { current?.watchlist.contains { $0.id == m.id } ?? false }

    func toggleFavorite(_ m: Meta) {
        Haptic.tap()
        let on = !isFavorite(m)
        let ev = HistItem(videoID: m.imdbID, imdb: m.imdbID, type: m.type == "series" ? "series" : "movie", name: m.name, poster: m.poster,
                          watchedAt: Date().timeIntervalSince1970 * 1000, position: 0, duration: 0, completed: false, favorite: on)
        mutateCurrent { p in
            if on { p.favorites.insert(Saved(id: m.id, type: m.type, name: m.name, poster: m.poster), at: 0) }
            else { p.favorites.removeAll { $0.id == m.id } }
            p.pending.removeAll { $0.imdb == ev.imdb && $0.favorite != nil }
            p.pending.append(ev)
        }
        Task { await flushHistory() }
    }
    func rememberLink(_ videoID: String, _ url: URL) {
        guard url.isFileURL == false else { return }
        mutateCurrent { p in
            p.lastLinks[videoID] = url.absoluteString
            if p.lastLinks.count > 60, let k = p.lastLinks.keys.first { p.lastLinks.removeValue(forKey: k) }
        }
    }
    func rating(_ m: Meta) -> Int { current?.ratings[m.id] ?? 0 }
    /// 1 = dislike, 2 = like, 3 = love (love == favorite, sent to Cinesense). Selecting the same value clears it.
    func rate(_ m: Meta, _ v: Int) {
        Haptic.tap()
        let new = rating(m) == v ? 0 : v
        mutateCurrent { p in if new == 0 { p.ratings.removeValue(forKey: m.id) } else { p.ratings[m.id] = new } }
        if (new == 3) != isFavorite(m) { toggleFavorite(m) }
        // tell Cinesense too (also when the rating is removed: rating 0)
        let ev = HistItem(videoID: m.imdbID, imdb: m.imdbID, type: m.type == "series" ? "series" : "movie", name: m.name, poster: m.poster,
                          watchedAt: Date().timeIntervalSince1970 * 1000, position: 0, duration: 0, completed: false, rating: new)
        mutateCurrent { p in
            p.pending.removeAll { $0.imdb == ev.imdb && $0.rating != nil }
            p.pending.append(ev)
        }
        Task { await flushHistory() }
    }

    /// Hides a title from "Continue watching" (kept in history, marked finished).
    /// Forgets the resume position of an episode. It does NOT count as watched (entry removed + delete mark for sync).
    func clearProgress(_ videoID: String) {
        mutateCurrent { p in
            p.history.removeAll { $0.videoID == videoID }
            p.histDel = HistSync.mergeDel(p.histDel, [videoID: Date().timeIntervalSince1970 * 1000])
        }
    }
    /// Forgets the resume position of every unfinished entry of a title (Continue watching menu). Not counted as watched.
    func clearProgressFor(_ imdb: String) {
        mutateCurrent { p in
            let gone = p.history.filter { $0.imdb == imdb && !$0.completed }.map { $0.videoID }
            guard !gone.isEmpty else { return }
            p.history.removeAll { gone.contains($0.videoID) }
            var del: [String: Double] = [:]; for id in gone { del[id] = Date().timeIntervalSince1970 * 1000 }
            p.histDel = HistSync.mergeDel(p.histDel, del)
        }
    }
    func removeFromContinue(_ imdb: String) {
        mutateCurrent { p in for i in p.history.indices where p.history[i].imdb == imdb { p.history[i].completed = true } }
    }

    func verifyPassword(_ pw: String) async -> Bool {
        guard let e = email else { return false }
        guard (try? await backend.signIn(email: e, password: pw)) != nil else { return false }
        Task { await Devices.hello(backend) }   // signing in again gave this device a new session
        return true
    }

    // MARK: catalog rows
    static func catKey(_ a: Addon, _ c: CatalogDef) -> String { "cat:\(a.id)|\(c.type)|\(c.id)" }

    /// Cinesense's rank/chart catalogs (ids t_top10_*, Netflix charts). Matched by id only, so "Today's top picks" stays.
    static func isCineRank(_ c: CatalogDef) -> Bool {
        let id = c.id.lowercased()
        return ["top10", "rank", "netflix"].contains { id.contains($0) }
    }

    /// Catalogs of the enabled addons that can be shown as home rows.
    var catalogRows: [(key: String, addon: Addon, cat: CatalogDef)] {
        let all = addons.filter { $0.has("catalog") }
        let hasCine = all.contains { !$0.builtin || $0.base.hasPrefix(Cinesense.base) }
        var out: [(String, Addon, CatalogDef)] = []
        for a in all {
            if a.base == Addon.cinemeta.base && hasCine { continue }
            for c in a.catalogs where !c.searchOnly && !c.requiresExtra {
                if a.base.hasPrefix(Cinesense.base), Self.isCineRank(c) { continue }   // Orbo draws its own rank rows; never request these
                out.append((Self.catKey(a, c), a, c))
            }
        }
        return out
    }

    /// Rows that Home leaves out because they have (almost) nothing to show, known from the last time they were loaded; Settings says so.
    func rowIsEmpty(_ key: String) -> Bool {
        if key == "continue" { return !(current?.history ?? []).contains { !$0.completed && $0.progress > 0.02 && $0.progress < 0.95 } }
        guard key.hasPrefix("cat:"), let n = d.object(forKey: "rowCount|" + key.dropFirst(4)) as? Int else { return false }
        return n < 5
    }

    /// Searchable catalogs of enabled addons, in the profile's chosen order (new ones appended, on by default).
    var searchCats: [(key: String, addon: Addon, cat: CatalogDef)] {
        var out: [(String, Addon, CatalogDef)] = []
        let hasCine = addons.contains { !$0.builtin || $0.base.hasPrefix(Cinesense.base) }
        for a in addons {
            if a.base == Addon.cinemeta.base && hasCine { continue }   // built-in Cinemeta is hidden once the user's own addons exist
            var seen = Set<String>()
            for c in a.catalogs where c.searchable && seen.insert("\(c.type)|\(c.name ?? c.id)").inserted { out.append((Self.catKey(a, c), a, c)) }
        }
        let stored = current?.searchRows ?? []
        let rank = Dictionary(uniqueKeysWithValues: stored.enumerated().map { ($1.key, $0) })
        return out.enumerated().sorted { (rank[$0.element.0] ?? 1000 + $0.offset) < (rank[$1.element.0] ?? 1000 + $1.offset) }.map { $0.element }
    }
    func searchEnabled(_ key: String) -> Bool { current?.searchRows.first { $0.key == key }?.on ?? true }

    func catalogLabel(_ a: Addon, _ c: CatalogDef, suffix: Bool) -> String {
        let n = c.name ?? c.id
        guard suffix else { return n }
        return n + " – " + t(c.type == "series" ? "series" : "films")
    }

    /// The order of the enabled rows. A list that nobody has touched gets the default order (`defaultOrder`); a list changed by hand is shown exactly as saved:
    /// `rowsCustom` says so, and in lists from before that flag it is told by the order itself, which is then not a default one (APP_SPEC 4.5).
    func arrangedKeys(_ p: Profile, keys: [String]) -> [String] { rowsUntouched(p, keys) ? defaultOrder(rawOrder(keys), seriesFirst: p.seriesFirst) : keys }
    func rowsUntouched(_ p: Profile, _ keys: [String]) -> Bool {
        if p.rowsCustom { return false }
        let raw = rawOrder(keys)
        return raw == keys || defaultOrder(raw, seriesFirst: false) == keys || defaultOrder(raw, seriesFirst: true) == keys
    }
    private func rawOrder(_ keys: [String]) -> [String] { let on = Set(keys); return (HomeRow.defaults.map { $0.key } + catalogRows.map { $0.key }).filter { on.contains($0) } }
    /// Films/series catalogs interleaved, the two Top 10 rows split apart.
    private func defaultOrder(_ raw: [String], seriesFirst: Bool) -> [String] {
        var keys = raw
        // Catalogs grouped by type (all films, then all series) are interleaved so the page alternates.
        let types = Dictionary(catalogRows.map { ($0.key, $0.cat.type) }, uniquingKeysWith: { a, _ in a })
        let slots = keys.indices.filter { keys[$0].hasPrefix("cat:") }
        let tlist = slots.map { types[keys[$0]] ?? "" }
        let switches = zip(tlist, tlist.dropFirst()).filter { $0 != $1 }.count
        if Set(tlist).count > 1, switches == 1 {
            var q: [String: [String]] = [:]
            for i in slots { q[types[keys[i]] ?? "", default: []].append(keys[i]) }
            var lists = q.sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map { $0.value }
            var merged: [String] = []
            while lists.contains(where: { !$0.isEmpty }) {
                for i in lists.indices where !lists[i].isEmpty { merged.append(lists[i].removeFirst()) }
            }
            for (n, i) in slots.enumerated() { keys[i] = merged[n] }
        }
        if let a = keys.firstIndex(of: "topMovies"), let b = keys.firstIndex(of: "topSeries"), abs(a - b) == 1 {
            keys.removeAll { $0 == "topMovies" || $0 == "topSeries" }
            let (first, second) = seriesFirst ? ("topSeries", "topMovies") : ("topMovies", "topSeries")
            let lead = keys.first == "continue" ? 1 : 0
            keys.insert(first, at: min(keys.count, lead + 3))
            keys.insert(second, at: min(keys.count, lead + 10))
        }
        return keys
    }

    /// Adds newly appeared catalogs to the profile's row list and drops vanished ones.
    func syncCatalogRows() {
        guard let p = current else { return }
        let cats = catalogRows
        let keys = Set(cats.map { $0.key })
        var rows = p.homeRows.filter { !$0.key.hasPrefix("cat:") || keys.contains($0.key) }
        // Cinesense's own rank catalogs (Top 10, Netflix charts …) are hidden by default; Orbo draws its own Top 10 rows.
        // Each key is auto-hidden once (remembered), so turning one back on in Settings sticks.
        func isCineTop(_ c: (key: String, addon: Addon, cat: CatalogDef)) -> Bool {
            c.addon.base.hasPrefix(Cinesense.base) && Self.isCineRank(c.cat)
        }
        let hiddenKey = "cineAutoHidden-\(p.id)"
        var autoHidden = Set(d.stringArray(forKey: hiddenKey) ?? [])
        let untouched = rowsUntouched(p, rows.filter { $0.on }.map { $0.key })
        for c in cats where !rows.contains(where: { $0.key == c.key }) { rows.append(HomeRow(key: c.key, on: true)) }
        for i in rows.indices {
            guard let c = cats.first(where: { $0.key == rows[i].key }), isCineTop(c), !autoHidden.contains(rows[i].key) else { continue }
            rows[i].on = false
            autoHidden.insert(rows[i].key)
        }
        d.set(Array(autoHidden), forKey: hiddenKey)
        // Until the user changes the list: store the default order (enabled rows first), so Settings → Catalogs lists the rows as Home shows them.
        if !cats.isEmpty, untouched {
            rows = defaultOrder(rawOrder(rows.filter { $0.on }.map { $0.key }), seriesFirst: p.seriesFirst).map { HomeRow(key: $0, on: true) } + rows.filter { !$0.on }
        }
        if rows != p.homeRows { mutateCurrent { $0.homeRows = rows } }
    }

    // MARK: hidden titles & watched
    func hide(_ m: Meta) { mutateCurrent { p in if !p.hidden.contains(where: { $0.id == m.id }) { p.hidden.insert(Saved(id: m.id, type: m.type, name: m.name, poster: m.poster), at: 0) } }; reloadTick += 1 }
    func unhide(_ id: String) { mutateCurrent { p in p.hidden.removeAll { $0.id == id } }; reloadTick += 1 }
    /// A hidden title is left out everywhere it could show (APP_SPEC 6.6): hero, every row, Top 10, Continue watching, My List,
    /// search, similar, person / company pages and the profile-picker backdrop. Matched by id or by its IMDb id.
    func unhidden(_ metas: [Meta]) -> [Meta] {
        let ids = hiddenIDs
        guard !ids.isEmpty else { return metas }
        return metas.filter { !ids.contains($0.id) && !ids.contains($0.imdbID) }
    }
    var hiddenIDs: Set<String> { Set((current?.hidden ?? []).flatMap { [$0.id, String($0.id.split(separator: ":").first ?? "")] }) }
    /// Profile picker (no profile chosen yet): titles hidden on any profile of the account.
    var hiddenAnyProfile: Set<String> { Set(profiles.flatMap { $0.hidden }.flatMap { [$0.id, String($0.id.split(separator: ":").first ?? "")] }) }
    func isWatched(_ m: Meta) -> Bool { current?.history.contains { $0.imdb == m.imdbID && $0.completed } ?? false }
    func markWatched(_ m: Meta) { record(meta: m, videoID: m.id, position: 1, duration: 1) }

    func isFavorite(_ m: Meta) -> Bool { current?.favorites.contains { $0.id == m.id } ?? false }

    /// Remembered source of a series (nil for films).
    func seriesPick(_ m: Meta) -> SeriesPick? { m.isSeries ? current?.seriesPicks[m.imdbID] : nil }

    /// Remembers what plays for this series: the stream (addon, release group, quality) and, when picked by hand, the subtitle language.
    /// Written only when something changed; the 100 most recent series are kept.
    func rememberPick(_ m: Meta, stream: StreamItem?, sub: String?) {
        guard m.isSeries, m.imdbID.hasPrefix("tt"), let cur = current else { return }
        let old = cur.seriesPicks[m.imdbID]
        var p = stream.map { StreamPicker.makePick($0, old: old) } ?? old ?? SeriesPick()
        if let sub { p.sub = sub }
        guard !p.addon.isEmpty || p.sub != nil else { return }
        var cmp = old; cmp?.at = 0
        var neu = p; neu.at = 0
        guard cmp != neu else { return }
        p.at = Date().timeIntervalSince1970 * 1000
        mutateCurrent { pr in
            pr.seriesPicks[m.imdbID] = p
            if pr.seriesPicks.count > 100, let oldest = pr.seriesPicks.min(by: { $0.value.at < $1.value.at })?.key { pr.seriesPicks.removeValue(forKey: oldest) }
        }
    }

    static let dayFmt: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()

    /// `watched`: seconds really played since the last call (watch-time log, sent with the queued history event).
    func record(meta: Meta, videoID: String, position: Double, duration: Double, watched: Double = 0) {
        guard duration > 0 else { return }
        let prog = position / duration
        let done = prog >= 0.9
        let item = HistItem(videoID: videoID, imdb: meta.imdbID, type: meta.type == "series" ? "series" : "movie", name: meta.name,
                            poster: meta.poster, watchedAt: Date().timeIntervalSince1970 * 1000, position: position, duration: duration, completed: done)
        let now = Date()
        var ev = item
        ev.day = Self.dayFmt.string(from: now); ev.hour = Calendar.current.component(.hour, from: now)
        mutateCurrent { p in
            p.history.removeAll { $0.videoID == videoID }
            p.history.insert(item, at: 0)
            if p.history.count > 200 { p.history = Array(p.history.prefix(200)) }
            // one queued event per title and day: its watch time adds up (an episode change keeps the earlier episode's event)
            var secs = max(0, watched)
            p.pending.removeAll { o in
                guard o.imdb == item.imdb, o.favorite == nil, o.rating == nil, o.day == nil || o.day == ev.day, o.videoID == videoID || (o.secs ?? 0) == 0 else { return false }
                secs += o.secs ?? 0; return true
            }
            ev.secs = secs > 0 ? secs.rounded() : nil
            p.pending.append(ev)
        }
        if done { SmartDownloads.watched(meta: meta, videoID: videoID, app: self) }   // next episode on Wi-Fi (APP_SPEC 17.4)
    }

    /// Trakt / Simkl -> history + Continue watching (what was paused or watched in other apps). Throttled per service (15 min).
    private var pullingTrackers = false
    func pullTrackers(force: Bool = false) async {
        guard !pullingTrackers, let p = current else { return }
        pullingTrackers = true; defer { pullingTrackers = false }
        var remote: [TrackerRemote] = []
        for svc in ["trakt", "simkl"] { remote += await Trackers.pull(svc, p, force: force) ?? [] }
        guard !remote.isEmpty, let cur = current, cur.id == p.id else { return }
        // newest per episode/film, and only what is newer than what this profile already has
        var best: [String: TrackerRemote] = [:]
        for r in remote where (best[r.videoID]?.at ?? 0) < r.at { best[r.videoID] = r }
        let fresh = best.values.filter { r in
            guard let h = cur.history.first(where: { $0.videoID == r.videoID }) else { return true }
            return h.watchedAt + 60_000 < r.at
        }.sorted { $0.at > $1.at }
        guard !fresh.isEmpty else { return }
        // names, posters and runtimes in one batch from Cinesense (runtime turns the service's % into a resume position)
        var metas: [String: Meta] = [:]
        if let t = cur.cinesenseToken, let k = cur.appKey {
            var seen = Set<String>()
            let ids = fresh.filter { seen.insert($0.imdb).inserted }.prefix(50).map { (type: $0.type, id: $0.imdb) }
            for m in await Cinesense.metas(token: t, appKey: k, items: Array(ids), lang: lang) ?? [] { metas[m.id] = m }
        }
        let items: [HistItem] = fresh.map { r in
            let m = metas[r.imdb]
            var dur = r.runtime
            if dur <= 0 { dur = Trackers.runtimeSeconds(m?.runtime) }
            if dur <= 0 { dur = r.type == "movie" ? 6000 : 2700 }
            let done = r.completed || r.progress >= 0.9
            return HistItem(videoID: r.videoID, imdb: r.imdb, type: r.type, name: m?.name ?? r.name,
                            poster: m?.poster ?? "https://images.metahub.space/poster/medium/\(r.imdb)/img",
                            watchedAt: r.at, position: done ? dur : dur * r.progress, duration: dur, completed: done)
        }
        Trackers.markPushed(items.filter { $0.completed }.map { $0.videoID }, p.id)
        mutateCurrent { p in
            for it in items {
                p.history.removeAll { $0.videoID == it.videoID }
                let i = p.history.firstIndex { $0.watchedAt < it.watchedAt } ?? p.history.count
                p.history.insert(it, at: i)
                p.pending.append(it)
            }
            if p.history.count > 200 { p.history = Array(p.history.prefix(200)) }
        }
        await flushHistory()
    }

    /// "Sync now": queue the whole local history again and send it.
    func resyncHistory() async {
        mutateCurrent { p in
            for h in p.history where !h.imdb.isEmpty && !p.pending.contains(where: { $0.imdb == h.imdb && $0.watchedAt == h.watchedAt }) { p.pending.append(h) }
        }
        await flushHistory()
    }

    func flushHistory() async {
        guard let p = current, let t = p.cinesenseToken, let k = p.appKey, !p.pending.isEmpty else { return }
        let sent = p.pending
        do {
            try await Cinesense.postHistory(token: t, appKey: k, events: sent)
            await Trackers.scrobble(sent, profile: p)
            mutateCurrent { cur in cur.pending.removeAll { s in sent.contains { $0.imdb == s.imdb && $0.watchedAt == s.watchedAt } } }
        } catch {}
    }
}
