package app.orbo.android

import android.content.Context
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URLEncoder
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

fun enc(s: String): String = URLEncoder.encode(s, "UTF-8").replace("+", "%20")
fun JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).mapNotNull { optString(it).ifEmpty { null } }
fun JSONArray?.objs(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
fun JSONObject.str(k: String): String? = if (has(k) && !isNull(k)) opt(k)?.toString()?.ifEmpty { null } else null
fun List<String>.toJson(): JSONArray = JSONArray().also { a -> forEach { a.put(it) } }
fun <T> List<T>.toJsonArr(f: (T) -> JSONObject): JSONArray = JSONArray().also { a -> forEach { a.put(f(it)) } }
fun sha256(s: String): String = MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }

/** ResponseCache (RAM + disk in filesDir, TTL by URL, stale-on-error) + Inflight de-duplication. Mirrors Util.swift. */
object Net {
    lateinit var ctx: Context
    lateinit var client: OkHttpClient
    private lateinit var dir: File
    private class Entry(val at: Long, val body: String)
    private val ram = ConcurrentHashMap<String, Entry>()
    private val inflight = ConcurrentHashMap<String, Deferred<String?>>()
    private var writes = 0
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun init(c: Context) {
        ctx = c.applicationContext
        dir = File(ctx.filesDir, "orbo-responses").also { it.mkdirs() }
        client = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(25, TimeUnit.SECONDS).followRedirects(true)
            .cache(Cache(File(ctx.cacheDir, "http"), 100L * 1024 * 1024)).build()
    }

    fun ttl(url: String): Long {
        val h = 3600_000L
        return when {
            "/find/" in url || "/external_ids" in url || "/content_ratings" in url || "/release_dates" in url -> 30 * 24 * h
            "/person/" in url || "/images" in url || "introdb" in url -> 7 * 24 * h
            "/meta/series/" in url || "/season/" in url -> 12 * h
            "mdblist" in url -> 24 * h
            "/meta/" in url || "api.themoviedb.org/3/movie/" in url || "api.themoviedb.org/3/tv/" in url -> 7 * 24 * h
            "trending" in url || "discover" in url -> 6 * h
            else -> 3 * h
        }
    }

    private fun file(url: String) = File(dir, sha256(url).take(40))

    private fun readCache(url: String): Entry? {
        ram[url]?.let { return it }
        val f = file(url)
        if (!f.exists()) return null
        return runCatching { val t = f.readText(); val i = t.indexOf('\n'); Entry(t.substring(0, i).toLong(), t.substring(i + 1)).also { ram[url] = it } }.getOrNull()
    }

    private fun store(url: String, body: String) {
        val e = Entry(System.currentTimeMillis(), body)
        if (ram.size > 400) ram.keys.take(200).forEach { ram.remove(it) }
        ram[url] = e
        runCatching { val f = file(url); val tmp = File(dir, f.name + ".tmp"); tmp.writeText("${e.at}\n$body"); tmp.renameTo(f) }
        if (++writes % 60 == 0) scope.launch { prune() }
    }

    private fun prune() {
        val files = dir.listFiles() ?: return
        var total = files.sumOf { it.length() }
        if (total <= 120L * 1024 * 1024) return
        for (f in files.sortedBy { it.lastModified() }) { if (total <= 90L * 1024 * 1024) break; total -= f.length(); f.delete() }
    }

    /** Memory trim: RAM copies go, the files stay. */
    fun trimMemory() = ram.clear()
    fun clearAll() { DetailMemo.clear(); ram.clear(); dir.listFiles()?.forEach { it.delete() }; runCatching { client.cache?.evictAll() } }

    /** Cached GET. Returns fresh data when available, else network, else stale. */
    suspend fun get(url: String, headers: Map<String, String> = emptyMap(), fresh: Boolean = false, timeout: Long = 15): String? {
        if (!fresh) { val e = readCache(url); if (e != null && System.currentTimeMillis() - e.at < ttl(url)) return e.body }
        val key = url
        val d = inflight.getOrPut(key) { scope.async { fetch(url, headers, timeout, true) } }
        val body = try { d.await() } finally { inflight.remove(key) }
        if (body != null) {
            // Cinesense marks a meta whose text is still English while its translation is made: never keep that one
            if (!(url.startsWith(CINESENSE) && "\"pending\":true" in body)) store(url, body)
            return body
        }
        return readCache(url)?.body
    }

    /** Returns the stored body even when stale (for instant first paint), or null. */
    fun peek(url: String): String? = readCache(url)?.body

    suspend fun getJson(url: String, headers: Map<String, String> = emptyMap(), fresh: Boolean = false): JSONObject? = get(url, headers, fresh)?.let { runCatching { JSONObject(it) }.getOrNull() }
    suspend fun getArr(url: String, headers: Map<String, String> = emptyMap()): JSONArray? = get(url, headers)?.let { runCatching { JSONArray(it) }.getOrNull() }

    /** Uncached GET (search, tracking). */
    suspend fun getRaw(url: String, headers: Map<String, String> = emptyMap(), timeout: Long = 25): String? = withContext(Dispatchers.IO) { fetch(url, headers, timeout, null) }

    private fun fetch(url: String, headers: Map<String, String>, timeout: Long, @Suppress("UNUSED_PARAMETER") x: Boolean?): String? = try {
        val b = Request.Builder().url(url).header("User-Agent", "Orbo/1.0 (Android)")
        headers.forEach { (k, v) -> b.header(k, v) }
        val c = client.newBuilder().callTimeout(timeout, TimeUnit.SECONDS).build()
        c.newCall(b.build()).execute().use { r -> if (r.isSuccessful) r.body?.string() else null }
    } catch (e: Exception) { null }

    /** POST/PUT/DELETE with JSON. Returns (code, body). Code 0 = network failure. */
    suspend fun send(method: String, url: String, body: String? = null, headers: Map<String, String> = emptyMap(), timeout: Long = 30, mediaType: String = "application/json"): Pair<Int, String> = withContext(Dispatchers.IO) {
        try {
            val rb = if (body != null) body.toRequestBody(mediaType.toMediaType()) else if (method == "GET" || method == "DELETE") null else ByteArray(0).toRequestBody()
            val b = Request.Builder().url(url).method(method, rb).header("User-Agent", "Orbo/1.0 (Android)")
            headers.forEach { (k, v) -> b.header(k, v) }
            val c = client.newBuilder().callTimeout(timeout, TimeUnit.SECONDS).build()
            c.newCall(b.build()).execute().use { r -> r.code to (r.body?.string() ?: "") }
        } catch (e: Exception) { 0 to "" }
    }
}
