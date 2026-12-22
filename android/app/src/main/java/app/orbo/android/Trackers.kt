package app.orbo.android

import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.util.Base64
import java.util.Date
import java.util.Locale
import java.util.TimeZone

class TrackerError(message: String) : Exception(message)

/** Port of Trackers.swift: Trakt (PKCE), Simkl (device/PIN), MDBList (API key), WeTrakr (device code); tokens are local to the device, like on iOS. */
object Trackers {
    val services = listOf("trakt", "simkl", "mdblist", "wetrakr")
    private const val REDIRECT = "https://orbo-tv.pages.dev/trakt/callback"   // the one https redirect registered with Trakt; that page forwards state "app.*" to orbo://trakt
    var rev by mutableIntStateOf(0)
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-trk", 0)
    private fun k(s: String, pid: String, f: String) = "trk.$s.$pid.$f"
    fun token(s: String, pid: String): String? = Backend.secureGet(k(s, pid, "token"))
    fun isLinked(s: String, pid: String) = token(s, pid) != null
    fun username(s: String, pid: String): String? = prefs.getString(k(s, pid, "user"), null)
    fun needsReauth(s: String, pid: String) = prefs.getBoolean(k(s, pid, "reauth"), false)
    fun linkedCount(pid: String) = services.count { isLinked(it, pid) }
    fun markReauth(s: String, pid: String) { prefs.edit().putBoolean(k(s, pid, "reauth"), true).apply(); rev++ }
    /** Titles pulled from a service are never pushed back as "watched" (would double the plays). */
    fun markPushed(ids: List<String>, pid: String) {
        val key = "trkDone.$pid"
        val done = (prefs.getString(key, "") ?: "").split("\n").filter { it.isNotEmpty() }.toMutableList()
        ids.forEach { if (it !in done) done.add(it) }
        prefs.edit().putString(key, done.takeLast(1500).joinToString("\n")).apply()
    }

    fun refreshToken(s: String, pid: String): String? = Backend.secureGet(k(s, pid, "refresh"))
    fun install(s: String, pid: String, token: String, refresh: String?, user: String?) = save(s, pid, token, refresh, user)
    private fun save(s: String, pid: String, token: String, refresh: String? = null, user: String?) {
        Backend.securePut(k(s, pid, "token"), token); Backend.securePut(k(s, pid, "refresh"), refresh)
        prefs.edit().putString(k(s, pid, "user"), user).putBoolean(k(s, pid, "reauth"), false).apply(); rev++
        Sync.pushTracker(pid, s)
    }
    fun disconnect(s: String, pid: String) {
        Backend.securePut(k(s, pid, "token"), null); Backend.securePut(k(s, pid, "refresh"), null)
        prefs.edit().remove(k(s, pid, "user")).remove(k(s, pid, "reauth")).apply(); rev++
        Sync.pushTracker(pid, s)
    }

    suspend fun clientID(s: String, p: Prof): String? {
        if (s == "wetrakr") return BuildConfig.WETRAKR_CLIENT_ID.ifEmpty { null }
        prefs.getString("client.$s", null)?.takeIf { it.isNotEmpty() }?.let { return it }
        val t = p.cinesenseToken ?: return null; val a = p.appKey ?: return null
        val ids = Cine.trackingKeys(t, a) ?: return null
        ids.first?.let { prefs.edit().putString("client.trakt", it).apply() }; ids.second?.let { prefs.edit().putString("client.simkl", it).apply() }
        return prefs.getString("client.$s", null)
    }

    private suspend fun send(url: String, method: String = "GET", headers: Map<String, String> = emptyMap(), body: String? = null): Pair<Int, JSONObject> {
        val (c, b) = Net.send(method, url, body, headers)
        return c to (runCatching { JSONObject(b) }.getOrDefault(JSONObject()))
    }
    private fun b64url(d: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(d)
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")

    // ---- Trakt
    private fun traktHeaders(cid: String, token: String? = null) = buildMap { put("Content-Type", "application/json"); put("trakt-api-version", "2"); put("trakt-api-key", cid); if (token != null) put("Authorization", "Bearer $token") }
    private var traktWait: CompletableDeferred<Uri?>? = null
    fun onCallback(u: Uri) { traktWait?.complete(u) }

    suspend fun connectTrakt(p: Prof) {
        val cid = clientID("trakt", p) ?: throw TrackerError("Missing Trakt client ID (Cinesense account needed)")
        val bytes = ByteArray(48).also { SecureRandom().nextBytes(it) }
        val verifier = b64url(bytes); val challenge = b64url(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))
        val state = "app." + java.util.UUID.randomUUID().toString()
        val url = "https://auth.trakt.tv/oauth/authorize?response_type=code&client_id=${enc(cid)}&redirect_uri=${enc(REDIRECT)}&state=$state&code_challenge=$challenge&code_challenge_method=S256"
        val wait = CompletableDeferred<Uri?>(); traktWait = wait
        Net.ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        val cb = withTimeoutOrNull(300_000) { wait.await() }; traktWait = null
        if (cb == null || cb.getQueryParameter("state") != state || cb.getQueryParameter("code") == null) throw TrackerError("Trakt: login cancelled")
        val body = JSONObject().put("code", cb.getQueryParameter("code")).put("client_id", cid).put("redirect_uri", REDIRECT).put("grant_type", "authorization_code").put("code_verifier", verifier).toString()
        val (st, o) = send("https://api.trakt.tv/oauth/token", "POST", traktHeaders(cid), body)
        val access = o.optString("access_token").takeIf { it.isNotEmpty() } ?: throw TrackerError("Trakt: ${o.optString("error_description").ifEmpty { "HTTP $st" }}")
        val user = runCatching { send("https://api.trakt.tv/users/settings", "GET", traktHeaders(cid, access)).second.optJSONObject("user")?.optString("username") }.getOrNull()
        save("trakt", p.id, access, o.optString("refresh_token").ifEmpty { null }, user)
    }

    suspend fun refreshTrakt(pid: String, cid: String): String? {
        val rt = Backend.secureGet(k("trakt", pid, "refresh")) ?: return null
        val (st, o) = send("https://api.trakt.tv/oauth/token", "POST", traktHeaders(cid), JSONObject().put("refresh_token", rt).put("client_id", cid).put("redirect_uri", REDIRECT).put("grant_type", "refresh_token").toString())
        val access = o.optString("access_token").takeIf { st == 200 && it.isNotEmpty() } ?: return null
        Backend.securePut(k("trakt", pid, "token"), access); o.optString("refresh_token").takeIf { it.isNotEmpty() }?.let { Backend.securePut(k("trakt", pid, "refresh"), it) }
        return access
    }

    // ---- Simkl
    class SimklPin(val flow: String, val code: String, val userCode: String, val url: String, val interval: Int)
    private val simklUA = mapOf("User-Agent" to "orbo/1.0")
    private fun simklQS(cid: String) = "client_id=${enc(cid)}&app-name=orbo&app-version=1.0"
    private fun form(m: Map<String, String>) = m.entries.joinToString("&") { "${enc(it.key)}=${enc(it.value)}" }

    suspend fun simklStart(p: Prof): SimklPin {
        val cid = clientID("simkl", p) ?: throw TrackerError("Missing Simkl client ID (Cinesense account needed)")
        val h = simklUA + ("Content-Type" to "application/x-www-form-urlencoded")
        val (st, o) = send("https://api.simkl.com/oauth2/device?${simklQS(cid)}", "POST", h, form(mapOf("client_id" to cid)))
        if (st == 200 && o.optString("device_code").isNotEmpty()) {
            val u = o.optString("verification_uri_complete").ifEmpty { o.optString("verification_uri") }.ifEmpty { "https://simkl.com/pin" }
            return SimklPin("device", o.optString("device_code"), o.optString("user_code"), u, o.optInt("interval", 5))
        }
        val (st1, o1) = send("https://api.simkl.com/oauth/pin?${simklQS(cid)}", "GET", simklUA)
        val uc = o1.optString("user_code").takeIf { st1 == 200 && it.isNotEmpty() } ?: throw TrackerError("Simkl: ${o1.optString("message").ifEmpty { o.optString("error_description").ifEmpty { "HTTP $st1" } }}")
        val u = o1.optString("verification_url").ifEmpty { o1.optString("verification_uri") }.ifEmpty { "https://simkl.com/pin" }
        return SimklPin("pin", uc, uc, u, o1.optInt("interval", 5))
    }

    /** true = linked, false = still waiting. */
    suspend fun simklCheck(p: Prof, pin: SimklPin): Boolean {
        val cid = clientID("simkl", p) ?: return false
        var access: String? = null
        if (pin.flow == "device") {
            val h = simklUA + ("Content-Type" to "application/x-www-form-urlencoded")
            val (_, o) = send("https://api.simkl.com/oauth2/token?${simklQS(cid)}", "POST", h, form(mapOf("grant_type" to "urn:ietf:params:oauth:grant-type:device_code", "client_id" to cid, "device_code" to pin.code)))
            access = o.optString("access_token").ifEmpty { null }
            val e = o.optString("error"); if (access == null && e.isNotEmpty() && e != "authorization_pending" && e != "slow_down") throw TrackerError("Simkl: ${o.optString("error_description").ifEmpty { e }}")
        } else {
            val (_, o) = send("https://api.simkl.com/oauth/pin/${pin.code}?${simklQS(cid)}", "GET", simklUA)
            if (o.optString("result") == "OK") access = o.optString("access_token").ifEmpty { null }
        }
        access ?: return false
        val h = simklUA + mapOf("Authorization" to "Bearer $access", "simkl-api-key" to cid)
        val user = runCatching { send("https://api.simkl.com/users/settings?${simklQS(cid)}", "POST", h).second.optJSONObject("user")?.optString("name") }.getOrNull()
        save("simkl", p.id, access, null, user); return true
    }

    // ---- WeTrakr (device code; access token 7 days, rotating refresh token 180 days). Same flow as iOS.
    private const val WTR = "https://api.wetrakr.com"
    private fun wtrHeaders(cid: String, token: String? = null) = buildMap { put("Content-Type", "application/json"); put("wetrakr-api-version", "1"); put("wetrakr-api-key", cid); put("User-Agent", "orbo/1.0"); if (token != null) put("Authorization", "Bearer $token") }

    suspend fun wetrakrStart(p: Prof): SimklPin {
        val cid = clientID("wetrakr", p) ?: throw TrackerError("WeTrakr: app key missing (WETRAKR_CLIENT_ID)")
        val (st, o) = send("$WTR/oauth/device/code", "POST", wtrHeaders(cid), JSONObject().put("client_id", cid).toString())
        val code = o.optString("device_code").takeIf { st == 200 && it.isNotEmpty() } ?: throw TrackerError("WeTrakr: ${o.optString("message").ifEmpty { o.optString("error").ifEmpty { "HTTP $st" } }}")
        return SimklPin("wetrakr", code, o.optString("user_code"), o.optString("verification_url").ifEmpty { o.optString("verification_uri") }.ifEmpty { "https://wetrakr.com/activate" }, o.optInt("interval", 5))
    }

    /** true = linked, false = still waiting. */
    suspend fun wetrakrCheck(p: Prof, pin: SimklPin): Boolean {
        val cid = clientID("wetrakr", p) ?: return false
        val (st, o) = send("$WTR/oauth/device/token", "POST", wtrHeaders(cid), JSONObject().put("code", pin.code).put("client_id", cid).toString())
        if (st == 400 || st == 429) return false   // pending / slow down
        val access = o.optString("access_token").takeIf { st == 200 && it.isNotEmpty() } ?: throw TrackerError(when (st) { 410 -> "WeTrakr: code expired"; 418 -> "WeTrakr: access denied"; else -> "WeTrakr: HTTP $st" })
        val user = runCatching { val j = send("$WTR/account/settings", "GET", wtrHeaders(cid, access)).second; val u = j.optJSONObject("user") ?: j
            u.optString("username").ifEmpty { u.optString("slug").ifEmpty { u.optString("name") } }.ifEmpty { null } }.getOrNull()
        save("wetrakr", p.id, access, o.optString("refresh_token").ifEmpty { null }, user); return true
    }

    private suspend fun refreshWetrakr(pid: String, cid: String): String? {
        val rt = Backend.secureGet(k("wetrakr", pid, "refresh")) ?: return null
        val (st, o) = send("$WTR/oauth/token/refresh", "POST", wtrHeaders(cid), JSONObject().put("refresh_token", rt).toString())
        val access = o.optString("access_token").takeIf { st == 200 && it.isNotEmpty() } ?: return null
        Backend.securePut(k("wetrakr", pid, "token"), access); o.optString("refresh_token").takeIf { it.isNotEmpty() }?.let { Backend.securePut(k("wetrakr", pid, "refresh"), it) }   // rotated
        Sync.pushTracker(pid, "wetrakr")
        return access
    }

    private suspend fun importWetrakr(p: Prof, token: String, appKey: String): Int {
        val cid = clientID("wetrakr", p) ?: return 0; var tok = token("wetrakr", p.id) ?: return 0
        val events = ArrayList<HistItem>()
        fun imdb(o: JSONObject?) = o?.optString("imdb")?.takeIf { it.isNotEmpty() }
        for (target in listOf("movies", "episodes")) {
            var after: String? = null
            for (page in 0 until 40) {
                var url = "$WTR/sync/tracking/watched/history/$target?compact=true&limit=5000"; if (after != null) url += "&after=${enc(after)}"
                val res = withContext(Dispatchers.IO) { runCatching { val rb = okhttp3.Request.Builder().url(url); wtrHeaders(cid, tok).forEach { (a, b) -> rb.header(a, b) }
                    Net.client.newCall(rb.build()).execute().use { Triple(it.code, it.body?.string() ?: "", it.header("X-Pagination-Next")) } }.getOrNull() } ?: throw TrackerError("WeTrakr: no connection")
                if (res.first == 401) { val n = refreshWetrakr(p.id, cid); if (n != null) { tok = n; continue } }
                if (res.first != 200) throw TrackerError("WeTrakr: HTTP ${res.first}")
                val rows = runCatching { JSONArray(res.second) }.getOrDefault(JSONArray())
                for (i in 0 until rows.length()) { val x = rows.optJSONObject(i) ?: continue; val at = parseWhen(x.optString("watched_at").ifEmpty { x.optString("tracked_at") })
                    if (target == "movies") { val id = imdb(x.optJSONObject("ids")) ?: imdb(x.optJSONObject("movie")?.optJSONObject("ids")) ?: continue
                        events.add(HistItem(id, id, "movie", "", null, at, 1.0, 1.0, true)) }
                    else { val ep = x.optJSONObject("episode")
                        val id = imdb(x.optJSONObject("show_ids")) ?: imdb(ep?.optJSONObject("show")?.optJSONObject("ids")) ?: continue
                        val s = if (x.has("season_number")) x.optInt("season_number") else ep?.takeIf { it.has("season_number") }?.optInt("season_number") ?: continue
                        val n = if (x.has("number")) x.optInt("number") else ep?.takeIf { it.has("number") }?.optInt("number") ?: continue
                        events.add(HistItem("$id:$s:$n", id, "series", "", null, at, 1.0, 1.0, true)) } }
                after = res.third?.takeIf { it.isNotEmpty() }
                if (after == null || rows.length() == 0) break
            }
        }
        var i = 0
        while (i < events.size) { Cine.postHistory(token, appKey, events.subList(i, minOf(i + 500, events.size))); i += 500 }
        return events.size
    }

    /** WeTrakr's shape of the same history: status "watched" + tracked_at on every item. */
    private fun wetrakrHistoryBody(ev: List<HistItem>): JSONObject {
        val movies = JSONArray(); val shows = LinkedHashMap<String, LinkedHashMap<Int, JSONArray>>()
        for (e in ev) {
            val at = iso(e.watchedAt)
            if (e.type == "movie") { movies.put(JSONObject().put("ids", JSONObject().put("imdb", e.imdb)).put("status", "watched").put("tracked_at", at)); continue }
            val p = e.videoID.split(":"); if (p.size < 3) continue
            val s = p[p.size - 2].toIntOrNull() ?: continue; val n = p.last().toIntOrNull() ?: continue
            shows.getOrPut(e.imdb) { LinkedHashMap() }.getOrPut(s) { JSONArray() }.put(JSONObject().put("number", n).put("status", "watched").put("tracked_at", at))
        }
        val sh = JSONArray(); for ((imdb, seasons) in shows) sh.put(JSONObject().put("ids", JSONObject().put("imdb", imdb)).put("seasons", JSONArray().also { a -> for ((n, eps) in seasons) a.put(JSONObject().put("number", n).put("episodes", eps)) }))
        return JSONObject().put("movies", movies).put("shows", sh)
    }

    // ---- MDBList
    suspend fun connectMDB(p: Prof, key: String) {
        val k0 = key.trim(); if (k0.isEmpty()) throw TrackerError("API key?")
        val (st, o) = send("https://api.mdblist.com/user?apikey=${enc(k0)}")
        if (st != 200) throw TrackerError("MDBList: API key invalid (HTTP $st)")
        save("mdblist", p.id, k0, null, o.optString("username").ifEmpty { null })
        App.prefs.edit().putString("mdblistKey", k0).apply()
    }

    // ---- one-time import into Cinesense
    suspend fun importOnce(svc: String, p: Prof): Int {
        val t = p.cinesenseToken ?: return 0; val a = p.appKey ?: return 0; val tok = token(svc, p.id) ?: return 0
        if (svc == "mdblist") return importMDB(tok, t, a)
        if (svc == "wetrakr") return importWetrakr(p, t, a)
        val cid = clientID(svc, p) ?: throw TrackerError("Missing client ID")
        return Cine.importToken(svc, t, a, tok, cid) ?: 0
    }

    private fun parseWhen(s: String?): Double {
        if (s.isNullOrEmpty()) return System.currentTimeMillis().toDouble()
        for (f in listOf("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", "yyyy-MM-dd'T'HH:mm:ss'Z'")) runCatching { SimpleDateFormat(f, Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.parse(s)?.time?.toDouble() }.getOrNull()?.let { return it }
        return System.currentTimeMillis().toDouble()
    }

    private suspend fun importMDB(key: String, token: String, appKey: String): Int {
        val events = ArrayList<HistItem>()
        fun imdb(o: JSONObject?) = o?.optJSONObject("ids")?.optString("imdb")?.takeIf { it.isNotEmpty() }
        for (kind in listOf("movie", "episode")) {
            var cursor: String? = null
            for (page in 0 until 40) {
                var url = "https://api.mdblist.com/sync/watched?apikey=${enc(key)}&mediatype=$kind&limit=1000"; if (cursor != null) url += "&cursor=${enc(cursor)}"
                val (st, o) = send(url); if (st != 200) throw TrackerError("MDBList: HTTP $st")
                val movies = o.optJSONArray("movies") ?: JSONArray()
                for (i in 0 until movies.length()) { val m = movies.optJSONObject(i) ?: continue; val id = imdb(m.optJSONObject("movie")) ?: continue
                    events.add(HistItem(id, id, "movie", "", null, parseWhen(m.optString("watched_at").ifEmpty { m.optString("last_watched_at") }), 1.0, 1.0, true)) }
                val eps = o.optJSONArray("episodes") ?: JSONArray()
                for (i in 0 until eps.length()) { val e = eps.optJSONObject(i) ?: continue; val ep = e.optJSONObject("episode") ?: continue; val id = imdb(ep.optJSONObject("show")) ?: continue
                    if (!ep.has("season") || !ep.has("number")) continue
                    events.add(HistItem("$id:${ep.optInt("season")}:${ep.optInt("number")}", id, "series", "", null, parseWhen(e.optString("watched_at").ifEmpty { e.optString("last_watched_at") }), 1.0, 1.0, true)) }
                cursor = o.optJSONObject("pagination")?.optString("next_cursor")?.takeIf { it.isNotEmpty() }
                if (cursor == null) break
            }
        }
        var i = 0
        while (i < events.size) { Cine.postHistory(token, appKey, events.subList(i, minOf(i + 500, events.size))); i += 500 }
        return events.size
    }

    // ---- push watched titles and ratings
    private fun iso(ms: Double) = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(ms.toLong()))
    private fun historyBody(ev: List<HistItem>): JSONObject {
        val movies = JSONArray(); val shows = LinkedHashMap<String, LinkedHashMap<Int, JSONArray>>()
        for (e in ev) {
            val at = iso(e.watchedAt)
            if (e.type == "movie") { movies.put(JSONObject().put("ids", JSONObject().put("imdb", e.imdb)).put("watched_at", at)); continue }
            val p = e.videoID.split(":"); if (p.size < 3) continue
            val s = p[p.size - 2].toIntOrNull() ?: continue; val n = p.last().toIntOrNull() ?: continue
            shows.getOrPut(e.imdb) { LinkedHashMap() }.getOrPut(s) { JSONArray() }.put(JSONObject().put("number", n).put("watched_at", at))
        }
        val sh = JSONArray(); for ((imdb, seasons) in shows) sh.put(JSONObject().put("ids", JSONObject().put("imdb", imdb)).put("seasons", JSONArray().also { a -> for ((n, eps) in seasons) a.put(JSONObject().put("number", n).put("episodes", eps)) }))
        return JSONObject().put("movies", movies).put("shows", sh)
    }
    private fun ratingBody(ev: List<HistItem>): JSONObject {
        val movies = JSONArray(); val shows = JSONArray()
        for (e in ev) { val o = JSONObject().put("ids", JSONObject().put("imdb", e.imdb)); val r = e.rating ?: 0; if (r > 0) o.put("rating", mapOf(1 to 1, 2 to 8, 3 to 10)[r] ?: 8); if (e.type == "movie") movies.put(o) else shows.put(o) }
        return JSONObject().put("movies", movies).put("shows", shows)
    }

    suspend fun scrobble(events: List<HistItem>, p: Prof) {
        val doneKey = "trkDone.${p.id}"
        val done = (prefs.getString(doneKey, "") ?: "").split("\n").filter { it.isNotEmpty() }.toMutableList()
        val watched = events.filter { it.completed && it.imdb.isNotEmpty() && it.videoID !in done }
        val rated = events.filter { it.rating != null && it.imdb.isNotEmpty() }
        if (watched.isEmpty() && rated.isEmpty()) return
        try {
            for (svc in services) if (isLinked(svc, p.id)) {
                if (watched.isNotEmpty()) { if (svc == "wetrakr") push(svc, p, "/sync/tracking", wetrakrHistoryBody(watched)) else push(svc, p, "/sync/history", historyBody(watched)) }
                val set = rated.filter { (it.rating ?: 0) > 0 }; val clear = rated.filter { it.rating == 0 }
                if (set.isNotEmpty()) push(svc, p, "/sync/ratings", ratingBody(set)); if (clear.isNotEmpty()) push(svc, p, "/sync/ratings/remove", ratingBody(clear))
            }
        } finally { done.addAll(watched.map { it.videoID }); prefs.edit().putString(doneKey, done.takeLast(1500).joinToString("\n")).apply() }
    }

    /** "My List" -> Trakt watchlist (Trakt only). */
    suspend fun watchlist(m: Meta, add: Boolean, p: Prof) {
        val imdb = m.id.substringBefore(":")
        if (!imdb.startsWith("tt") || !isLinked("trakt", p.id)) return
        val o = JSONObject().put("ids", JSONObject().put("imdb", imdb))
        push("trakt", p, if (add) "/sync/watchlist" else "/sync/watchlist/remove", JSONObject().put(if (m.type == "movie") "movies" else "shows", org.json.JSONArray().put(o)))
    }

    private suspend fun push(svc: String, p: Prof, path: String, body: JSONObject) {
        var tok = token(svc, p.id) ?: return
        for (attempt in 0..1) {
            val url: String; var h: Map<String, String> = mapOf("Content-Type" to "application/json")
            when (svc) {
                "trakt" -> { val cid = clientID("trakt", p) ?: return; url = "https://api.trakt.tv$path"; h = traktHeaders(cid, tok) }
                "simkl" -> { val cid = clientID("simkl", p) ?: return; url = "https://api.simkl.com$path?${simklQS(cid)}"; h = h + simklUA + mapOf("Authorization" to "Bearer $tok", "simkl-api-key" to cid) }
                "wetrakr" -> { val cid = clientID("wetrakr", p) ?: return; url = "$WTR$path"; h = wtrHeaders(cid, tok) }
                else -> url = "https://api.mdblist.com$path?apikey=${enc(tok)}"
            }
            val st = runCatching { Net.send("POST", url, body.toString(), h).first }.getOrNull() ?: return
            if (st == 401 || st == 403) {
                if (svc == "trakt" && attempt == 0) { val cid = clientID("trakt", p); val n = cid?.let { refreshTrakt(p.id, it) }; if (n != null) { tok = n; continue } }
                if (svc == "wetrakr" && attempt == 0) { val cid = clientID("wetrakr", p); val n = cid?.let { refreshWetrakr(p.id, it) }; if (n != null) { tok = n; continue } }
                // Simkl also answers 401/403 to a single odd request while the sign-in is fine: only a failing account check means "expired"
                if (svc == "simkl") { val cid = clientID("simkl", p); val ok = cid != null && (runCatching { Net.send("POST", "https://api.simkl.com/users/settings?${simklQS(cid)}", "", simklUA + mapOf("Authorization" to "Bearer $tok", "simkl-api-key" to cid)).first }.getOrNull() == 200); if (ok) return }
                prefs.edit().putBoolean(k(svc, p.id, "reauth"), true).apply(); return
            }
            return
        }
    }
}
