package app.orbo.android

import kotlinx.coroutines.sync.withLock
import android.content.Context
import android.content.SharedPreferences
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import org.json.JSONArray
import org.json.JSONObject

enum class AuthFail { Invalid, NotConfirmed, Exists, Weak, Rate, Network, Unavailable, Other }
class AuthException(val kind: AuthFail, val msg: String = "") : Exception(msg)

/** Supabase GoTrue + PostgREST over plain HTTP (same project/rows as iOS and web). */
object Backend {
    private val url get() = BuildConfig.SUPABASE_URL
    private val anon get() = BuildConfig.SUPABASE_ANON_KEY
    val configured get() = url.isNotEmpty() && anon.isNotEmpty()
    var access: String? = null
    var email: String? = null
    private lateinit var secure: SharedPreferences

    fun init(c: Context) {
        secure = runCatching {
            val key = MasterKey.Builder(c).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build()
            EncryptedSharedPreferences.create(c, "orbo-secure", key, EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV, EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM)
        }.getOrElse { c.getSharedPreferences("orbo-secure-fallback", 0) }
    }
    fun secureGet(k: String): String? = secure.getString(k, null)
    fun securePut(k: String, v: String?) { secure.edit().also { if (v == null) it.remove(k) else it.putString(k, v) }.apply() }

    private fun headers(token: String? = access) = buildMap {
        put("apikey", anon)
        val b = token ?: if (anon.startsWith("eyJ")) anon else null
        if (b != null) put("Authorization", "Bearer $b")
    }

    private fun fail(code: Int, body: String): AuthException {
        val o = runCatching { JSONObject(body) }.getOrNull()
        val c = (o?.str("error_code") ?: o?.str("code") ?: "").lowercase(); val m = (o?.str("msg") ?: o?.str("error_description") ?: o?.str("message") ?: "")
        return when {
            code == 0 -> AuthException(AuthFail.Network)
            code == 429 || "rate" in c -> AuthException(AuthFail.Rate)
            "invalid_credentials" in c || "invalid login" in m.lowercase() -> AuthException(AuthFail.Invalid)
            "email_not_confirmed" in c -> AuthException(AuthFail.NotConfirmed)
            "user_already_exists" in c || "already registered" in m.lowercase() -> AuthException(AuthFail.Exists)
            "weak_password" in c -> AuthException(AuthFail.Weak)
            code >= 500 -> AuthException(AuthFail.Unavailable)
            else -> AuthException(AuthFail.Other, m.ifEmpty { "HTTP $code" })
        }
    }

    private fun adopt(o: JSONObject): String? {
        val t = o.str("access_token") ?: return null
        access = t
        o.str("refresh_token")?.let { securePut("sb.refresh", it) }
        email = o.optJSONObject("user")?.str("email") ?: email
        return email
    }

    /** One refresh at a time (23/12): refresh tokens rotate, so two parallel refreshes (boot retry + a 401 retry + foreground refresh) made the second one use an
     *  already-used token, get refused and wipe the saved session: the TV signed itself out. The second caller now waits and refreshes with the new token. */
    private val restoreLock = kotlinx.coroutines.sync.Mutex()
    suspend fun restore(): String? = restoreLock.withLock { restoreOnce() }

    private suspend fun restoreOnce(): String? {
        val rt = secureGet("sb.refresh") ?: return null
        val (c, b) = Net.send("POST", "$url/auth/v1/token?grant_type=refresh_token", JSONObject().put("refresh_token", rt).toString(), headers(null), 20)
        if (c == 0) return email ?: Net.ctx.getSharedPreferences("orbo", 0).getString("email", null)
        // the server refused the saved session (revoked / expired / used elsewhere): forget it so the app asks to sign in again,
        // like iOS. It used to keep showing the cached profile list for good, never reaching the account (Cane 19/12: 2nd profile missing)
        if (c in 400..403) { securePut("sb.refresh", null); access = null; return null }
        val o = runCatching { JSONObject(b) }.getOrNull() ?: return null
        val e = if (c == 200) adopt(o) else null
        if (e != null) Net.ctx.getSharedPreferences("orbo", 0).edit().putString("email", e).apply()
        return e
    }

    suspend fun signIn(e: String, pw: String): String {
        val (c, b) = Net.send("POST", "$url/auth/v1/token?grant_type=password", JSONObject().put("email", e).put("password", pw).toString(), headers(null), 20)
        if (c != 200) throw fail(c, b)
        return adopt(JSONObject(b)) ?: e
    }

    /** true = signed in; false = email confirmation needed. */
    suspend fun signUp(e: String, pw: String): Boolean {
        val (c, b) = Net.send("POST", "$url/auth/v1/signup?redirect_to=orbo://auth", JSONObject().put("email", e).put("password", pw).toString(), headers(null), 20)
        if (c !in 200..299) throw fail(c, b)
        return adopt(JSONObject(b)) != null
    }

    suspend fun resetPassword(e: String) {
        val (c, b) = Net.send("POST", "$url/auth/v1/recover?redirect_to=orbo://auth", JSONObject().put("email", e).toString(), headers(null), 20)
        if (c !in 200..299) throw fail(c, b)
    }

    suspend fun updatePassword(token: String, pw: String) {
        val (c, b) = Net.send("PUT", "$url/auth/v1/user", JSONObject().put("password", pw).toString(), headers(token), 20)
        if (c !in 200..299) throw fail(c, b)
    }

    suspend fun signInWithIdToken(idToken: String): String {
        val (c, b) = Net.send("POST", "$url/auth/v1/token?grant_type=id_token", JSONObject().put("provider", "google").put("id_token", idToken).toString(), headers(null), 20)
        if (c != 200) throw fail(c, b)
        return adopt(JSONObject(b)) ?: ""
    }

    /** Session from a deep link orbo://auth#access_token=...&refresh_token=... */
    suspend fun adoptTokens(a: String, r: String?): String? {
        access = a; r?.let { securePut("sb.refresh", it) }
        val (c, b) = Net.send("GET", "$url/auth/v1/user", null, headers(a), 20)
        if (c == 200) { email = JSONObject(b).str("email"); Net.ctx.getSharedPreferences("orbo", 0).edit().putString("email", email).apply() }
        return email
    }

    /** TV QR login (APP_SPEC 16.2): exchange the one-time magic-link hash the phone approved for this device's own session. */
    suspend fun verifyTokenHash(hash: String): String {
        val (c, b) = Net.send("POST", "$url/auth/v1/verify", JSONObject().put("type", "magiclink").put("token_hash", hash).toString(), headers(null), 20)
        if (c != 200) throw fail(c, b)
        val e = adopt(JSONObject(b)) ?: throw AuthException(AuthFail.Other, "no session")
        Net.ctx.getSharedPreferences("orbo", 0).edit().putString("email", e).apply()
        return e
    }

    suspend fun signOut() {
        Net.send("POST", "$url/auth/v1/logout?scope=local", "{}", headers(), 10)
        access = null; email = null; securePut("sb.refresh", null)
    }

    /** GoTrue logout with a scope: "global" (every device, this one too) or "others" (APP_SPEC 9.10). Refreshes once on 401. */
    suspend fun signOutScope(scope: String) {
        var (c, b) = Net.send("POST", "$url/auth/v1/logout?scope=$scope", "{}", headers(), 20)
        if (c == 401 && restore() != null) Net.send("POST", "$url/auth/v1/logout?scope=$scope", "{}", headers(), 20).also { c = it.first; b = it.second }
        if (c !in 200..299) throw fail(c, b)
        if (scope == "global") { access = null; securePut("sb.refresh", null) }
    }

    /** PostgREST RPC with the user's token; refreshes once on 401; 404 (function not installed) -> Unavailable. Returns the raw body. */
    suspend fun rpc(fn: String, args: JSONObject = JSONObject()): String {
        var (c, b) = Net.send("POST", "$url/rest/v1/rpc/$fn", args.toString(), headers(), 20)
        if (c == 401 && restore() != null) Net.send("POST", "$url/rest/v1/rpc/$fn", args.toString(), headers(), 20).also { c = it.first; b = it.second }
        if (c == 404) throw AuthException(AuthFail.Unavailable)
        if (c !in 200..299) throw fail(c, b)
        return b
    }

    /** Change the signed-in account's password (APP_SPEC 9.10). */
    suspend fun changePassword(pw: String) {
        var (c, b) = Net.send("PUT", "$url/auth/v1/user", JSONObject().put("password", pw).toString(), headers(), 20)
        if (c == 401 && restore() != null) Net.send("PUT", "$url/auth/v1/user", JSONObject().put("password", pw).toString(), headers(), 20).also { c = it.first; b = it.second }
        if (c !in 200..299) throw fail(c, b)
    }

    suspend fun loadProfiles(): List<JSONObject>? {
        // without a user token PostgREST answers 200 [] (row security): that is "unknown", never "no profiles"
        if (access == null) return null
        val (c, b) = Net.send("GET", "$url/rest/v1/profiles?select=data&order=updated_at.asc", null, headers() + mapOf("Cache-Control" to "no-cache"), 20)
        if (c != 200) return null
        return runCatching { JSONArray(b).objs().mapNotNull { it.optJSONObject("data") } }.getOrNull()
    }

    suspend fun save(p: Prof): Boolean {
        val row = JSONObject().put("id", p.id.lowercase()).put("data", p.j).put("updated_at", java.time.Instant.now().toString())
        val (c, _) = Net.send("POST", "$url/rest/v1/profiles", JSONArray().put(row).toString(), headers() + mapOf("Prefer" to "resolution=merge-duplicates,return=minimal"), 20)
        return c in 200..299
    }

    suspend fun remove(id: String) { Net.send("DELETE", "$url/rest/v1/profiles?id=eq.${id.lowercase()}", null, headers(), 20) }
}

/** Cinesense HTTP API (see Cinesense.swift). */
object Cine {
    private val sent get() = Net.ctx.getSharedPreferences("orbo-cine-sent", 0)
    private fun msg(b: String, c: Int) = runCatching { JSONObject(b).optString("error").ifEmpty { null } }.getOrNull() ?: "HTTP $c"
    private fun bearer(k: String) = mapOf("Authorization" to "Bearer $k")

    suspend fun createProfile(name: String, lang: String, bearerToken: String): Pair<String, String>? {
        val (c, b) = Net.send("POST", "$CINESENSE/api/app/profiles", JSONObject().put("name", name).put("lang", lang).toString(), bearer(bearerToken))
        if (c != 200) return null
        val o = JSONObject(b); val t = o.str("token") ?: return null; val k = o.str("appKey") ?: return null
        return t to k
    }
    suspend fun deleteProfile(token: String, bearerToken: String) { Net.send("DELETE", "$CINESENSE/api/app/profiles/$token", null, bearer(bearerToken)) }

    suspend fun metas(token: String, appKey: String, items: List<Pair<String, String>>, lang: String): List<Meta>? {
        val body = JSONObject().put("items", items.take(50).toJsonArr { JSONObject().put("type", it.first).put("id", it.second) }).put("lang", lang)
        val (c, b) = Net.send("POST", "$CINESENSE/api/$token/metas", body.toString(), bearer(appKey), 40)
        if (c != 200) return null
        return runCatching { JSONObject(b).optJSONArray("metas").objs().mapNotNull { Meta.parse(it, true) } }.getOrNull()
    }

    suspend fun saveMaxAge(token: String, age: Int?) {
        val sig = "age${age ?: "-"}"; if (sent.getString("$token-maxAge", null) == sig) return
        val (c, _) = Net.send("POST", "$CINESENSE/api/$token/save", JSONObject().put("maxAge", age ?: JSONObject.NULL).toString())
        if (c == 200) sent.edit().putString("$token-maxAge", sig).apply()
    }
    suspend fun saveFlags(token: String, releasedOnly: Boolean, streamableOnly: Boolean = false) {
        val sig = "$releasedOnly|$streamableOnly"; if (sent.getString("$token-flags", null) == sig) return
        val (c, _) = Net.send("POST", "$CINESENSE/api/$token/save", JSONObject().put("releasedOnly", releasedOnly).put("streamableOnly", streamableOnly).toString())
        if (c == 200) sent.edit().putString("$token-flags", sig).apply()
    }
    suspend fun saveLang(token: String, lang: String): Boolean = Net.send("POST", "$CINESENSE/api/$token/save", JSONObject().put("lang", lang).toString()).first == 200

    suspend fun postHistory(token: String, appKey: String, events: List<HistItem>): Boolean {
        val batch = events.take(500).toJsonArr { e ->
            val o = JSONObject().put("imdb", e.imdb).put("type", e.type).put("watchedAt", e.watchedAt.toLong()).put("progress", e.progress).put("completed", e.completed)
            e.favorite?.let { o.put("favorite", it) }; e.rating?.let { o.put("rating", it) }
            e.secs?.takeIf { it > 0 }?.let { o.put("secs", it.toLong()).put("dev", if (Flavor.tv) "tv" else "android") }; e.day?.let { o.put("day", it) }; e.hour?.let { o.put("hour", it) }
            if (e.type == "series") { val p = e.videoID.split(":"); if (p.size >= 3) { p[p.size - 2].toIntOrNull()?.let { o.put("season", it) }; p.last().toIntOrNull()?.let { o.put("episode", it) } } }
            o
        }
        val sync = events.any { it.completed || it.favorite != null || it.rating != null }
        return Net.send("POST", "$CINESENSE/api/$token/history", JSONObject().put("events", batch).put("sync", sync).toString(), bearer(appKey)).first == 200
    }

    suspend fun trackingKeys(token: String, appKey: String): Pair<String?, String?>? {
        val b = Net.getRaw("$CINESENSE/api/$token/tracking-keys", bearer(appKey)) ?: return null
        val o = runCatching { JSONObject(b) }.getOrNull() ?: return null
        return o.str("traktClientId") to o.str("simklClientId")
    }
    suspend fun importToken(service: String, token: String, appKey: String, accessToken: String, clientId: String): Int? {
        val (c, b) = Net.send("POST", "$CINESENSE/api/$token/import/$service/token", JSONObject().put("accessToken", accessToken).put("clientId", clientId).put("sync", true).toString(), bearer(appKey), 120)
        if (c != 200) return null
        return runCatching { JSONObject(b).optInt("count") }.getOrDefault(0)
    }

    data class Seed(val id: String, val type: String, val name: String)
    suspend fun seeds(token: String, appKey: String): List<Seed>? {
        val b = Net.getRaw("$CINESENSE/api/$token/seeds", bearer(appKey)) ?: return null
        return runCatching { JSONObject(b).optJSONArray("items").objs().map { Seed(it.optString("id"), it.optString("type"), it.optString("name")) } }.getOrNull()
    }
    suspend fun putSeeds(token: String, appKey: String, items: List<Seed>): Boolean =
        Net.send("PUT", "$CINESENSE/api/$token/seeds", JSONObject().put("items", items.toJsonArr { JSONObject().put("id", it.id).put("type", it.type).put("name", it.name) }).toString(), bearer(appKey)).first == 200

    data class LinkInfo(val connected: Boolean, val username: String?, val needsReauth: Boolean)
    suspend fun links(token: String, appKey: String): Map<String, LinkInfo>? {
        val b = Net.getRaw("$CINESENSE/api/$token/links", bearer(appKey)) ?: return null
        val o = runCatching { JSONObject(b) }.getOrNull() ?: return null
        return listOf("trakt", "simkl").mapNotNull { s -> o.optJSONObject(s)?.let { s to LinkInfo(it.optBoolean("connected"), it.str("username"), it.optBoolean("needsReauth")) } }.toMap()
    }
    suspend fun unlink(token: String, appKey: String, service: String) = Net.send("DELETE", "$CINESENSE/api/$token/link/$service", null, bearer(appKey)).first == 200

    suspend fun simklStart(token: String): JSONObject? { val (c, b) = Net.send("POST", "$CINESENSE/api/$token/import/simkl/start", "{}"); return if (c == 200) JSONObject(b) else null }
    suspend fun simklCheck(token: String, code: String, flow: String): Int? {
        val (c, b) = Net.send("POST", "$CINESENSE/api/$token/import/simkl/check", JSONObject().put("code", code).put("flow", flow).toString())
        if (c >= 400) return null
        val o = JSONObject(b); return if (o.optBoolean("ok")) o.optInt("count") else null
    }
}
