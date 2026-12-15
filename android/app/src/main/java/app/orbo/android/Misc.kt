package app.orbo.android

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

// ---------------- remote switch (docs/remote.json)
object Remote {
    var blocked by mutableStateOf<String?>(null)
    var notice by mutableStateOf<JSONObject?>(null)
    suspend fun refresh() {
        val j = withContext(Dispatchers.IO) { runCatching { Net.getRaw("https://tqanh12.github.io/orbo/remote.json?t=" + System.currentTimeMillis() / 60000)?.let { JSONObject(it) } }.getOrNull() } ?: return
        blocked = if (j.optBoolean("disabled")) j.optString("message").ifEmpty { "Orbo is temporarily unavailable." } else null
        val n = j.optJSONObject("notice")
        notice = n?.takeIf { x -> App.prefs.getString("noticeSeen", "") != x.optString("id") && (x.optString("title").isNotEmpty() || x.optString("body").isNotEmpty()) }
    }
}

@Composable
fun BlockedScreen(msg: String) {
    Box(Modifier.fillMaxSize().background(Theme.bg), Alignment.Center) {
        Text(msg, color = Theme.text, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, modifier = Modifier.padding(30.dp))
    }
}

@Composable
fun NoticeSheet(n: JSONObject) {
    fun close() { App.prefs.edit().putString("noticeSeen", n.optString("id")).apply(); Remote.notice = null }
    Sheet({ close() }, full = false) {
        Column(Modifier.padding(24.dp).padding(bottom = 24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(n.optString("title"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text(n.optString("body"), color = Theme.text.copy(alpha = 0.85f), fontSize = 15.sp, textAlign = TextAlign.Center)
            Capsule("OK") { close() }
        }
    }
}

// ---------------- downloads
data class Dl(val id: String, val title: String, val meta: Meta, val videoID: String, val file: String, var progress: Float = 0f, var done: Boolean = false, var failed: Boolean = false)

object Downloads {
    val items = mutableStateListOf<Dl>()
    private val client = OkHttpClient()
    private val jobs = mutableMapOf<String, Job>()
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-dl", 0)
    private var loaded = false

    fun load() {
        if (loaded) return; loaded = true
        val a = runCatching { JSONArray(prefs.getString("items", "[]")) }.getOrDefault(JSONArray())
        for (o in a.objs()) {
            val m = Meta.parse(o.optJSONObject("meta") ?: continue) ?: continue
            val f = o.optString("file"); val done = o.optBoolean("done") && File(f).exists()
            items.add(Dl(o.optString("id"), o.optString("title"), m, o.optString("videoID"), f, if (done) 1f else 0f, done, !done))
        }
    }
    private fun save() { prefs.edit().putString("items", items.toJsonArr { JSONObject().put("id", it.id).put("title", it.title).put("meta", it.meta.toJson()).put("videoID", it.videoID).put("file", it.file).put("done", it.done) }.toString()).apply() }

    fun begin(meta: Meta, vid: String, title: String, s: StreamItem) {
        val u0 = s.url ?: return
        if (u0.startsWith("orbo-debrid://")) {
            App.scope.launch { val real = Debrid.resolve(u0, vid); if (real == null) App.showToast(tr("Nguồn debrid không khả dụng", "Debrid source not available")) else begin(meta, vid, title, s.copy(url = real)) }
            return
        }
        val url = u0
        load()
        val dir = File(Net.ctx.filesDir, "downloads").apply { mkdirs() }
        val ext = url.substringBefore("?").substringAfterLast('.', "mp4").takeIf { it.length in 2..4 } ?: "mp4"
        val id = sha256(vid + url).take(16)
        if (items.any { it.id == id }) { App.showToast(tr("Đã có trong tải xuống", "Already in downloads")); return }
        val d = Dl(id, title, meta, vid, File(dir, "$id.$ext").absolutePath)
        items.add(0, d); save()
        App.showToast(tr("Đã thêm vào tải xuống", "Added to downloads"))
        jobs[id] = App.scope.launch(Dispatchers.IO) {
            try {
                val rq = Request.Builder().url(url).apply { s.headers?.forEach { (k, v) -> header(k, v) } }.build()
                client.newCall(rq).execute().use { r ->
                    if (!r.isSuccessful) throw RuntimeException("http ${r.code}")
                    val total = r.body!!.contentLength().toFloat(); var got = 0L; var last = 0L
                    File(d.file).outputStream().use { out ->
                        val buf = ByteArray(64 * 1024); val inp = r.body!!.byteStream()
                        while (true) {
                            val n = inp.read(buf); if (n < 0) break; out.write(buf, 0, n); got += n
                            if (total > 0 && System.currentTimeMillis() - last > 400) { last = System.currentTimeMillis(); withContext(Dispatchers.Main) { replace(d.copy(progress = got / total)) } }
                            ensureActive()
                        }
                    }
                }
                withContext(Dispatchers.Main) { replace(d.copy(progress = 1f, done = true)); save() }
            } catch (e: CancellationException) { throw e } catch (e: Throwable) { withContext(Dispatchers.Main) { replace(d.copy(failed = true)) } }
        }
    }
    private fun replace(n: Dl) { val i = items.indexOfFirst { it.id == n.id }; if (i >= 0) items[i] = n }
    fun remove(d: Dl) { jobs.remove(d.id)?.cancel(); File(d.file).delete(); items.removeAll { it.id == d.id }; save() }
    fun totalBytes(): Long = items.sumOf { runCatching { File(it.file).length() }.getOrDefault(0L) }
}

@Composable
fun DownloadsContent() {
    LaunchedEffect(Unit) { Downloads.load() }
    Column(Modifier.fillMaxWidth().padding(bottom = 24.dp)) {
        Text(t("downloads"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(18.dp))
        if (Downloads.items.isEmpty()) Text(tr("Chưa có tải xuống", "No downloads yet"), color = Theme.text.copy(alpha = 0.6f), modifier = Modifier.padding(18.dp))
        LazyColumn(Modifier.heightIn(max = 520.dp)) {
            items(Downloads.items.toList(), key = { it.id }) { d ->
                Row(Modifier.fillMaxWidth().tap(d.done) { startPlay(PlayRequest(d.meta, d.videoID, d.title, d.file, 0.0, emptyList(), false, emptyList(), null, true)) }.padding(horizontal = 18.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(d.title, color = Color.White, fontWeight = FontWeight.SemiBold, maxLines = 2)
                        Text(if (d.done) tr("Đã tải", "Downloaded") else if (d.failed) tr("Lỗi", "Failed") else "${(d.progress * 100).toInt()}%", color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp)
                        if (!d.done && !d.failed) LinearProgressIndicator(progress = { d.progress }, Modifier.fillMaxWidth().padding(top = 4.dp), color = Theme.accent)
                    }
                    Icon(Icons.Filled.Delete, null, tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.padding(start = 12.dp).tap { Downloads.remove(d) })
                }
            }
        }
    }
}

@Composable
fun NotificationsContent() {
    Column(Modifier.fillMaxWidth().padding(18.dp).padding(bottom = 24.dp)) {
        Text(t("notifications"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
        Text(tr("Chưa có thông báo", "No notifications yet"), color = Theme.text.copy(alpha = 0.6f), modifier = Modifier.padding(top = 14.dp))
    }
}

@Composable
fun SourcesContent() {
    Column(Modifier.fillMaxWidth().padding(18.dp).padding(bottom = 24.dp)) {
        Text(tr("Nguồn", "Sources"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
        Text(tr("Jellyfin / Emby / tệp cục bộ: sắp có.", "Jellyfin / Emby / local files: coming soon."), color = Theme.text.copy(alpha = 0.6f), modifier = Modifier.padding(top = 14.dp))
    }
}
