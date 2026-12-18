package app.orbo.android

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import androidx.compose.runtime.*
import org.json.JSONObject
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/**
 * TV side of "Cast to Orbo TV" (APP_SPEC 16.7): advertises `_orbo._tcp` on the Wi-Fi and answers the phone's commands
 * (protocol in [OrboLan]). No polling and no server: it only reacts when a phone sends something.
 * Listens only while the app is on screen (Cane 18/12: no background service, no "display over other apps", no self-launch).
 */
object TvLan {
    /** What the phone asked to play; TvMain opens it once a profile is active. */
    var inbox by mutableStateOf<JSONObject?>(null)
    @Volatile var visible = false
    private var server: ServerSocket? = null
    private var reg: NsdManager.RegistrationListener? = null
    private var regTag = ""

    fun deviceName(c: Context): String =
        runCatching { android.provider.Settings.Global.getString(c.contentResolver, "device_name") }.getOrNull()?.ifBlank { null } ?: Build.MODEL ?: "TV"

    /** Idempotent: (re)advertises when the signed-in account changes. */
    @Synchronized fun start(c: Context) {
        val ctx = c.applicationContext
        val tag = OrboLan.myTag
        if (tag.isEmpty()) return
        if (server == null) {
            val s = runCatching { ServerSocket(0) }.getOrNull() ?: return
            server = s
            thread(name = "orbo-lan", isDaemon = true) {
                while (!s.isClosed) { val so = runCatching { s.accept() }.getOrNull() ?: break; thread(isDaemon = true) { serve(ctx, so) } }
            }
        }
        if (reg != null && regTag == tag) return
        val nsd = ctx.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        reg?.let { runCatching { nsd.unregisterService(it) } }
        val name = deviceName(ctx)
        val info = NsdServiceInfo().apply {
            serviceName = "Orbo $name"; serviceType = OrboLan.TYPE; port = server!!.localPort
            setAttribute("a", tag); setAttribute("n", name); setAttribute("v", "1")
        }
        val l = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(i: NsdServiceInfo) {}
            override fun onRegistrationFailed(i: NsdServiceInfo, e: Int) { reg = null }
            override fun onServiceUnregistered(i: NsdServiceInfo) {}
            override fun onUnregistrationFailed(i: NsdServiceInfo, e: Int) {}
        }
        reg = l; regTag = tag
        runCatching { nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, l) }.onFailure { reg = null }
    }

    @Synchronized fun stop(c: Context) {
        reg?.let { l -> runCatching { (c.applicationContext.getSystemService(Context.NSD_SERVICE) as NsdManager).unregisterService(l) } }
        reg = null; regTag = ""
        runCatching { server?.close() }; server = null
    }

    private fun serve(ctx: Context, so: Socket) = so.use { s ->
        runCatching {
            s.soTimeout = 5000
            val inp = s.getInputStream().buffered()
            val first = readLine(inp) ?: return@runCatching
            var len = 0
            while (true) { val h = readLine(inp) ?: break; if (h.isEmpty()) break; if (h.lowercase().startsWith("content-length:")) len = h.substringAfter(':').trim().toIntOrNull() ?: 0 }
            if (len > 64_000) return@runCatching
            val body = ByteArray(len); var got = 0
            while (got < len) { val n = inp.read(body, got, len - got); if (n < 0) break; got += n }
            val req = runCatching { JSONObject(String(body, 0, got)) }.getOrNull() ?: JSONObject()
            val parts = first.split(" "); val method = parts.getOrNull(0) ?: ""; val path = parts.getOrNull(1) ?: "/"
            val (code, out) = if (req.optString("a") != OrboLan.myTag || OrboLan.myTag.isEmpty()) 403 to JSONObject().put("error", "account") else handle(ctx, method, path, req)
            val b = out.toString().toByteArray()
            val status = when (code) { 200 -> "OK"; 403 -> "Forbidden"; 404 -> "Not Found"; else -> "Conflict" }
            s.getOutputStream().apply { write("HTTP/1.0 $code $status\r\nContent-Type: application/json\r\nContent-Length: ${b.size}\r\nConnection: close\r\n\r\n".toByteArray()); write(b); flush() }
        }
    }
    private fun readLine(i: java.io.InputStream): String? {
        val sb = StringBuilder(); while (true) { val c = i.read(); if (c < 0) return if (sb.isEmpty()) null else sb.toString(); if (c == '\n'.code) return sb.toString().trimEnd('\r'); sb.append(c.toChar()); if (sb.length > 4000) return null }
    }

    private fun handle(ctx: Context, method: String, path: String, req: JSONObject): Pair<Int, JSONObject> = when {
        method == "POST" && path == "/play" -> {
            val item = req.optJSONObject("item")
            if (item == null) 404 to JSONObject()
            else if (visible) { LanRemote.onMain { inbox = item }; 200 to JSONObject().put("ok", true) }
            else 409 to JSONObject().put("error", "open")   // the TV app never opens itself (Cane 18/12: removed)
        }
        method == "POST" && path == "/cmd" -> {
            LanRemote.onMain { val h = LanRemote.hook; when (req.optString("do")) { "toggle" -> h?.toggle(); "seek" -> h?.seekBy(req.optDouble("by", 0.0)) } }
            200 to JSONObject().put("ok", true)
        }
        method == "POST" && path == "/stop" -> {
            val p = LanRemote.onMain { val h = LanRemote.hook; val p = h?.position ?: 0.0; h?.exit(); p } ?: 0.0
            200 to JSONObject().put("position", p)
        }
        method == "GET" && path == "/state" -> {
            val o = LanRemote.onMain { LanRemote.hook?.let { JSONObject().put("playing", it.playing).put("position", it.position).put("title", it.title) } }
            200 to (o ?: JSONObject().put("playing", false).put("position", 0))
        }
        else -> 404 to JSONObject()
    }

}
