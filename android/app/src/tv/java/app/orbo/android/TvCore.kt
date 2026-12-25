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
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.foundation.focusGroup
import kotlinx.coroutines.delay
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
            // Back at the end of the line (home with the bar focused, profile picker...) asks "Exit the app?" with Cancel pre-selected (Cane 21/12)
            BackHandler { TvExit.show = true }
            var introDone by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) { App.boot() }
            LaunchedEffect(App.profiles.size, App.email) { TvPrefetch.run() }
            LaunchedEffect(App.langEpoch) { if (App.langEpoch > 0) tvLangReset() }   // picker art + Top 10 posters while the intro plays
            // the profile picker shows on every app open (Cane 18/12: no "open the last profile" option)
            // also when Android kept the process alive after "Exit Orbo" / Home: a new launch starts at the picker (kept across rotation)
            androidx.compose.runtime.saveable.rememberSaveable { App.currentID = null; true }
            // holding OK acts once (Cane 18/12): auto-repeated OK presses are dropped app-wide, so a held OK can't open the player again and again
            Box(Modifier.fillMaxSize().onPreviewKeyEvent { e ->
                val ok = e.key == androidx.compose.ui.input.key.Key.DirectionCenter || e.key == androidx.compose.ui.input.key.Key.Enter || e.key == androidx.compose.ui.input.key.Key.NumPadEnter
                ok && e.type == androidx.compose.ui.input.key.KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount > 0
            }) {
                val show = introDone && !App.booting
                if (show) {
                    when {
                        TvUi.mode == null -> TvUiChooser()   // first launch: Orbo Cinema or Orbo Spotlight (APP_SPEC 16.10)
                        App.email == null -> TvLogin()
                        App.current == null -> TvProfiles()
                        TvUi.mode == "cine" -> TvLiteMain(cine = true)   // UI 3 (Cane 19/12, APP_SPEC 16.11)
                        else -> TvMain()
                    }
                }
                AnimatedVisibility(!show, enter = fadeIn(), exit = fadeOut(tween(600))) { IntroScreen { introDone = true } }
                // the phone player, driven by the remote (PlayerScreen handles D-pad keys when Flavor.tv)
                Nav.stack.lastOrNull()?.let { r -> if (r is Route.Play) key(r.key) { Box(Modifier.fillMaxSize().background(Color.Black)) { PlayerScreen(r.req) { Nav.pop() } } } }
                if (TvExit.show) TvExitDialog() else UpdateHost { TvUpdateDialog() }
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

@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun TvStackHost() {
    TvNav.stack.forEachIndexed { i, c ->
        key(i) {
            if (i == TvNav.stack.lastIndex) BackHandler { TvNav.pop() }
            // the page under this one (Search keyboard/grid, Home rows...) is still composed: focus must never walk down into it (focus frame "disappeared", Cane 21/12)
            Box(Modifier.fillMaxSize().background(Theme.bg).focusProperties { exit = { if (it == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else FocusRequester.Cancel } }.focusGroup()) { c() }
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

/** Netflix TV button: white pill when focused, translucent otherwise; fully rounded pill, icon-only = circle (Cane 18/12). */
@Composable
fun TvButton(label: String, icon: ImageVector? = null, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    val round = label.isEmpty() && icon != null
    Row(modifier.onFocusChanged { f = it.isFocused }.tvClick(if (round) androidx.compose.foundation.shape.CircleShape else RoundedCornerShape(50), 1.05f, ring = false, onClick = onClick)
        .background(if (f) Color.White else Color.White.copy(alpha = 0.16f)).then(if (round) Modifier.size(46.dp) else Modifier.padding(horizontal = 24.dp, vertical = 11.dp)),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = if (round) Arrangement.Center else Arrangement.spacedBy(10.dp)) {
        if (icon != null) Icon(icon, null, tint = if (f) Color.Black else Color.White, modifier = Modifier.size(22.dp))
        if (!round) Text(label, color = if (f) Color.Black else Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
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

/** IMDb score of a title; nothing when it has none or the profile's IMDb switch is off (the phone's `rate_imdb`). */
@Composable
fun TvImdb(m: Meta) { App.rev; if (App.prefs.getBoolean("rate_imdb", true)) m.imdbRating?.let { IMDbBadge(it) } }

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
fun TvFocalCanvas(img: androidx.compose.ui.graphics.ImageBitmap, fx: Float, fy: Float, modifier: Modifier, tx: Float = 0.68f, ty: Float = 0.38f, zoom: Float = 1.08f, noFace: Boolean = false) {
    androidx.compose.foundation.Canvas(modifier.then(Modifier.clip(androidx.compose.ui.graphics.RectangleShape))) {
        val w = size.width; val h = size.height
        val iw = img.width.toFloat().coerceAtLeast(1f); val ih = img.height.toFloat().coerceAtLeast(1f)
        val fill = maxOf(w / iw, h / ih)
        var s = fill * zoom
        s = maxOf(s, tx * w / (fx.coerceAtLeast(0.05f) * iw), (1f - tx) * w / ((1f - fx).coerceAtLeast(0.05f) * iw))
        s = minOf(s, fill * 1.6f)
        if (noFace) s = fill   // no face found: a backdrop is already composed, so show it as whole as the box allows: no zoom (Cane 24/12)
        val sw = iw * s; val sh = ih * s
        // no face: centred sideways, and the unavoidable crop (the box is wider than 16:9) comes 1/4 off the top, 3/4 off the bottom, so heads near the top stay in
        val x = if (noFace) ((w - sw) / 2f).coerceAtMost(0f) else (tx * w - fx * sw).coerceIn(w - sw, 0f)
        val y = if (noFace) ((h - sh) * 0.25f).coerceAtMost(0f) else (ty * h - fy * sh).coerceIn(h - sh, 0f)
        drawImage(img, srcOffset = androidx.compose.ui.unit.IntOffset.Zero, srcSize = androidx.compose.ui.unit.IntSize(img.width, img.height),
            dstOffset = androidx.compose.ui.unit.IntOffset(x.toInt(), y.toInt()), dstSize = androidx.compose.ui.unit.IntSize(sw.toInt() + 1, sh.toInt() + 1),
            filterQuality = androidx.compose.ui.graphics.FilterQuality.High)
    }
}

/** URL -> true when no face was found in that picture (FocusStore, shared with the phone, only keeps the point). */
object TvFaceless { val m = java.util.concurrent.ConcurrentHashMap<String, Boolean>() }

/** [TvFocalCanvas] for a URL: loads the picture at TV size, finds faces once (cached in FocusStore), fades in. */
@Composable
fun TvFocalImage(url: String?, modifier: Modifier, tx: Float = 0.68f, ty: Float = 0.38f) {
    var loaded by remember(url) { mutableStateOf<Triple<androidx.compose.ui.graphics.ImageBitmap, Float, Float>?>(null) }
    var noFace by remember(url) { mutableStateOf(false) }
    LaunchedEffect(url) {
        if (url.isNullOrEmpty()) return@LaunchedEffect
        FocusStore.get(url)?.let { noFace = TvFaceless.m[url] == true; loaded = it; return@LaunchedEffect }
        val b = Backdrop.loadBitmap(url, 1920) ?: return@LaunchedEffect
        val (fx, fy, face) = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) { Backdrop.focalInfo(b) }
        TvFaceless.m[url] = !face; noFace = !face
        val t = Triple(b.asImageBitmap(), fx, fy); FocusStore.put(url, t); loaded = t
    }
    val a by animateFloatAsState(if (loaded != null) 1f else 0f, tween(350), label = "focal")
    loaded?.let { (img, fx, fy) -> TvFocalCanvas(img, fx, fy, modifier.graphicsLayer { alpha = a }, tx, ty, noFace = noFace) }
}

/** Which TV interface this TV uses (per device, key tvUi): "full" (Netflix-style), "lite" or "cine" (UI 3); null = not chosen yet. */
object TvUi {
    // Orbo Lite was dropped (Cane 20/12): a TV that had it opens Orbo Spotlight with trailers off (the Lite feel)
    var mode by mutableStateOf<String?>(App.prefs.getString("tvUi", null).let { m ->
        if (m == "lite") { App.prefs.edit().putString("tvUi", "cine").putBoolean("tvTrailers", false).putBoolean("tvExpand", false).apply(); "cine" } else m })
    /** Names (Cane 20/12): "full" = Orbo Cinema (Netflix-like, card opens wide with its trailer), "cine" = Orbo Spotlight (UI 3). */
    fun label(m: String? = mode) = if (m == "cine") "Orbo Spotlight" else "Orbo Cinema"
    fun set(m: String) { App.prefs.edit().putString("tvUi", m).apply(); TvFocusMemo.last = null; TvTabMemo.clear(); TvFeature.stop(); mode = m }
}

/** The two layout cards, side by side (◀▶ moves, OK picks): the first-launch chooser and Settings > Appearance share them (Cane 24/12). [current] is marked "In use". */
@Composable
fun TvUiCards(current: String?, modifier: Modifier = Modifier, firstFr: androidx.compose.ui.focus.FocusRequester? = null) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(24.dp)) {
        UiCard("Orbo Spotlight", tr("Khuyên dùng", "Recommended"), listOf(tr("Logo và thông tin bên trái, ảnh và trailer ở góc trên bên phải", "Logo and details on the left, picture and trailer top right"),
            tr("Hàng poster đứng yên ở nửa dưới màn hình", "Poster rows stay put in the lower half"),
            tr("Trailer 21:9 hiện đủ, không bị cắt", "21:9 trailers show whole, never cropped")), if (firstFr != null) Modifier.focusRequester(firstFr) else Modifier, { CineSketch() }, selected = current == "cine") { TvUi.set("cine") }
        UiCard("Orbo Cinema", null, listOf(tr("Ảnh lớn đầu trang, phim đang chọn nở thành thẻ ngang", "Big banner on top, the focused title opens into a wide card"),
            tr("Trailer phát ngay trong thẻ đang chọn", "Its trailer plays right inside the card"),
            tr("Như rạp chiếu tại nhà", "Feels like a cinema at home")), Modifier, { FullSketch() }, selected = current == "full") { TvUi.set("full") }
    }
}

/** First launch: choose Orbo Cinema or Orbo Spotlight (Cane 20/12: Lite dropped); changeable later in Settings > Account. */
@Composable
fun TvUiChooser() {
    val fr = remember { androidx.compose.ui.focus.FocusRequester() }
    LaunchedEffect(Unit) { kotlinx.coroutines.delay(120); runCatching { fr.requestFocus() } }
    Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Brush.radialGradient(listOf(Color(0xFF15182A), Color.Black), center = androidx.compose.ui.geometry.Offset(960f, 0f), radius = 1400f))) {
        Column(Modifier.fillMaxSize().padding(top = 34.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("ORBO", color = Color.White, fontSize = 28.sp, fontFamily = OrboThin, fontWeight = FontWeight.Thin, letterSpacing = 6.sp)
            Text(tr("Chọn giao diện cho TV", "Choose your TV layout"), color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 10.dp))
            Text(tr("Đổi lại lúc nào cũng được trong Cài đặt", "You can change it any time in Settings"), color = Color.White.copy(alpha = 0.6f), fontSize = 15.sp, modifier = Modifier.padding(top = 6.dp))
            TvUiCards(null, Modifier.padding(top = 30.dp), fr)
        }
    }
}

@Composable
private fun UiCard(name: String, tag: String?, lines: List<String>, modifier: Modifier, sketch: @Composable () -> Unit, selected: Boolean = false, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    val sh = RoundedCornerShape(16.dp)
    // "In use" REPLACES "Recommended": both beside the name overflowed the card and pushed the description out of it (Cane 24/12). The focus ring stays as it was.
    Column(modifier.width(280.dp).height(340.dp).onFocusChanged { f = it.isFocused }.tvClick(sh, 1.04f, onClick = onClick)
        .background(Color.White.copy(alpha = if (f) 0.12f else 0.07f), sh)
        .then(if (selected) Modifier.border(2.dp, Theme.brand, sh) else Modifier).padding(18.dp)) {
        Box(Modifier.fillMaxWidth().height(128.dp).clip(RoundedCornerShape(10.dp)).background(Color(0xFF0B0C12)).padding(11.dp)) { sketch() }
        Row(Modifier.padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(name, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1, softWrap = false, modifier = Modifier.weight(1f, fill = false))
            if (selected) Text(tr("Đang dùng", "In use"), color = Color.Black, fontSize = 10.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false, modifier = Modifier.background(Color.White, RoundedCornerShape(10.dp)).padding(horizontal = 7.dp, vertical = 3.dp))
            else if (tag != null) Text(tag, color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false, modifier = Modifier.background(Theme.brand, RoundedCornerShape(10.dp)).padding(horizontal = 7.dp, vertical = 3.dp))
        }
        Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            lines.forEach { l -> Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.padding(top = 6.dp).size(5.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.55f)))
                Text(l, color = Color.White.copy(alpha = 0.82f), fontSize = 12.sp, lineHeight = 15.sp)
            } }
        }
    }
}

private val sketchColors = listOf(Color(0xFF4A5A7A), Color(0xFF7A4A4A), Color(0xFF4A7A5A), Color(0xFF7A6A3A), Color(0xFF5A4A7A))

/** Picture of the Orbo layout: big hero with logo/lines/buttons, a row whose first card is wide. */
@Composable
private fun FullSketch() = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    Box(Modifier.fillMaxWidth().height(80.dp).clip(RoundedCornerShape(6.dp)).background(androidx.compose.ui.graphics.Brush.linearGradient(listOf(Color(0xFF3A4A7A), Color(0xFF8A5A6A), Color(0xFFC99A6A))))) {
        Box(Modifier.fillMaxSize().background(androidx.compose.ui.graphics.Brush.horizontalGradient(0f to Color(0xFF0B0C12), 0.6f to Color.Transparent)))
        Column(Modifier.padding(start = 9.dp, top = 20.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(Modifier.size(62.dp, 12.dp).clip(RoundedCornerShape(3.dp)).background(Color.White))
            Box(Modifier.size(80.dp, 4.dp).clip(RoundedCornerShape(2.dp)).background(Color.White.copy(alpha = 0.55f)))
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { Box(Modifier.size(32.dp, 11.dp).clip(CircleShape).background(Color.White)); Box(Modifier.size(32.dp, 11.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.35f))) }
        }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        Box(Modifier.size(72.dp, 40.dp).clip(RoundedCornerShape(4.dp)).background(Color(0xFF4A5A8A)).border(1.5.dp, Color.White, RoundedCornerShape(4.dp)))
        sketchColors.forEach { c -> Box(Modifier.size(27.dp, 40.dp).clip(RoundedCornerShape(3.dp)).background(c)) }
    }
}

/** Picture of UI 3: an edge-to-edge picture with the logo low on the left, one row peeking at the bottom. */
@Composable
private fun CineSketch() = Box(Modifier.fillMaxSize().clip(RoundedCornerShape(6.dp)).background(Color(0xFF0B0C12))) {
    // Orbo Spotlight: picture top right fading into black, logo + details top left, poster rows in the lower half
    Box(Modifier.align(Alignment.TopEnd).fillMaxWidth(0.62f).fillMaxHeight(0.58f)
        .background(androidx.compose.ui.graphics.Brush.linearGradient(listOf(Color(0xFF6A3A2A), Color(0xFFC9703A), Color(0xFF2A2A3A)))))
    Box(Modifier.align(Alignment.TopEnd).fillMaxWidth(0.62f).fillMaxHeight(0.58f).background(androidx.compose.ui.graphics.Brush.horizontalGradient(0f to Color(0xFF0B0C12), 0.3f to Color.Transparent)))
    Box(Modifier.align(Alignment.TopEnd).fillMaxWidth(0.62f).fillMaxHeight(0.58f).background(androidx.compose.ui.graphics.Brush.verticalGradient(0.7f to Color.Transparent, 1f to Color(0xFF0B0C12))))
    Column(Modifier.padding(start = 9.dp, top = 22.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.size(54.dp, 12.dp).clip(RoundedCornerShape(3.dp)).background(Color.White))
        Box(Modifier.size(70.dp, 4.dp).clip(RoundedCornerShape(2.dp)).background(Color.White.copy(alpha = 0.5f)))
        Box(Modifier.size(62.dp, 4.dp).clip(RoundedCornerShape(2.dp)).background(Color.White.copy(alpha = 0.35f)))
    }
    Row(Modifier.align(Alignment.BottomStart).padding(start = 9.dp).offset(y = 10.dp), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        repeat(9) { i -> Box(Modifier.size(22.dp, 33.dp).clip(RoundedCornerShape(3.dp)).background(sketchColors[i % sketchColors.size])) }
    }
}


object TvExit { var show by mutableStateOf(false) }

/** Own window: the screen below (profile picker, home rows) keeps its focus there and the dialog gets the remote (Cane 23/12: the buttons could not be selected). Cancel is pre-selected; Back = Cancel. */
@Composable
fun TvExitDialog() {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val cancelFr = remember { FocusRequester() }
    androidx.compose.ui.window.Dialog({ TvExit.show = false }, androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
        LaunchedEffect(Unit) { for (i in 0 until 10) { delay(80); if (runCatching { cancelFr.requestFocus() }.isSuccess) break } }
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)), contentAlignment = Alignment.Center) {
            Column(Modifier.width(520.dp).background(Color(0xFF262833), RoundedCornerShape(20.dp)).padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(22.dp)) {
                Text(tr("Thoát ứng dụng?", "Exit the app?"), color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    TvButton(tr("Huỷ", "Cancel"), modifier = Modifier.focusRequester(cancelFr)) { TvExit.show = false }
                    TvButton(tr("Thoát", "Exit")) {
                        TvExit.show = false; TvFeature.stop(); TvFocusMemo.last = null
                        var c = ctx; while (c is android.content.ContextWrapper && c !is android.app.Activity) c = c.baseContext; (c as? android.app.Activity)?.finish()
                    }
                }
            }
        }
    }
}
