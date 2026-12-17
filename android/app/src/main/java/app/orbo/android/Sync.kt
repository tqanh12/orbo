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
                            if (svc == "mdblist") App.prefs.edit().putString("mdblistKey", acct).apply()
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
