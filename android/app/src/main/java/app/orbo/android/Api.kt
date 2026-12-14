package app.orbo.android

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

const val CINESENSE = "https://cinesense-eta.vercel.app"
const val CINEMETA = "https://v3-cinemeta.strem.io"

object Http {
    suspend fun request(method: String, url: String, body: String? = null, headers: Map<String, String> = emptyMap()): Pair<Int, String> = withContext(Dispatchers.IO) {
        try {
            val c = URL(url).openConnection() as HttpURLConnection
            c.requestMethod = method
            c.connectTimeout = 15000; c.readTimeout = 25000
            headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
            if (body != null) { c.doOutput = true; c.setRequestProperty("Content-Type", "application/json"); c.outputStream.use { it.write(body.toByteArray()) } }
            val code = c.responseCode
            val stream = if (code in 200..299) c.inputStream else c.errorStream
            code to (stream?.bufferedReader()?.readText() ?: "")
        } catch (e: Exception) { 0 to "" }
    }
    suspend fun getJson(url: String, headers: Map<String, String> = emptyMap()): JSONObject? {
        val (c, b) = request("GET", url, null, headers)
        return if (c in 200..299) runCatching { JSONObject(b) }.getOrNull() else null
    }
}

/** Supabase auth + profiles table (same project and row format as the iOS and web apps). Read-only for now. */
class Supabase(private val ctx: Context) {
    val prefs = ctx.getSharedPreferences("orbo", Context.MODE_PRIVATE)
    private val url = BuildConfig.SUPABASE_URL
    private val anon = BuildConfig.SUPABASE_ANON_KEY
    var access: String? = null
    val configured get() = url.isNotEmpty() && anon.isNotEmpty()

    private fun headers(token: String?) = buildMap {
        put("apikey", anon)
        val b = token ?: if (anon.startsWith("eyJ")) anon else null
        if (b != null) put("Authorization", "Bearer $b")
    }

    private fun apply(o: JSONObject?): Boolean {
        val t = o?.optString("access_token").orEmpty()
        if (t.isEmpty()) return false
        access = t
        prefs.edit().putString("refresh", o!!.optString("refresh_token")).apply()
        return true
    }

    suspend fun restore(): Boolean {
        val rt = prefs.getString("refresh", null) ?: return false
        val (c, b) = Http.request("POST", "$url/auth/v1/token?grant_type=refresh_token", JSONObject().put("refresh_token", rt).toString(), headers(null))
        return c == 200 && apply(runCatching { JSONObject(b) }.getOrNull())
    }

    suspend fun signIn(email: String, password: String): Boolean {
        val (c, b) = Http.request("POST", "$url/auth/v1/token?grant_type=password", JSONObject().put("email", email).put("password", password).toString(), headers(null))
        return c == 200 && apply(runCatching { JSONObject(b) }.getOrNull())
    }

    fun signOut() { access = null; prefs.edit().remove("refresh").apply() }

    /** Upserts the whole profile row (the JSONObject keeps every key the other apps wrote, so nothing is lost). */
    suspend fun saveProfile(p: JSONObject): Boolean {
        val row = JSONObject().put("id", p.optString("id").lowercase()).put("data", p).put("updated_at", java.time.Instant.now().toString())
        val h = headers(access) + mapOf("Prefer" to "resolution=merge-duplicates,return=minimal")
        val (c, _) = Http.request("POST", "$url/rest/v1/profiles", JSONArray().put(row).toString(), h)
        return c in 200..299
    }

    suspend fun profiles(): List<JSONObject> {
        val (c, b) = Http.request("GET", "$url/rest/v1/profiles?select=data&order=updated_at.asc", null, headers(access))
        if (c != 200) return emptyList()
        val arr = runCatching { JSONArray(b) }.getOrNull() ?: return emptyList()
        return (0 until arr.length()).mapNotNull { arr.getJSONObject(it).optJSONObject("data") }
    }
}

data class Addon(val name: String, val base: String, val provides: List<String>, val catalogs: List<Catalog>, val disabled: Boolean)
data class Catalog(val type: String, val id: String, val name: String, val searchable: Boolean = false, val searchOnly: Boolean = false, val requiresExtra: Boolean = false)
data class Item(val id: String, val type: String, val name: String, val poster: String?, val background: String?, val logo: String?, val description: String?, val year: String?, val genres: List<String>, val videos: List<Video>)
data class Video(val id: String, val season: Int, val episode: Int, val title: String)
data class Stream(val addon: String, val name: String, val detail: String, val url: String?)

fun enc(s: String): String = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

fun JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).map { optString(it) }

object Addons {
    /** Cinesense's own rank / chart catalogs are never shown or requested: Orbo draws its own Top 10 rows (rule for every Orbo platform). */
    fun isCineRank(a: Addon, c: Catalog): Boolean =
        a.base.startsWith("https://cinesense-eta.vercel.app") && listOf("top", "rank", "hạng", "netflix", "10").any { (c.name + " " + c.id).lowercase().contains(it) }

    val cinemeta = Addon("Cinemeta", CINEMETA, listOf("catalog", "meta"), listOf(Catalog("movie", "top", "Popular movies", searchable = true), Catalog("series", "top", "Popular series", searchable = true)), false)

    /** Addons stored in the profile JSON (no manifest fetch needed), enabled ones, Cinemeta always last. */
    fun fromProfile(p: JSONObject): List<Addon> {
        val arr = p.optJSONArray("addons") ?: JSONArray()
        val list = (0 until arr.length()).mapNotNull { i ->
            val a = arr.getJSONObject(i)
            if (a.optBoolean("disabled", false)) return@mapNotNull null
            val cats = a.optJSONArray("catalogs") ?: JSONArray()
            Addon(
                a.optString("name"), a.optString("base"), a.optJSONArray("provides").strings(),
                (0 until cats.length()).map { j ->
                    val c = cats.getJSONObject(j)
                    Catalog(c.optString("type"), c.optString("id"), c.optString("name").ifEmpty { a.optString("name") + " " + c.optString("type") },
                        c.optBoolean("searchable"), c.optBoolean("searchOnly"), c.optBoolean("requiresExtra"))
                }, false)
        }
        return list + cinemeta
    }

    private fun withLang(base: String, url: String, lang: String) = if (base.startsWith(CINESENSE)) url + (if (url.contains("?")) "&" else "?") + "lang=$lang" else url

    private fun item(o: JSONObject): Item? {
        val id = o.optString("id").ifEmpty { return null }
        val vids = o.optJSONArray("videos")
        return Item(
            id, o.optString("type", "movie"), o.optString("name"), o.optString("poster").ifEmpty { null }?.replace("http:", "https:"),
            o.optString("background").ifEmpty { null }, o.optString("logo").ifEmpty { null }, o.optString("description").ifEmpty { null },
            o.optString("year").ifEmpty { o.optString("releaseInfo") }.ifEmpty { null }, o.optJSONArray("genres").strings(),
            if (vids == null) emptyList() else (0 until vids.length()).mapNotNull {
                val v = vids.getJSONObject(it)
                if (v.has("season") && v.has("episode")) Video(v.optString("id"), v.optInt("season"), v.optInt("episode"), v.optString("title", v.optString("name"))) else null
            }.sortedWith(compareBy({ it.season }, { it.episode })))
    }

    suspend fun catalog(a: Addon, c: Catalog, lang: String, hidden: Set<String>): List<Item> {
        val u = withLang(a.base, "${a.base}/catalog/${c.type}/${enc(c.id)}.json", lang)
        val metas = Http.getJson(u)?.optJSONArray("metas") ?: return emptyList()
        return (0 until metas.length()).mapNotNull { item(metas.getJSONObject(it)) }.filter { it.id !in hidden }
    }

    suspend fun search(a: Addon, c: Catalog, term: String, lang: String, hidden: Set<String>): List<Item> {
        val u = withLang(a.base, "${a.base}/catalog/${c.type}/${enc(c.id)}/search=${enc(term)}.json", lang)
        val metas = Http.getJson(u)?.optJSONArray("metas") ?: return emptyList()
        return (0 until metas.length()).mapNotNull { item(metas.getJSONObject(it)) }.filter { it.id !in hidden }
    }

    suspend fun meta(addons: List<Addon>, type: String, id: String, lang: String): Item? {
        for (a in addons.filter { "meta" in it.provides }) {
            val m = Http.getJson(withLang(a.base, "${a.base}/meta/$type/${enc(id)}.json", lang))?.optJSONObject("meta")?.let(::item)
            if (m != null) {
                // episode lists from Cinemeta so new seasons are never lost
                if (type == "series" && !a.base.startsWith(CINEMETA)) {
                    val cm = Http.getJson("$CINEMETA/meta/series/${enc(id)}.json")?.optJSONObject("meta")?.let(::item)
                    if (cm != null) return m.copy(videos = if (m.videos.size >= cm.videos.size) m.videos else cm.videos, background = m.background ?: cm.background, logo = m.logo ?: cm.logo)
                }
                return m
            }
        }
        return null
    }

    suspend fun streams(addons: List<Addon>, type: String, id: String): List<Stream> {
        val out = mutableListOf<Stream>()
        for (a in addons.filter { "stream" in it.provides }) {
            val arr = Http.getJson("${a.base}/stream/$type/${enc(id)}.json")?.optJSONArray("streams") ?: continue
            for (i in 0 until arr.length()) {
                val s = arr.getJSONObject(i)
                val url = s.optString("url").ifEmpty { null }
                if (url != null && Regex("\\.(srt|ass|vtt)(\\?|$)", RegexOption.IGNORE_CASE).containsMatchIn(url)) continue
                out += Stream(a.name, s.optString("name", a.name).replace("\n", " "), s.optString("title", s.optString("description")), url)
            }
        }
        return out.sortedByDescending { quality(it) }
    }

    private fun quality(s: Stream): Int {
        val t = (s.name + " " + s.detail).lowercase()
        var q = when { "2160" in t || "4k" in t -> 40; "1080" in t -> 30; "720" in t -> 20; else -> 15 }
        if ("cam" in t || "telesync" in t) q -= 30
        return q
    }

    /** First subtitle in addon-list order whose language is one of the profile's preferred ones. */
    suspend fun subtitle(addons: List<Addon>, type: String, id: String, prefs: List<String>): String? {
        for (a in addons.filter { "subtitles" in it.provides }) {
            val arr = Http.getJson("${a.base}/subtitles/$type/${enc(id)}.json")?.optJSONArray("subtitles") ?: continue
            for (i in 0 until arr.length()) {
                val s = arr.getJSONObject(i); val l = s.optString("lang").lowercase()
                if (prefs.any { l == it || l.startsWith("$it-") || ISO3[it]?.contains(l) == true }) return s.optString("url").ifEmpty { null }
            }
        }
        return null
    }

    private val ISO3 = mapOf("en" to listOf("eng"), "vi" to listOf("vie"), "de" to listOf("ger", "deu"), "fr" to listOf("fre", "fra"), "es" to listOf("spa"), "it" to listOf("ita"),
        "pt" to listOf("por", "pob"), "nl" to listOf("dut", "nld"), "pl" to listOf("pol"), "tr" to listOf("tur"), "ru" to listOf("rus"), "ja" to listOf("jpn"), "ko" to listOf("kor"),
        "zh" to listOf("chi", "zho", "zht"), "th" to listOf("tha"), "id" to listOf("ind"), "ar" to listOf("ara"), "hi" to listOf("hin"))
}

object Cine {
    /** Tells Cinesense a title was watched (same event shape as the iOS/web apps). */
    suspend fun watched(profile: JSONObject, imdb: String, type: String, season: Int? = null, episode: Int? = null) {
        val token = profile.optString("cinesenseToken"); val key = profile.optString("appKey")
        if (token.isEmpty() || key.isEmpty()) return
        val ev = JSONObject().put("imdb", imdb).put("type", type).put("watchedAt", System.currentTimeMillis()).put("progress", 1.0).put("completed", true)
        if (season != null && episode != null) ev.put("season", season).put("episode", episode)
        Http.request("POST", "$CINESENSE/api/$token/history", JSONObject().put("events", JSONArray().put(ev)).put("sync", true).toString(), mapOf("Authorization" to "Bearer $key"))
    }
}
