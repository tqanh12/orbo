package app.orbo.android

import android.content.Context
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

/** Global app state (port of AppState.swift). Profile data is JSON-backed; `rev` bumps on every change so Compose recomposes. */
object App {
    lateinit var prefs: android.content.SharedPreferences
    private val prefListener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, k -> if (k != "profiles") android.os.Handler(android.os.Looper.getMainLooper()).post { rev++; if (k in SettingsSync.all) captureSettings() } }
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    var rev by mutableIntStateOf(0); private set
    var email by mutableStateOf<String?>(null)
    var profiles by mutableStateOf<List<Prof>>(emptyList())
    var currentID by mutableStateOf<String?>(null)
    /** bumped when the language of the open profile's data changes (here or on another device): in-memory caches drop their entries */
    var langEpoch by mutableIntStateOf(0)
    var booting by mutableStateOf(true)
    var reloadTick by mutableIntStateOf(0)
    var toast by mutableStateOf<String?>(null)
    var switchingLanguage by mutableStateOf(false)
    var langError by mutableStateOf<String?>(null)
    var recoveryToken by mutableStateOf<String?>(null)
    var lastLang by mutableStateOf("en")
    var pendingDownload by mutableStateOf<String?>(null)
    const val maxProfiles = 5

    fun init(c: Context) {
        prefs = c.getSharedPreferences("orbo", 0)
        prefs.registerOnSharedPreferenceChangeListener(prefListener)
        lastLang = prefs.getString("lastLang", null) ?: Langs.deviceDefault()
        AddonClient.cineLang = lastLang
        I18n.set(lastLang)
        prefs.getString("profiles", null)?.let { s -> runCatching { profiles = JSONArray(s).objs().map { Prof(it) }.sortedBy { it.createdKey } } }
        email = prefs.getString("email", null)?.takeIf { Backend.secureGet("sb.refresh") != null }
        AddonClient.hideSubStreams = prefs.getBoolean("hideSubStreams", true)
    }

    val current: Prof? get() { rev; return profiles.firstOrNull { it.id == currentID } }
    val lang: String get() = current?.language ?: lastLang
    val addons: List<Addon> get() = ((current?.addons ?: listOf(Addon.openSubtitles)).filter { !it.disabled }) + Addon.cinemeta
    val posterScale: Double get() = (current?.posterScale ?: 1.2) + (if (Net.ctx.resources.configuration.screenWidthDp > 700) 0.2 else 0.0)
    fun bump() { rev++ }

    private var toastJob: Job? = null
    fun showToast(s: String) { toast = s; Haptic.success(); toastJob?.cancel(); toastJob = scope.launch { delay(2200); toast = null } }

    // ---- session
    suspend fun boot() {
        if (Backend.configured) {
            val e = Backend.restore()
            if (e != null) { email = e; if (!pull()) retryPull() } else if (Backend.secureGet("sb.refresh") == null) email = null
            else scope.launch {   // still signed in but offline / slow at launch: keep retrying so the picker gets the account's current profiles
                for (wait in listOf(2_000L, 5_000L, 15_000L, 45_000L)) { delay(wait); val r = Backend.restore(); if (r != null) { email = r; pull(); break } }
            }
        }
        booting = false
    }
    suspend fun signIn(e: String, pw: String) { email = Backend.signIn(e, pw); prefs.edit().putString("email", email).apply(); pullDetached() }
    suspend fun signUp(e: String, pw: String): Boolean { val ok = Backend.signUp(e, pw); if (ok) { email = Backend.email; prefs.edit().putString("email", email).apply(); pullDetached() }; return ok }
    /** TV: QR sign-in approved on a phone (Cinesense /api/tv pairing, APP_SPEC 16.2). */
    suspend fun signInWithHash(hash: String) { email = Backend.verifyTokenHash(hash); prefs.edit().putString("email", email).apply(); pullDetached() }
    suspend fun google(idToken: String) { email = Backend.signInWithIdToken(idToken); prefs.edit().putString("email", email).apply(); pullDetached() }
    suspend fun updatePassword(pw: String) {
        val tk = recoveryToken ?: return
        Backend.updatePassword(tk, pw); email = Backend.adoptTokens(tk, null); recoveryToken = null; pullDetached()
    }
    fun handleAuthUri(u: android.net.Uri) {
        val frag = u.fragment ?: return
        val p = frag.split("&").mapNotNull { kv -> kv.split("=", limit = 2).takeIf { it.size == 2 }?.let { it[0] to android.net.Uri.decode(it[1]) } }.toMap()
        val a = p["access_token"] ?: return
        if (p["type"] == "recovery") { recoveryToken = a; return }
        scope.launch { val e = Backend.adoptTokens(a, p["refresh_token"]); if (e != null) { email = e; pull() } }
    }
    fun authMessage(e: Throwable): String = when ((e as? AuthException)?.kind) {
        AuthFail.Invalid -> t("errInvalid"); AuthFail.NotConfirmed -> t("errNotConfirmed"); AuthFail.Exists -> t("errExists"); AuthFail.Weak -> t("errWeak")
        AuthFail.Rate -> t("errRate"); AuthFail.Network -> t("errNetwork"); AuthFail.Unavailable -> t("errUnavailable"); AuthFail.Other -> t("errGeneric") + " (" + e.msg + ")"; null -> t("errGeneric")
    }
    suspend fun signOut() { flushSaves(); Backend.signOut(); email = null; currentID = null; prefs.edit().remove("email").remove("profiles").apply(); profiles = emptyList() }
    suspend fun refreshFromAccount() { if (saveJobs.isEmpty()) pull() }
    /** The picker (shown, or the app brought back to it) re-reads the account's profiles, at most every 30 s:
     *  a profile made on another device used to stay missing here until the app data was cleared (Cane 19/12). */
    suspend fun refreshProfilesIfStale() { if (email != null && saveJobs.isEmpty() && savesInFlight == 0 && System.currentTimeMillis() - lastPull > 30_000) { if (!pull(ifIdle = true)) retryPull() } }
    private var lastPull = 0L
    private var retrying: Job? = null
    /** A failed fetch at launch (slow network, token not refreshed yet) is tried again instead of leaving the cached list for good. */
    private fun retryPull() {
        if (retrying?.isActive == true) return
        retrying = scope.launch {
            for (wait in listOf(2_000L, 5_000L, 15_000L, 45_000L)) { delay(wait); if (email == null) return@launch; if (Backend.access == null) Backend.restore(); if (pull()) return@launch }
        }
    }

    /** Back in the app: fetch the account's profiles again so changes made on another device (add-on order, settings…) show
     *  without a restart (APP_SPEC 9.11). One Supabase read (not Cinesense), at most every 30 s, skipped while local edits upload. */
    suspend fun refreshOnForeground() {
        if (email == null || !Backend.configured || saveJobs.isNotEmpty() || savesInFlight > 0 || System.currentTimeMillis() - lastPull < 30_000) return
        val before = current?.let { Triple(it.j.optJSONArray("addons")?.toString(), it.j.optJSONArray("homeRows")?.toString(), it.heroKeys to it.searchRows) }
        pull(ifIdle = true)
        val now = current?.let { Triple(it.j.optJSONArray("addons")?.toString(), it.j.optJSONArray("homeRows")?.toString(), it.heroKeys to it.searchRows) }
        if (before != null && now != null && before != now) { syncCatalogRows(); reloadTick++ }
    }
    /** a synced setting changed on this device: copy it into the open profile */
    fun captureSettings() { val p = current ?: return; if (SettingsSync.capture(p)) update(p) }

    /** Setting `email` swaps the login card for the profile picker, which cancels the login card's coroutine scope.
     *  Run the profile fetch in the app scope so it survives that (first login used to show an empty picker). */
    private suspend fun pullDetached() { scope.launch { pull() }.join() }

    private suspend fun pull(ifIdle: Boolean = false): Boolean {
        var remote = Backend.loadProfiles()
        if (remote == null) { delay(1200); Backend.restore(); remote = Backend.loadProfiles() }
        if (remote == null) return false
        if (ifIdle && (saveJobs.isNotEmpty() || savesInFlight > 0)) return true   // edited while the read was on the wire: keep the edit
        lastPull = System.currentTimeMillis()
        val old = profiles
        val fresh = remote.map { Prof(it) }.sortedBy { it.createdKey }
        // watch history is merged, not replaced (APP_SPEC 9.12): what only this device has goes back up to the account
        val push = mutableListOf<String>()
        for (p in fresh) {
            val was = old.firstOrNull { it.id.equals(p.id, true) } ?: continue
            val remoteH = p.history; val remoteD = p.histDel
            val del = HistSync.mergeDel(was.histDel, remoteD)
            val h = HistSync.merge(was.history, remoteH, del)
            if (h != remoteH || del != remoteD) { p.history = h; p.histDel = del; push += p.id }
        }
        // the language belongs to the PROFILE and comes from the account (Cane 21/12): changed on another device → follow it here
        val cid = currentID
        val langChanged = cid != null && old.firstOrNull { it.id.equals(cid, true) }?.let { o -> fresh.firstOrNull { it.id.equals(cid, true) }?.let { it.language != o.language } } == true
        profiles = fresh
        if (langChanged) current?.let { applyAccountLanguage(it.language) }
        current?.let { SettingsSync.apply(it); SettingsSync.applyRatingsKey(it) }
        persistLocal()
        push.forEach { scheduleSave(it) }
        // older profiles get their creation time written once, so every device and platform agrees on the order
        profiles.filter { it.createdAt == 0L }.forEach { p -> edit(p.id) { it.createdAt = it.createdKey } }
        Sync.reconcile(profiles); current?.let { Sync.applyDebrid(it) }
        prefs.getString("lastProfileID", null)?.let { id -> profiles.firstOrNull { it.id.equals(id, true) }?.let { lastLang = it.language } }
        bump()
        scope.launch(Dispatchers.IO) { Devices.hello() }
        return true
    }

    /** The open profile's language was changed on another device: switch this one live (texts, Cinesense language, language-dependent caches). */
    private fun applyAccountLanguage(code: String) {
        val id = currentID ?: return
        lastLang = code; AddonClient.cineLang = code; I18n.set(code)
        prefs.edit().putString("dataLang.$id", code).apply(); langEpoch++
        scope.launch(Dispatchers.IO) { Net.clearAll(); refreshAddons(); syncCatalogRows(); reloadTick++ }
    }

    // ---- profiles
    private fun persistLocal() { prefs.edit().putString("profiles", JSONArray().also { a -> profiles.forEach { a.put(it.j) } }.toString()).putString("lastLang", lastLang).apply() }
    fun update(p: Prof) {
        profiles = (if (profiles.any { it.id == p.id }) profiles.map { if (it.id == p.id) p else it } else profiles + p).sortedBy { it.createdKey }
        persistLocal(); bump(); scheduleSave(p.id)
    }
    private val saveJobs = mutableMapOf<String, Job>()
    private fun scheduleSave(id: String) {
        saveJobs[id]?.cancel()
        saveJobs[id] = scope.launch { delay(4000); flushSave(id) }
    }
    private suspend fun flushSave(id: String) { saveJobs.remove(id); profiles.firstOrNull { it.id == id }?.let { if (Backend.configured) { savesInFlight++; try { Backend.save(it) } finally { savesInFlight-- } } } }
    /** uploads still on the wire: a pull now would bring back the old copy and undo the edit */
    @Volatile private var savesInFlight = 0
    suspend fun flushSaves() { for (id in saveJobs.keys.toList()) { saveJobs[id]?.cancel(); flushSave(id) } }
    fun mutate(f: (Prof) -> Unit) { val p = current ?: return; f(p); update(p) }
    fun edit(id: String, f: (Prof) -> Unit) { val p = profiles.firstOrNull { it.id == id } ?: return; f(p); update(p) }

    fun select(id: String) {
        val before = prefs.getString("lastProfileID", null)
        currentID = id; prefs.edit().putString("lastProfileID", id).apply()
        SettingsSync.settleRatingsKey()
        if (before != null && before != id) current?.let { SettingsSync.clearOthers(it) }
        current?.let { Sync.applyDebrid(it) }
        // the profile's settings first, then anything set only on this device so far goes up (APP_SPEC 9.11)
        current?.let { SettingsSync.apply(it); SettingsSync.applyRatingsKey(it); captureSettings() }
        AddonClient.hideSubStreams = prefs.getBoolean("hideSubStreams", true)
        current?.let { lastLang = it.language; AddonClient.cineLang = it.language; I18n.set(it.language) }
        // the profile's language may have been changed on another device: data cached on THIS device in another language
        // (catalogs, metas, logos, hero, picker art) is dropped and loaded again (Cane 18/12)
        val lang = current?.language
        val was = prefs.getString("dataLang.$id", null)
        val stale = lang != null && was != null && was != lang
        if (lang != null) prefs.edit().putString("dataLang.$id", lang).apply()
        if (stale) langEpoch++
        scope.launch(Dispatchers.IO) {
            if (stale) { Net.clearAll(); reloadTick++ }
            refreshAddons(); syncCatalogRows(); flushHistory(); pullTrackers()
            current?.let { p -> p.cinesenseToken?.let { Cine.saveFlags(it, p.onlyReleased); Cine.saveMaxAge(it, if (p.kid) p.kidMaxAge else null) } }
        }
    }

    fun deleteProfile(id: String) {
        profiles.firstOrNull { it.id == id }?.cinesenseToken?.let { t -> Backend.access?.let { b -> scope.launch(Dispatchers.IO) { Cine.deleteProfile(t, b) } } }
        saveJobs.remove(id)?.cancel()
        profiles = profiles.filter { it.id != id }; persistLocal(); bump()
        scope.launch(Dispatchers.IO) { Backend.remove(id) }
    }

    suspend fun createProfile(name: String, language: String, kid: Boolean = false, kidMaxAge: Int = 12, avatar: Int? = null, pin: String? = null, subs: List<String>? = null, copyAddons: Boolean = false) {
        if (profiles.size >= maxProfiles) return
        val p = Prof.create(name, language)
        // "Copy add-ons from <first profile>": same list, order and on/off state; Cinesense is personal, link() adds the new profile's own
        if (copyAddons) profiles.firstOrNull()?.addons?.filter { !it.isCinesense }?.takeIf { it.isNotEmpty() }?.let { p.addons = it }
        p.kid = kid; p.kidMaxAge = kidMaxAge
        avatar?.let { p.avatar = it }
        if (pin?.length == 4) p.pin = pin
        if (!subs.isNullOrEmpty()) { p.preferredSubs = subs; p.primarySub = subs[0]; p.secondarySub = subs.getOrNull(1); p.onlyPreferredSubs = true }
        link(p)
        if (p.kid) p.cinesenseToken?.let { Cine.saveMaxAge(it, p.kidMaxAge) }
        update(p)
    }

    suspend fun link(p: Prof) {
        if (p.cinesenseToken != null) return
        val b0 = Backend.access
        if (b0 == null) { p.cinesenseNote = "no_account"; return }
        var res = Cine.createProfile(p.name, p.language, b0)
        if (res == null) { Backend.restore(); Backend.access?.let { res = Cine.createProfile(p.name, p.language, it) } }
        val r = res
        if (r == null) { p.cinesenseNote = "failed"; return }
        p.cinesenseToken = r.first; p.appKey = r.second; p.cinesenseNote = null
        AddonClient.loadAddon("$CINESENSE/${r.first}", true)?.let { a -> p.addons = listOf(a) + p.addons.filter { !it.isCinesense } }
    }
    suspend fun retryLink() { val p = current ?: return; link(p); update(p) }

    fun changeLanguage(id: String, code: String) {
        edit(id) { it.language = code }
        prefs.edit().putString("dataLang.$id", code).apply(); langEpoch++
        if (id == currentID) { lastLang = code; AddonClient.cineLang = code; I18n.set(code) }
        val p = profiles.firstOrNull { it.id == id } ?: return
        langError = null; switchingLanguage = true
        scope.launch {
            p.cinesenseToken?.let { tok ->
                var ok = withContext(Dispatchers.IO) { Cine.saveLang(tok, code) }
                if (!ok) { delay(1000); ok = withContext(Dispatchers.IO) { Cine.saveLang(tok, code) } }
                if (!ok) langError = t("langSyncFailed")
            }
            withContext(Dispatchers.IO) { Net.clearAll() }
            if (id == currentID) withContext(Dispatchers.IO) { refreshAddons() }
            reloadTick++
            delay(if (langError == null) 900 else 2500)
            switchingLanguage = false
        }
    }

    suspend fun refreshAddons() {
        val p = current ?: return
        var changed = false
        val list = p.addons.toMutableList()
        for ((i, a) in list.withIndex()) if (!a.builtin || a.isCinesense) {
            val n = AddonClient.loadAddon(a.base, a.builtin)?.copy(disabled = a.disabled) ?: continue
            if (n != a) { list[i] = n; changed = true }
        }
        if (changed) withContext(Dispatchers.Main) { p.addons = list; update(p) }
    }

    suspend fun addAddon(url: String): Boolean {
        val a = AddonClient.loadAddon(url) ?: return false
        withContext(Dispatchers.Main) { mutate { p -> p.addons = p.addons.filter { it.base != a.base } + a } }
        return true
    }

    // ---- library / history
    fun toggleWatchlist(m: Meta) {
        Haptic.tap()
        current?.let { p -> val adding = !inWatchlist(m); scope.launch { runCatching { Trackers.watchlist(m, adding, p) } } }
        mutate { p -> val l = p.watchlist; p.watchlist = if (l.any { it.id == m.id }) l.filter { it.id != m.id } else listOf(Saved(m.id, m.type, m.name, m.poster)) + l }
    }
    fun inWatchlist(m: Meta) = current?.watchlist?.any { it.id == m.id } ?: false
    fun isFavorite(m: Meta) = current?.favorites?.any { it.id == m.id } ?: false
    private fun ev(m: Meta, fav: Boolean? = null, rating: Int? = null) = HistItem(m.imdbID, m.imdbID, if (m.type == "series") "series" else "movie", m.name, m.poster, System.currentTimeMillis().toDouble(), 0.0, 0.0, false, fav, rating)

    fun toggleFavorite(m: Meta) {
        Haptic.tap()
        val on = !isFavorite(m); val e = ev(m, fav = on)
        mutate { p ->
            p.favorites = if (on) listOf(Saved(m.id, m.type, m.name, m.poster)) + p.favorites else p.favorites.filter { it.id != m.id }
            p.pending = p.pending.filter { !(it.imdb == e.imdb && it.favorite != null) } + e
        }
        scope.launch(Dispatchers.IO) { flushHistory() }
    }
    fun rating(m: Meta) = current?.ratings?.get(m.id) ?: 0
    fun rate(m: Meta, v: Int) {
        Haptic.tap()
        val new = if (rating(m) == v) 0 else v
        mutate { p -> p.ratings = if (new == 0) p.ratings - m.id else p.ratings + (m.id to new) }
        if ((new == 3) != isFavorite(m)) toggleFavorite(m)
        val e = ev(m, rating = new)
        mutate { p -> p.pending = p.pending.filter { !(it.imdb == e.imdb && it.rating != null) } + e }
        scope.launch(Dispatchers.IO) { flushHistory() }
    }
    fun rememberLink(videoID: String, url: String) {
        if (!url.startsWith("http")) return
        mutate { p -> var m = p.lastLinks + (videoID to url); if (m.size > 60) m = m - m.keys.first(); p.lastLinks = m }
    }
    /** Forgets the resume position of an episode. It does NOT count as watched (entry removed + delete mark for sync). */
    fun clearProgress(videoID: String) { mutate { p -> p.history = p.history.filter { it.videoID != videoID }; p.histDel = HistSync.mergeDel(p.histDel, mapOf(videoID to System.currentTimeMillis().toDouble())) } }
    /** Forgets the resume position of every unfinished entry of a title (Continue watching menu). Not counted as watched. */
    fun clearProgressFor(imdb: String) { mutate { p -> val gone = p.history.filter { it.imdb == imdb && !it.completed }.map { it.videoID }; if (gone.isNotEmpty()) { p.history = p.history.filter { it.videoID !in gone }; p.histDel = HistSync.mergeDel(p.histDel, gone.associateWith { System.currentTimeMillis().toDouble() }) } } }
    fun removeFromContinue(imdb: String) { mutate { p -> p.history = p.history.map { if (it.imdb == imdb) it.copy(completed = true) else it } } }
    fun hide(m: Meta) { mutate { p -> if (p.hidden.none { it.id == m.id }) p.hidden = listOf(Saved(m.id, m.type, m.name, m.poster)) + p.hidden }; reloadTick++ }
    fun unhide(id: String) { mutate { p -> p.hidden = p.hidden.filter { it.id != id } }; reloadTick++ }
    /** A hidden title is left out everywhere it could show (APP_SPEC 6.6): hero, rows, Top 10, Continue watching, My List, search, similar,
     *  person / company pages and the profile-picker backdrop. Matched by id or by its IMDb id. */
    fun unhidden(l: List<Meta>): List<Meta> { val ids = hiddenIds(); if (ids.isEmpty()) return l; return l.filter { it.id !in ids && it.imdbID !in ids } }
    fun hiddenIds(): Set<String> = (current?.hidden ?: emptyList()).flatMap { listOf(it.id, it.id.substringBefore(":")) }.toSet()
    /** Profile picker (no profile chosen yet): titles hidden on any profile of the account. */
    fun hiddenAnyProfile(): Set<String> = profiles.flatMap { it.hidden }.flatMap { listOf(it.id, it.id.substringBefore(":")) }.toSet()
    fun isWatched(m: Meta) = current?.history?.any { it.imdb == m.imdbID && it.completed } ?: false
    fun markWatched(m: Meta) = record(m, m.id, 1.0, 1.0)

    /** Remembered source of a series (null for films). */
    fun seriesPick(m: Meta): SeriesPick? = if (m.isSeries) current?.seriesPicks?.get(m.imdbID) else null
    /** Remembers what plays for this series (stream addon / release group / quality, and a subtitle language picked by hand). Written only on change; 100 series kept. */
    fun rememberPick(m: Meta, stream: StreamItem?, sub: String?) {
        val cur = current ?: return
        if (!m.isSeries || !m.imdbID.startsWith("tt")) return
        val old = cur.seriesPicks[m.imdbID]
        var p = stream?.let { StreamPicker.makePick(it, old) } ?: old ?: SeriesPick()
        if (sub != null) p = p.copy(sub = sub)
        if (p.addon.isEmpty() && p.sub == null) return
        if (old?.copy(at = 0.0) == p.copy(at = 0.0)) return
        p = p.copy(at = System.currentTimeMillis().toDouble())
        mutate { pr -> var mp = pr.seriesPicks + (m.imdbID to p)
            if (mp.size > 100) mp.minByOrNull { it.value.at }?.key?.let { mp = mp - it }
            pr.seriesPicks = mp }
    }

    /** `watched`: seconds really played since the last call (watch-time log, sent with the queued history event). */
    fun record(meta: Meta, videoID: String, position: Double, duration: Double, watched: Double = 0.0) {
        if (duration <= 0) return
        val done = position / duration >= 0.9
        val it = HistItem(videoID, meta.imdbID, if (meta.type == "series") "series" else "movie", meta.name, meta.poster, System.currentTimeMillis().toDouble(), position, duration, done)
        val now = java.util.Calendar.getInstance()
        val day = String.format(java.util.Locale.US, "%04d-%02d-%02d", now.get(java.util.Calendar.YEAR), now.get(java.util.Calendar.MONTH) + 1, now.get(java.util.Calendar.DAY_OF_MONTH))
        mutate { p ->
            p.history = (listOf(it) + p.history.filter { h -> h.videoID != videoID }).take(200)
            // one queued event per title and day: its watch time adds up (an episode change keeps the earlier episode's event); same rule as iOS
            var secs = maxOf(0.0, watched)
            val keep = p.pending.filter { x ->
                val merge = x.imdb == it.imdb && x.favorite == null && x.rating == null && (x.day == null || x.day == day) && (x.videoID == videoID || (x.secs ?: 0.0) == 0.0)
                if (merge) secs += x.secs ?: 0.0
                !merge }
            p.pending = keep + it.copy(secs = if (secs > 0) Math.round(secs).toDouble() else null, day = day, hour = now.get(java.util.Calendar.HOUR_OF_DAY))
        }
        if (done) SmartDownloads.watched(meta, videoID)   // next episode on Wi-Fi (APP_SPEC 17.4)
    }

    private val flushLock = kotlinx.coroutines.sync.Mutex()
    suspend fun flushHistory() {
        val p = current ?: return; val t = p.cinesenseToken ?: return; val k = p.appKey ?: return
        val sent = p.pending; if (sent.isEmpty()) return
        flushLock.withLock {
            if (Cine.postHistory(t, k, sent)) {
                runCatching { Trackers.scrobble(sent, p) }
                withContext(Dispatchers.Main) { mutate { cur -> cur.pending = cur.pending.filter { x -> sent.none { it.imdb == x.imdb && it.watchedAt == x.watchedAt } } } }
            }
        }
    }
    /** Trakt / Simkl -> history + Continue watching (paused or watched in other apps). Throttled per service (15 min). Port of iOS pullTrackers. */
    private val pullLock = kotlinx.coroutines.sync.Mutex()
    suspend fun pullTrackers(force: Boolean = false) {
        if (pullLock.isLocked) return
        pullLock.withLock {
            val p = current ?: return
            val remote = ArrayList<TrackerRemote>()
            for (svc in listOf("trakt", "simkl")) runCatching { TrackerPull.pull(svc, p, force) }.getOrNull()?.let { remote.addAll(it) }
            val cur = current; if (remote.isEmpty() || cur == null || cur.id != p.id) return
            val best = HashMap<String, TrackerRemote>()
            for (r in remote) if ((best[r.videoID]?.at ?: 0.0) < r.at) best[r.videoID] = r
            val fresh = best.values.filter { r -> val h = cur.history.firstOrNull { it.videoID == r.videoID }; h == null || h.watchedAt + 60_000 < r.at }.sortedByDescending { it.at }
            if (fresh.isEmpty()) return
            val metas = HashMap<String, Meta>()
            val t = cur.cinesenseToken; val k = cur.appKey
            if (t != null && k != null) {
                val ids = fresh.distinctBy { it.imdb }.take(50).map { it.type to it.imdb }
                runCatching { Cine.metas(t, k, ids, lang) }.getOrNull()?.forEach { metas[it.id] = it }
            }
            val items = fresh.map { r ->
                val m = metas[r.imdb]
                var dur = r.runtime
                if (dur <= 0) dur = TrackerPull.runtimeSeconds(m?.runtime)
                if (dur <= 0) dur = if (r.type == "movie") 6000.0 else 2700.0
                val done = r.completed || r.progress >= 0.9
                HistItem(r.videoID, r.imdb, r.type, m?.name?.takeIf { it.isNotEmpty() } ?: r.name, m?.poster ?: "https://images.metahub.space/poster/medium/${r.imdb}/img",
                    r.at, if (done) dur else dur * r.progress, dur, done)
            }
            Trackers.markPushed(items.filter { it.completed }.map { it.videoID }, p.id)
            withContext(Dispatchers.Main) {
                mutate { pr ->
                    val h = pr.history.toMutableList()
                    for (it in items) {
                        h.removeAll { x -> x.videoID == it.videoID }
                        val i = h.indexOfFirst { x -> x.watchedAt < it.watchedAt }.let { i -> if (i < 0) h.size else i }
                        h.add(i, it)
                    }
                    pr.history = h.take(200)
                    pr.pending = pr.pending + items
                }
            }
        }
        flushHistory()
    }

    suspend fun resyncHistory() { mutate { p -> p.pending = p.pending + p.history.filter { h -> h.imdb.isNotEmpty() && p.pending.none { it.imdb == h.imdb && it.watchedAt == h.watchedAt } } }; flushHistory() }

    // ---- catalog rows
    fun catKey(a: Addon, c: CatalogDef) = "cat:${a.id}|${c.type}|${c.id}"
    fun isCineRank(c: CatalogDef): Boolean { val id = c.id.lowercase(); return listOf("top10", "rank", "netflix").any { it in id } }
    data class CatRow(val key: String, val addon: Addon, val cat: CatalogDef)

    val catalogRows: List<CatRow> get() {
        val all = addons.filter { it.has("catalog") }
        val hasCine = all.any { !it.builtin || it.isCinesense }
        val out = mutableListOf<CatRow>()
        for (a in all) {
            if (a.base == CINEMETA && hasCine) continue
            for (c in a.catalogs) if (!c.searchOnly && !c.requiresExtra) {
                if (a.isCinesense && isCineRank(c)) continue
                out += CatRow(catKey(a, c), a, c)
            }
        }
        return out
    }
    val searchCats: List<CatRow> get() {
        val out = mutableListOf<CatRow>()
        val hasCine = addons.any { !it.builtin || it.isCinesense }
        for (a in addons) {
            if (a.base == CINEMETA && hasCine) continue
            val seen = mutableSetOf<String>()
            for (c in a.catalogs) if (c.searchable && seen.add("${c.type}|${c.name ?: c.id}")) out += CatRow(catKey(a, c), a, c)
        }
        val rank = (current?.searchRows ?: emptyList()).withIndex().associate { it.value.key to it.index }
        return out.withIndex().sortedBy { rank[it.value.key] ?: (1000 + it.index) }.map { it.value }
    }
    fun searchEnabled(key: String) = current?.searchRows?.firstOrNull { it.key == key }?.on ?: true
    fun catalogLabel(c: CatalogDef, suffix: Boolean): String { val n = c.name ?: c.id; return if (suffix) n + " – " + t(if (c.type == "series") "series" else "films") else n }
    /** Resolve a home/search row key to a readable label even if it is not (yet) in [catalogRows] (stale/orphan key): show the catalog name by id, never the raw `type · id` key. */
    fun rowLabel(key: String, suffix: Boolean = false): String {
        if (key == "continue") return t("history")
        if (key == "topMovies") return t("top10MoviesToday"); if (key == "topSeries") return t("top10SeriesToday")
        if (key == "netflixMovies") return t("top10Movies") + tr(" (Netflix)", " (Netflix)"); if (key == "netflixSeries") return t("top10Series") + tr(" (Netflix)", " (Netflix)")
        if (key.startsWith("prov:")) return key.removePrefix("prov:").toIntOrNull()?.let { id -> Tmdb.providers.firstOrNull { it.first == id }?.let { pv -> tr("Top 10 · ", "Top 10 · ") + pv.second } } ?: key
        if (key.startsWith("cat:")) {
            val r = catalogRows.firstOrNull { it.key == key } ?: return catalogRows.firstOrNull { it.cat.id == key.substringAfterLast("|") }?.let { c -> catalogLabel(c.cat, suffix) + "  ·  " + c.addon.name } ?: tr("Danh mục", "Catalog")
            return catalogLabel(r.cat, suffix) + "  ·  " + r.addon.name
        }
        return key
    }

    /** The order of the enabled rows. A list that nobody has touched gets the default order; a list changed by hand is shown exactly as saved: rowsCustom
     *  says so, and in lists from before that flag it is told by the order itself, which is then not a default one (APP_SPEC 4.5). */
    fun arrangedKeys(p: Prof, keys: List<String>): List<String> = if (rowsUntouched(p, keys)) defaultOrder(rawOrder(keys), seriesFirst(p)) else keys
    private fun rowsUntouched(p: Prof, keys: List<String>): Boolean {
        if (p.rowsCustom) return false
        val raw = rawOrder(keys)
        return raw == keys || defaultOrder(raw, false) == keys || defaultOrder(raw, true) == keys
    }
    private fun rawOrder(keys: List<String>): List<String> { val on = keys.toSet(); return (HomeRow.defaults.map { it.key } + catalogRows.map { it.key }).filter { it in on } }
    private fun seriesFirst(p: Prof): Boolean { val h = p.history.take(60); return h.count { it.type == "series" } * 2 > h.size }
    /** Films/series catalogs interleaved, the two Top 10 rows split apart. */
    private fun defaultOrder(raw: List<String>, seriesFirst: Boolean): List<String> {
        val keys = raw.toMutableList()
        val types = catalogRows.associate { it.key to it.cat.type }
        val slots = keys.indices.filter { keys[it].startsWith("cat:") }
        val tlist = slots.map { types[keys[it]] ?: "" }
        val switches = tlist.zipWithNext().count { it.first != it.second }
        if (tlist.toSet().size > 1 && switches == 1) {
            val q = linkedMapOf<String, ArrayDeque<String>>()
            for (i in slots) q.getOrPut(types[keys[i]] ?: "") { ArrayDeque() }.addLast(keys[i])
            val lists = q.values.sortedByDescending { it.size }
            val merged = mutableListOf<String>()
            while (lists.any { it.isNotEmpty() }) for (l in lists) if (l.isNotEmpty()) merged += l.removeFirst()
            slots.forEachIndexed { n, i -> keys[i] = merged[n] }
        }
        val a = keys.indexOf("topMovies"); val b = keys.indexOf("topSeries")
        if (a >= 0 && b >= 0 && kotlin.math.abs(a - b) == 1) {
            keys.removeAll { it == "topMovies" || it == "topSeries" }
            val (first, second) = if (seriesFirst) "topSeries" to "topMovies" else "topMovies" to "topSeries"
            val lead = if (keys.firstOrNull() == "continue") 1 else 0
            keys.add(minOf(keys.size, lead + 3), first)
            keys.add(minOf(keys.size, lead + 10), second)
        }
        return keys
    }

    suspend fun syncCatalogRows() = withContext(Dispatchers.Main) {
        val p = current ?: return@withContext
        val cats = catalogRows; val keys = cats.map { it.key }.toSet()
        var rows = p.homeRows.filter { !it.key.startsWith("cat:") || it.key in keys }.toMutableList()
        val untouched = rowsUntouched(p, rows.filter { it.on }.map { it.key })
        for (c in cats) if (rows.none { it.key == c.key }) rows += HomeRow(c.key, true)
        // Until the user changes the list: store the default order (enabled rows first), so Settings > Catalogs lists the rows as Home shows them.
        if (cats.isNotEmpty() && untouched) rows = (defaultOrder(rawOrder(rows.filter { it.on }.map { it.key }), seriesFirst(p)).map { HomeRow(it, true) } + rows.filter { !it.on }).toMutableList()
        if (rows != p.homeRows) mutate { it.homeRows = rows }
    }
}
