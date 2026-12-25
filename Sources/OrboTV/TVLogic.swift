import SwiftUI

// Profile edits, history, ratings, lists: the same rules as the iPhone AppState (APP_SPEC 3.x, 5.x, 9.x), written for the TV state.

@MainActor
extension TVState {
    static let dayFmt: DateFormatter = { let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    static let maxProfiles = 5

    // MARK: saving (batched: many quick edits become one account write a few seconds later)
    func update(_ p: Profile) {
        if let i = profiles.firstIndex(where: { $0.id == p.id }) { profiles[i] = p } else { profiles.append(p) }
        if current?.id == p.id { current = p }
        scheduleSave(p.id)
    }
    func mutateCurrent(_ f: (inout Profile) -> Void) { guard var p = current else { return }; f(&p); update(p) }
    func edit(_ id: UUID, _ f: (inout Profile) -> Void) { guard var p = profiles.first(where: { $0.id == id }) else { return }; f(&p); update(p) }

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
    func flushSaves() async { for id in Array(saveTasks.keys) { saveTasks[id]?.cancel(); await flushSave(id) } }

    // MARK: account -> this TV (same rules as AppState.pull / refreshOnForeground, APP_SPEC 9.11, 9.12)
    /// Back in the app: read the account's profiles again, at most every 30 s and never while a local edit is waiting to upload.
    /// History is merged (what only this TV has goes back up); add-ons, Home rows, language, subtitle settings and keys follow the account.
    func refreshOnForeground() async {
        guard backend.isRemote, phase == .home, saveTasks.isEmpty, savesInFlight == 0, Date().timeIntervalSince(lastPull) >= 30 else { return }
        guard let loaded = try? await backend.loadProfiles(), saveTasks.isEmpty, savesInFlight == 0 else { return }
        lastPull = Date()
        let old = profiles, oldCur = current
        var remote = loaded.sorted { $0.createdKey < $1.createdKey }
        var push: [UUID] = []
        for i in remote.indices {
            guard let mine = old.first(where: { $0.id == remote[i].id }) else { continue }
            let del = HistSync.mergeDel(mine.histDel, remote[i].histDel)
            let h = HistSync.merge(local: mine.history, remote: remote[i].history, deleted: del)
            if h != remote[i].history || del != remote[i].histDel { remote[i].history = h; remote[i].histDel = del; push.append(remote[i].id) }
        }
        profiles = remote
        guard let id = oldCur?.id, let n = remote.first(where: { $0.id == id }) else { return }   // the open profile was deleted elsewhere: the picker handles it next time
        current = n
        SettingsSync.apply(n.prefs)
        Debrid.onlyDebrid = n.stream.onlyDebrid
        applyDebridKeys(); syncTrackerSecrets()
        if let o = oldCur, o.language != n.language {
            AddonClient.cineLang = n.language
            Task { await ResponseCache.shared.clear(); URLCache.shared.removeAllCachedResponses(); TVMemo.reset(); await refreshAddons(); reloadTick += 1 }
        } else if let o = oldCur, o.addons != n.addons || o.homeRows != n.homeRows || o.heroKeys != n.heroKeys || o.searchRows != n.searchRows {
            TVMemo.reset(); reloadTick += 1
        }
        for p in push { scheduleSave(p) }
    }

    // MARK: addons
    func refreshAddons() async {
        guard var p = current else { return }
        var changed = false
        for (i, a) in p.addons.enumerated() where !a.builtin || a.base.hasPrefix(Cinesense.base) {
            if var n = try? await AddonClient.loadAddon(url: a.base, builtin: a.builtin) { n.disabled = a.disabled; if n != a { p.addons[i] = n; changed = true } }
        }
        if changed { update(p) }
    }

    // MARK: library
    func inWatchlist(_ m: Meta) -> Bool { current?.watchlist.contains { $0.id == m.imdbID || $0.id == m.id } ?? false }
    func toggleWatchlist(_ m: Meta) {
        let adding = !inWatchlist(m)
        if let p = current { Task { await Trackers.watchlist(m, add: adding, profile: p) } }
        mutateCurrent { p in
            if let i = p.watchlist.firstIndex(where: { $0.id == m.imdbID || $0.id == m.id }) { p.watchlist.remove(at: i) }
            else { p.watchlist.insert(Saved(id: m.id, type: m.type, name: m.name, poster: m.poster), at: 0) }
        }
    }
    func isFavorite(_ m: Meta) -> Bool { current?.favorites.contains { $0.id == m.id } ?? false }
    func toggleFavorite(_ m: Meta) {
        let on = !isFavorite(m)
        let ev = HistItem(videoID: m.imdbID, imdb: m.imdbID, type: m.type == "series" ? "series" : "movie", name: m.name, poster: m.poster,
                          watchedAt: Date().timeIntervalSince1970 * 1000, position: 0, duration: 0, completed: false, favorite: on)
        mutateCurrent { p in
            if on { p.favorites.insert(Saved(id: m.id, type: m.type, name: m.name, poster: m.poster), at: 0) } else { p.favorites.removeAll { $0.id == m.id } }
            p.pending.removeAll { $0.imdb == ev.imdb && $0.favorite != nil }
            p.pending.append(ev)
        }
        Task { await flushHistory() }
    }
    func rating(_ m: Meta) -> Int { current?.ratings[m.id] ?? 0 }
    /// 1 = dislike, 2 = like, 3 = love (love == favorite, sent to Cinesense). The same value again clears it.
    func rate(_ m: Meta, _ v: Int) {
        let new = rating(m) == v ? 0 : v
        mutateCurrent { p in if new == 0 { p.ratings.removeValue(forKey: m.id) } else { p.ratings[m.id] = new } }
        if (new == 3) != isFavorite(m) { toggleFavorite(m) }
        let ev = HistItem(videoID: m.imdbID, imdb: m.imdbID, type: m.type == "series" ? "series" : "movie", name: m.name, poster: m.poster,
                          watchedAt: Date().timeIntervalSince1970 * 1000, position: 0, duration: 0, completed: false, rating: new)
        mutateCurrent { p in p.pending.removeAll { $0.imdb == ev.imdb && $0.rating != nil }; p.pending.append(ev) }
        Task { await flushHistory() }
    }

    // MARK: history (Continue watching, Cinesense, Trakt / Simkl push)
    /// `watched`: seconds really played since the last call (watch-time log, sent with the queued history event).
    func record(meta: Meta, videoID: String, position: Double, duration: Double, watched: Double = 0) {
        guard duration > 0 else { return }
        let done = position / duration >= 0.9
        let item = HistItem(videoID: videoID, imdb: meta.imdbID, type: meta.type == "series" ? "series" : "movie", name: meta.name,
                            poster: meta.poster, watchedAt: Date().timeIntervalSince1970 * 1000, position: position, duration: duration, completed: done)
        let now = Date()
        var ev = item
        ev.day = Self.dayFmt.string(from: now); ev.hour = Calendar.current.component(.hour, from: now)
        mutateCurrent { p in
            p.history.removeAll { $0.videoID == videoID }
            p.history.insert(item, at: 0)
            if p.history.count > 200 { p.history = Array(p.history.prefix(200)) }
            var secs = max(0, watched)
            p.pending.removeAll { o in
                guard o.imdb == item.imdb, o.favorite == nil, o.rating == nil, o.day == nil || o.day == ev.day, o.videoID == videoID || (o.secs ?? 0) == 0 else { return false }
                secs += o.secs ?? 0; return true
            }
            ev.secs = secs > 0 ? secs.rounded() : nil
            p.pending.append(ev)
        }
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
    /// Trakt / Simkl -> history + Continue watching (what was paused or watched in other apps); throttled per service (15 min).
    func pullTrackers() async {
        guard let p = current else { return }
        var remote: [TrackerRemote] = []
        for svc in ["trakt", "simkl"] { remote += await Trackers.pull(svc, p, force: false) ?? [] }
        guard !remote.isEmpty, let cur = current, cur.id == p.id else { return }
        var best: [String: TrackerRemote] = [:]
        for r in remote where (best[r.videoID]?.at ?? 0) < r.at { best[r.videoID] = r }
        let fresh = best.values.filter { r in
            guard let h = cur.history.first(where: { $0.videoID == r.videoID }) else { return true }
            return h.watchedAt + 60_000 < r.at
        }.sorted { $0.at > $1.at }
        guard !fresh.isEmpty else { return }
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

    /// Remembers what plays for a series (stream addon / release group / quality) so the next episode uses the same source (APP_SPEC 5.6a).
    func rememberPick(_ m: Meta, stream: StreamItem?) {
        guard m.isSeries, m.imdbID.hasPrefix("tt"), let cur = current, let stream else { return }
        let old = cur.seriesPicks[m.imdbID]
        var p = StreamPicker.makePick(stream, old: old)
        var cmp = old; cmp?.at = 0; var neu = p; neu.at = 0
        guard cmp != neu else { return }
        p.at = Date().timeIntervalSince1970 * 1000
        mutateCurrent { pr in
            pr.seriesPicks[m.imdbID] = p
            if pr.seriesPicks.count > 100, let oldest = pr.seriesPicks.min(by: { $0.value.at < $1.value.at })?.key { pr.seriesPicks.removeValue(forKey: oldest) }
        }
    }
    func rememberLink(_ videoID: String, _ url: URL) {
        mutateCurrent { p in
            p.lastLinks[videoID] = url.absoluteString
            if p.lastLinks.count > 60, let k = p.lastLinks.keys.first { p.lastLinks.removeValue(forKey: k) }
        }
    }

    // MARK: profiles
    /// Creates the linked Cinesense config of a profile (own token + app key).
    func link(_ p: inout Profile) async {
        guard p.cinesenseToken == nil else { return }
        guard backend.accessToken != nil else { p.cinesenseNote = "no_account"; return }
        do {
            var res: (token: String, appKey: String)?
            for attempt in 0..<2 {
                guard let bearer = backend.accessToken else { break }
                do { res = try await Cinesense.createProfile(name: p.name, lang: p.language, bearer: bearer); break }
                catch where attempt == 0 { _ = await backend.restore() }
            }
            guard let r = res else { throw CinesenseError(message: "auth") }
            p.cinesenseToken = r.token; p.appKey = r.appKey; p.cinesenseNote = nil
            if let a = try? await AddonClient.loadAddon(url: Cinesense.base + "/" + r.token, builtin: true) {
                p.addons.removeAll { $0.base.hasPrefix(Cinesense.base) }
                p.addons.insert(a, at: 0)
            }
        } catch { p.cinesenseNote = error.localizedDescription }
    }
    func createProfile(name: String, copyAddons: Bool = true) async {
        guard profiles.count < Self.maxProfiles else { return }
        var p = Profile(name: name, language: profiles.first?.language ?? lang)
        p.createdAt = Date().timeIntervalSince1970 * 1000
        if copyAddons, let first = profiles.first {
            let copied = first.addons.filter { !$0.base.hasPrefix(Cinesense.base) }
            if !copied.isEmpty { p.addons = copied }
        }
        await link(&p)
        update(p)
        profiles.sort { $0.createdKey < $1.createdKey }
    }
    func deleteProfile(_ id: UUID) {
        if let t = profiles.first(where: { $0.id == id })?.cinesenseToken, let b = backend.accessToken { Task { await Cinesense.deleteProfile(token: t, bearer: b) } }
        saveTasks[id]?.cancel(); saveTasks[id] = nil
        profiles.removeAll { $0.id == id }
        if current?.id == id { TVTrailers.shared.stop(); current = nil; stack = []; phase = .profiles }   // the profile in use (from Settings): choose another one
        let be = backend
        Task { try? await be.remove(id) }
    }
    /// Profile language: Cinesense is told, every cache is dropped and the pages reload (APP_SPEC 3.x).
    func changeLanguage(_ id: UUID, to code: String) {
        edit(id) { $0.language = code }
        guard let p = profiles.first(where: { $0.id == id }) else { return }
        if id == current?.id { AddonClient.cineLang = code }
        Task {
            if let tok = p.cinesenseToken { var ok = await Cinesense.saveLang(token: tok, lang: code); if !ok { try? await Task.sleep(nanoseconds: 1_000_000_000); ok = await Cinesense.saveLang(token: tok, lang: code) } }
            await ResponseCache.shared.clear(); URLCache.shared.removeAllCachedResponses()
            TVMemo.reset()
            if id == current?.id { await refreshAddons(); reloadTick += 1 }
        }
    }
    /// Trakt / Simkl / MDBList logins travel with the account (same rule as AppState.syncTrackerSecrets).
    func syncTrackerSecrets() {
        let d = UserDefaults.standard
        for p in profiles {
            for svc in Trackers.services {
                if let x = p.trackerSecrets[svc] { Trackers.adopt(svc, p.id, x); if !p.linkedServices.contains(svc) { edit(p.id) { $0.linkedServices.append(svc) } } }
                else if let x = Trackers.local(svc, p.id) {
                    if d.string(forKey: Trackers.synced(svc, p.id)) == x.token {
                        Trackers.disconnect(svc, p.id, quiet: true)
                        if p.linkedServices.contains(svc) { edit(p.id) { $0.linkedServices.removeAll { $0 == svc } } }
                    } else { d.set(x.token, forKey: Trackers.synced(svc, p.id)); edit(p.id) { $0.trackerSecrets[svc] = x } }
                }
            }
        }
    }
    /// Debrid keys belong to the profile: loaded into the Keychain slots the player reads while it is the current one.
    func applyDebridKeys() {
        guard let id = current?.id, let keys = profiles.first(where: { $0.id == id })?.debridKeys ?? current?.debridKeys else { return }
        var changed = false
        for (svc, slot) in Debrid.services.map({ ($0.id, $0.slot) }) {
            let k = keys[svc] ?? ""
            if (Keychain.get(slot) ?? "") != k { Keychain.set(k.isEmpty ? nil : k, slot); changed = true }
        }
        if changed { Task { await StreamMemo.shared.clear() } }
    }
    func addAddon(url: String) async throws {
        let a = try await AddonClient.loadAddon(url: url)
        mutateCurrent { p in p.addons.removeAll { $0.base == a.base }; p.addons.append(a) }
    }
    func setDebridKey(_ svc: String, _ key: String) {
        guard let id = current?.id else { return }
        edit(id) { if key.isEmpty { $0.debridKeys.removeValue(forKey: svc) } else { $0.debridKeys[svc] = key } }
        applyDebridKeys()
    }
    /// Playback / subtitle switches live in UserDefaults (the players read them); the profile keeps a copy so the phone and TV agree.
    /// Bilingual subtitles are off by default. An Apple TV that had a test build (where they were on without a switch that could be reached)
    /// switches them off once per profile; a new install keeps what the profile says.
    func dualOffOnce(_ id: UUID) {
        let d = UserDefaults.standard; var done = d.stringArray(forKey: "tv.dualResetDone") ?? []
        guard d.bool(forKey: "tv.dualReset"), !done.contains(id.uuidString) else { return }
        done.append(id.uuidString); d.set(done, forKey: "tv.dualResetDone")
        if d.bool(forKey: "bilingual") { d.set(false, forKey: "bilingual"); capturePrefs() }
    }
    func capturePrefs() { guard let id = current?.id else { return }; edit(id) { $0.prefs = SettingsSync.local() } }

    func saveAge(_ id: UUID) {
        guard let p = profiles.first(where: { $0.id == id }), let t = p.cinesenseToken else { return }
        Task { await Cinesense.saveMaxAge(token: t, age: p.kid ? p.kidMaxAge : nil) }
    }
}
