package app.orbo.android

import org.json.JSONObject

/** Account sync of tracker logins and debrid keys through the profile row (APP_SPEC: trackerSecrets / debridKeys). */
object Sync {
    @Volatile var applying = false
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-sync", 0)
    private fun mk(svc: String, pid: String) = "sync.trk.$svc.$pid.token"

    private fun secrets(p: Prof): JSONObject = p.j.optJSONObject("trackerSecrets") ?: JSONObject()

    /** A tracker was linked / refreshed / unlinked on this device: mirror the local state into the profile. */
    fun pushTracker(pid: String, svc: String) {
        if (applying) return
        val tok = Trackers.token(svc, pid)
        App.edit(pid) { p ->
            val s = secrets(p)
            if (svc == "mdblist") {   // the login is also the key of the extra ratings
                val o = p.j.optJSONObject("prefs") ?: JSONObject(); val old = s.optJSONObject(svc)?.optString("token")
                if (tok != null) o.put("mdblistKey", tok) else if (old != null && o.optString("mdblistKey") == old) o.remove("mdblistKey")
                p.j.put("prefs", o); if (pid == App.currentID) { SettingsSync.apply(p); SettingsSync.applyRatingsKey(p) }
            }
            if (tok == null) { s.remove(svc); prefs.edit().remove(mk(svc, pid)).apply() }
            else { s.put(svc, JSONObject().put("token", tok).put("refresh", Trackers.refreshToken(svc, pid) ?: "").put("user", Trackers.username(svc, pid) ?: "")); prefs.edit().putString(mk(svc, pid), tok).apply() }
            p.j.put("trackerSecrets", s)
            p.linkedServices = Trackers.services.filter { Trackers.token(it, pid) != null }
        }
    }

    /** After the profiles were pulled from the account. */
    fun reconcile(profiles: List<Prof>) {
        applying = true
        try {
            for (p in profiles) {
                val s = secrets(p); var changed = false
                for (svc in Trackers.services) {
                    val acct = s.optJSONObject(svc)?.optString("token")?.takeIf { it.isNotEmpty() }
                    val local = Trackers.token(svc, p.id); val matched = prefs.getString(mk(svc, p.id), null)
                    if (acct != null) {
                        if (local != acct) {
                            val o = s.getJSONObject(svc)
                            Trackers.install(svc, p.id, acct, o.optString("refresh").ifEmpty { null }, o.optString("user").ifEmpty { null })
                            if (svc == "mdblist" && p.id == App.currentID) App.prefs.edit().putString("mdblistKey", acct).apply()
                        }
                        prefs.edit().putString(mk(svc, p.id), acct).apply()
                    } else if (local != null) {
                        if (matched == local) { Trackers.disconnect(svc, p.id); prefs.edit().remove(mk(svc, p.id)).apply() }   // removed on another device
                        else { s.put(svc, JSONObject().put("token", local).put("refresh", Trackers.refreshToken(svc, p.id) ?: "").put("user", Trackers.username(svc, p.id) ?: "")); prefs.edit().putString(mk(svc, p.id), local).apply(); changed = true }
                    }
                }
                if (changed) { p.j.put("trackerSecrets", s); App.edit(p.id) { it.j.put("trackerSecrets", s) } }
            }
        } finally { applying = false }
    }

    // ---- debrid keys: per profile, loaded into the device store when the profile is selected
    fun debridKeys(p: Prof): JSONObject = p.j.optJSONObject("debridKeys") ?: JSONObject()

    fun pushDebrid(svc: String, key: String) {
        if (applying) return
        App.mutate { p -> val d = debridKeys(p); if (key.isBlank()) d.remove(svc) else d.put(svc, key); p.j.put("debridKeys", d) }
    }

    /** Called when a profile is selected and after every pull: make the device keys equal the current profile's. */
    fun applyDebrid(p: Prof) {
        applying = true
        try {
            var d = debridKeys(p)
            if (d.length() == 0 && !App.prefs.getBoolean("debridMigrated", false)) {   // first run after the update: the device keys go into the first selected profile
                val m = JSONObject(); Debrid.services.map { it.first }.forEach { s -> Debrid.key(s)?.let { m.put(s, it) } }
                App.prefs.edit().putBoolean("debridMigrated", true).apply()
                if (m.length() > 0) { App.edit(p.id) { it.j.put("debridKeys", m) }; d = m }
            }
            for (svc in Debrid.services.map { it.first }) {
                val v = d.optString(svc).ifEmpty { null }
                if (Debrid.key(svc) != v) Debrid.setKey(svc, v ?: "")
            }
        } finally { applying = false }
    }
}

/** Settings sync (Cane 19/12, APP_SPEC 9.11): every setting follows the profile to every device and platform, language
 *  included (Cane 21/12: one language per profile on every device). Screens keep using their usual `App.prefs` keys; this copies
 *  them into the profile's `prefs` object (uploaded with the normal 4 s profile save, no extra request) and writes the
 *  profile's values back when a profile is picked or the account is pulled. Same keys as iOS UserDefaults and web.
 *  Not synced: external player, notifications, downloads/storage, TV-only layout switches. */
object SettingsSync {
    val bools = setOf("autoNext", "autoSkipIntro", "downmixStereo", "showTitles", "hideSubStreams", "askDownloadSubs", "sub_autoSync", "sub_stripSDH",
        "sub_forced", "sub_bold", "sub_outline", "sub_shadow", "sub2_bold", "sub2_italic", "bilingual",
        "rate_imdb", "rate_tomatoes", "rate_tomatoesaudience", "rate_metacritic", "rate_trakt", "rate_letterboxd", "rate_tmdb")
    val floats = setOf("subSize", "subPos", "sub2_size", "sub_textOp", "sub_bgOp")
    val ints = setOf("sub_syncTol")
    val strs = setOf("audioLang", "sub_font", "sub_color", "sub_bg", "sub2_color", "sub2_pos", "mdblistKey")
    val all = bools + floats + ints + strs

    /** Synced keys this device has a value for, as JSON values (numbers as Double, like iOS). */
    private fun local(): Map<String, Any> {
        val r = mutableMapOf<String, Any>()
        for ((k, v) in App.prefs.all) if (k in all && v != null) r[k] = when (v) { is Float -> v.toDouble(); is Int -> v.toDouble(); is Long -> v.toDouble(); else -> v }
        return r
    }
    private fun same(a: Any?, b: Any?) = if (a is Number && b is Number) a.toDouble() == b.toDouble() else a == b

    /** Writes the profile's values into this device's prefs (only those that differ). */
    fun apply(p: Prof) {
        val o = p.j.optJSONObject("prefs") ?: return
        val cur = App.prefs.all
        val e = App.prefs.edit(); var n = 0
        for (k in o.keys()) {
            if (k !in all) continue
            val v = o.opt(k)
            if (cur[k] != null && same(cur[k], v)) continue
            when {
                k in bools && v is Boolean -> { e.putBoolean(k, v); n++ }
                k in floats && v is Number -> { e.putFloat(k, v.toFloat()); n++ }
                k in ints && v is Number -> { e.putInt(k, v.toInt()); n++ }
                k in strs && v is String -> { e.putString(k, v); n++ }
            }
        }
        if (n > 0) e.apply()
    }

    /** Another profile is opened: what the previous one left on this device must not become this one's settings. */
    fun clearOthers(p: Prof) {
        val o = p.j.optJSONObject("prefs"); val e = App.prefs.edit()
        for (k in all) if (o?.has(k) != true && App.prefs.contains(k)) e.remove(k)
        e.apply()
    }

    /** The MDBList key belongs to the profile: its own ratings key, else the key of its MDBList login, else none. */
    fun applyRatingsKey(p: Prof) {
        if (p.j.optJSONObject("prefs")?.has("mdblistKey") == true) return   // `apply` has written it
        val k = p.j.optJSONObject("trackerSecrets")?.optJSONObject("mdblist")?.optString("token").orEmpty()
        if (k.isEmpty()) App.prefs.edit().remove("mdblistKey").apply() else App.prefs.edit().putString("mdblistKey", k).apply()
    }

    /** One time: the MDBList key and the rating switches used to be one per device, shown in every profile. They go to the profile that
     *  has the key as its login, else to the first profile, never to whichever profile happens to be opened now. */
    fun settleRatingsKey() {
        if (App.prefs.getBoolean("mdbKeyPerProfile", false)) return
        val found = App.prefs.all.filter { (k, v) -> (k == "mdblistKey" && v is String && v.isNotEmpty()) || (k.startsWith("rate_") && k in bools && v is Boolean) }
        val e = App.prefs.edit().putBoolean("mdbKeyPerProfile", true).remove("mdblistKey"); found.keys.forEach { e.remove(it) }; e.apply()
        val key = found["mdblistKey"]
        val owner = App.profiles.firstOrNull { key != null && it.j.optJSONObject("trackerSecrets")?.optJSONObject("mdblist")?.optString("token") == key } ?: App.profiles.firstOrNull() ?: return
        if (found.isNotEmpty()) App.edit(owner.id) { p -> val o = p.j.optJSONObject("prefs") ?: JSONObject(); for ((k, v) in found) if (!o.has(k)) o.put(k, v); p.j.put("prefs", o) }
    }

    /** Copies this device's values into the profile; true when something changed (caller saves). */
    fun capture(p: Prof): Boolean {
        val o = p.j.optJSONObject("prefs") ?: JSONObject()
        var changed = false
        for ((k, v) in local()) if (!o.has(k) || !same(o.opt(k), v)) { o.put(k, v); changed = true }
        if (changed) p.j.put("prefs", o)
        return changed
    }
}
