package app.orbo.android

import androidx.compose.ui.graphics.asAndroidBitmap
import android.app.Activity
import android.graphics.Bitmap
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gitems
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.request.ImageRequest
import coil.request.SuccessResult
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

// ---------------- mascots
/** Profile pictures served from GitHub Pages (docs/avatars), so new ones need no app update. Their numbers start at 100;
 *  the manifest is read once per launch and the last copy kept for offline use. */
object AvatarStore {
    const val remoteFrom = 100
    private const val base = "https://tqanh12.github.io/orbo/avatars/"
    class Group(val name: JSONObject, val ids: List<Int>)
    private val versions = java.util.concurrent.ConcurrentHashMap<Int, Int>()
    var groups by mutableStateOf<List<Group>>(emptyList()); private set
    private var asked = false
    private fun apply(text: String): Boolean = runCatching {
        val a = JSONObject(text).getJSONArray("groups")
        groups = (0 until a.length()).map { i -> val g = a.getJSONObject(i); val items = g.getJSONArray("items")
            Group(g.getJSONObject("name"), (0 until items.length()).map { k -> val x = items.getJSONObject(k); x.getInt("id").also { versions[it] = x.optInt("v", 1) } }) }
    }.isSuccess
    fun start() {
        if (asked) return; asked = true
        App.prefs.getString("avatarCatalog", null)?.let { apply(it) }
        CoroutineScope(Dispatchers.Main).launch {
            Net.getRaw(base + "avatars.json?t=" + System.currentTimeMillis() / 60000, timeout = 10)?.let { if (apply(it)) App.prefs.edit().putString("avatarCatalog", it).apply() }
        }
    }
    fun url(id: Int) = "$base$id.jpg?v=${versions[id] ?: 1}"
}

object Mascot {
    const val photoBase = 12; const val photoCount = 16; const val total = 28; const val adminAvatar = 28
    private const val adminHash = "16b5f3a1f6daac1eb30349326f7408807f995c94d3763651055af909d34e0c21"
    fun isAdmin(email: String?) = email != null && sha256("orbo-admin:" + email.lowercase()) == adminHash
    /** (title, numbers) blocks of the pickers; no titles while the manifest has never been read. */
    fun groups(email: String?, lang: String): List<Pair<String?, List<Int>>> {
        AvatarStore.start()
        val g: List<Pair<String?, List<Int>>> = AvatarStore.groups.map { it.name.optString(lang).ifEmpty { it.name.optString("en") } to it.ids }
            .ifEmpty { listOf(null to (photoBase until total).toList()) }
        return if (isAdmin(email)) g + listOf(null to listOf(adminAvatar)) else g
    }
    fun picker(email: String?): List<Int> = groups(email, "en").flatMap { it.second }
    /** Profiles that still hold an old number show one of the first 29 web pictures (fixed mix, same on every platform).
     *  The stored number stays, so older builds keep their own picture. */
    fun shown(index: Int): Int = if (index >= AvatarStore.remoteFrom || index == adminAvatar) index
        else AvatarStore.remoteFrom + ((index - photoBase) % 29 + 29) % 29 * 7 % 29
    fun defaultPick(): Int { AvatarStore.start(); return AvatarStore.groups.flatMap { it.ids }.ifEmpty { (photoBase until total).toList() }.random() }
    /** Bundled drawable of a number; also the stand-in for a web picture that cannot be loaded. */
    fun res(index: Int): Int {
        val n = if (index == adminAvatar) photoCount else if (index >= photoBase) (index - photoBase) % photoCount else index % photoCount
        return Net.ctx.resources.getIdentifier("mascot$n", "drawable", Net.ctx.packageName)
    }
}

/** The picture of an avatar number. Numbers from 100 come from the web, the rest are bundled. */
@Composable private fun AvatarImage(stored: Int, modifier: Modifier) {
    val index = Mascot.shown(stored)
    if (index < AvatarStore.remoteFrom) { Image(painterResource(Mascot.res(index)), null, modifier, contentScale = ContentScale.Crop); return }
    AvatarStore.start()
    val offline = painterResource(Mascot.res(index))
    coil.compose.AsyncImage(ImageRequest.Builder(LocalContext.current).data(AvatarStore.url(index)).build(), null, modifier.background(Color.White.copy(alpha = 0.08f)), error = offline, contentScale = ContentScale.Crop)
}

@Composable fun MascotView(index: Int, size: androidx.compose.ui.unit.Dp, modifier: Modifier = Modifier) =
    AvatarImage(index, modifier.size(size).clip(CircleShape).border(1.dp, Color.White.copy(alpha = 0.25f), CircleShape))

@Composable fun MascotTile(index: Int, size: androidx.compose.ui.unit.Dp, modifier: Modifier = Modifier) {
    val sh = RoundedCornerShape(size * 0.2f)
    AvatarImage(index, modifier.size(size).clip(sh).border(1.dp, Color.White.copy(alpha = 0.2f), sh))
}

// ---------------- sheet helper
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Sheet(onDismiss: () -> Unit, full: Boolean = true, content: @Composable ColumnScope.() -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = full), containerColor = Theme.bg, contentColor = Theme.text,
        dragHandle = { Box(Modifier.padding(top = 8.dp, bottom = 4.dp).size(36.dp, 4.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.3f))) }) { content() }
}

// ---------------- poster wall (login background)
@Composable
fun PosterWall(modifier: Modifier = Modifier) {
    var posters by remember { mutableStateOf<List<String>>(emptyList()) }
    LaunchedEffect(Unit) {
        val list = withContext(Dispatchers.IO) {
            val u = mutableListOf<String>()
            Tmdb.trendingWeek("en").forEach { it.poster?.let { p -> u += "https://image.tmdb.org/t/p/w342$p" } }
            if (u.size < 24) AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0]).forEach { m -> m.poster?.let { u += it } }
            u.distinct().shuffled()
        }
        posters = list
    }
    val cfg = LocalConfiguration.current
    val cols = if (cfg.screenWidthDp < 640) 4 else 6
    val a by animateFloatAsState(if (posters.isEmpty()) 0f else 0.85f, tween(1200), label = "wallA")
    Box(modifier.fillMaxSize().background(Theme.bg)) {
        if (posters.isNotEmpty()) {
            val inf = rememberInfiniteTransition(label = "wall")
            Box(Modifier.fillMaxSize().clipToBounds()) {
                Row(Modifier.requiredWidth((cfg.screenWidthDp * 1.4f).dp).align(Alignment.Center).rotate(-8f).graphicsLayer { scaleX = 1.15f; scaleY = 1.15f; alpha = a }.blur(3.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    for (c in 0 until cols) {
                        val rev = c % 2 == 1; val dur = if (rev) 95000 else 80000
                        val p by inf.animateFloat(0f, 1f, infiniteRepeatable(tween(dur, easing = LinearEasing)), label = "c$c")
                        val colPosters = remember(posters, c) { val s = posters.drop(c * 3) + posters.take(c * 3); (0 until 8).map { s[it % s.size] } }
                        BoxWithConstraints(Modifier.weight(1f).fillMaxHeight()) {
                            val w = maxWidth; val ph = w * 1.5f + 14.dp
                            val total = ph * 8
                            Column(Modifier.requiredHeight(total * 2).graphicsLayer { translationY = (if (rev) -(1f - p) else -p) * total.toPx() }, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                                repeat(2) { colPosters.forEach { OImage(it, Modifier.fillMaxWidth().aspectRatio(1f / 1.5f).clip(RoundedCornerShape(14.dp)), maxPx = 342) } }
                            }
                        }
                    }
                }
            }
        }
        Box(Modifier.fillMaxSize().background(Brush.radialGradient(listOf(Theme.accent.copy(alpha = 0.28f), Color.Transparent), Offset(0f, 0f), 900f)))
        Box(Modifier.fillMaxSize().background(Brush.radialGradient(listOf(Theme.purple.copy(alpha = 0.22f), Color.Transparent), Offset(2000f, 3000f), 1400f)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Theme.bg.copy(alpha = 0.45f), Theme.bg.copy(alpha = 0.62f), Theme.bg.copy(alpha = 0.8f)))))
    }
}

// ---------------- login
@Composable
fun PasswordField(placeholder: String, value: String, onChange: (String) -> Unit) {
    var shown by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = 0.1f)).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        androidx.compose.foundation.text.BasicTextField(value, onChange, Modifier.weight(1f).padding(vertical = 16.dp), singleLine = true,
            textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = 16.sp), cursorBrush = SolidColor(Color.White),
            visualTransformation = if (shown) VisualTransformation.None else TightMask, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            decorationBox = { f -> if (value.isEmpty()) Text(placeholder, color = Color.White.copy(alpha = 0.4f), fontSize = 16.sp); f() })
        Icon(if (shown) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, null, tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(24.dp).tap { shown = !shown })
    }
}

@Composable
fun FieldBox(placeholder: String, value: String, onChange: (String) -> Unit, modifier: Modifier = Modifier, keyboard: KeyboardType = KeyboardType.Text, size: Int = 16, center: Boolean = false) {
    Box(modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = 0.1f)).padding(16.dp)) {
        androidx.compose.foundation.text.BasicTextField(value, onChange, Modifier.fillMaxWidth(), singleLine = true,
            textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = size.sp, textAlign = if (center) TextAlign.Center else TextAlign.Start), cursorBrush = SolidColor(Color.White),
            keyboardOptions = KeyboardOptions(keyboardType = keyboard),
            decorationBox = { f -> if (value.isEmpty()) Text(placeholder, color = Color.White.copy(alpha = 0.4f), fontSize = size.sp, modifier = Modifier.fillMaxWidth(), textAlign = if (center) TextAlign.Center else TextAlign.Start); f() })
    }
}

@Composable
fun LoginCard() {
    var mode by remember { mutableStateOf("in") }
    var email by remember { mutableStateOf("") }; var pw by remember { mutableStateOf("") }; var confirm by remember { mutableStateOf("") }
    var msg by remember { mutableStateOf<String?>(null) }; var isErr by remember { mutableStateOf(false) }; var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope(); val ctx = LocalContext.current; val focus = LocalFocusManager.current
    val valid = email.contains("@") && email.contains(".") && when (mode) { "forgot" -> true; "in" -> pw.length >= 6; else -> pw.length >= 6 && confirm.isNotEmpty() }
    fun go(m: String) { mode = m; msg = null; pw = ""; confirm = "" }
    Column(Modifier.widthIn(max = 380.dp).fillMaxWidth().glass(RoundedCornerShape(18.dp), 0.6f).padding(24.dp), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text("ORBO", color = Theme.text, fontSize = 34.sp, fontFamily = OrboThin, fontWeight = FontWeight.Thin, letterSpacing = 6.sp)
        FieldBox(t("email"), email, { email = it }, keyboard = KeyboardType.Email)
        if (mode != "forgot") PasswordField(t("password"), pw) { pw = it }
        if (mode == "up") PasswordField(t("confirmPassword"), confirm) { confirm = it }
        msg?.let { Text(it, color = if (isErr) Color(0xFFFF6B6B) else Theme.light, fontSize = 13.sp, textAlign = TextAlign.Center) }
        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Theme.accent.copy(alpha = if (valid && !busy) 1f else 0.4f)).tap(valid && !busy) {
            focus.clearFocus(); msg = null; busy = true
            val e = email.trim()
            scope.launch {
                try {
                    when (mode) {
                        "in" -> App.signIn(e, pw)
                        "up" -> { if (pw != confirm) { isErr = true; msg = t("passwordsDiffer") } else if (!App.signUp(e, pw)) { isErr = false; msg = t("confirmSent"); mode = "in"; pw = ""; confirm = "" } }
                        else -> { Backend.resetPassword(e); isErr = false; msg = t("resetSent") }
                    }
                } catch (x: Throwable) { isErr = true; msg = App.authMessage(x) }
                busy = false
            }
        }.padding(16.dp), Alignment.Center) {
            if (busy) CircularProgressIndicator(Modifier.size(20.dp), Theme.onAccent, strokeWidth = 2.dp) else Text(t(when (mode) { "in" -> "signIn"; "up" -> "signUp"; else -> "sendReset" }), color = Theme.onAccent, fontWeight = FontWeight.Bold)
        }
        if (mode != "forgot" && Backend.configured) {
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = 0.14f)).tap(!busy) {
                busy = true
                scope.launch {
                    try { val tok = GoogleAuth.signIn(ctx as Activity); if (tok != null) App.google(tok) } catch (x: Throwable) { isErr = true; msg = if (x is AuthException) App.authMessage(x) else t("errGeneric") }
                    busy = false
                }
            }.padding(16.dp), Arrangement.Center, Alignment.CenterVertically) {
                Image(painterResource(R.drawable.google_g), null, Modifier.size(20.dp)); Spacer(Modifier.width(10.dp)); Text(t("continueGoogle"), color = Color.White, fontWeight = FontWeight.Bold)
            }
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when (mode) {
                "in" -> { Text(t("forgotPassword"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { go("forgot") }); Text(t("noAccount"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { go("up") }) }
                "up" -> Text(t("haveAccount"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { go("in") })
                else -> Text(t("back"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { go("in") })
            }
        }
    }
}

object GoogleAuth {
    suspend fun signIn(act: Activity): String? {
        val cm = androidx.credentials.CredentialManager.create(act)
        val opt = com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption.Builder(BuildConfig.GOOGLE_WEB_CLIENT_ID).build()
        val req = androidx.credentials.GetCredentialRequest.Builder().addCredentialOption(opt).build()
        return try {
            val r = cm.getCredential(act, req)
            com.google.android.libraries.identity.googleid.GoogleIdTokenCredential.createFrom(r.credential.data).idToken
        } catch (e: androidx.credentials.exceptions.GetCredentialCancellationException) { null }
    }
}

@Composable
fun NewPasswordSheet(onDone: () -> Unit) {
    var pw by remember { mutableStateOf("") }; var err by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }; val scope = rememberCoroutineScope()
    Sheet(onDone) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(t("setPassword"), color = Theme.text, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            PasswordField(t("newPassword"), pw) { pw = it }
            err?.let { Text(it, color = Color(0xFFFF6B6B), fontSize = 13.sp) }
            Capsule(t("setPassword"), modifier = Modifier.alpha(if (pw.length >= 6 && !busy) 1f else 0.4f)) { if (pw.length >= 6 && !busy) { busy = true; scope.launch { try { App.updatePassword(pw); onDone() } catch (x: Throwable) { err = App.authMessage(x) }; busy = false } } }
        }
    }
}

// ---------------- profile backdrop (Netflix-style key art)
/** ids = "tmdb:…" + IMDb id, used to leave out titles hidden on any profile (APP_SPEC 6.6). */
class Slide(val url: String, val logo: String?, val subtitle: String, val name: String = "", var focalX: Float = 0.5f, var focalY: Float = 0.4f, var bmp: ImageBitmap? = null, val ids: List<String> = emptyList(), var logoBmp: ImageBitmap? = null)

object Backdrop {
    private val file get() = File(Net.ctx.filesDir, "orbo-backdrop.json")
    fun load(lang: String, wide: Boolean): List<Slide>? = runCatching {
        val o = JSONObject(file.readText()); if (o.optString("lang") != lang || o.optBoolean("wide") != wide) return null
        o.optJSONArray("slides").objs().map { Slide(it.optString("url"), it.str("logo"), it.optString("sub"), it.optString("name"), it.optDouble("fx", .5).toFloat(), it.optDouble("fy", .4).toFloat(), ids = it.optJSONArray("ids")?.let { a -> (0 until a.length()).map { i -> a.optString(i) } } ?: return null) }.takeIf { it.isNotEmpty() }
    }.getOrNull()?.takeIf { it.size >= 3 }   // a saved set under 3 slides is never used
    fun save(lang: String, wide: Boolean, s: List<Slide>) { if (s.size < 3) return; runCatching { file.writeText(JSONObject().put("lang", lang).put("wide", wide).put("slides", s.toJsonArr { JSONObject().put("url", it.url).put("logo", it.logo ?: JSONObject.NULL).put("sub", it.subtitle).put("name", it.name).put("fx", it.focalX.toDouble()).put("fy", it.focalY.toDouble()).put("ids", org.json.JSONArray(it.ids)) }).toString()) } }

    private val faceClient by lazy {
        com.google.mlkit.vision.face.FaceDetection.getClient(com.google.mlkit.vision.face.FaceDetectorOptions.Builder()
            .setPerformanceMode(com.google.mlkit.vision.face.FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE).setMinFaceSize(0.04f).build())
    }

    /** Subject of landscape art, like iOS Focus.point: faces first (ML Kit, which also finds faces in profile / tilted;
     *  the old android.media.FaceDetector missed most of them, so many heroes fell back to the centre and cut faces, Cane 19/12),
     *  union of the two biggest; else a saliency guess (edge energy); else (0.5, 0.4). Call off the main thread. */
    fun focal(b: Bitmap): Pair<Float, Float> = focalInfo(b).let { it.first to it.second }

    /** [focal] plus whether a FACE was found (false = saliency guess / centre): the TV hero keeps the picture's top edge and zooms barely when there is none, so it never cuts a masked head (Cane 24/12). */
    fun focalInfo(b: Bitmap): Triple<Float, Float, Boolean> {
        val s = 640f / maxOf(b.width, b.height, 1); val w = maxOf(2, (b.width * minOf(1f, s)).toInt() and 1.inv()); val h = maxOf(2, (b.height * minOf(1f, s)).toInt())
        val small = runCatching { Bitmap.createScaledBitmap(b, w, h, true) }.getOrNull() ?: return Triple(0.5f, 0.4f, false)
        if (android.os.Looper.myLooper() != android.os.Looper.getMainLooper()) runCatching {
            val faces = com.google.android.gms.tasks.Tasks.await(faceClient.process(com.google.mlkit.vision.common.InputImage.fromBitmap(small, 0)), 5, java.util.concurrent.TimeUnit.SECONDS)
            if (faces.isNotEmpty()) {
                val big = faces.map { it.boundingBox }.sortedByDescending { it.width() * it.height() }.take(2)
                val r = android.graphics.Rect(big[0]); big.drop(1).forEach { r.union(it) }
                return Triple((r.exactCenterX() / w).coerceIn(0f, 1f), (r.exactCenterY() / h).coerceIn(0f, 1f), true)
            }
        }
        runCatching {
            val rgb = small.copy(Bitmap.Config.RGB_565, false)
            val faces = arrayOfNulls<android.media.FaceDetector.Face>(2)
            val n = android.media.FaceDetector(w, h, 2).findFaces(rgb, faces)
            if (n > 0) {
                val pts = faces.filterNotNull().map { f -> val p = android.graphics.PointF(); f.getMidPoint(p); p }
                return Triple(pts.map { it.x }.average().toFloat() / w, pts.map { it.y }.average().toFloat() / h, true)
            }
        }
        return runCatching { salient(small) }.getOrDefault(0.5f to 0.4f).let { Triple(it.first, it.second, false) }
    }

    /** Cheap attention guess: where the detail (luminance edges) is, centre-weighted. Stands in for Vision's saliency on iOS. */
    private fun salient(b: Bitmap): Pair<Float, Float> {
        val gw = 64; val gh = maxOf(8, (64f * b.height / b.width).toInt())
        val g = Bitmap.createScaledBitmap(b, gw, gh, true); val px = IntArray(gw * gh); g.getPixels(px, 0, gw, 0, 0, gw, gh)
        val l = FloatArray(px.size) { val c = px[it]; 0.299f * ((c shr 16) and 255) + 0.587f * ((c shr 8) and 255) + 0.114f * (c and 255) }
        var sx = 0.0; var sy = 0.0; var sw = 0.0
        for (y in 1 until gh - 1) for (x in 1 until gw - 1) {
            val i = y * gw + x
            val e = kotlin.math.abs(l[i + 1] - l[i - 1]) + kotlin.math.abs(l[i + gw] - l[i - gw])
            val dx = x / gw.toFloat() - 0.5f; val dy = y / gh.toFloat() - 0.45f
            val wgt = e.toDouble() * e * (1.0 - 1.2 * (dx * dx + dy * dy))
            if (wgt > 0) { sx += wgt * x; sy += wgt * y; sw += wgt }
        }
        if (sw <= 0) return 0.5f to 0.4f
        return ((sx / sw) / gw).toFloat().coerceIn(0.2f, 0.8f) to ((sy / sw) / gh).toFloat().coerceIn(0.2f, 0.7f)
    }

    /** Decodes the saved picker pictures into the image cache while the intro plays, so the profile screen shows them at once (same sizes as [ProfileBackdrop]). */
    suspend fun prewarm(wide: Boolean) = withContext(Dispatchers.IO) {
        val prof = App.prefs.getString("lastProfileID", null)?.let { id -> App.profiles.firstOrNull { it.id.equals(id, true) } }
        val sets = listOfNotNull(prof?.let { loadFor(it.id, it.language, wide)?.first }, load(App.lastLang, wide))
        sets.flatten().pmap { s -> loadBitmap(s.url, 780); s.logo?.let { l -> loadBitmap(l, 500) } }
        Unit
    }

    suspend fun loadBitmap(url: String, px: Int): Bitmap? = withContext(Dispatchers.IO) {
        val r = Net.ctx.let { c -> imageLoader(c).execute(ImageRequest.Builder(c).data(url).size(px, px).allowHardware(false).build()) }
        ((r as? SuccessResult)?.drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap
    }

    /** One slide: images + IMDb id in a single TMDB request; picture decoded + subject found + logo, so a cross-fade never meets an unloaded image. */
    private suspend fun slide(kind: String, id: Int, name: String, year: String, lang: String, wide: Boolean): Slide? {
        val det = Tmdb.getObj("/$kind/$id", listOf("append_to_response=images,external_ids", "include_image_language=$lang,en,null")) ?: return null
        val im = det.optJSONObject("images") ?: return null
        val ids = listOfNotNull("tmdb:$id", "tmdb:$kind:$id", (det.str("imdb_id") ?: det.optJSONObject("external_ids")?.str("imdb_id"))?.takeIf { x -> x.isNotEmpty() })
        fun best(key: String): JSONObject? { val a = im.optJSONArray(key).objs(); return a.filter { x -> x.isNull("iso_639_1") }.maxByOrNull { x -> x.optDouble("vote_average") } ?: a.maxByOrNull { x -> x.optDouble("vote_average") } }
        val art = best(if (wide) "backdrops" else "posters") ?: return null
        val logos = im.optJSONArray("logos").objs()
        // every candidate in turn (profile language, English, no language, any) until one actually loads; only then no logo (same as iOS)
        val cands = (logos.filter { x -> x.optString("iso_639_1") == lang } + logos.filter { x -> x.optString("iso_639_1") == "en" } + logos.filter { x -> x.isNull("iso_639_1") } + logos).mapNotNull { x -> x.str("file_path") }.distinct()
        var logo: String? = null; var logoBmp: ImageBitmap? = null
        for (c in cands.take(6)) { val lb = loadBitmap("https://image.tmdb.org/t/p/w500$c", 500); if (lb != null && !LogoTone.isOpaqueBox(lb)) { logo = c; logoBmp = lb.asImageBitmap(); break } }
        val y = year.ifEmpty { (det.str("release_date") ?: det.str("first_air_date") ?: "").take(4) }
        val nm = name.ifEmpty { det.str("title") ?: det.str("name") ?: "" }
        val s = Slide("https://image.tmdb.org/t/p/${if (wide) "w1280" else "w780"}${art.optString("file_path")}", logo?.let { l -> "https://image.tmdb.org/t/p/w500$l" }, "${t(if (kind == "tv") "series" else "films")}  •  $y", nm, ids = ids)
        if (cands.isNotEmpty() && logoBmp == null) return null   // the title has a logo but none loaded: drop the slide (Cane 22/12)
        val bmp = loadBitmap(s.url, 780) ?: return null
        val (fx, fy) = withContext(Dispatchers.Default) { focal(bmp) }; s.focalX = fx; s.focalY = fy; s.bmp = bmp.asImageBitmap()
        s.logoBmp = logoBmp   // logo ready with its picture, so both appear together
        return s
    }

    /** Generic set: trending this week, never horror (genre 27; Cane 18/12: no Halloween art for someone who doesn't watch it). */
    suspend fun build(lang: String, wide: Boolean): List<Slide> = withContext(Dispatchers.IO) {
        val trend = Tmdb.getObj("/trending/all/week", listOf("language=$lang"))?.optJSONArray("results").objs()
            .filter { it.optString("media_type") in listOf("movie", "tv") && !it.optJSONArray("genre_ids").ints().contains(27) }.take(12).shuffled().take(6)   // 6: one spare for titles hidden on a profile
        trend.pmap { slide(it.optString("media_type"), it.optInt("id"), it.str("title") ?: it.str("name") ?: "", (it.str("release_date") ?: it.str("first_air_date") ?: "").take(4), lang, wide) }.filterNotNull()
    }

    /**
     * Per-profile set (APP_SPEC 3.6, Cane 18/12): titles the profile watched lately / saved in My List, plus TMDB recommendations
     * for the two most recent ones. Fewer than 3 usable titles -> the generic set. Cached per profile for 12 h (TMDB only, no Orbo server).
     */
    suspend fun buildFor(p: Prof, lang: String, wide: Boolean): List<Slide> = withContext(Dispatchers.IO) {
        val hid = p.hidden.map { it.id }.toSet()
        val seeds = (p.history.sortedByDescending { it.watchedAt }.map { it.imdb } + p.watchlist.map { it.id })
            .filter { it.startsWith("tt") && it !in hid }.distinct().take(6)
        val found = seeds.pmap { tt ->
            val o = Tmdb.getObj("/find/$tt", listOf("external_source=imdb_id")) ?: return@pmap null
            o.optJSONArray("movie_results").objs().firstOrNull()?.let { "movie" to it.optInt("id") } ?: o.optJSONArray("tv_results").objs().firstOrNull()?.let { "tv" to it.optInt("id") }
        }.filterNotNull()
        val related = found.take(2).pmap { (k, id) ->
            Tmdb.getObj("/$k/$id/recommendations", listOf("language=$lang"))?.optJSONArray("results").objs()
                .filter { !it.optJSONArray("genre_ids").ints().contains(27) || found.any { f -> f.second == id } }.take(4).map { k to it.optInt("id") }
        }.flatten()
        val pool = (found.take(4) + related.filter { r -> found.none { it.second == r.second } }.take(4)).distinctBy { it.second }
        if (pool.size < 3) return@withContext build(lang, wide)
        pool.shuffled().pmap { (k, id) -> slide(k, id, "", "", lang, wide) }.filterNotNull().filter { sl -> sl.ids.none { it in hid } }
            .ifEmpty { build(lang, wide) }
    }
    private fun pfile(pid: String) = File(Net.ctx.filesDir, "orbo-backdrop-$pid.json")
    /** Saved per-profile set; [fresh] = younger than 12 h. */
    fun loadFor(pid: String, lang: String, wide: Boolean): Pair<List<Slide>, Boolean>? = runCatching {
        val f = pfile(pid); val o = JSONObject(f.readText()); if (o.optString("lang") != lang || o.optBoolean("wide") != wide) return null
        val sl = o.optJSONArray("slides").objs().map { Slide(it.optString("url"), it.str("logo"), it.optString("sub"), it.optString("name"), it.optDouble("fx", .5).toFloat(), it.optDouble("fy", .4).toFloat(), ids = it.optJSONArray("ids")?.let { a -> (0 until a.length()).map { i -> a.optString(i) } } ?: emptyList()) }
        if (sl.size < 3) null else sl to (System.currentTimeMillis() - f.lastModified() < 12 * 3600_000L)
    }.getOrNull()
    fun saveFor(pid: String, lang: String, wide: Boolean, s: List<Slide>) { if (s.size < 3) return; runCatching { pfile(pid).writeText(JSONObject().put("lang", lang).put("wide", wide).put("slides", s.toJsonArr { JSONObject().put("url", it.url).put("logo", it.logo ?: JSONObject.NULL).put("sub", it.subtitle).put("name", it.name).put("fx", it.focalX.toDouble()).put("fy", it.focalY.toDouble()).put("ids", org.json.JSONArray(it.ids)) }).toString()) } }
}

private fun org.json.JSONArray?.ints(): List<Int> = if (this == null) emptyList() else (0 until length()).map { optInt(it) }

/** Fills its frame with the image, placing the subject at (centre, targetY), with an optional zoom around that anchor. */
@Composable
fun FocusCanvas(img: ImageBitmap, fx: Float, fy: Float, targetY: Float, zoom: Float, modifier: Modifier) {
    Canvas(modifier.clipToBounds()) {
        val iw = img.width.toFloat(); val ih = img.height.toFloat()
        val sc = maxOf(size.width / iw, size.height / ih)
        val sw = iw * sc; val sh = ih * sc
        val x = minOf(0f, maxOf(size.width - sw, size.width / 2 - fx * sw)); val y = minOf(0f, maxOf(size.height - sh, size.height * targetY - fy * sh))
        val ax = size.width / 2; val ay = size.height * targetY
        withTransform({ scale(zoom, zoom, Offset(ax, ay)) }) {
            drawImage(img, srcOffset = IntOffset.Zero, srcSize = IntSize(img.width, img.height), dstOffset = IntOffset(x.toInt(), y.toInt()), dstSize = IntSize(sw.toInt() + 1, sh.toInt() + 1), filterQuality = FilterQuality.Medium)
        }
    }
}

/** First picture + its logo are decoded and shown at once (Cane 22/12: no multi-second blank picker); the rest load in the background and join the slideshow. */
private suspend fun loadProgressive(list: List<Slide>, show: (List<Slide>) -> Unit) {
    suspend fun one(s: Slide): Slide? = Backdrop.loadBitmap(s.url, 780)?.let { s.bmp = it.asImageBitmap(); s.logoBmp = s.logo?.let { l -> Backdrop.loadBitmap(l, 500)?.asImageBitmap() }; s }
    val first = list.firstNotNullOfOrNull { withContext(Dispatchers.IO) { one(it) } } ?: return
    show(listOf(first))
    val rest = withContext(Dispatchers.IO) { list.filter { it !== first }.pmap { one(it) }.filterNotNull() }
    show(listOf(first) + rest)
}

@Composable
fun ProfileBackdrop(modifier: Modifier = Modifier, sheetTop: androidx.compose.ui.unit.Dp = 0.dp) {
    val cfg = LocalConfiguration.current; val wide = cfg.screenWidthDp > 700
    var slides by remember { mutableStateOf<List<Slide>>(emptyList()) }
    val lang = App.lastLang
    // the profile last used on this device gets its own set (APP_SPEC 3.6); none yet -> the generic trending set
    val prof = remember(App.profiles) { App.prefs.getString("lastProfileID", null)?.let { id -> App.profiles.firstOrNull { it.id.equals(id, true) } } }
    LaunchedEffect(lang, wide, prof?.id) {
        if (prof != null) {
            val lang = prof.language   // the profile's own language: logos never stay in an old one (Cane 18/12)
            val mine = Backdrop.loadFor(prof.id, lang, wide)
            if (mine != null) loadProgressive(mine.first) { slides = it }
            if (mine == null || !mine.second) {
                var fresh = Backdrop.buildFor(prof, lang, wide)
                var tries = 0; while (fresh.size < 3 && tries < 3) { delay(5_000); tries++; fresh = Backdrop.buildFor(prof, lang, wide) }   // thin set: try again, up to 3 times (Cane 22/12)
                if (fresh.size >= 3) { Backdrop.saveFor(prof.id, lang, wide, fresh); if (slides.isEmpty()) slides = fresh }
            }
            if (slides.isNotEmpty()) return@LaunchedEffect
        }
        val saved = Backdrop.load(lang, wide)
        if (saved != null) {
            loadProgressive(saved) { slides = it }
        }
        // a slow or offline start (seen on tablets) used to leave the picker black for good: retry until pictures arrive
        for (wait in listOf(0L, 3_000L, 8_000L, 20_000L, 60_000L)) {
            delay(wait)
            val fresh = Backdrop.build(lang, wide)
            if (fresh.size >= 3) { Backdrop.save(lang, wide, fresh); if (slides.isEmpty()) slides = fresh; break }
        }
    }
    val hid = remember(App.profiles) { App.hiddenAnyProfile() }
    val shown = remember(slides, hid) { if (hid.isEmpty()) slides else slides.filter { s -> s.ids.none { it in hid } } }
    val period = 9f; val fade = 1.4f
    var time by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(slides.size) { if (slides.isEmpty()) return@LaunchedEffect; val t0 = withFrameNanos { it }; while (true) { withFrameNanos { time = (it - t0) / 1e9f } } }
    BoxWithConstraints(modifier.fillMaxSize().background(Color.Black)) {
        val ty = if (wide) 0.38f else 0.34f; val frameH = maxHeight * (if (wide) 0.80f else 0.82f)
        if (shown.isNotEmpty()) {
            val n = shown.size; val k = (time / period).toInt()
            fun layer(j: Int, a: Float) {}
            @Composable fun L(j: Int, alpha: Float) {
                val s = shown[((j % n) + n) % n]; val local = time - j * period
                val z = 1f + 0.16f * (local / (period + fade)).coerceIn(0f, 1f)
                s.bmp?.let { b ->
                    // no blurred / mirrored strip (Cane 18/12): the art's own foot fades to 100 % black, black below it
                    FocusCanvas(b, s.focalX, s.focalY, ty, z, Modifier.fillMaxWidth().height(frameH).alpha(alpha)
                        .graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
                        .drawWithContent { drawContent(); drawRect(Brush.verticalGradient(0f to Color.Black, 0.62f to Color.Black, 0.97f to Color.Transparent), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn) })
                }
            }
            if (k >= 1) L(k - 1, 1f)
            L(k, if (k == 0) 1f else ((time - k * period) / fade).coerceIn(0f, 1f))
            // black fade: phone starts ~62 %, tablet a little higher (~56 %), same numbers as iOS / web
            Box(Modifier.fillMaxSize().background(if (wide) Brush.verticalGradient(0f to Color.Black.copy(alpha = 0.4f), 0.14f to Color.Transparent, 0.56f to Color.Transparent, 0.84f to Color.Black.copy(alpha = 0.8f), 0.96f to Color.Black)
                else Brush.verticalGradient(0f to Color.Black.copy(alpha = 0.45f), 0.18f to Color.Transparent, 0.62f to Color.Transparent, 0.86f to Color.Black.copy(alpha = 0.8f), 0.97f to Color.Black)))
            // logo + subtitle on the SAME clock as the pictures (Cane 18/12): the new title fades in while its picture fades in, the old one fades out meanwhile
            @Composable fun T(j: Int, alpha: Float) {
                if (alpha <= 0f) return
                val s = shown[((j % n) + n) % n]
                Column(Modifier.fillMaxSize().alpha(alpha).padding(bottom = maxOf(maxHeight * 0.30f, sheetTop + 18.dp)), Arrangement.Bottom, Alignment.CenterHorizontally) {
                    val lb = s.logoBmp
                    if (lb != null) { val dk = remember(lb) { runCatching { LogoTone.isDark(lb.asAndroidBitmap()) }.getOrDefault(false) }
                        androidx.compose.foundation.Image(lb, null, Modifier.size(260.dp, 84.dp), contentScale = ContentScale.Fit, colorFilter = if (dk) androidx.compose.ui.graphics.ColorFilter.tint(Color.White) else null) }
                    else Text(s.name, color = Color.White, fontSize = 28.sp, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.padding(horizontal = 30.dp))
                    Text(s.subtitle, color = Color.White.copy(alpha = 0.8f), fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp))
                }
            }
            val aNew = if (k == 0) 1f else ((time - k * period) / fade).coerceIn(0f, 1f)
            if (k >= 1) T(k - 1, 1f - aNew)
            T(k, aNew)
        }
    }
}

// ---------------- gate: login or profile picker
@Composable
fun GateScreen(onEdit: (Prof) -> Unit) {
    val cfg = LocalConfiguration.current; val wide = cfg.screenWidthDp > 700
    var editing by remember { mutableStateOf(false) }; var create by remember { mutableStateOf(false) }; var pinFor by remember { mutableStateOf<Prof?>(null) }
    val scope = rememberCoroutineScope(); val focus = LocalFocusManager.current
    if (App.email == null) {
        Box(Modifier.fillMaxSize().tap { focus.clearFocus() }) {
            PosterWall()
            Column(Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp), Arrangement.Center, Alignment.CenterHorizontally) { LoginCard() }
        }
        return
    }
    // the picker always shows the account's current profiles (also after coming back to the app)
    LaunchedEffect(Unit) { App.refreshProfilesIfStale() }
    androidx.lifecycle.compose.LifecycleEventEffect(androidx.lifecycle.Lifecycle.Event.ON_RESUME) { scope.launch { App.refreshProfilesIfStale() } }
    Box(Modifier.fillMaxSize()) {
        var sheetH by remember { mutableStateOf(0.dp) }; val dens = androidx.compose.ui.platform.LocalDensity.current
        ProfileBackdrop(sheetTop = sheetH + 30.dp + 24.dp)
        val shape = RoundedCornerShape(30.dp)
        Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(horizontal = 24.dp).padding(bottom = if (wide) 4.dp else 30.dp).let { if (wide) it.wrapContentWidth() else it.fillMaxWidth() }.onSizeChanged { sheetH = with(dens) { it.height.toDp() } }
            .padding(horizontal = if (wide) 36.dp else 16.dp).padding(top = 28.dp, bottom = 24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(t("chooseProfile"), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, style = TextStyle(shadow = Shadow(Color.Black.copy(alpha = 0.8f), blurRadius = 16f)))
            val tile = if (wide) 74.dp else minOf(90f, (cfg.screenWidthDp - 80 - 36) / 3f).dp - 10.dp
            val items = buildList<@Composable () -> Unit> {
                App.profiles.forEach { p ->
                    add {
                        Column(Modifier.width(tile).tap { if (editing) onEdit(p) else if (p.pin != null) pinFor = p else App.select(p.id) }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Box { MascotTile(p.avatar, tile)
                                if (editing) Icon(Icons.Filled.Edit, null, tint = Color.White, modifier = Modifier.align(Alignment.BottomEnd).padding(6.dp).size(18.dp))
                                else if (p.pin != null) Icon(Icons.Filled.Lock, null, tint = Color.White, modifier = Modifier.align(Alignment.BottomEnd).padding(4.dp).size(18.dp).background(Theme.bg, CircleShape).padding(3.dp)) }
                            Text(p.name, color = Color.White, fontSize = 13.sp, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                        }
                    }
                }
                if (App.profiles.size < App.maxProfiles) add {
                    Column(Modifier.width(tile).tap { create = true }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(Modifier.size(tile).clip(RoundedCornerShape(tile * 0.2f)).background(Color.White.copy(alpha = 0.12f)), Alignment.Center) { Icon(Icons.Filled.Add, null, tint = Color.White, modifier = Modifier.size(tile * 0.4f)) }
                        Text(t("addProfile"), color = Color.White, fontSize = 13.sp, maxLines = 1)
                    }
                }
                add {
                    Column(Modifier.width(tile).tap { editing = !editing }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(Modifier.size(tile).clip(RoundedCornerShape(tile * 0.2f)).background(Color.White.copy(alpha = 0.12f)), Alignment.Center) { Icon(if (editing) Icons.Filled.Check else Icons.Filled.Edit, null, tint = Color.White, modifier = Modifier.size(tile * 0.4f)) }
                        Text(if (editing) t("done") else t("edit"), color = Color.White, fontSize = 13.sp, maxLines = 1)
                    }
                }
            }
            if (wide) Row(horizontalArrangement = Arrangement.spacedBy(22.dp)) { items.forEach { it() } }
            else Column(verticalArrangement = Arrangement.spacedBy(18.dp)) { items.chunked(3).forEach { r -> Row(horizontalArrangement = Arrangement.spacedBy(18.dp)) { r.forEach { it() } } } }
            Text(t("signOut"), color = Color.White.copy(alpha = 0.6f), fontSize = 13.sp, modifier = Modifier.tap { scope.launch { App.signOut() } })
        }
    }
    if (create) NewProfileSheet { create = false }
    pinFor?.let { p -> PinGate(p, onDismiss = { pinFor = null }) { pinFor = null; App.select(p.id) } }
}

// ---------------- PIN
@Composable
fun PinPad(title: String, subtitle: String?, error: Boolean, onComplete: (String) -> Unit, onClose: (() -> Unit)? = null) {
    var pin by remember { mutableStateOf("") }
    val shake = remember { Animatable(0f) }
    LaunchedEffect(error, pin.length) { if (error && pin.length == 4) { repeat(5) { shake.animateTo(10f, tween(80)); shake.animateTo(-10f, tween(80)) }; shake.snapTo(0f); delay(450); pin = "" } }
    LaunchedEffect(pin) { if (pin.length == 4) { delay(120); onComplete(pin) } }
    Column(Modifier.fillMaxWidth().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Text(title, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
        subtitle?.let { Text(it, color = Color.White.copy(alpha = 0.6f), fontSize = 14.sp, textAlign = TextAlign.Center) }
        Row(Modifier.graphicsLayer { translationX = shake.value * density }, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            repeat(4) { Box(Modifier.size(14.dp).clip(CircleShape).background(if (it < pin.length) Color.White else Color.White.copy(alpha = 0.2f))) }
        }
        listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("", "0", "⌫")).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                row.forEach { k ->
                    if (k.isEmpty()) Spacer(Modifier.size(72.dp))
                    else Box(Modifier.size(72.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.12f)).tap { Haptic.tap(); if (k == "⌫") pin = pin.dropLast(1) else if (pin.length < 4) pin += k }, Alignment.Center) { Text(k, color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Medium) }
                }
            }
        }
        onClose?.let { Text(t("cancel"), color = Theme.light, modifier = Modifier.tap(onClick = it)) }
    }
}

@Composable
fun PinGate(p: Prof, onDismiss: () -> Unit, onOK: () -> Unit) {
    var err by remember { mutableStateOf(false) }; var forgot by remember { mutableStateOf(false) }; var pw by remember { mutableStateOf("") }; var shown by remember { mutableStateOf<String?>(null) }; var bad by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Sheet(onDismiss, full = false) {
        Column(Modifier.padding(bottom = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            MascotView(p.avatar, 64.dp)
            if (!forgot) {
                PinPad(p.name, t("enterPin"), err, { if (it == p.pin) onOK() else { err = true; scope.launch { delay(900); err = false } } })
                Text(t("forgotPin"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { forgot = true })
            } else Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (shown != null) Text(shown!!, color = Color.White, fontSize = 44.sp, letterSpacing = 8.sp, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace)
                else { PasswordField(t("password"), pw) { pw = it; bad = false }; if (bad) Text(t("errInvalid"), color = Color(0xFFFF6B6B), fontSize = 13.sp)
                    Capsule(t("continue")) { scope.launch { val ok = withContext(Dispatchers.IO) { runCatching { Backend.signIn(App.email ?: "", pw); Devices.hello() }.isSuccess }; if (ok) shown = p.pin else bad = true } } }
            }
        }
    }
}

/** Set / change a PIN (new -> confirm). */
@Composable
fun PinFlowSheet(current: String?, onDismiss: () -> Unit, onSet: (String) -> Unit) {
    var stage by remember { mutableStateOf(if (current != null) 0 else 1) }; var first by remember { mutableStateOf("") }; var err by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope(); var forgot by remember { mutableStateOf(false) }; var pw by remember { mutableStateOf("") }; var bad by remember { mutableStateOf(false) }
    Sheet(onDismiss, full = false) {
        Column(Modifier.padding(bottom = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (forgot) Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                PasswordField(t("password"), pw) { pw = it; bad = false }; if (bad) Text(t("errInvalid"), color = Color(0xFFFF6B6B), fontSize = 13.sp)
                Capsule(t("continue")) { scope.launch { val ok = withContext(Dispatchers.IO) { runCatching { Backend.signIn(App.email ?: "", pw); Devices.hello() }.isSuccess }; if (ok) { forgot = false; stage = 1 } else bad = true } }
            } else when (stage) {
                0 -> { PinPad(t("changePin"), t("enterOldPin"), err, { if (it == current) stage = 1 else { err = true; scope.launch { delay(900); err = false } } }); Text(t("forgotPin"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { forgot = true }) }
                1 -> PinPad(t("setPin"), t("enterNewPin"), false, { first = it; stage = 2 })
                else -> PinPad(t("setPin"), t("confirmPin"), err, { if (it == first) { onSet(it); onDismiss() } else { err = true; scope.launch { delay(900); err = false; stage = 1 } } })
            }
        }
    }
}

// ---------------- new profile
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun NewProfileSheet(onDismiss: () -> Unit) {
    var name by remember { mutableStateOf("") }; var lang by remember { mutableStateOf(Langs.deviceDefault()) }; var kid by remember { mutableStateOf(false) }; var age by remember { mutableIntStateOf(12) }
    var avatar by remember { mutableIntStateOf(Mascot.defaultPick()) }; var pickAvatar by remember { mutableStateOf(false) }; var pin by remember { mutableStateOf("") }
    var subs by remember { mutableStateOf<List<String>>(emptyList()) }; var busy by remember { mutableStateOf(false) }; var pinFlow by remember { mutableStateOf(false) }
    var langMenu by remember { mutableStateOf(false) }; var subMenu by remember { mutableStateOf(false) }
    var copyAddons by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    @Composable fun Card(title: String, c: @Composable ColumnScope.() -> Unit) = Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Color.White.copy(alpha = 0.07f)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(title.uppercase(), color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold); c() }
    Sheet(onDismiss) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) { Text(t("addProfile"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold); Text(t("cancel"), color = Theme.light, modifier = Modifier.tap(onClick = onDismiss)) }
            Box(Modifier.tap { pickAvatar = true }) { MascotView(avatar, 104.dp); Icon(Icons.Filled.Edit, null, tint = Color.White, modifier = Modifier.align(Alignment.BottomEnd).size(30.dp).background(Color.Black.copy(alpha = 0.6f), CircleShape).padding(6.dp)) }
            FieldBox(t("name"), name, { name = it }, center = true, size = 20)
            Card(t("language")) { Box(Modifier.fillMaxWidth()) { Row(Modifier.fillMaxWidth().heightIn(min = 36.dp).tap { langMenu = true }, verticalAlignment = Alignment.CenterVertically) { Text(Langs.name(lang), color = Color.White, fontSize = 16.sp); Icon(Icons.Filled.ArrowDropDown, null, tint = Color.White) }
                DropdownMenu(langMenu, { langMenu = false }) { Langs.all.forEach { l -> DropdownMenuItem({ Text(l.name) }, { lang = l.code; langMenu = false }) } } } }
            Card(t("subLanguages")) {
                subs.forEachIndexed { i, s -> Row(verticalAlignment = Alignment.CenterVertically) { Box(Modifier.size(22.dp).clip(CircleShape).background(Color.White), Alignment.Center) { Text("${i + 1}", color = Color.Black, fontSize = 12.sp, fontWeight = FontWeight.Bold) }
                    Spacer(Modifier.width(10.dp)); Text(Langs.name(s), color = Color.White, modifier = Modifier.weight(1f)); Icon(Icons.Filled.Close, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.size(20.dp).tap { subs = subs - s }) } }
                Box { Icon(Icons.Filled.Add, null, tint = Theme.light, modifier = Modifier.tap { subMenu = true })
                    DropdownMenu(subMenu, { subMenu = false }) { Langs.all.filter { it.code !in subs }.forEach { l -> DropdownMenuItem({ Text(l.name) }, { subs = subs + l.code; subMenu = false }) } } }
            }
            Card(t("kidProfile")) { Row(verticalAlignment = Alignment.CenterVertically) { Text(t("kidProfile"), color = Color.White, modifier = Modifier.weight(1f)); Switch(kid, { kid = it }, colors = AccentSwitch) }
                if (kid) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(7, 12, 16).forEach { a -> Pill("$a+", age == a) { age = a } } } }
            // copies the add-on list (order, on/off) of the first profile; Cinesense stays personal
            App.profiles.firstOrNull()?.let { first ->
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Color.White.copy(alpha = 0.07f)).tap { copyAddons = !copyAddons }.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(copyAddons, null, colors = CheckboxDefaults.colors(checkedColor = Theme.light, uncheckedColor = Color.White.copy(alpha = 0.6f), checkmarkColor = Color.Black))
                    Spacer(Modifier.width(12.dp)); Text(tr("Sao chép add-on từ ${first.name}", "Copy add-ons from ${first.name}"), color = Color.White)
                }
            }
            Card("PIN") { if (pin.isEmpty()) Text(t("setPin"), color = Theme.light, modifier = Modifier.tap { pinFlow = true }) else Row { Text(t("pinSet"), color = Color.White, modifier = Modifier.weight(1f)); Text(t("changePin"), color = Theme.light, modifier = Modifier.tap { pinFlow = true }) } }
            Box(Modifier.fillMaxWidth().clip(CircleShape).background(Color.White.copy(alpha = if (name.isBlank() || busy) 0.4f else 1f)).tap(name.isNotBlank() && !busy) {
                busy = true; scope.launch { App.createProfile(name.trim(), lang, kid, age, avatar, pin.ifEmpty { null }, subs.ifEmpty { null }, copyAddons); onDismiss() } }.padding(14.dp), Alignment.Center) {
                if (busy) CircularProgressIndicator(Modifier.size(20.dp), Color.Black, strokeWidth = 2.dp) else Text(t("create"), color = Color.Black, fontWeight = FontWeight.Bold) }
        }
    }
    if (pickAvatar) AvatarPicker(avatar, { pickAvatar = false }) { avatar = it; pickAvatar = false }
    if (pinFlow) PinFlowSheet(null, { pinFlow = false }) { pin = it }
}

@Composable
fun AvatarPicker(selected: Int, onDismiss: () -> Unit, onPick: (Int) -> Unit) {
    Sheet(onDismiss, full = false) {
        LazyVerticalGrid(GridCells.Fixed(4), Modifier.padding(20.dp).heightIn(max = 520.dp), verticalArrangement = Arrangement.spacedBy(14.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Mascot.groups(App.email, App.lang).forEach { (title, ids) ->
                if (title != null) item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) { Text(title, color = Color.White, fontWeight = FontWeight.SemiBold) }
                gitems(ids) { i -> Box(Modifier.tap { onPick(i) }.then(if (i == Mascot.shown(selected)) Modifier.border(3.dp, Color.White, RoundedCornerShape(16.dp)).padding(2.dp) else Modifier), Alignment.Center) { MascotTile(i, 74.dp) } }
            }
        }
    }
}
