package app.orbo.android

import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit

/** Debrid speed test + parallel-range proxy (APP_SPEC 6.14; same rules as iOS DebridTune). The test measures (connections x chunk size) on the user's own link and
 *  remembers the fastest on this device; playback of debrid links then goes through a loopback proxy that fetches chunks in parallel and returns them in order. */
data class DebridTune(val conns: Int, val chunkMB: Int, val mbps: Double, val base: Double) {
    val gain get() = if (base > 0) mbps / base else 1.0
    companion object {
        const val maxBufferMB = 96
        var saved: DebridTune?
            get() = runCatching { JSONObject(App.prefs.getString("debridTune", null) ?: return null).let { DebridTune(it.getInt("conns"), it.getInt("chunkMB"), it.getDouble("mbps"), it.getDouble("base")) } }.getOrNull()
            set(v) { App.prefs.edit().putString("debridTune", v?.let { JSONObject().put("conns", it.conns).put("chunkMB", it.chunkMB).put("mbps", it.mbps).put("base", it.base).toString() }).apply() }
        var enabled: Boolean
            get() = App.prefs.getBoolean("debridTuneOn", true)
            set(v) { App.prefs.edit().putBoolean("debridTuneOn", v).apply() }
        /** What playback uses: the saved setting when it is on and clearly faster than one connection. */
        val active: DebridTune? get() = if (enabled) saved?.takeIf { it.gain >= 1.25 && it.conns > 1 } else null
        fun looksDebrid(url: String, entry: Boolean) = entry || StreamItem.DEBRID_URL.containsMatchIn(url.lowercase())

        internal val client: OkHttpClient by lazy {
            OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).followRedirects(true).followSslRedirects(true)
                .dispatcher(okhttp3.Dispatcher().apply { maxRequests = 64; maxRequestsPerHost = 16 })
                .connectionPool(okhttp3.ConnectionPool(16, 5, TimeUnit.MINUTES)).build()
        }

        /** Bytes a..b (inclusive) of the file, exactly that many or null. Blocking; retries twice. */
        fun fetch(url: String, headers: Map<String, String>, a: Long, b: Long): ByteArray? {
            repeat(3) {
                if (Thread.currentThread().isInterrupted) return null
                runCatching {
                    val rq = Request.Builder().url(url).apply { headers.forEach { (k, v) -> header(k, v) } }.header("Range", "bytes=$a-$b").build()
                    client.newCall(rq).execute().use { r ->
                        if (r.code == 206) { val d = r.body?.bytes(); if (d != null && d.size.toLong() == b - a + 1) return d }
                    }
                }
            }
            return null
        }

        /** (size, content type) when the server honours Range requests, else null. Blocking. */
        fun probe(url: String, headers: Map<String, String>): Pair<Long, String>? = runCatching {
            val rq = Request.Builder().url(url).apply { headers.forEach { (k, v) -> header(k, v) } }.header("Range", "bytes=0-0").build()
            client.newCall(rq).execute().use { r ->
                if (r.code != 206) return@use null
                val total = r.header("Content-Range")?.substringAfterLast('/')?.toLongOrNull() ?: return@use null
                if (total <= 0) null else total to (r.header("Content-Type") ?: "application/octet-stream")
            }
        }.getOrNull()

        /** Runs the test on [url]; [progress] gets a short status line. Null when the link has no Range support or the file is under 512 MB. */
        suspend fun benchmark(url: String, headers: Map<String, String> = emptyMap(), progress: (String) -> Unit): DebridTune? = withContext(Dispatchers.IO) {
            val total = probe(url, headers)?.first?.takeIf { it > 512L shl 20 } ?: return@withContext null
            var cursor = total / 5
            suspend fun measure(conns: Int, chunkMB: Int, secs: Double = 4.0): Double = coroutineScope {
                val chunk = chunkMB.toLong() shl 20; val start = System.nanoTime(); val base = cursor; cursor += conns * chunk * 16
                val sizes = (0 until conns).map { c -> async(Dispatchers.IO) {
                    var n = 0L; var off = base + c * chunk * 16
                    while ((System.nanoTime() - start) / 1e9 < secs && off + chunk < total) { val d = fetch(url, headers, off, off + chunk - 1) ?: break; n += d.size; off += chunk }
                    n } }.awaitAll()
                sizes.sum() / 1_048_576.0 / maxOf((System.nanoTime() - start) / 1e9, 0.5)
            }
            var bc = 1; var bk = 8; var bm = 0.0; var base = 0.0
            for (c in listOf(1, 2, 4, 8)) { progress("$c × 8 MB…"); val v = measure(c, 8); if (c == 1) base = v; if (v > bm) { bc = c; bk = 8; bm = v } }
            for (ch in listOf(2, 32)) { if (bc * ch > maxBufferMB) continue; progress("$bc × $ch MB…"); val v = measure(bc, ch); if (v > bm) { bk = ch; bm = v } }
            if (bm <= 0) return@withContext null
            DebridTune(bc, bk, bm, base).also { saved = it }
        }
    }
}

/** Loopback HTTP server serving one remote file by fetching `conns` chunks of `chunk` bytes in parallel, in order (Range requests supported). */
object RangeProxy {
    private class Target(val url: String, val headers: Map<String, String>, val total: Long, val type: String, val conns: Int, val chunk: Long)
    private val targets = ConcurrentHashMap<String, Target>()
    private var server: ServerSocket? = null
    private val pool = Executors.newCachedThreadPool()
    private val fetchPool = Executors.newFixedThreadPool(16)

    /** A local URL for [url], or null (no Range support / no socket): the caller then plays the original link. */
    suspend fun wrap(url: String, headers: Map<String, String>?, tune: DebridTune): String? = withContext(Dispatchers.IO) {
        val h = headers ?: emptyMap()
        val (total, type) = DebridTune.probe(url, h) ?: return@withContext null
        val port = ensureServer() ?: return@withContext null
        val token = java.util.UUID.randomUUID().toString()
        targets[token] = Target(url, h, total, type, tune.conns, tune.chunkMB.toLong() shl 20)
        if (targets.size > 8) targets.keys.firstOrNull { it != token }?.let { targets.remove(it) }
        "http://127.0.0.1:$port/t/$token"
    }

    @Synchronized private fun ensureServer(): Int? {
        server?.let { return it.localPort }
        val s = runCatching { ServerSocket(0, 16, InetAddress.getByName("127.0.0.1")) }.getOrNull() ?: return null
        server = s
        pool.execute { while (true) { val c = try { s.accept() } catch (_: Exception) { break }; pool.execute { serve(c) } } }
        return s.localPort
    }

    private fun serve(sock: Socket) = runCatching { sock.use {
        val inp = sock.getInputStream(); val out = sock.getOutputStream()
        val sb = StringBuilder()
        while (sb.length < 16384 && !sb.endsWith("\r\n\r\n")) { val b = inp.read(); if (b < 0) return@use; sb.append(b.toChar()) }
        val lines = sb.toString().split("\r\n")
        val first = lines.first().split(" ")
        val token = first.getOrNull(1)?.substringAfterLast('/') ?: return@use
        val t = targets[token]
        if (t == null) { out.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray()); return@use }
        var a = 0L; var b = t.total - 1; var partial = false
        lines.firstOrNull { it.lowercase().startsWith("range:") }?.substringAfter("bytes=", "")?.takeIf { it.isNotEmpty() }?.let { r ->
            val p = r.split("-").map { it.trim() }
            if (p.size == 2 && p[0].isNotEmpty()) { a = p[0].toLongOrNull() ?: 0L; p[1].toLongOrNull()?.let { b = minOf(it, t.total - 1) }; partial = true }
            else if (p.size == 2 && p[1].isNotEmpty()) { a = maxOf(0L, t.total - (p[1].toLongOrNull() ?: 0L)); partial = true }
        }
        if (a > b || a >= t.total) { out.write("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */${t.total}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray()); return@use }
        val h = StringBuilder(if (partial) "HTTP/1.1 206 Partial Content\r\n" else "HTTP/1.1 200 OK\r\n")
        h.append("Content-Type: ${t.type}\r\nAccept-Ranges: bytes\r\nContent-Length: ${b - a + 1}\r\n")
        if (partial) h.append("Content-Range: bytes $a-$b/${t.total}\r\n")
        h.append("Connection: close\r\n\r\n")
        out.write(h.toString().toByteArray()); out.flush()
        if (first[0].uppercase() == "HEAD") return@use
        val window = ArrayDeque<Future<ByteArray?>>(); var next = a
        fun topUp() { while (next <= b && window.size < t.conns) { val lo = next; val hi = minOf(next + t.chunk - 1, b); window.addLast(fetchPool.submit(Callable { DebridTune.fetch(t.url, t.headers, lo, hi) })); next = hi + 1 } }
        try {
            topUp()
            while (window.isNotEmpty()) { val d = window.removeFirst().get() ?: return@use; out.write(d); out.flush(); topUp() }
        } finally { window.forEach { it.cancel(true) } }
    } }
}
