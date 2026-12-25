package app.orbo.android

import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

class UpdateFiles : androidx.core.content.FileProvider()

/**
 * New version from inside the app (APP_SPEC 2.5). Official builds follow the GitHub release `android` / `androidtv`, the Quest build
 * `latest-quest` (BuildConfig.UPDATE_TAG, set by the workflow that publishes them); every other build never asks.
 * The file comes only from Orbo's own releases and has to match the SHA-256 GitHub names for it; Android itself then refuses
 * anything not signed with Orbo's key.
 */
object Updates {
    data class Offer(val build: Int, val version: String, val notes: String, val url: String, val sha: String, val size: Long)
    var offer by mutableStateOf<Offer?>(null)
    /** 0..1 while the file comes in */
    var progress by mutableStateOf<Float?>(null)
    /** the installer was opened: still here = not installed (yet) */
    var opened by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    private var asked = 0L
    private var job: Job? = null
    private val client by lazy { OkHttpClient() }
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-update", 0)
    private val dir get() = File(Net.ctx.cacheDir, "update")
    private val quest = BuildConfig.FLAVOR == "quest"

    /** A release as GitHub describes it; null when it is not newer or not complete. */
    fun parse(j: JSONObject, build: Int): Offer? {
        val name = j.optString("name"); val body = j.optString("body")
        val n = Regex("build (\\d+)").find("$name\n$body")?.groupValues?.get(1)?.toIntOrNull() ?: return null
        if (n <= build) return null
        val a = j.optJSONArray("assets")?.objs()?.firstOrNull { it.optString("name").endsWith(".apk") } ?: return null
        val url = a.optString("browser_download_url"); val sha = a.optString("digest").removePrefix("sha256:").lowercase()
        if (!url.startsWith(BuildConfig.UPDATE_FILES) || !Regex("[0-9a-f]{64}").matches(sha)) return null
        val official = Regex("^Official [^\\n]*?\\(build \\d+\\)\\.\\s*").find(body)
        return Offer(n, Regex("\\d+\\.\\d+(\\.\\d+)?").find(name)?.value ?: "", if (official != null) body.substring(official.range.last + 1).trim() else "", url, sha, a.optLong("size"))
    }

    suspend fun check() {
        val now = System.currentTimeMillis()
        if (BuildConfig.UPDATE_TAG.isEmpty() || progress != null || now - asked < 3_600_000) return
        asked = now
        val j = withContext(Dispatchers.IO) { runCatching {
            client.newCall(Request.Builder().url(BuildConfig.UPDATE_API + BuildConfig.UPDATE_TAG).build()).execute().use { r -> if (r.isSuccessful) JSONObject(r.body!!.string()) else null }
        }.getOrNull() }
        if (j == null) { asked = 0; return }
        val o = parse(j, BuildConfig.VERSION_CODE)
        if (o == null) { withContext(Dispatchers.IO) { dir.deleteRecursively() }; offer = null; return }   // up to date: the last download is no longer needed
        if (prefs.getInt("laterBuild", 0) == o.build && now < prefs.getLong("laterUntil", 0)) return
        if (offer != o) { offer = o; opened = false; error = null }
    }

    /** "Later": quiet about this build for a day (Quest: three, its builds follow each other quickly). A newer one asks at once. */
    fun later() {
        val o = offer ?: return
        job?.cancel(); job = null; progress = null; error = null; opened = false; offer = null
        prefs.edit().putInt("laterBuild", o.build).putLong("laterUntil", System.currentTimeMillis() + (if (quest) 3 else 1) * 86_400_000L).apply()
    }

    fun start(ctx: Context) {
        val o = offer ?: return
        if (progress != null) return
        error = null; progress = 0f
        job = App.scope.launch {
            val f = try { withContext(Dispatchers.IO) { fetch(o) } } catch (e: CancellationException) { throw e } catch (e: Exception) {
                progress = null
                error = if (e is SecurityException) tr("File tải về không khớp nên chưa cài. Hãy thử lại sau ít phút.", "The downloaded file did not match, so it was not installed. Try again in a few minutes.")
                    else tr("Không tải được bản mới. Hãy kiểm tra mạng rồi thử lại.", "Could not download the update. Check the connection and try again.")
                return@launch
            }
            progress = null
            try { open(ctx, f); opened = true } catch (_: Exception) {
                error = if (quest) tr("Kính này không cho app mở trình cài đặt. Hãy cài bằng SideQuest như lần đầu.", "This headset does not let apps open the installer. Install it with SideQuest, as the first time.")
                    else tr("Máy này không mở được trình cài đặt.", "This device could not open its installer.")
            }
        }
    }

    private fun sha(f: File): String {
        val d = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { s -> val b = ByteArray(1 shl 16); while (true) { val n = s.read(b); if (n < 0) break; d.update(b, 0, n) } }
        return d.digest().joinToString("") { "%02x".format(it) }
    }

    /** Kept until the app is up to date: Android may close Orbo when "install unknown apps" is allowed, the second try then needs no download. */
    private suspend fun fetch(o: Offer): File {
        val f = File(dir, "Orbo-${o.build}.apk")
        if (f.isFile && sha(f) == o.sha) return f
        dir.deleteRecursively(); dir.mkdirs()
        val part = File(dir, "part")
        client.newCall(Request.Builder().url(o.url).build()).execute().use { r ->
            if (!r.isSuccessful) throw java.io.IOException("HTTP ${r.code}")
            val body = r.body!!; val all = body.contentLength().takeIf { it > 0 } ?: o.size
            var have = 0L; var told = 0L
            body.byteStream().use { s -> part.outputStream().use { w ->
                val b = ByteArray(1 shl 16)
                while (true) {
                    currentCoroutineContext().ensureActive()
                    val n = s.read(b); if (n < 0) break
                    w.write(b, 0, n); have += n
                    if (all > 0 && have - told > all / 100) { told = have; val p = (have.toFloat() / all).coerceIn(0f, 1f); withContext(Dispatchers.Main) { if (job?.isActive == true) progress = p } }
                }
            } }
        }
        if (sha(part) != o.sha) { part.delete(); throw SecurityException("sha256") }
        if (!part.renameTo(f)) throw java.io.IOException("rename")
        return f
    }

    /** The system's own installer: asks once to allow Orbo to install apps, then "Update", then offers to open the new version. */
    private fun open(ctx: Context, f: File) {
        val uri = androidx.core.content.FileProvider.getUriForFile(ctx, ctx.packageName + ".update", f)
        ctx.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    val title get() = tr("Có bản Orbo mới", "New version of Orbo")
    val text: String get() = offer?.let { o -> (if (o.version.isNotEmpty()) o.version else tr("Bản ", "Build ") + o.build) + (if (o.size > 0) " · ${o.size / 1_000_000} MB" else "") } ?: ""
    val hint get() = tr("Nếu máy hỏi, hãy cho phép Orbo cài ứng dụng, rồi quay lại và bấm Cập nhật. Hồ sơ và phim đã tải vẫn còn.", "If asked, allow Orbo to install apps, then go back and press Update. Profiles and downloads stay.")
    val go get() = if (opened) tr("Mở lại trình cài đặt", "Open the installer again") else if (error != null) tr("Thử lại", "Try again") else tr("Cập nhật", "Update")
}

/** Looks for a new version (at most once an hour while the app is used) and shows it, never over a film and never to a child's profile. */
@Composable
fun UpdateHost(show: @Composable () -> Unit) {
    val scope = rememberCoroutineScope()
    LaunchedEffect(App.currentID) { if (App.current != null) Updates.check() }
    androidx.lifecycle.compose.LifecycleEventEffect(androidx.lifecycle.Lifecycle.Event.ON_START) { if (App.current != null) scope.launch { Updates.check() } }
    if (Updates.offer != null && App.current?.kid == false && Nav.stack.none { it is Route.Play }) show()
}

@Composable
fun UpdateBar(p: Float, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().height(6.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.2f))) { Box(Modifier.fillMaxHeight().fillMaxWidth(p).background(Color.White, CircleShape)) }
}

@Composable
fun UpdateSheet() {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    Sheet({ Updates.later() }, full = true) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(top = 16.dp, bottom = 36.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(Updates.title, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text(Updates.text, color = Theme.text.copy(alpha = 0.7f), fontSize = 14.sp)
            Updates.offer?.notes?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Theme.text.copy(alpha = 0.85f), fontSize = 15.sp, textAlign = TextAlign.Center) }
            val p = Updates.progress
            if (p != null) { UpdateBar(p); Text(tr("Đang tải ", "Downloading ") + "${(p * 100).toInt()}%", color = Theme.text.copy(alpha = 0.7f), fontSize = 13.sp) }
            else {
                Text(Updates.error ?: Updates.hint, color = if (Updates.error != null) Color(0xFFFFA24A) else Theme.text.copy(alpha = 0.55f), fontSize = 13.sp, textAlign = TextAlign.Center)
                Capsule(Updates.go) { Updates.start(ctx) }
            }
            Capsule(if (p != null) tr("Huỷ", "Cancel") else tr("Để sau", "Later"), filled = false) { Updates.later() }
        }
    }
}
