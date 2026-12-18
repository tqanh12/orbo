package app.orbo.android

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * "Cast to Orbo TV" over the local network (APP_SPEC 16.7), no server involved:
 * the Orbo TV app advertises `_orbo._tcp` (Bonjour / NSD) with a tiny HTTP server; the phone looks for it only while the
 * cast list is open, then sends commands straight to the TV. TXT `a` = account tag, so a phone only sees TVs of its own account.
 *
 * Protocol (JSON, HTTP/1.0, every body carries "a" = account tag):
 *   POST /play  {item:{id,type,name,poster,videoID,title,url?,position,duration}} -> 200 | 403 other account | 409 {"error":"open"} TV app can't open itself
 *   POST /cmd   {do:"toggle"|"seek", by:seconds} -> 200
 *   POST /stop  -> {position}: TV leaves the player, phone continues from there
 *   GET  /state -> {playing, position, title}
 */
object OrboLan {
    const val TYPE = "_orbo._tcp."
    data class Tv(val name: String, val host: String, val port: Int)

    /** Orbo TVs of this account found by the open cast list. */
    val tvs = mutableStateListOf<Tv>()
    /** The TV the phone is casting to (like a Cast session); the player sends what it plays here. */
    var target by mutableStateOf<Tv?>(null)
    var playing by mutableStateOf(false)
    /** The open player sets this: picking a TV while it is open sends the current video. */
    var onSelected: (() -> Unit)? = null

    fun tag(email: String?): String {
        val e = email?.trim()?.lowercase()?.takeIf { it.isNotEmpty() } ?: return ""
        return MessageDigest.getInstance("SHA-256").digest(("orbo-tv:" + e).toByteArray()).joinToString("") { "%02x".format(it) }.take(16)
    }
    val myTag get() = tag(Backend.email ?: App.email)

    // ---- discovery (phone) ----
    private var nsd: NsdManager? = null
    private var discovering: NsdManager.DiscoveryListener? = null
    private val queue = ArrayDeque<NsdServiceInfo>(); private var resolving = false
    private val main = Handler(Looper.getMainLooper())

    fun startDiscovery(c: Context = Net.ctx) {
        if (discovering != null) return
        tvs.clear()
        val m = c.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return; nsd = m
        val l = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(t: String) {}
            override fun onDiscoveryStopped(t: String) {}
            override fun onStartDiscoveryFailed(t: String, e: Int) { main.post { discovering = null } }
            override fun onStopDiscoveryFailed(t: String, e: Int) {}
            override fun onServiceFound(s: NsdServiceInfo) { main.post { queue.addLast(s); next() } }
            override fun onServiceLost(s: NsdServiceInfo) { main.post { tvs.removeAll { it.name == s.serviceName } } }
        }
        discovering = l
        runCatching { m.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, l) }.onFailure { discovering = null }
    }
    fun stopDiscovery() {
        val l = discovering ?: return; discovering = null
        runCatching { nsd?.stopServiceDiscovery(l) }; queue.clear(); resolving = false
    }
    /** Older Androids resolve one service at a time. */
    @Suppress("DEPRECATION")
    private fun next() {
        if (resolving || discovering == null) return
        val s = queue.removeFirstOrNull() ?: return
        resolving = true
        runCatching { nsd?.resolveService(s, object : NsdManager.ResolveListener {
            override fun onResolveFailed(i: NsdServiceInfo, e: Int) { main.post { resolving = false; next() } }
            override fun onServiceResolved(i: NsdServiceInfo) {
                val tag = i.attributes["a"]?.let { String(it) }
                val host = i.host?.hostAddress
                main.post {
                    resolving = false
                    if (host != null && tag == myTag && myTag.isNotEmpty()) {
                        val name = i.attributes["n"]?.let { String(it) }?.ifEmpty { null } ?: i.serviceName
                        tvs.removeAll { it.name == name }; tvs.add(Tv(name, host, i.port))
                    }
                    next()
                }
            }
        }) }.onFailure { resolving = false; main.post { next() } }
    }

    // ---- commands (phone) ----
    /** One HTTP/1.0 request over a raw socket (no cleartext-HTTP policy involved; LAN only). */
    suspend fun call(tv: Tv, method: String, path: String, body: JSONObject? = null, timeoutMs: Int = 6000): Pair<Int, JSONObject?> = withContext(Dispatchers.IO) {
        runCatching {
            Socket().use { s ->
                s.connect(InetSocketAddress(tv.host, tv.port), 3000); s.soTimeout = timeoutMs
                val b = (body ?: JSONObject()).put("a", myTag).toString().toByteArray()
                val head = "$method $path HTTP/1.0\r\nHost: orbo\r\nContent-Type: application/json\r\nContent-Length: ${b.size}\r\n\r\n"
                s.getOutputStream().apply { write(head.toByteArray()); write(b); flush() }
                val raw = s.getInputStream().readBytes().toString(Charsets.UTF_8)
                val code = raw.substringBefore("\r\n").split(" ").getOrNull(1)?.toIntOrNull() ?: 0
                code to runCatching { JSONObject(raw.substringAfter("\r\n\r\n")) }.getOrNull()
            }
        }.getOrElse { 0 to null }
    }

    /** Hand the video to the TV. Returns null when it plays there, else a message for the phone. */
    suspend fun play(tv: Tv, meta: Meta, videoID: String, title: String, url: String?, position: Double, duration: Double): String? {
        val item = JSONObject().put("id", meta.imdbID).put("type", meta.type).put("name", meta.name).put("poster", meta.poster ?: JSONObject.NULL)
            .put("videoID", videoID).put("title", title).put("url", url ?: JSONObject.NULL).put("position", position).put("duration", duration)
        val (c, o) = call(tv, "POST", "/play", JSONObject().put("item", item), 8000)
        if (c == 200) { playing = true; return null }
        return when {
            c == 409 -> tr("Mở app Orbo trên TV một lần (hoặc cho phép Orbo tự mở trong Cài đặt của TV), rồi thử lại.", "Open the Orbo app on the TV once (or let Orbo open itself in the TV's settings), then try again.")
            c == 403 -> tr("TV này đăng nhập tài khoản Orbo khác.", "That TV is signed in to another Orbo account.")
            else -> o?.optString("error")?.ifEmpty { null } ?: tr("Không kết nối được TV", "Could not reach the TV")
        }
    }
    suspend fun toggle() { target?.let { call(it, "POST", "/cmd", JSONObject().put("do", "toggle")) }; refresh() }
    suspend fun seekBy(s: Double) { target?.let { call(it, "POST", "/cmd", JSONObject().put("do", "seek").put("by", s)) } }
    suspend fun refresh() { val t = target ?: return; val (c, o) = call(t, "GET", "/state"); if (c == 200 && o != null) playing = o.optBoolean("playing") }
    /** Ends playback on the TV; returns where it stopped (seconds). */
    suspend fun stop(): Double { val t = target ?: return 0.0; target = null; playing = false; val (_, o) = call(t, "POST", "/stop"); return o?.optDouble("position", 0.0) ?: 0.0 }
}

/** The TV's player registers itself here so phone commands (pause, seek, stop) reach it. Called on the main thread. */
object LanRemote {
    interface Hook { fun toggle(); fun seekBy(s: Double); val position: Double; val playing: Boolean; val title: String; fun exit() }
    @Volatile var hook: Hook? = null
    private val main = Handler(Looper.getMainLooper())
    /** Runs [f] on the main thread and waits up to 2 s (server threads call this). */
    fun <T> onMain(f: () -> T): T? {
        if (Looper.myLooper() == Looper.getMainLooper()) return f()
        var r: T? = null; val l = CountDownLatch(1)
        main.post { r = runCatching(f).getOrNull(); l.countDown() }
        l.await(2, TimeUnit.SECONDS); return r
    }
}
