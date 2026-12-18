package app.orbo.android

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** TV <-> phone hand-over through Cinesense /api/tv (APP_SPEC 16.2). The TV starts a code, shows it as a QR to
 *  orbo-tv.pages.dev/tv.html?c=CODE, and polls; the phone approves a login or sends a value (Trakt token, MDBList key, add-on URL, debrid key). */
object TvPair {
    class Session(val code: String, val secret: String, val url: String)

    suspend fun start(kind: String, meta: Map<String, String> = emptyMap()): Session? = withContext(Dispatchers.IO) {
        val body = JSONObject().put("kind", kind).put("device", "Android TV"); meta.forEach { (k, v) -> body.put(k, v) }
        val (c, b) = Net.send("POST", "$CINESENSE/api/tv/start", body.toString(), emptyMap(), 20)
        if (c != 200) return@withContext null
        runCatching { val o = JSONObject(b); Session(o.getString("code"), o.getString("secret"), o.getString("url")) }.getOrNull()
    }

    /** null = still waiting, JSONObject = the phone's answer; throws when the code expired. */
    suspend fun poll(s: Session): JSONObject? = withContext(Dispatchers.IO) {
        val (c, b) = Net.send("POST", "$CINESENSE/api/tv/${s.code}/poll", JSONObject().put("secret", s.secret).toString(), emptyMap(), 20)
        if (c == 404) throw IllegalStateException("expired")
        val o = runCatching { JSONObject(b) }.getOrNull() ?: return@withContext null
        if (o.optString("status") == "done") o.optJSONObject("payload") ?: JSONObject() else null
    }

    fun qr(text: String, px: Int = 600): Bitmap {
        val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, px, px, mapOf(EncodeHintType.MARGIN to 1))
        val bmp = Bitmap.createBitmap(m.width, m.height, Bitmap.Config.ARGB_8888)
        for (y in 0 until m.height) for (x in 0 until m.width) bmp.setPixel(x, y, if (m[x, y]) android.graphics.Color.BLACK else android.graphics.Color.WHITE)
        return bmp
    }

    fun pretty(code: String) = if (code.length == 8) code.take(4) + "-" + code.drop(4) else code
}

@Composable
fun QrImage(text: String, size: Dp = 260.dp) {
    val bmp = remember(text) { TvPair.qr(text).asImageBitmap() }
    Box(Modifier.size(size).clip(RoundedCornerShape(14.dp)).background(Color.White).padding(10.dp)) {
        Image(bmp, null, Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
    }
}

/**
 * A QR code for one hand-over (kind = login / trakt / mdblist / addon / debrid). Renews itself when the code expires (15 min)
 * and calls [onResult] once with the phone's payload. Shows the address and code too, for typing on a laptop.
 */
@Composable
fun PairQr(kind: String, meta: Map<String, String> = emptyMap(), size: Dp = 260.dp, onResult: suspend (JSONObject) -> Unit) {
    var s by remember { mutableStateOf<TvPair.Session?>(null) }
    var err by remember { mutableStateOf<String?>(null) }
    var round by remember { mutableIntStateOf(0) }
    LaunchedEffect(kind, round) {
        err = null; s = null
        val ses = TvPair.start(kind, meta)
        if (ses == null) { err = tr("Không kết nối được máy chủ, thử lại…", "Can't reach the server, retrying…"); delay(5000); round++; return@LaunchedEffect }
        s = ses
        val until = System.currentTimeMillis() + 14 * 60_000
        while (System.currentTimeMillis() < until) {
            delay(3000)
            val r = runCatching { TvPair.poll(ses) }
            if (r.isFailure) break
            val p = r.getOrNull() ?: continue
            runCatching { onResult(p) }.onFailure { err = it.message }
            return@LaunchedEffect
        }
        round++
    }
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        val cur = s
        if (cur == null) Box(Modifier.size(size), Alignment.Center) { TvSpinner() } else QrImage(cur.url, size)
        if (cur != null) {
            Text("orbo-tv.pages.dev/tv.html", color = Color.White.copy(alpha = 0.7f), fontSize = 15.sp)
            Text(TvPair.pretty(cur.code), color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, letterSpacing = 3.sp)
        }
        err?.let { Text(it, color = Color(0xFFFF8A7A), fontSize = 14.sp) }
    }
}
