package app.orbo.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Root of the Android TV app (APP_SPEC 16): intro -> QR sign-in -> "Who's watching?" -> Netflix-style home with a top bar.
 *  Account, profiles, add-ons, history, trackers and the player are the phone app's own code (src/main); only the screens differ. */
@Composable
fun TvApp() {
    MaterialTheme(colorScheme = darkColorScheme(primary = Theme.accent, background = Theme.bg, surface = Theme.deep, onBackground = Theme.text, onSurface = Theme.text)) {
        Surface(Modifier.fillMaxSize(), color = Theme.bg) {
            // Back never closes the app (Cane 18/12): the lowest-priority handler swallows it; leave with Home or avatar > Exit
            BackHandler { }
            var introDone by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) { App.boot() }
            // per-device profile memory (APP_SPEC 16.3): this TV opens straight into the profile it used last (no PIN), toggle in Settings
            var autoTried by remember { mutableStateOf(false) }
            LaunchedEffect(App.booting, App.profiles.size, App.email) {
                if (autoTried || App.booting || App.email == null || App.current != null || App.profiles.isEmpty()) return@LaunchedEffect
                autoTried = true
                if (App.prefs.getBoolean("tvAutoProfile", true)) App.prefs.getString("lastProfileID", null)?.let { id -> App.profiles.firstOrNull { it.id.equals(id, true) && it.pin == null }?.let { App.select(it.id) } }
            }
            Box(Modifier.fillMaxSize()) {
                val show = introDone && !App.booting
                if (show) {
                    when {
                        App.email == null -> TvLogin()
                        App.current == null -> TvProfiles()
                        else -> TvMain()
                    }
                }
                AnimatedVisibility(!show, enter = fadeIn(), exit = fadeOut(tween(600))) { IntroScreen { introDone = true } }
                // the phone player, driven by the remote (PlayerScreen handles D-pad keys when Flavor.tv)
                Nav.stack.lastOrNull()?.let { r -> if (r is Route.Play) key(r.key) { Box(Modifier.fillMaxSize().background(Color.Black)) { PlayerScreen(r.req) { Nav.pop() } } } }
                if (App.switchingLanguage) LanguageOverlay()
                Toast()
            }
        }
    }
}

/** Navigation stack of the TV screens drawn over the main menu (detail pages, add-on/QR pages...). */
object TvNav {
    val stack = mutableStateListOf<@Composable () -> Unit>()
    fun push(c: @Composable () -> Unit) { stack.add(c) }
    fun pop() { if (stack.isNotEmpty()) stack.removeAt(stack.lastIndex) }
    fun open(m: Meta) = push { TvDetail(m) }
}

@Composable
fun TvStackHost() {
    TvNav.stack.forEachIndexed { i, c ->
        key(i) {
            if (i == TvNav.stack.lastIndex) BackHandler { TvNav.pop() }
            Box(Modifier.fillMaxSize().background(Theme.bg)) { c() }
        }
    }
}

/** Focus feedback for anything selectable with the remote: grows a little and gets a white outline. */
@Composable
fun Modifier.tvClick(shape: Shape = RoundedCornerShape(10.dp), scale: Float = 1.06f, ring: Boolean = true, onFocus: (() -> Unit)? = null, onClick: () -> Unit): Modifier {
    var f by remember { mutableStateOf(false) }
    val s by animateFloatAsState(if (f) scale else 1f, tween(160), label = "tvfocus")
    return this.graphicsLayer { scaleX = s; scaleY = s }
        .onFocusChanged { if (it.isFocused != f) { f = it.isFocused; if (f) onFocus?.invoke() } }
        .then(if (ring && f) Modifier.border(3.dp, Color.White, shape) else Modifier)
        .clip(shape)
        .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onClick)
}

/** Netflix TV button: white pill when focused, translucent otherwise. */
@Composable
fun TvButton(label: String, icon: ImageVector? = null, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    Row(modifier.onFocusChanged { f = it.isFocused }.tvClick(RoundedCornerShape(8.dp), 1.05f, ring = false, onClick = onClick)
        .background(if (f) Color.White else Color.White.copy(alpha = 0.16f)).padding(horizontal = 22.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (icon != null) Icon(icon, null, tint = if (f) Color.Black else Color.White, modifier = Modifier.size(22.dp))
        Text(label, color = if (f) Color.Black else Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

/** Settings-style row: label, value on the right, focus = white background. */
@Composable
fun TvRow(label: String, value: String? = null, sub: String? = null, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    Row(modifier.fillMaxWidth().onFocusChanged { f = it.isFocused }.tvClick(RoundedCornerShape(10.dp), 1.02f, ring = false, onClick = onClick)
        .background(if (f) Color.White else Color.White.copy(alpha = 0.07f)).padding(horizontal = 20.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(label, color = if (f) Color.Black else Color.White, fontSize = 18.sp, fontWeight = FontWeight.Medium)
            if (sub != null) Text(sub, color = if (f) Color.Black.copy(alpha = 0.6f) else Color.White.copy(alpha = 0.55f), fontSize = 14.sp, maxLines = 2)
        }
        if (value != null) Text(value, color = if (f) Color.Black.copy(alpha = 0.7f) else Color.White.copy(alpha = 0.6f), fontSize = 16.sp, maxLines = 1)
    }
}

@Composable
fun TvToggleRow(label: String, on: Boolean, sub: String? = null, onChange: (Boolean) -> Unit) =
    TvRow(label, if (on) tr("Bật", "On") else tr("Tắt", "Off"), sub) { onChange(!on) }

@Composable
fun TvAvatar(p: Prof, size: androidx.compose.ui.unit.Dp) = MascotView(p.avatar, size)

@Composable
fun TvTitle(s: String, modifier: Modifier = Modifier) = Text(s, color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold, modifier = modifier)

@Composable
fun TvDim(s: String, modifier: Modifier = Modifier, size: Int = 16) = Text(s, color = Color.White.copy(alpha = 0.65f), fontSize = size.sp, modifier = modifier)

@Composable
fun TvSpinner(modifier: Modifier = Modifier) = CircularProgressIndicator(color = Color.White, strokeWidth = 3.dp, modifier = modifier.size(36.dp))

@Composable
fun TvDot(on: Boolean) = Box(Modifier.size(10.dp).clip(CircleShape).background(if (on) Color(0xFF34C759) else Color.White.copy(alpha = 0.25f)))

/**
 * Backdrop drawn so its subject (faces, else the centre) lands at [tx]/[ty] of the frame (Cane 18/12: faces on the right of
 * the Home hero, never under the logo/text on the left). Zooms in as much as needed (max 1.6x the fill size) and never shows an edge.
 */
@Composable
fun TvFocalCanvas(img: androidx.compose.ui.graphics.ImageBitmap, fx: Float, fy: Float, modifier: Modifier, tx: Float = 0.68f, ty: Float = 0.38f, zoom: Float = 1.08f) {
    androidx.compose.foundation.Canvas(modifier.then(Modifier.clip(androidx.compose.ui.graphics.RectangleShape))) {
        val w = size.width; val h = size.height
        val iw = img.width.toFloat().coerceAtLeast(1f); val ih = img.height.toFloat().coerceAtLeast(1f)
        val fill = maxOf(w / iw, h / ih)
        var s = fill * zoom
        s = maxOf(s, tx * w / (fx.coerceAtLeast(0.05f) * iw), (1f - tx) * w / ((1f - fx).coerceAtLeast(0.05f) * iw))
        s = minOf(s, fill * 1.6f)
        val sw = iw * s; val sh = ih * s
        val x = (tx * w - fx * sw).coerceIn(w - sw, 0f); val y = (ty * h - fy * sh).coerceIn(h - sh, 0f)
        drawImage(img, srcOffset = androidx.compose.ui.unit.IntOffset.Zero, srcSize = androidx.compose.ui.unit.IntSize(img.width, img.height),
            dstOffset = androidx.compose.ui.unit.IntOffset(x.toInt(), y.toInt()), dstSize = androidx.compose.ui.unit.IntSize(sw.toInt() + 1, sh.toInt() + 1),
            filterQuality = androidx.compose.ui.graphics.FilterQuality.High)
    }
}

/** [TvFocalCanvas] for a URL: loads the picture at TV size, finds faces once (cached in FocusStore), fades in. */
@Composable
fun TvFocalImage(url: String?, modifier: Modifier, tx: Float = 0.68f, ty: Float = 0.38f) {
    var loaded by remember(url) { mutableStateOf<Triple<androidx.compose.ui.graphics.ImageBitmap, Float, Float>?>(null) }
    LaunchedEffect(url) {
        if (url.isNullOrEmpty()) return@LaunchedEffect
        FocusStore.get(url)?.let { loaded = it; return@LaunchedEffect }
        val b = Backdrop.loadBitmap(url, 1920) ?: return@LaunchedEffect
        val (fx, fy) = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { Backdrop.focal(b) }
        val t = Triple(b.asImageBitmap(), fx, fy); FocusStore.put(url, t); loaded = t
    }
    val a by animateFloatAsState(if (loaded != null) 1f else 0f, tween(350), label = "focal")
    loaded?.let { (img, fx, fy) -> TvFocalCanvas(img, fx, fy, modifier.graphicsLayer { alpha = a }, tx, ty) }
}
