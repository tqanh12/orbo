package app.orbo.android

import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

/** One signed-in session of the account (APP_SPEC 9.10); same rows as iOS and web. */
data class SignedInDevice(val id: String, val name: String?, val platform: String?, val app: String?, val userAgent: String?, val signedIn: Long?, val lastActive: Long?, val current: Boolean) {
    val title: String get() = name?.ifBlank { null } ?: Devices.guess(userAgent)
    val kind: String get() = platform ?: Devices.guessPlatform(userAgent)
}

/** Signed-in devices (APP_SPEC 9.10): Supabase RPCs from supabase/devices.sql, no server of our own, no polling. */
object Devices {
    val deviceID: String get() = Backend.secureGet("orbo.deviceID") ?: java.util.UUID.randomUUID().toString().also { Backend.securePut("orbo.deviceID", it) }
    val platform: String get() = if (Flavor.tv) "androidtv" else "android"
    val name: String get() {
        val m = Build.MODEL ?: "Android"; val brand = (Build.MANUFACTURER ?: "").replaceFirstChar { it.uppercase() }
        return if (brand.isEmpty() || m.startsWith(brand, true)) m else "$brand $m"
    }
    val app: String get() = "Orbo ${BuildConfig.VERSION_NAME} (${BuildConfig.BUILD_NUMBER}) · Android ${Build.VERSION.RELEASE}"

    fun sessionID(jwt: String?): String? = runCatching {
        val p = jwt!!.split(".")[1]
        JSONObject(String(android.util.Base64.decode(p, android.util.Base64.URL_SAFE or android.util.Base64.NO_PADDING or android.util.Base64.NO_WRAP))).str("session_id")
    }.getOrNull()

    /** Tie this install to its current session: at most once per 6 h per session, at once after a new sign-in. */
    suspend fun hello() {
        val sid = sessionID(Backend.access) ?: return
        val pr = Net.ctx.getSharedPreferences("orbo", 0)
        if (pr.getString("deviceHello.s", null) == sid && System.currentTimeMillis() - pr.getLong("deviceHello.t", 0) < 6 * 3600_000L) return
        runCatching {
            Backend.rpc("orbo_device_hello", JSONObject().put("p_device", deviceID).put("p_name", name).put("p_platform", platform).put("p_app", app))
            pr.edit().putString("deviceHello.s", sid).putLong("deviceHello.t", System.currentTimeMillis()).apply()
        }
    }

    /** Postgres "2026-12-18T10:24:35.123456+00:00" (no java.time: minSdk 24 without desugaring). */
    private fun time(v: String?): Long? = v?.let { s -> runCatching {
        java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", java.util.Locale.US).parse(s.replace(Regex("\\.\\d+"), "").replace(Regex("([+-]\\d\\d)$"), "$1:00"))!!.time
    }.getOrNull() }

    suspend fun list(): List<SignedInDevice> {
        val a = JSONArray(Backend.rpc("orbo_devices"))
        return (0 until a.length()).mapNotNull { i -> a.optJSONObject(i)?.let { r ->
            SignedInDevice(r.str("session_id") ?: return@let null, r.str("name"), r.str("platform"), r.str("app"), r.str("user_agent"), time(r.str("signed_in")), time(r.str("last_active")), r.optBoolean("current"))
        } }
    }

    suspend fun logout(session: String) { Backend.rpc("orbo_device_logout", JSONObject().put("p_session", session)) }

    fun guessPlatform(ua: String?): String {
        val u = (ua ?: "").lowercase()
        return when {
            "appletv" in u || "tvos" in u -> "tvos"
            "android" in u || "dalvik" in u || "okhttp" in u -> if ("tv" in u) "androidtv" else "android"
            "mozilla" in u -> "web"
            "ipad" in u -> "ipados"
            "cfnetwork" in u || "darwin" in u || "iphone" in u || "orbo" in u -> "ios"
            else -> ""
        }
    }

    /** Same rules as iOS `Devices.guess` and web `deviceGuess`. */
    fun guess(ua: String?): String {
        val l = (ua ?: "").lowercase()
        if ("mozilla" in l) {
            val browser = when { "edg/" in l -> "Edge"; "firefox" in l -> "Firefox"; "chrome" in l || "crios" in l -> "Chrome"; "safari" in l -> "Safari"; else -> "Browser" }
            val os = when { "iphone" in l -> "iPhone"; "ipad" in l -> "iPad"; "android" in l -> "Android"; "windows" in l -> "Windows"; "mac os" in l -> "Mac"; "linux" in l -> "Linux"; else -> "" }
            return if (os.isEmpty()) browser else "$browser · $os"
        }
        return when (guessPlatform(ua)) { "tvos" -> "Apple TV"; "androidtv" -> "Android TV"; "android" -> "Android"; "ipados" -> "iPad"; "ios" -> "iPhone / iPad"; else -> "?" }
    }

    fun ago(ms: Long?): String {
        if (ms == null) return ""
        val m = (System.currentTimeMillis() - ms) / 60_000
        return when {
            m < 2 -> tr("vừa xong", "just now")
            m < 60 -> tr("$m phút trước", "$m min ago")
            m < 48 * 60 -> tr("${m / 60} giờ trước", "${m / 60} h ago")
            else -> tr("${m / 1440} ngày trước", "${m / 1440} days ago")
        }
    }
}
