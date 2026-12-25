package app.orbo.android

import androidx.compose.foundation.focusGroup
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.gestures.BringIntoViewSpec
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.blur
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.*
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.em
import kotlinx.coroutines.*

/**
 * The title the remote rests on (Home hero or a row card) and its trailer (APP_SPEC 16.4/16.8).
 * Full meta (backdrop, description, genres) loads ~0.35 s after the remote stops; the YouTube key ~3 s after, from TMDB
 * videos (cached by TmdbDetail, no Orbo server request). Only one trailer plays at a time.
 */
/** A tab's page is only being previewed from the bar: it must not take focus (Cane 18/12). */
/** Height of the info block under a Home row: info line (20) + gap (5) + 3 description lines (60) (Cane 18/12: fixed). */
private const val INFO_H = 85

/** [active]: a page is shown only as a preview of the focused menu item. [menu]: the menu / top bar has focus. While it has, no page
 *  may pull focus to itself when it finishes loading (Cane 20/12: scrolling the menu, a page that loaded late took focus). */
object TvBarPreview { var active by mutableStateOf(false); var menu by mutableStateOf(false) }   // menu = a tab / the bar holds focus: state, so the Spotlight hero stops its trailer while you are only on the menu
/** A page's own focus grab (first item after loading): skipped while the user is in the menu. Checked when it happens, not before a delay. */
fun tvAutoFocus(fr: FocusRequester) { if (!TvBarPreview.menu && !TvBarPreview.active) runCatching { fr.requestFocus() } }

object TvFeature {
    var meta by mutableStateOf<Meta?>(null)
    /** YouTube key of the trailer for [trailerFor] (null = none / not yet). */
    var trailer by mutableStateOf<String?>(null)
    var trailerFor by mutableStateOf<String?>(null)
    private val full = HashMap<String, Meta>()
    private val trailers = HashMap<String, String>()
    fun clearLang() { full.clear(); trailers.clear(); stop(); meta = null }
    private var job: Job? = null
    /** Settings > Playback "Autoplay trailers" (key tvTrailers, default on). */
    val trailersOn get() = App.prefs.getBoolean("tvTrailers", !weakBox)
    /** Low-end box (<= 2.5 GB RAM, low-RAM flag or small heap class, e.g. Xiaomi TV Box 3S): trailers + wide focus cards are off until the user turns them on (APP_SPEC 16.12). */
    val weakBox: Boolean by lazy {
        val am = Net.ctx.getSystemService(android.content.Context.ACTIVITY_SERVICE) as android.app.ActivityManager
        val mi = android.app.ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        am.isLowRamDevice || am.memoryClass <= 192 || mi.totalMem < 2_600_000_000L
    }
    /** Settings > Playback "Open the card wide on focus" (key tvExpand, default on). */
    var expandOn by mutableStateOf(App.prefs.getBoolean("tvTrailers", !weakBox) && App.prefs.getBoolean("tvExpand", !weakBox))   // a state, not a prefs read in every card on every frame (smoothness)
    fun known(id: String) = full[id]
    fun focus(m: Meta, withTrailer: Boolean = true) {
        if (meta?.id == m.id && (trailerFor == m.id || job?.isActive == true)) return
        meta = full[m.id] ?: m; trailer = null; trailerFor = null
        job?.cancel()
        job = App.scope.launch {
            delay(200)   // focus only passing through: nothing is loaded; then the trailer loads hidden at once (Cane 19/12)
            // the trailer starts loading now, hidden, next to the details; it shows once it really plays (~1 s after focus, Cane 18/12)
            launch {
                if (!full.containsKey(m.id) && (m.background == null || m.description.isNullOrEmpty() || m.genres.isNullOrEmpty())) {
                    val f = withContext(Dispatchers.IO) { MetaPrefetch.get(m.id, App.lang) ?: runCatching { AddonClient.meta(App.addons, m.type, m.imdbID) }.getOrNull() }
                    if (f != null) { val merged = m.merged(f); if (full.size > 300) full.clear(); full[m.id] = merged; if (meta?.id == m.id) meta = merged }
                }
            }
            if (!withTrailer || !trailersOn || !m.imdbID.startsWith("tt")) return@launch
            val k = trailers[m.id] ?: withContext(Dispatchers.IO) { runCatching { trailerKeyOf(TmdbDetail.load(m.imdbID, m.isSeries, App.lang, emptyList()), m.imdbID) }.getOrNull() }
                ?: withContext(Dispatchers.IO) { if (App.lang == "en") null else runCatching { trailerKeyOf(TmdbDetail.load(m.imdbID, m.isSeries, "en", emptyList()), m.imdbID) }.getOrNull() }
                ?: return@launch
            trailers[m.id] = k
            if (meta?.id == m.id && Nav.stack.isEmpty() && TvNav.stack.isEmpty()) { trailer = k; trailerFor = m.id }
        }
    }
    /** Home hero (Cane 18/12: its trailer felt ~3 s late): look the YouTube key up as soon as the hero title is known, before focus. */
    fun prefetchKey(m: Meta) {
        if (!trailersOn || !m.imdbID.startsWith("tt") || trailers.containsKey(m.id)) return
        App.scope.launch(Dispatchers.IO) {
            val k = runCatching { trailerKeyOf(TmdbDetail.load(m.imdbID, m.isSeries, App.lang, emptyList()), m.imdbID) }.getOrNull()
                ?: if (App.lang == "en") null else runCatching { trailerKeyOf(TmdbDetail.load(m.imdbID, m.isSeries, "en", emptyList()), m.imdbID) }.getOrNull()
            if (k != null) withContext(Dispatchers.Main) {
                trailers[m.id] = k
                // the hero already has focus and was waiting for this key
                if (meta?.id == m.id && trailerFor == null && Nav.stack.isEmpty() && TvNav.stack.isEmpty() && heroFocused == m.id) { trailer = k; trailerFor = m.id }
            }
        }
    }
    var heroFocused: String? = null
    fun stop() { job?.cancel(); trailer = null; trailerFor = null }
    /** the trailer finished: back to the picture (never YouTube's end screen); refocusing the title plays it again */
    fun ended(k: String) { App.scope.launch(Dispatchers.Main) { delay(600); if (trailer == k) { trailer = null; trailerFor = null } } }   // after the fade back to the picture
    fun playing(id: String) = trailerFor == id && trailer != null && Nav.stack.isEmpty() && TvNav.stack.isEmpty()
}

/** Page tint behind the Home hero (Cane 18/12): the backdrop's main colour + a blurred copy, top area only, fading to black. */
object TvGlow {
    var color by mutableStateOf(Color.Black)
    var url by mutableStateOf<String?>(null)
    var on by mutableStateOf(false)
    suspend fun load(u: String?) {
        url = u; if (u == null) return
        val b = Backdrop.loadBitmap(u, 48) ?: return
        val c = withContext(Dispatchers.Default) {
            var r = 0L; var g = 0L; var bl = 0L; var n = 0L
            for (y in 0 until b.height step 2) for (x in 0 until b.width step 2) { val p = b.getPixel(x, y); r += (p shr 16) and 255; g += (p shr 8) and 255; bl += p and 255; n++ }
            if (n == 0L) Color.Black else Color((r / n).toInt(), (g / n).toInt(), (bl / n).toInt())
        }
        // keep it a deep tint: never brighter than ~45 %
        val k = 0.45f / maxOf(c.red, c.green, c.blue, 0.45f)
        color = Color(c.red * k, c.green * k, c.blue * k)
    }
}

/**
 * Home, Films and Series each remember THEIR place (Cane 24/12, like Samsung/LG): the rows' scroll, and the poster (or the hero's
 * Play) that had focus. Going to another tab or Settings and coming back lands there again, not on the hero. Page scroll is saved
 * when the page leaves ([save]), the focused title when the tab is left ([note]); a profile / UI change forgets everything.
 */
object TvTabMemo {
    class Snap { var idx = 0; var off = 0; var title: String? = null; var focus = false }
    val m = HashMap<String, Snap>()
    fun key(filter: String?) = "${App.currentID}:${TvUi.mode}:${filter ?: "home"}"
    /** Orbo Spotlight: the rows of each tab that have titles (where ▼ from the hero lands, and which row ▲ leaves for the hero). */
    val filled = HashMap<String, androidx.compose.runtime.snapshots.SnapshotStateList<String>>()
    fun clear() { m.clear(); filled.clear() }
    /** The tab [k] is being left: remember what had focus on it (only when focus really was on its page). */
    fun note(k: String?) { k ?: return; if (TvFocusMemo.last != null) m.getOrPut(k) { Snap() }.also { it.title = TvFocusMemo.lastKey; it.focus = true } }
    fun save(k: String, list: androidx.compose.foundation.lazy.LazyListState) { m.getOrPut(k) { Snap() }.also { it.idx = list.firstVisibleItemIndex; it.off = list.firstVisibleItemScrollOffset } }
    /** Focus the remembered poster once its row exists (the page is rebuilt with the saved scroll); false if it never appears. */
    suspend fun restore(title: String): Boolean {
        for (i in 0 until 40) {
            val r = TvFocusMemo.byKey[title]
            if (r != null) { runCatching { r.requestFocus() }; delay(120); if (TvFocusMemo.held && TvFocusMemo.lastKey == title) return true } else delay(100)
        }
        return false
    }
}

/** Where focus was on the main screen, so it comes back after a title page or the player closes. */
object TvFocusMemo {
    var last: FocusRequester? = null
    var lastKey: String? = null
    /** Title id -> its poster's requester. When a row is rebuilt while the player / title page is open (Continue watching reorders), the old requester is gone; the same title is found again here. */
    val byKey = HashMap<String, FocusRequester>()
    /** Focus the exact poster that was focused; if it was rebuilt meanwhile, retry for ~2 s and then use the same title wherever it is now (never the Home tab). */
    /** True while the remembered poster really holds focus (requestFocus alone can "succeed" and the bar still ends up with it, Cane 21/12). */
    var held = false
    suspend fun restore(force: Boolean = false) {
        val k = lastKey
        var stable = 0
        for (i in 0 until 30) {
            val r = last ?: return
            if (!force && (TvBarPreview.menu || TvBarPreview.active)) return
            if (held) { if (++stable >= 3) return } else {
                stable = 0
                if (runCatching { r.requestFocus() }.isFailure) byKey[k]?.takeIf { it !== r }?.let { if (runCatching { it.requestFocus() }.isSuccess) last = it }
            }
            delay(100)
        }
    }
}

@Composable
fun Modifier.memoFocus(key: String? = null): Modifier {
    val fr = remember { FocusRequester() }
    if (key != null) DisposableEffect(key, fr) { TvFocusMemo.byKey[key] = fr; onDispose { if (TvFocusMemo.byKey[key] === fr) TvFocusMemo.byKey.remove(key) } }
    return this.focusRequester(fr).onFocusChanged { if (it.isFocused) { TvFocusMemo.last = fr; TvFocusMemo.lastKey = key; TvFocusMemo.held = true } else if (TvFocusMemo.last === fr) TvFocusMemo.held = false }
}

private data class Tab(val icon: ImageVector?, val label: () -> String)
// Netflix TV order: search, home, series, films, my list (+ settings at the end)
private val tabs = listOf(Tab(Icons.Outlined.Search) { t("search") }, Tab(null) { t("home") }, Tab(null) { t("series") }, Tab(null) { t("films") },
    Tab(null) { t("myList") }, Tab(Icons.Outlined.Settings) { t("settings") })
private const val HOME = 1
/** The hero summary slide and the logo scale share this duration and curve, so they move as one (Cane 24/12, same numbers as Samsung/LG). */
const val TV_SLIDE_MS = 800
val TV_SLIDE_EASE = androidx.compose.animation.core.CubicBezierEasing(0.3333f, 0f, 0.6667f, 1f)
private fun homeKey(t: Int): String? = when (t) { 1 -> TvTabMemo.key(null); 2 -> TvTabMemo.key("series"); 3 -> TvTabMemo.key("movie"); else -> null }

/**
 * Main screen (Cane 18/12, like Netflix TV): bar on TOP (avatar top-left, tabs centred). Tabs open only with OK (moving across
 * them changes nothing). Going up past the top of a page or pressing Back puts focus on the bar, on the tab that is open.
 * Back never leaves the app; the avatar menu has "Switch profile" and "Exit Orbo".
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun TvMain() {
    var tab by rememberSaveable { mutableIntStateOf(HOME) }
    val p = App.current ?: return
    val tabFr = remember { List(tabs.size) { FocusRequester() } }
    var barFocus by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    LaunchedEffect(App.currentID) { withContext(Dispatchers.IO) { App.syncCatalogRows() } }
    BackHandler(TvNav.stack.isEmpty() && !menu && !barFocus) { runCatching { tabFr[tab].requestFocus() } }   // bar already focused: Back goes on to the exit dialog
    CastInbox()
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(owner) {   // no trailer sound once the app leaves the screen
        val obs = androidx.lifecycle.LifecycleEventObserver { _, e -> if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) TvFeature.stop() }
        owner.lifecycle.addObserver(obs); onDispose { owner.lifecycle.removeObserver(obs) }
    }
    LaunchedEffect(DeepLink.open) { DeepLink.open?.let { DeepLink.open = null; tvOpenLink(it) } }
    LaunchedEffect(DeepLink.search) { if (DeepLink.search != null) { TvNav.stack.clear(); tab = 0 } }
    LaunchedEffect(tab) { TvFeature.stop() }
    // back from a title page / the player: focus returns to where it was
    val covered = TvNav.stack.isNotEmpty() || Nav.stack.isNotEmpty()
    LaunchedEffect(covered) { if (!covered) { delay(60); TvFocusMemo.restore(force = true) } else TvFeature.stop() }
    // focusing a tab shows its page right away (after a short pause, so fast moves don't load every tab) while focus stays on the bar;
    // OK enters the page (Cane 18/12). Pages don't grab focus while they are only previewed.
    val fm = androidx.compose.ui.platform.LocalFocusManager.current
    val scope = rememberCoroutineScope()
    var pending by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(pending) { val i = pending ?: return@LaunchedEffect; delay(300); if (i != tab) { TvTabMemo.note(homeKey(tab)); TvBarPreview.active = true; TvFocusMemo.last = null; tab = i } }
    fun open(i: Int) {
        val same = i == tab && TvFocusMemo.last != null && !TvBarPreview.active   // the page already open: back to where it was left (Cane 23/12)
        val snap = homeKey(i)?.let { TvTabMemo.m[it] }?.takeIf { it.focus && it.title != null }   // another tab / Settings and back: that page's own place (Cane 24/12)
        pending = null; TvBarPreview.active = false; if (i != tab) { TvTabMemo.note(homeKey(tab)); TvFocusMemo.last = null; tab = i }
        scope.launch {
            delay(120)
            if (same) TvFocusMemo.restore(force = true)
            else if (snap == null || !TvTabMemo.restore(snap.title!!)) fm.moveFocus(androidx.compose.ui.focus.FocusDirection.Down)
        }
    }
    Box(Modifier.fillMaxSize().onPreviewKeyEvent { e ->   // the remote's search key opens Search
        if (e.type == KeyEventType.KeyDown && e.nativeKeyEvent.keyCode == android.view.KeyEvent.KEYCODE_SEARCH) { TvNav.stack.clear(); tab = 0; true } else false }) {
        val glowA by animateFloatAsState(if (TvGlow.on && tab in 1..3 && TvNav.stack.isEmpty()) 1f else 0f, tween(600), label = "glow")
        val glowC by androidx.compose.animation.animateColorAsState(TvGlow.color, tween(800), label = "glowC")
        if (glowA > 0f) Box(Modifier.fillMaxWidth().fillMaxHeight(0.8f).graphicsLayer { alpha = glowA }) {
            TvGlow.url?.let { OImage(it, Modifier.fillMaxSize().blur(70.dp), maxPx = 240) }   // real blur on Android 12+, tint only below
            Box(Modifier.fillMaxSize().background(glowC.copy(alpha = 0.72f)))
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color.Black.copy(alpha = 0.15f), 0.55f to Color.Black.copy(alpha = 0.55f), 1f to Color.Black)))
        }
        Column(Modifier.fillMaxSize()) {
            // ---- top bar
            Box(Modifier.fillMaxWidth().height(64.dp).padding(horizontal = 40.dp)
                .focusProperties { enter = { tabFr[tab] } }.focusGroup()
                .onFocusChanged { barFocus = it.hasFocus; TvBarPreview.menu = it.hasFocus; if (!it.hasFocus) { pending = null; TvBarPreview.active = false } }) {
                var af by remember { mutableStateOf(false) }
                Row(Modifier.align(Alignment.CenterStart).onFocusChanged { af = it.isFocused }.tvClick(RoundedCornerShape(10.dp), 1.08f, ring = false) { menu = true }
                    .background(if (af) Color.White.copy(alpha = 0.22f) else Color.Transparent, RoundedCornerShape(10.dp)).padding(5.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    MascotTile(p.avatar, 34.dp)
                    Icon(Icons.Filled.ArrowDropDown, null, tint = Color.White.copy(alpha = 0.8f), modifier = Modifier.size(18.dp))
                }
                Row(Modifier.align(Alignment.Center), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    tabs.forEachIndexed { i, tb ->
                        var f by remember { mutableStateOf(false) }
                        val bg = when { f -> Color.White; tab == i -> Color.White.copy(alpha = 0.2f); else -> Color.Transparent }
                        val fg = if (f) Color.Black else if (tab == i) Color.White else Color.White.copy(alpha = 0.75f)
                        Box(Modifier.focusRequester(tabFr[i]).onFocusChanged { f = it.isFocused; if (it.isFocused) pending = i }.tvClick(RoundedCornerShape(50), 1.04f, ring = false) { open(i) }
                            .background(bg, RoundedCornerShape(50)).padding(horizontal = if (tb.icon != null) 14.dp else 18.dp, vertical = 7.dp), Alignment.Center) {
                            if (tb.icon != null) Icon(tb.icon, tb.label(), tint = fg, modifier = Modifier.size(22.dp))
                            else Text(tb.label(), color = fg, fontSize = 17.sp, fontWeight = if (tab == i || f) FontWeight.Bold else FontWeight.Medium, maxLines = 1)
                        }
                    }
                }
                Text("ORBO", color = Color.White, fontSize = 26.sp, fontFamily = OrboThin, fontWeight = FontWeight.Thin, letterSpacing = 5.sp, modifier = Modifier.align(Alignment.CenterEnd))
            }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                key(App.currentID, tab) {
                    when (tab) {
                        0 -> TvSearch()
                        1 -> TvHomePage(null)
                        2 -> TvHomePage("series")
                        3 -> TvHomePage("movie")
                        4 -> TvMyList()
                        else -> TvSettings()
                    }
                }
            }
        }
        if (menu) TvAvatarMenu(p) { menu = false; runCatching { tabFr[tab].requestFocus() } }
        TvStackHost()
    }
}

/** Avatar menu (top-left, like Netflix): switch profile, exit the app. Back closes it. */
@Composable
fun TvAvatarMenu(p: Prof, onClose: () -> Unit) {
    BackHandler { onClose() }
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(60); runCatching { fr.requestFocus() } }
    var at by remember { mutableIntStateOf(0) }
    // Left/Right leave the menu (focus goes back to the bar, never to a tab behind it); Up/Down stay inside.
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)).onPreviewKeyEvent { e ->
        val k = e.key
        val horiz = k == Key.DirectionLeft || k == Key.DirectionRight
        val edge = (k == Key.DirectionUp && at == 0) || (k == Key.DirectionDown && at == 1)
        if (horiz && e.type == KeyEventType.KeyDown) onClose()
        horiz || edge
    }) {
        Column(Modifier.padding(start = 34.dp, top = 10.dp).width(330.dp).background(Color(0xF0262833), RoundedCornerShape(16.dp)).padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            MenuItem(Modifier.focusRequester(fr).onFocusChanged { if (it.isFocused) at = 0 }, { MascotTile(p.avatar, 46.dp) }, p.name, t("switchProfile")) { TvFeature.stop(); TvFocusMemo.last = null; TvTabMemo.clear(); App.currentID = null }
            MenuItem(Modifier.onFocusChanged { if (it.isFocused) at = 1 }, { Icon(Icons.Outlined.ExitToApp, null, tint = it, modifier = Modifier.size(28.dp)) }, tr("Thoát Orbo", "Exit Orbo"), null) {
                TvFeature.stop(); TvFocusMemo.last = null; var c = ctx;   // no currentID = null here: it flashed the picker before closing (Cane 19/12); the next launch resets it (TvCore)
                 while (c is android.content.ContextWrapper && c !is android.app.Activity) c = c.baseContext; (c as? android.app.Activity)?.finish() }
        }
    }
}

@Composable
private fun MenuItem(modifier: Modifier, icon: @Composable (Color) -> Unit, title: String, sub: String?, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    val fg = if (f) Color.Black else Color.White
    Row(modifier.fillMaxWidth().onFocusChanged { f = it.isFocused }.tvClick(RoundedCornerShape(12.dp), 1.02f, ring = false, onClick = onClick)
        .background(if (f) Color.White else Color.Transparent, RoundedCornerShape(12.dp)).padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.width(46.dp), Alignment.Center) { icon(fg) }
        Column {
            Text(title, color = fg, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            if (sub != null) Text(sub, color = fg.copy(alpha = 0.7f), fontSize = 15.sp, maxLines = 1)
        }
    }
}

// ---------------- Home

/** Bring-into-view that does nothing: the Home column snaps the focused row to the top itself. */
@OptIn(ExperimentalFoundationApi::class)
private object NoScrollSpec : BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float = 0f
}

/** Row scrolling like Netflix TV: the focused card always sits at the same place on the left; the row moves, not the focus box. */
@OptIn(ExperimentalFoundationApi::class)
internal class LeadSpec(private val lead: Float) : BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float = offset - lead
}

private object TvHeroMemo { val m = HashMap<String, Meta>() }

private const val ROW_PAD = 48
private val POSTER_W = 150.dp
/** UI 3: one poster width for every page (Home rows, Search, My List); null = the layout's own size. */
val LocalTvPosterW = androidx.compose.runtime.staticCompositionLocalOf<Dp?> { null }
/** Focused card grows this much (Cane 18/12: a bit bigger), growing to the right so it never covers the card before it. */
private const val FOCUS_GROW = 0.11f

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun TvHomePage(filter: String?) {
    val p = App.current ?: return
    val rowKeys = remember(App.rev, p.id, filter) { App.arrangedKeys(p, p.homeRows.filter { it.on }.map { it.key }) }
    val memoKey = "${p.id}|${App.lang}|$filter"
    var hero by remember { mutableStateOf(TvHeroMemo.m[memoKey]) }
    LaunchedEffect(memoKey) {
        if (hero != null) return@LaunchedEffect
        // Home hero is personal (Cane 18/12): the profile's own Cinesense recommendation rows, from the local cache (no extra request),
        // minus anything already in the watch history or hidden. Series / Films tabs (or nothing cached yet) use their Top 10.
        fun personal(): List<Meta> {
            val seen = p.history.map { it.imdb }.toSet()
            return App.unhidden(App.catalogRows.filter { it.key in rowKeys && it.addon.isCinesense }
                .flatMap { runCatching { AddonClient.cachedCatalog(it.addon, it.cat).take(12) }.getOrDefault(emptyList()) })
                .filter { it.imdbID !in seen }.distinctBy { it.id }
        }
        var mine = if (filter == null) withContext(Dispatchers.IO) { personal() } else emptyList()
        if (filter == null && mine.isEmpty()) { delay(2500); mine = withContext(Dispatchers.IO) { personal() } }   // first launch: rows fill the cache
        val pool = if (mine.isNotEmpty()) mine else withContext(Dispatchers.IO) { runCatching {
            val kid = if (p.kid) p.kidMaxAge else null
            when (filter) {
                "movie" -> SharedTop10.load(false, kid, p.onlyReleased, App.lang)
                "series" -> SharedTop10.load(true, kid, p.onlyReleased, App.lang)
                else -> SharedTop10.load(false, kid, p.onlyReleased, App.lang).take(6) + SharedTop10.load(true, kid, p.onlyReleased, App.lang).take(6)
            }
        }.getOrDefault(emptyList()) }
        App.unhidden(pool).randomOrNull()?.let { m ->
            val full = withContext(Dispatchers.IO) { MetaPrefetch.get(m.id, App.lang) ?: runCatching { AddonClient.meta(App.addons, m.type, m.imdbID) }.getOrNull() }
            val h = if (full != null) m.merged(full) else m
            TvHeroMemo.m[memoKey] = h; hero = h
        }
    }
    val tk = remember(filter) { TvTabMemo.key(filter) }
    val snap0 = remember { TvTabMemo.m[tk] }
    val list = rememberLazyListState(snap0?.idx ?: 0, snap0?.off ?: 0)
    DisposableEffect(tk) { onDispose { TvTabMemo.save(tk, list) } }
    val scope = rememberCoroutineScope()
    val playFr = remember { FocusRequester() }
    // which row shows its info line: switched only after the scroll ends, so rows never jump while it moves (Cane 18/12)
    var infoRow by remember { mutableIntStateOf(-1) }
    var snap by remember { mutableStateOf<Job?>(null) }
    fun goTo(item: Int, info: Int) { snap?.cancel(); snap = scope.launch { list.animateScrollToItem(item); infoRow = info } }
    LaunchedEffect(hero?.id) { hero?.let { TvGlow.load(it.bgURL) } }
    val heroShown by remember { derivedStateOf { list.firstVisibleItemIndex == 0 } }
    LaunchedEffect(heroShown) { TvGlow.on = heroShown }
    DisposableEffect(Unit) { onDispose { TvGlow.on = false } }
    LaunchedEffect(hero != null) { if (hero != null && TvFocusMemo.last == null && !TvBarPreview.active) { delay(150); tvAutoFocus(playFr) } }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val heroH = maxHeight - 58.dp
        CompositionLocalProvider(LocalBringIntoViewSpec provides NoScrollSpec) {
            LazyColumn(state = list, modifier = Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = maxHeight)) {
                item(key = "hero") {
                    TvHero(hero, heroH, playFr) { goTo(0, -1) }
                }
                itemsIndexed(rowKeys, key = { _, k -> k }) { i, k ->
                    TvHomeRow(k, filter, infoRow == i) { goTo(i + 1, i) }
                }
            }
        }
    }
}

/**
 * Big hero card at the top of Home (Netflix TV, Cane 18/12): HQ backdrop zoomed and shifted so the faces sit on the right,
 * clear of the logo/info on the left; logo, info line, description, Play + More info. When its trailer plays the description
 * fades out after 5 s.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun TvHero(m: Meta?, h: Dp, playFr: FocusRequester, onFocus: () -> Unit) {
    val shape = RoundedCornerShape(18.dp)
    var inHero by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxWidth().height(h).padding(start = ROW_PAD.dp, end = ROW_PAD.dp, top = 2.dp, bottom = 10.dp)
        .onFocusChanged { inHero = it.hasFocus; if (it.hasFocus) { onFocus(); m?.let { x -> TvFeature.focus(x) } } }
        .clip(shape).background(Theme.surface)) {
        if (m == null) return@Box
        LaunchedEffect(m.id) { TvFeature.prefetchKey(m) }
        LaunchedEffect(inHero, m.id) { TvFeature.heroFocused = if (inHero) m.id else null }
        TvFocalImage(m.bgURL?.tvHQ(), Modifier.fillMaxSize())
        val playing = inHero && TvFeature.playing(m.id)
        if (playing) key(TvFeature.trailer) {
            var shown by remember { mutableStateOf(false) }
            val a by animateFloatAsState(if (shown) 1f else 0f, tween(500), label = "heroTrailer")
            val tk = TvFeature.trailer!!
            TrailerView(tk, Modifier.fillMaxSize().graphicsLayer { alpha = a }, onPlaying = { shown = true }, onEnded = { shown = false; TvFeature.ended(tk) })
        }
        var hideDesc by remember(m.id) { mutableStateOf(false) }
        LaunchedEffect(playing) { if (playing) { delay(1000 + 5000); hideDesc = true } else hideDesc = false }
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Color.Black.copy(alpha = 0.82f), 0.42f to Color.Black.copy(alpha = 0.35f), 0.62f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.5f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.7f))))
        // the block must fit the card: on a TV with a small dp height a long summary pushed the logo up and cut it (Cane 25/12) -> fewer summary lines, then a smaller logo
        val descLines = 3   // the summary keeps up to 3 lines and ends in "…"; the LOGO takes what is left, so nothing leaves the card
        val logoH = (h - 2.dp - 10.dp - 28.dp - (24 + 48 + 30 + descLines * 20).dp).coerceIn(40.dp, 120.dp)
        Column(Modifier.align(Alignment.BottomStart).padding(start = 34.dp, bottom = 28.dp).widthIn(max = 470.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // the logo shrinks only when the summary has gone, same moment and pace as the slide down (Cane 24/12, as Samsung/LG)
            val ls by animateFloatAsState(if (hideDesc) 0.8f else 1f, tween(TV_SLIDE_MS, easing = TV_SLIDE_EASE), label = "heroLogo")
            LogoView(m, 360.dp, logoH, Modifier.graphicsLayer { scaleX = ls; scaleY = ls; transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 1f) }, fontSize = 36)
            TvInfoLine(m)
            AnimatedVisibility(!hideDesc, enter = fadeIn(tween(400)) + androidx.compose.animation.expandVertically(tween(TV_SLIDE_MS, easing = TV_SLIDE_EASE)),
                exit = fadeOut(tween(450)) + androidx.compose.animation.shrinkVertically(tween(TV_SLIDE_MS, easing = TV_SLIDE_EASE))) {   // logo glides down (ease in-out), no jump
                m.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.9f), fontSize = 15.sp, lineHeight = 20.sp, maxLines = descLines, overflow = TextOverflow.Ellipsis) }
            }
            // coming in from the rows or the bar always lands on Play, like Spotlight and the other TVs (not on the pill nearest to the card that was left)
            Row(Modifier.padding(top = 4.dp).focusProperties { enter = { playFr } }.focusGroup(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                TvPill(t("play"), Icons.Filled.PlayArrow, true, Modifier.focusRequester(playFr).memoFocus()) { tvPlay(m) }
                TvPill(tr("Thông tin", "More info"), null, false, Modifier.memoFocus()) { TvNav.open(m) }
            }
        }
    }
}

/** Play from Home: continue where the profile stopped, else the title page starts the usual pick right away. */
internal fun tvPlay(m: Meta) {
    val h = App.current?.history?.filter { it.imdb == m.imdbID && !it.completed && it.progress < 0.95 }?.maxByOrNull { it.watchedAt }
    if (h != null && h.position > 30) App.scope.launch { launchContinue(h, m) } else TvNav.push { TvDetail(m, autoPlay = true) }
}

/** Netflix TV pill button: white when focused ([primary] is always light), grey otherwise. */
@Composable
fun TvPill(label: String, icon: ImageVector?, primary: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    val bg = when { f -> Color.White; primary -> Color.White.copy(alpha = 0.85f); else -> Color.White.copy(alpha = 0.3f) }
    val fg = if (f || primary) Color.Black else Color.White
    Row(modifier.onFocusChanged { f = it.isFocused }.tvClick(RoundedCornerShape(50), 1.06f, ring = false, onClick = onClick)
        .background(bg, RoundedCornerShape(50)).padding(horizontal = 24.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (icon != null) Icon(icon, null, tint = fg, modifier = Modifier.size(22.dp))
        Text(label, color = fg, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

/** "Series · Drama · 2023 · 2 h 10 min · IMDb 7.8" (Netflix order). */
@Composable
fun TvInfoLine(m: Meta, size: Int = 15) {
    val parts = listOfNotNull(if (m.isSeries) t("series") else tr("Phim", "Film"), m.genres?.firstOrNull(), m.yearText, m.runtime)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(parts.joinToString("  ·  "), color = Color.White, fontSize = size.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        TvImdb(m)
    }
}

@Composable
private fun RowHead(s: String) = Text(s, color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = ROW_PAD.dp, bottom = 6.dp, top = 8.dp))

/** One home row, same keys, sources and filters as the phone (APP_SPEC 4.5): continue, Top 10s, add-on catalogs, providers. */
@Composable
fun TvHomeRow(key: String, filter: String?, info: Boolean, onRowFocus: () -> Unit) {
    val p = App.current ?: return
    val lang = App.lang; val kid = p.kid
    when {
        key == "continue" -> if (filter == null) TvContinueRow(info, onRowFocus)   // not on the Series / Films tabs (Cane 18/12)
        key == "topMovies" -> if (filter != "series") TvMetaRow(if (kid) tr("Top 10 phim cho bé", "Top 10 movies for kids") else t("top10MoviesToday"), "top|m|$kid|$lang", true, info, onRowFocus) { SharedTop10.load(false, if (kid) p.kidMaxAge else null, p.onlyReleased, lang) }
        key == "topSeries" -> if (filter != "movie") TvMetaRow(if (kid) tr("Top 10 series cho bé", "Top 10 series for kids") else t("top10SeriesToday"), "top|s|$kid|$lang", true, info, onRowFocus) { SharedTop10.load(true, if (kid) p.kidMaxAge else null, p.onlyReleased, lang) }
        key == "netflixMovies" -> if (filter != "series" && !kid) TvMetaRow(t("top10Movies"), "nf|m", true, info, onRowFocus) { filtered(Top10.load(false), p, false) }
        key == "netflixSeries" -> if (filter != "movie" && !kid) TvMetaRow(t("top10Series"), "nf|s", true, info, onRowFocus) { filtered(Top10.load(true), p, false) }
        key.startsWith("prov:") -> if (Tmdb.key.isNotEmpty() && !kid) key.drop(5).toIntOrNull()?.let { id -> Tmdb.providers.firstOrNull { it.first == id }?.let { pv ->
            TvMetaRow(t("topOn", pv.second), "prov|$id|$lang", true, info, onRowFocus) { filtered(Tmdb.topOn(id, lang), p, false) } } }
        key.startsWith("cat:") -> App.catalogRows.firstOrNull { it.key == key }?.let { c ->
            val label = ((c.cat.name ?: "") + " " + c.cat.id).lowercase()
            val isTop = listOf("top", "rank", "hạng", "netflix", "trending", "popular", "thịnh hành", "phổ biến").any { it in label }
            if ((filter == null || filter == c.cat.type) && !(kid && isTop))
                TvMetaRow(App.catalogLabel(c.cat, p.showTypeSuffix), "${p.id}|$key|$lang", false, info, onRowFocus, cached = { App.unhidden(AddonClient.cachedCatalog(c.addon, c.cat)) }) {
                    var all = AddonClient.catalog(c.addon, c.cat)
                    if (all.size in 1..23) all = all + AddonClient.catalog(c.addon, c.cat, skip = all.size).filter { n -> all.none { it.id == n.id } }
                    filtered(all, p, c.addon.isCinesense)
                }
        }
    }
}

private suspend fun filtered(l: List<Meta>, p: Prof, cinesense: Boolean): List<Meta> {
    var r = l
    if (p.kid) r = Kids.filter(r, p.kidMaxAge)
    if (!cinesense && p.onlyReleased) r = Released.filter(r)
    return r
}

private object TvRowMemo { val m = java.util.concurrent.ConcurrentHashMap<String, List<Meta>>() }

/** The open profile's language changed (here or on another device): drop every in-memory TV cache that holds text or logos (Cane 18/12). */
fun tvLangReset() { TvFeature.clearLang(); TvRowMemo.m.clear(); TvHeroMemo.m.clear(); liteLangReset(); cineLangReset() }

/** Typical visible part of a Top 10 number (for where the focus box sits in that row); each number is measured, see [RankedSlot]. */
private val RANK_SLOT = 56.dp

@Composable
fun TvMetaRow(title: String, memo: String, ranked: Boolean, info: Boolean, onRowFocus: () -> Unit, cached: (() -> List<Meta>)? = null, load: suspend () -> List<Meta>) {
    var items by remember(memo) { mutableStateOf(TvRowMemo.m[memo] ?: (if (App.current?.kid == true) null else cached?.invoke()) ?: emptyList()) }
    var loaded by remember(memo) { mutableStateOf(items.isNotEmpty()) }
    LaunchedEffect(memo, App.reloadTick) {
        val r = withContext(Dispatchers.IO) { runCatching { load() }.getOrDefault(emptyList()) }
        val l = App.unhidden(r).let { if (ranked) it.take(10) else it }
        if (l.isNotEmpty() || items.isEmpty()) items = l
        loaded = true; if (items.isNotEmpty()) TvRowMemo.m[memo] = items
    }
    if (items.isEmpty() && loaded) return
    if (!ranked && loaded && items.size < 5) return
    TvCardRow(title, items.size, ranked, onRowFocus, skeleton = items.isEmpty(), info = info, key = memo) { i, mod, onFocused ->
        val m = items[i]
        TvRowCard(m, mod, rank = if (ranked) i + 1 else null, onFocused = onFocused)
    }
}

/**
 * A Netflix-TV row: title, cards, and (while the row has focus) the info line + description of the focused title under it.
 * Focus stays at a fixed place on the left while the row scrolls ([LeadSpec]); coming from another row always lands on the
 * card at that place (never the same x as the row above).
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalComposeUiApi::class)
@Composable
private fun TvCardRow(title: String, count: Int, ranked: Boolean, onRowFocus: () -> Unit, skeleton: Boolean = false, info: Boolean = true, key: String = title,
                      card: @Composable (Int, Modifier, () -> Unit) -> Unit) {
    // each row keeps ITS OWN position across tab switches / pages (Cane 18/12)
    val saved = TvRowScroll.m[key]
    val state = rememberLazyListState(saved?.first ?: 0, saved?.second ?: 0)
    DisposableEffect(key) { onDispose { TvRowScroll.m[key] = state.firstVisibleItemIndex to state.firstVisibleItemScrollOffset } }
    val enterFr = remember { FocusRequester() }
    // the card at the fixed place (first one not tucked under the left padding): where focus lands when it comes from another row
    var rowFocus by remember { mutableStateOf(false) }
    var focused by remember { mutableStateOf(TvRowScroll.at[key]) }
    // ... and coming back into the row: the card it left, while that one is still on screen (Cane 20/12: ▲▼ must not move one on)
    val firstVis by remember { derivedStateOf { val vis = state.layoutInfo.visibleItemsInfo; val fo = focused
        if (vis.isEmpty() && fo != null && fo in 0 until count) fo else   // not laid out yet
        vis.firstOrNull { it.index == focused && it.offset + it.size / 2 >= 0 }?.index ?: vis.firstOrNull { it.offset >= -8 }?.index ?: state.firstVisibleItemIndex } }
    val lead = with(LocalDensity.current) { (ROW_PAD.dp + if (ranked) RANK_SLOT else 0.dp).toPx() }
    val spec = remember(lead) { LeadSpec(lead) }
    Column(Modifier.fillMaxWidth().onFocusChanged { rowFocus = it.hasFocus; if (it.hasFocus) onRowFocus() }) {
        RowHead(title)
        if (skeleton) Row(Modifier.padding(start = ROW_PAD.dp, top = 6.dp, bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) { repeat(7) { SkeletonCard(POSTER_W) } }
        else CompositionLocalProvider(LocalBringIntoViewSpec provides spec) {
            LazyRow(state = state, modifier = Modifier.fillMaxWidth().focusProperties { enter = { enterFr } }.focusGroup(),
                contentPadding = PaddingValues(start = ROW_PAD.dp, end = 400.dp, top = 14.dp, bottom = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(if (ranked) 10.dp else 12.dp)) {
                items(count) { i ->
                    val mod = if (i == firstVis) Modifier.focusRequester(enterFr) else Modifier
                    card(i, mod) { focused = i; TvRowScroll.at[key] = i }
                }
            }
        }
        // the space for the info block is ALWAYS there under every row (also before the row is reached / the text has loaded), so the
        // next row sits in its final place from the start and never moves down (Cane 18/12). Only the focused row reads the title.
        run {
            val m = if (info && rowFocus && !skeleton) TvFeature.meta else null
            // FIXED height = info line + always 3 lines of description (shorter ones keep the empty line, longer ones end in "…"),
            // so the next row's title and posters never jump up and down while moving between titles (Cane 18/12)
            Column(Modifier.padding(start = ROW_PAD.dp + if (ranked) RANK_SLOT else 0.dp, top = 4.dp, end = ROW_PAD.dp).widthIn(max = 640.dp).height(INFO_H.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                if (m != null) {
                    Box(Modifier.height(20.dp)) { TvInfoLine(m, 14) }
                    Text(m.description.orEmpty(), color = Color.White.copy(alpha = 0.85f), fontSize = 15.sp, lineHeight = 20.sp, minLines = 3, maxLines = 3, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.height(60.dp))
                }
            }
        }
    }
}

/**
 * Card in a Home row. Focused: opens into a 16:9 card of the same height (setting tvExpand) with the backdrop and only the title
 * logo in its corner; after ~3 s the trailer plays inside the card (setting tvTrailers). Top 10 rows draw the hollow rank number
 * behind the poster, partly covered by it (Netflix).
 */
@Composable
private fun TvRowCard(m: Meta, modifier: Modifier, rank: Int? = null, progress: Double? = null, badge: String? = null, busy: Boolean = false, onFocused: () -> Unit, onClick: (() -> Unit)? = null) {
    var f by remember { mutableStateOf(false) }
    val h = POSTER_W * 1.5f
    val open = f && TvFeature.expandOn
    val width = if (open) h * 16f / 9f else POSTER_W   // instant: the card is wide the moment it has focus, neighbours never shift twice
    val fb = if (m.id.startsWith("tt")) "https://images.metahub.space/poster/medium/${m.imdbID}/img" else null
    val shape = RoundedCornerShape(10.dp)
    val grow by animateFloatAsState(if (f) 1f + FOCUS_GROW else 1f, tween(160), label = "grow")
    val cardMod = Modifier.padding(end = if (f) width * FOCUS_GROW else 0.dp)
        .graphicsLayer { scaleX = grow; scaleY = grow; transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 0.5f) }
        .then(modifier).memoFocus(m.id).width(width).height(h).onFocusChanged { f = it.isFocused }
        .tvClick(shape, 1.0f, onFocus = { onFocused(); TvFeature.focus(m, withTrailer = TvFeature.expandOn) }) { onClick?.invoke() ?: TvNav.open(m) }
        .background(Theme.surface)
    val content: @Composable () -> Unit = {
        Box(cardMod) {
            Text(m.name, color = Theme.text, fontSize = 12.sp, modifier = Modifier.padding(6.dp))
            if (!open) {
                if (!m.poster.isNullOrEmpty() || fb != null) OImage(m.poster?.takeIf { it.isNotEmpty() }?.hiRes() ?: fb, Modifier.fillMaxSize(), maxPx = 420, fallback = fb)
                if (badge != null) Text(badge, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.align(Alignment.TopStart).padding(6.dp).background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 2.dp))
            } else {
                val full = TvFeature.meta?.takeIf { it.id == m.id } ?: TvFeature.known(m.id) ?: m
                OImage(full.bgURL, Modifier.fillMaxSize(), maxPx = 1000)
                var logoSmall by remember { mutableStateOf(false) }
                if (TvFeature.playing(m.id)) key(TvFeature.trailer) {
                    var shown by remember { mutableStateOf(false) }
                    LaunchedEffect(shown) { logoSmall = shown }
                    DisposableEffect(Unit) { onDispose { logoSmall = false } }
                    val a by animateFloatAsState(if (shown) 1f else 0f, tween(500), label = "cardTrailer")
                    val tk = TvFeature.trailer!!
            TrailerView(tk, Modifier.fillMaxSize().graphicsLayer { alpha = a }, onPlaying = { shown = true }, onEnded = { shown = false; TvFeature.ended(tk) })
                }
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.55f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.6f))))
                // while the trailer plays the logo shrinks a little into the bottom-left corner (Cane 19/12)
                val ls by animateFloatAsState(if (logoSmall) 0.7f else 1f, tween(600, easing = androidx.compose.animation.core.FastOutSlowInEasing), label = "logo")
                LogoView(full, 170.dp, 58.dp, Modifier.align(Alignment.BottomStart).padding(start = 12.dp - 4.dp * (1f - ls) / 0.3f, bottom = 12.dp - 4.dp * (1f - ls) / 0.3f)
                    .graphicsLayer { scaleX = ls; scaleY = ls; transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 1f) }, fontSize = 18)
                if (badge != null) Text(badge, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.align(Alignment.TopStart).padding(10.dp).background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp))
            }
            if (progress != null) ProgressBar(progress, Modifier.fillMaxWidth().align(Alignment.BottomStart), 4.dp)
            if (busy) TvSpinner(Modifier.align(Alignment.Center))
        }
    }
    if (rank == null) content()
    else RankedSlot(rank, card = content)
}

/**
 * Top 10 number (hollow, white outline, Cinesense font) behind the poster, like the phone's RankNumber: each number is
 * measured, so thin ones (1) sit close and the rest tuck the same share under the poster; "10" has its digits pulled
 * together (-0.09 em) and shows most of the 0 (Cane 18/12).
 */
@Composable
internal fun RankedSlot(rank: Int, posterW: Dp = POSTER_W, tuckK: Float = 1f, card: @Composable () -> Unit) {
    val dens = LocalDensity.current
    val k = posterW / POSTER_W   // smaller posters (UI 3) get a smaller number, same look (Cane 19/12)
    val style = TextStyle(fontFamily = RankFont, fontSize = (118 * k).sp, color = Color.White, letterSpacing = if (rank >= 10) (-0.09).em else 0.em,
        drawStyle = Stroke(width = with(dens) { (2.5.dp * k.coerceAtLeast(0.8f)).toPx() }))
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    val textW = remember(rank, k) { measurer.measure("$rank", style).size.width }
    val tuck = with(dens) { (posterW * (if (rank >= 10) 0.20f else 0.14f) * tuckK).roundToPx() }
    val slot = (textW - tuck).coerceAtLeast(with(dens) { 14.dp.roundToPx() })
    Layout({
        Text("$rank", maxLines = 1, softWrap = false, style = style, modifier = Modifier.offset(y = 18.dp * k))
        card()
    }) { ms, c ->
        val cardP = ms[1].measure(c.copy(minWidth = 0, maxWidth = androidx.compose.ui.unit.Constraints.Infinity))
        val numP = ms[0].measure(androidx.compose.ui.unit.Constraints())
        layout(slot + cardP.width, cardP.height) {
            numP.place(0, cardP.height - numP.height)   // same vertical place as before: bottom-aligned (offset 18 dp)
            cardP.place(slot, 0)   // placed after the number = drawn over it
        }
    }
}

@Composable
private fun TvContinueRow(info: Boolean, onRowFocus: () -> Unit) {
    val p = App.current ?: return
    val items = remember(App.rev) { val seen = mutableSetOf<String>(); val hid = App.hiddenIds(); p.history.filter { !it.completed && it.progress > 0.02 && it.progress < 0.95 && it.imdb !in hid && seen.add(it.imdb) }.take(15) }
    if (items.isEmpty()) return
    var busy by remember { mutableStateOf<String?>(null) }
    TvCardRow(t("history"), items.size, false, onRowFocus, info = info) { i, mod, onFocused ->
        val h = items[i]
        val m = Meta(h.imdb, h.type, h.name, h.poster)
        val ep = if (h.type == "series") h.videoID.split(":").takeIf { it.size >= 3 }?.let { "S${it[1]} E${it[2]}" } else null
        TvRowCard(m, mod, progress = h.progress, badge = ep, busy = busy == h.videoID, onFocused = onFocused) {
            if (busy == null) { busy = h.videoID; App.scope.launch { try { launchContinue(h, m) } finally { busy = null } } }
        }
    }
}

/** Plain poster for grids (My List, Search, More like this): white ring on focus, no wide card, no trailer. */
@Composable
fun TvPoster(m: Meta, w: Dp, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null) {
    val fb = if (m.id.startsWith("tt")) "https://images.metahub.space/poster/medium/${m.imdbID}/img" else null
    Box(modifier.width(w).height(w * 1.5f).tvClick(RoundedCornerShape(8.dp), 1.08f) { onClick?.invoke() ?: TvNav.open(m) }.background(Theme.surface)) {
        Text(m.name, color = Theme.text, fontSize = 12.sp, modifier = Modifier.padding(6.dp))
        if (!m.poster.isNullOrEmpty() || fb != null) OImage(m.poster?.takeIf { it.isNotEmpty() }?.hiRes() ?: fb, Modifier.fillMaxSize(), maxPx = 420, fallback = fb)
    }
}

// ---------------- My List (unchanged layout: grid, no wide card / trailer)

@Composable
fun TvMyList() {
    val p = App.current ?: return
    val items = remember(App.rev) { val hid = App.hiddenIds(); p.watchlist.filter { it.id !in hid }.map { it.meta() } }
    Column(Modifier.fillMaxSize().padding(top = 8.dp)) {
        if (items.isEmpty()) TvDim(tr("Chưa có gì. Mở một phim và chọn \"Danh sách\".", "Nothing yet. Open a title and choose \"My List\"."), Modifier.padding(start = ROW_PAD.dp, top = 20.dp))
        val fr = remember { FocusRequester() }
        val pw = LocalTvPosterW.current
        LazyVerticalGrid(if (pw != null) GridCells.FixedSize(pw) else GridCells.Adaptive(POSTER_W), contentPadding = PaddingValues(horizontal = ROW_PAD.dp, vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            items(items, key = { it.id }) { m -> TvPoster(m, pw ?: POSTER_W, (if (m == items.first()) Modifier.focusRequester(fr).tvPageTop() else Modifier).memoFocus()) }
        }
        LaunchedEffect(items.isNotEmpty()) { if (items.isNotEmpty() && TvFocusMemo.last == null && !TvBarPreview.active) { delay(200); tvAutoFocus(fr) } }
    }
}

// ---------------- Search (Netflix TV 12/2026: keyboard grid top-left, genres / title predictions under it, query + posters right;
// same routing as the phone, APP_SPEC 7.2; no search history on TV)

private data class Genre(val id: String, val vi: String, val en: String)
private val genres = listOf(Genre("Action", "Hành động", "Action"), Genre("Comedy", "Hài", "Comedies"), Genre("Drama", "Chính kịch", "Drama"),
    Genre("Thriller", "Giật gân", "Thrillers"), Genre("Horror", "Kinh dị", "Horror"), Genre("Romance", "Lãng mạn", "Romance"),
    Genre("Sci-Fi", "Khoa học viễn tưởng", "Sci-Fi"), Genre("Fantasy", "Giả tưởng", "Fantasy"), Genre("Crime", "Hình sự", "Crime"),
    Genre("Mystery", "Bí ẩn", "Mystery"), Genre("Adventure", "Phiêu lưu", "Adventure"), Genre("Animation", "Hoạt hình", "Animation"),
    Genre("Family", "Gia đình", "Kids & Family"), Genre("Documentary", "Tài liệu", "Documentaries"))

@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun TvSearch() {
    val p = App.current ?: return
    var q by remember { mutableStateOf("") }
    var genre by remember { mutableStateOf<Genre?>(null) }
    var results by remember { mutableStateOf<List<Meta>>(emptyList()) }
    var recommended by remember { mutableStateOf<List<Meta>>(emptyList()) }
    var genreItems by remember { mutableStateOf<List<Meta>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    // keyboard: space + delete, then a–z and 1–9, 0 six to a row (Netflix TV)
    val keys = remember { ('a'..'z').map { it.toString() } + ('1'..'9').map { it.toString() } + "0" }
    val keyFr = remember { List(keys.size + 2) { FocusRequester() } }   // 0 = space, 1 = delete, 2.. = keys
    var lastKey by remember { mutableIntStateOf(2) }
    LaunchedEffect(DeepLink.search) { DeepLink.search?.let { q = it; DeepLink.search = null } }
    LaunchedEffect(Unit) {
        if (TvFocusMemo.last == null && !TvBarPreview.active) { delay(150); tvAutoFocus(keyFr[0]) }
        // recommendations = the two shared Top 10 lists (already cached for Home; no extra request)
        if (recommended.isEmpty()) recommended = withContext(Dispatchers.IO) { runCatching {
            val kid = if (p.kid) p.kidMaxAge else null
            val a = SharedTop10.load(false, kid, p.onlyReleased, App.lang); val b = SharedTop10.load(true, kid, p.onlyReleased, App.lang)
            App.unhidden((0 until maxOf(a.size, b.size)).flatMap { listOfNotNull(a.getOrNull(it), b.getOrNull(it)) })
        }.getOrDefault(emptyList()).ifEmpty { App.unhidden(Tmdb.trending(App.lang)) } }
    }
    LaunchedEffect(q) {
        val term = q.trim(); if (term.length < 2) { results = emptyList(); searching = false; return@LaunchedEffect }
        delay(450); searching = true
        results = withContext(Dispatchers.IO) { tvSearch(term, p) }
        searching = false
    }
    LaunchedEffect(genre) {
        val g = genre ?: return@LaunchedEffect
        genreItems = emptyList()
        genreItems = withContext(Dispatchers.IO) { runCatching {
            val cats = Addon.cinemeta.catalogs
            val lists = cats.map { c -> async { runCatching { AddonClient.catalog(Addon.cinemeta, c, genre = g.id) }.getOrDefault(emptyList()).filter { !it.poster.isNullOrEmpty() } } }.awaitAll()
            var all = (0 until (lists.maxOfOrNull { it.size } ?: 0)).flatMap { i -> lists.mapNotNull { it.getOrNull(i) } }
            if (p.kid) all = Kids.filter(all, p.kidMaxAge)
            App.unhidden(all)
        }.getOrDefault(emptyList()) }
    }
    fun type(s: String) { q += s; genre = null }
    val typing = q.trim().isNotEmpty()
    // predictions = names of the titles found (no extra request), names only (Cane 20/12)
    val predictions = remember(results) { results.map { it.name }.distinctBy { it.lowercase() }.take(8) }
    Row(Modifier.fillMaxSize().padding(start = 40.dp, end = 24.dp, top = 20.dp).onPreviewKeyEvent { e ->   // a remote / keyboard with letter keys types too
        if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
        val c = e.nativeKeyEvent.keyCode
        when (c) {
            in android.view.KeyEvent.KEYCODE_A..android.view.KeyEvent.KEYCODE_Z -> { type(('a' + (c - android.view.KeyEvent.KEYCODE_A)).toString()); true }
            in android.view.KeyEvent.KEYCODE_0..android.view.KeyEvent.KEYCODE_9 -> { type(('0' + (c - android.view.KeyEvent.KEYCODE_0)).toString()); true }
            android.view.KeyEvent.KEYCODE_SPACE -> { type(" "); true }
            android.view.KeyEvent.KEYCODE_DEL -> { q = q.dropLast(1); true }
            else -> false
        }
    }, horizontalArrangement = Arrangement.spacedBy(28.dp)) {
        // ---- left: keyboard, then genres (nothing typed) or title predictions (typing)
        Column(Modifier.width(300.dp).fillMaxHeight()) {
            Column(Modifier.focusProperties { enter = { keyFr[lastKey] } }.focusGroup(), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    SearchKey(null, Icons.Filled.SpaceBar, Modifier.weight(1f).tvPageTop().focusRequester(keyFr[0]).onFocusChanged { if (it.isFocused) lastKey = 0 }) { type(" ") }
                    SearchKey(null, Icons.Filled.Backspace, Modifier.weight(1f).focusRequester(keyFr[1]).onFocusChanged { if (it.isFocused) lastKey = 1 }) { q = q.dropLast(1) }
                }
                keys.chunked(6).forEachIndexed { r, row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        row.forEachIndexed { c, k -> val i = 2 + r * 6 + c
                            SearchKey(k, null, Modifier.weight(1f).focusRequester(keyFr[i]).onFocusChanged { if (it.isFocused) lastKey = i }) { type(k) } }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
            val words: List<Pair<String, () -> Unit>> = if (typing) predictions.map { n -> n to { q = n; genre = null } }
                else genres.map { g -> tr(g.vi, g.en) to { genre = g } }
            val sel = if (typing) predictions.indexOfFirst { it.equals(q.trim(), true) } else genre?.let { genres.indexOf(it) } ?: -1
            val wFr = remember(typing, words.size) { List(words.size) { FocusRequester() } }
            Column(Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState())
                .focusProperties { enter = { if (wFr.isEmpty()) FocusRequester.Cancel else wFr[sel.coerceIn(0, wFr.lastIndex)] } }.focusGroup()
                .padding(bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                words.forEachIndexed { i, (w, act) ->
                    var f by remember { mutableStateOf(false) }
                    Text(w, color = if (f) Color.Black else if (i == sel) Color.White else Color.White.copy(alpha = 0.8f), fontSize = 17.sp,
                        fontWeight = if (i == sel || f) FontWeight.Bold else FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.fillMaxWidth().focusRequester(wFr[i]).onFocusChanged { f = it.isFocused }.tvClick(RoundedCornerShape(8.dp), 1.02f, ring = false) { act() }
                            .background(if (f) Color.White else Color.Transparent, RoundedCornerShape(8.dp)).padding(horizontal = 12.dp, vertical = 7.dp))
                }
            }
        }
        // ---- right: what was typed (or the list's name), then the posters
        val g = genre
        val list = when { typing -> results; g != null -> genreItems; else -> recommended }
        Column(Modifier.weight(1f).fillMaxHeight()) {
            Row(Modifier.padding(start = 8.dp, bottom = 12.dp).height(34.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (typing) {
                    Icon(Icons.Outlined.Search, null, tint = Color.White, modifier = Modifier.size(24.dp))
                    Text(q, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (searching) TvSpinner(Modifier.size(20.dp))
                } else Text(if (g != null) tr(g.vi, g.en) else tr("Đề xuất cho bạn", "Search suggestions for you"), color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
            if (q.trim().length >= 2 && !searching && results.isEmpty()) TvDim(tr("Không tìm thấy gì.", "Nothing found."), Modifier.padding(start = 8.dp))
            // entering the grid (from the keyboard or the list) lands on its first visible poster (fixed entry points)
            val gridState = androidx.compose.foundation.lazy.grid.rememberLazyGridState()
            val gridFr = remember { FocusRequester() }
            val gridFirst by remember { derivedStateOf { gridState.layoutInfo.visibleItemsInfo.firstOrNull { it.offset.y >= -8 }?.index ?: gridState.firstVisibleItemIndex } }
            LazyVerticalGrid(LocalTvPosterW.current?.let { GridCells.FixedSize(it) } ?: GridCells.Fixed(4), Modifier.focusProperties { enter = { if (list.isEmpty()) FocusRequester.Cancel else gridFr } }.focusGroup(), state = gridState, contentPadding = PaddingValues(start = 8.dp, end = 8.dp, top = 6.dp, bottom = 40.dp), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                itemsIndexed(list, key = { _, m -> m.id }) { i, m -> TvGridPoster(m, if (i == gridFirst) Modifier.focusRequester(gridFr) else Modifier) }
            }
        }
    }
}

/** One key of the search keyboard: dark tile, white when focused (Netflix TV). */
@Composable
private fun SearchKey(label: String?, icon: ImageVector?, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    Box(modifier.height(40.dp).onFocusChanged { f = it.isFocused }.tvClick(RoundedCornerShape(4.dp), 1.08f, ring = false, onClick = onClick)
        .background(if (f) Color.White else Color.White.copy(alpha = 0.1f), RoundedCornerShape(4.dp)), Alignment.Center) {
        val c = if (f) Color.Black else Color.White
        if (icon != null) Icon(icon, null, tint = c, modifier = Modifier.size(22.dp))
        else Text(label ?: "", color = c, fontSize = 20.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun TvGridPoster(m: Meta, modifier: Modifier = Modifier) {
    val fb = if (m.id.startsWith("tt")) "https://images.metahub.space/poster/medium/${m.imdbID}/img" else null
    Box(modifier.fillMaxWidth().aspectRatio(2f / 3f).memoFocus(m.id).tvClick(RoundedCornerShape(8.dp), 1.07f) { TvNav.open(m) }.background(Theme.surface)) {
        Text(m.name, color = Theme.text, fontSize = 12.sp, modifier = Modifier.padding(6.dp))
        OImage(m.poster?.takeIf { it.isNotEmpty() }?.hiRes() ?: fb, Modifier.fillMaxSize(), maxPx = 420, fallback = fb)
    }
}

private suspend fun tvSearch(term: String, p: Prof): List<Meta> = coroutineScope {
    val cats = App.searchCats.filter { App.searchEnabled(it.key) }
    val plain = term.all { it.code < 128 }
    val cine = cats.filter { it.addon.isCinesense }
    val main = if (plain || cine.isEmpty()) Addon.cinemeta.catalogs.filter { it.searchable }.map { App.CatRow(App.catKey(Addon.cinemeta, it), Addon.cinemeta, it) } else cine
    val vi = term.any { it.code in 0x1EA0..0x1EF9 || it in "đĐơƠưƯăĂ" }
    val res = main.map { c -> async { runCatching { AddonClient.catalog(c.addon, c.cat, search = term, langOverride = if (vi) "vi" else null) }.getOrDefault(emptyList()).filter { !it.poster.isNullOrEmpty() } } }.awaitAll()
    // interleave films and series by relevance
    var all = res.flatten().distinctBy { it.id }.sortedByDescending { Relevance.score(it.name, term) }
    if (p.kid) all = Kids.filter(all, p.kidMaxAge)
    App.unhidden(all)
}

/** TMDB backdrops at full size for the big hero (w1280/w780 -> original); other hosts unchanged. */
fun String.tvHQ(): String = replace(Regex("/t/p/w\\d+/"), "/t/p/original/")
