package app.orbo.android

import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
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
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** Links the app is opened with that the UI handles later (APP_SPEC 16): orbo://open (TV home "Continue watching"),
 *  the TV pairing QR on a phone (https://orbo-tv.pages.dev/tv.html?c=CODE) and a voice search query (TV). */
object DeepLink {
    var open by mutableStateOf<Uri?>(null)
    var pairCode by mutableStateOf<String?>(null)
    var search by mutableStateOf<String?>(null)
    fun handle(u: Uri): Boolean {
        if (u.scheme == "orbo" && u.host == "open") { open = u; return true }
        if (u.scheme == "https" && u.host == "orbo-tv.pages.dev" && u.path == "/tv.html") { u.getQueryParameter("c")?.uppercase()?.filter { it.isLetterOrDigit() }?.takeIf { it.length == 8 }?.let { pairCode = it }; return true }
        return false
    }
}

/** "Play on TV": hand what the phone is playing to the Orbo TV app of the same account (Cinesense /api/cast, APP_SPEC 16.7). */
object CastToTv {
    suspend fun send(meta: Meta, videoID: String, position: Double, duration: Double): Boolean = withContext(Dispatchers.IO) {
        Backend.restore()
        val tk = Backend.access ?: return@withContext false
        val item = JSONObject().put("id", meta.imdbID).put("type", meta.type).put("name", meta.name).put("poster", meta.poster ?: JSONObject.NULL)
            .put("videoID", videoID).put("position", position).put("duration", duration)
        Net.send("POST", "$CINESENSE/api/cast", JSONObject().put("item", item).toString(), mapOf("Authorization" to "Bearer $tk"), 15).first == 200
    }
    suspend fun take(): JSONObject? = withContext(Dispatchers.IO) {
        val tk = Backend.access ?: return@withContext null
        val (c, b) = Net.send("GET", "$CINESENSE/api/cast", null, mapOf("Authorization" to "Bearer $tk"), 15)
        if (c == 401) { Backend.restore(); return@withContext null }
        if (c != 200) null else runCatching { JSONObject(b).optJSONObject("item") }.getOrNull()
    }
}

/**
 * Phone side of the TV QR when the camera opens the app (App Link). Login: approve with this phone's session (the TV gets its own).
 * Trakt / MDBList / debrid: send what the current profile already has; otherwise (and for add-ons) the web page opens in a browser tab.
 */
@Composable
fun PairApproveSheet(code: String, onClose: () -> Unit) {
    var kind by remember { mutableStateOf<String?>(null) }; var meta by remember { mutableStateOf(JSONObject()) }
    var msg by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }; var done by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope(); val ctx = androidx.compose.ui.platform.LocalContext.current
    val web = "https://orbo-tv.pages.dev/tv.html?c=$code"
    fun openWeb() { runCatching { androidx.browser.customtabs.CustomTabsIntent.Builder().build().launchUrl(ctx, Uri.parse(web)) }; onClose() }
    LaunchedEffect(code) {
        val (c, b) = withContext(Dispatchers.IO) { Net.send("GET", "$CINESENSE/api/tv/$code", null, emptyMap(), 15) }
        val o = runCatching { JSONObject(b) }.getOrNull()
        if (c != 200 || o == null || o.optString("status") != "pending") { msg = tr("Mã đã hết hạn hoặc đã dùng. Mở mã QR mới trên TV.", "The code expired or was used. Show a new QR on the TV."); return@LaunchedEffect }
        kind = o.optString("kind"); meta = o.optJSONObject("meta") ?: JSONObject()
    }
    val p = App.current
    val svc = meta.optString("service")
    val payload: JSONObject? = when (kind) {
        "trakt" -> p?.let { pr -> Trackers.token("trakt", pr.id)?.let { JSONObject().put("access", it).put("refresh", Trackers.refreshToken("trakt", pr.id) ?: JSONObject.NULL).put("user", Trackers.username("trakt", pr.id) ?: JSONObject.NULL) } }
        "mdblist" -> p?.let { pr -> Trackers.token("mdblist", pr.id)?.let { JSONObject().put("key", it) } }
        "debrid" -> Debrid.key(svc)?.let { JSONObject().put("service", svc).put("key", it) }
        else -> null
    }
    val title = when (kind) {
        "login" -> tr("Đăng nhập Orbo trên TV?", "Sign in to Orbo on your TV?")
        "trakt" -> tr("Gửi kết nối Trakt sang TV?", "Send your Trakt link to the TV?")
        "mdblist" -> tr("Gửi key MDBList sang TV?", "Send your MDBList key to the TV?")
        "debrid" -> tr("Gửi key debrid sang TV?", "Send your debrid key to the TV?")
        "addon" -> tr("Thêm add-on vào TV", "Add an add-on to the TV")
        else -> "Orbo TV"
    }
    Sheet(onClose, full = false) {
        Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(if (done) "✓" else title, color = Color.White, fontSize = if (done) 44.sp else 21.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            if (!done && kind != null) {
                Text(if (code.length == 8) code.take(4) + "-" + code.drop(4) else code, color = Color.White.copy(alpha = 0.7f), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                if (kind == "login") Text(App.email ?: "", color = Color.White.copy(alpha = 0.7f), fontSize = 15.sp)
                if (kind != "login" && meta.optString("profile").isNotEmpty()) Text("Profile TV: " + meta.optString("profile"), color = Color.White.copy(alpha = 0.7f), fontSize = 15.sp)
                val canSend = kind == "login" && App.email != null || payload != null
                if (canSend) Capsule(if (busy) "…" else tr("Xác nhận", "Confirm")) {
                    if (busy) return@Capsule; busy = true; msg = null
                    scope.launch {
                        val ok = withContext(Dispatchers.IO) {
                            val h = if (kind == "login") { Backend.restore(); Backend.access?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap() } else emptyMap()
                            val body = if (kind == "login") "{}" else JSONObject().put("payload", payload).toString()
                            Net.send("POST", "$CINESENSE/api/tv/$code/approve", body, h, 20)
                        }
                        busy = false
                        if (ok.first == 200) { done = true; Haptic.success(); kotlinx.coroutines.delay(1400); onClose() }
                        else msg = runCatching { JSONObject(ok.second).optString("error") }.getOrNull()?.ifEmpty { null } ?: "HTTP ${ok.first}"
                    }
                }
                if (!canSend) Text(tr("Profile này chưa có, mở trang web để nhập.", "This profile doesn't have it yet; open the web page to enter it."), color = Color.White.copy(alpha = 0.7f), fontSize = 14.sp, textAlign = TextAlign.Center)
                Text(tr("Mở bằng trình duyệt", "Open in browser"), color = Theme.light, fontSize = 14.sp, modifier = Modifier.clip(RoundedCornerShape(8.dp)).tap { openWeb() }.padding(8.dp))
            }
            msg?.let { Text(it, color = Color(0xFFFF8A7A), fontSize = 14.sp, textAlign = TextAlign.Center) }
        }
    }
}
