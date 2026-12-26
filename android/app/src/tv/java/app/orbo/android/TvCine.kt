package app.orbo.android

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.foundation.focusGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*

/**
 * "UI 3" TV interface (Cane 19/12, APP_SPEC 16.11). The screen in four parts: top-left = logo + info + summary, top-right = the
 * focused title's landscape picture, where its trailer also plays; bottom half = the rows, which NEVER move. The trailer box always
 * has the same height (the top half): a 16:9 trailer fills the top-right part, a 21:9 one is wider and reaches into the logo side,
 * so nothing is zoomed or cut. Its edges fade into the black page. The trailer loads hidden as soon as a title is chosen and shows
 * once it plays, never sooner than 1 s after the choice; the summary then fades and the logo moves down.
 */
private object CineKeys {
    private val m = java.util.concurrent.ConcurrentHashMap<String, String>()
    private val none = java.util.Collections.newSetFromMap(java.util.concurrent.ConcurrentHashMap<String, Boolean>())
    fun clear() { m.clear(); none.clear() }
    suspend fun get(x: Meta): String? {
        m[x.id]?.let { return it }; if (x.id in none) return null
        val k = runCatching { trailerKeyOf(TmdbDetail.load(x.imdbID, x.isSeries, App.lang, emptyList()), x.imdbID) }.getOrNull()
            ?: if (App.lang == "en") null else runCatching { trailerKeyOf(TmdbDetail.load(x.imdbID, x.isSeries, "en", emptyList()), x.imdbID) }.getOrNull()
        if (k != null) m[x.id] = k else { kotlinx.coroutines.currentCoroutineContext().ensureActive(); none.add(x.id) }   // a cancelled lookup (focus moved on) is not "no trailer"
        return k
    }
}
/** The hero's featured title per profile + tab: kept apart from the focused poster, so ▲ back to the hero shows it again. */
private object CineHero { val m = mutableStateMapOf<String, Meta>() }
fun cineLangReset() { CineKeys.clear(); CineHero.m.clear() }

/** One timing for every move on this screen (picture/trailer fades, summary, logo), so nothing jumps (Cane 19/12). */
private const val CINE_MS = 700
private fun <T> cineTween() = tween<T>(CINE_MS, easing = FastOutSlowInEasing)
/** Free space beside the hero's pills, for the one that has the focus. */
private val PILL_ROOM = 8.dp
/** Height of a row title (LiteRowHead: ~16 sp text on a 24 sp line + 6/8 dp padding). */
private const val CINE_HEAD = 38f

/** UI 3 poster scale for a page of height [h] (rows start at 54 %): the focused row whole + the next row's title fit. Every UI 3
 *  page (Search, My List) uses the same poster width, 128 dp × this (Cane 19/12: one poster size per interface). */
fun cineScale(h: androidx.compose.ui.unit.Dp): Float = ((h.value * 0.46f - 2f * CINE_HEAD - 2f) / 212f).coerceIn(0.6f, 0.95f)

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun CineHomePage(filter: String?, menuW: androidx.compose.ui.unit.Dp) {
    val p = App.current ?: return
    val rowKeys = remember(App.rev, p.id, filter) { App.arrangedKeys(p, p.homeRows.filter { it.on }.map { it.key }) }
    val heroKey = "${App.currentID}|${filter ?: ""}"
    LaunchedEffect(heroKey) {
        if (CineHero.m[heroKey] != null) return@LaunchedEffect
        val pool = withContext(Dispatchers.IO) { runCatching {
            val kid = if (p.kid) p.kidMaxAge else null
            (SharedTop10.load(filter == "series", kid, p.onlyReleased, App.lang) + if (filter == null) SharedTop10.load(true, kid, p.onlyReleased, App.lang) else emptyList()).take(16)
        }.getOrDefault(emptyList()) }
        App.unhidden(pool).randomOrNull()?.let { x ->
            CineHero.m[heroKey] = x
            // Top 10 entries are short: the full details (summary, genres, runtime, IMDb) like any focused title (Cane 19/12)
            if (x.description.isNullOrEmpty() || x.genres.isNullOrEmpty() || x.background == null) {
                val f = withContext(Dispatchers.IO) { MetaPrefetch.get(x.id, App.lang) ?: runCatching { AddonClient.meta(App.addons, x.type, x.imdbID) }.getOrNull() }
                if (f != null && CineHero.m[heroKey]?.id == x.id) CineHero.m[heroKey] = x.merged(f)
            }
        }
    }
    val hero = CineHero.m[heroKey]
    // the hero (its featured title + Play/More info) shows until the rows take focus, and again after ▲ from the first row; a
    // focused poster shows only its logo + info + summary: OK on it opens its page (Cane 19/12)
    val tk = remember(filter) { TvTabMemo.key(filter) }
    val snap0 = remember { TvTabMemo.m[tk]?.takeIf { it.focus && it.title != null } }   // the tab is being re-entered where a poster had focus: the rows, not the hero (Cane 24/12)
    var heroMode by remember { mutableStateOf(snap0 == null) }
    val tick0 = remember { TvPageTop.tick }
    LaunchedEffect(TvPageTop.tick) { if (TvPageTop.tick != tick0) heroMode = true }   // opened from the menu: the hero again, focus on Play
    val m = if (heroMode) hero else LiteFeature.meta ?: hero
    val covered = TvNav.stack.isNotEmpty() || Nav.stack.isNotEmpty()
    var key by remember { mutableStateOf<String?>(null) }
    var aspect by remember { mutableFloatStateOf(16f / 9f) }
    var started by remember { mutableStateOf(false) }   // the hidden trailer really plays
    var playing by remember { mutableStateOf(false) }   // ... and is shown
    var hideDesc by remember { mutableStateOf(false) }
    var chosenAt by remember { mutableLongStateOf(0L) }
    val playFr = remember { FocusRequester() }
    val rowFr = remember { FocusRequester() }
    // the first row with something in it: rows without titles (Continue watching, a new profile's personal rows) draw nothing, so ▼ has to skip them
    // (kept with the tab: coming back lower on the page, the rows above do not exist yet, but ▲ still has to reach them)
    val filled = remember(p.id, filter) { TvTabMemo.filled.getOrPut(TvTabMemo.key(filter)) { mutableStateListOf() } }
    val firstRow = rowKeys.indexOfFirst { it in filled }
    val heroScope = rememberCoroutineScope()
    var toRows by remember { mutableStateOf<Job?>(null) }
    val saved0 = remember { TvTabMemo.m[tk] }
    val list = androidx.compose.foundation.lazy.rememberLazyListState(saved0?.idx ?: 0, saved0?.off ?: 0)
    // a new title (or a page opened on top): trailer off at once; its trailer starts loading hidden right away
    val onMenu = TvBarPreview.menu || TvBarPreview.active   // standing on the menu only previews the page: no trailer until you enter it (APP_SPEC 16.12b)
    LaunchedEffect(m?.id, covered, onMenu) {
        key = null; started = false; playing = false; hideDesc = false; chosenAt = System.currentTimeMillis()
        if (m == null || covered || onMenu || !TvFeature.trailersOn || !m.imdbID.startsWith("tt")) return@LaunchedEffect
        delay(250)   // focus only passing through: nothing loads
        val kk = withContext(Dispatchers.IO) { CineKeys.get(m) } ?: return@LaunchedEffect
        aspect = TrailerAspect.of(kk)   // read from the trailer's thumbnails (cached): the box's width, before it plays
        key = kk
    }
    LaunchedEffect(started) { if (started) { delay((2000L - (System.currentTimeMillis() - chosenAt)).coerceAtLeast(0L)); playing = true } }
    LaunchedEffect(playing) { if (playing) { delay(3500); hideDesc = true } }

    // coming in from the menu (OK or ▶ on a tab) lands on the hero's Play while the hero shows; from the rows' side the rows
    // keep their own place (Cane 19/12)
    BoxWithConstraints(Modifier.fillMaxSize().focusProperties { enter = { if (heroMode && hero != null) playFr else FocusRequester.Default } }.focusGroup()) {
        val fullW = maxWidth + menuW; val h = maxHeight
        val topH = h * 0.54f   // where the rows start
        // the picture / trailer part reaches down to the first row's posters (Cane 19/12: its bottom edge right above them); the row
        // title sits on its faded bottom
        val picH = topH + 34.dp
        val picW = picH * 16f / 9f                         // top-right part: the landscape picture
        val boxW by animateDpAsState(minOf(picH * aspect, fullW), cineTween(), label = "box")   // the trailer: same height, 21:9 reaches further left (grows smoothly when its bars are found)
        val picA by animateFloatAsState(if (playing) 0f else 1f, cineTween(), label = "pic")
        val trA by animateFloatAsState(if (playing) 1f else 0f, cineTween(), label = "tr")

        // ---- top right: picture, trailer and their fading edges (no edge is ever visible, Cane hates image edges)
        Crossfade(m?.bgURL, animationSpec = tween(500), modifier = Modifier.align(Alignment.TopEnd).width(picW).height(picH), label = "bg") { url ->
            if (url != null) OImage(url, Modifier.fillMaxSize().graphicsLayer { alpha = picA; compositingStrategy = CompositingStrategy.Offscreen }
                .drawWithContent {
                    drawContent()
                    drawRect(Brush.horizontalGradient(0f to Color.Transparent, 0.2f to Color.Black), blendMode = BlendMode.DstIn)
                    drawRect(Brush.verticalGradient(0.78f to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
                }, maxPx = 1280)
        }
        val k = key
        if (k != null) Box(Modifier.align(Alignment.TopEnd).width(boxW).height(picH).graphicsLayer { alpha = trA }) {
            TrailerView(k, Modifier.fillMaxSize(), zoomBars = true, live = playing, onPlaying = { started = true }, onEnded = { started = false; playing = false; key = null }, onAspect = { aspect = it })
            // the video is a native view: its edges are faded by black gradients drawn over it
            Box(Modifier.fillMaxHeight().fillMaxWidth(0.18f).background(Brush.horizontalGradient(0f to Color.Black, 1f to Color.Transparent)))
            Box(Modifier.fillMaxWidth().fillMaxHeight(0.2f).align(Alignment.BottomStart).background(Brush.verticalGradient(0f to Color.Transparent, 1f to Color.Black)))
        }

        // ---- top left: smaller logo + info + summary (the logo goes down when the summary fades)
        if (m != null) Box(Modifier.fillMaxWidth().height(topH)) {
            // never squeezed by the box: with the hero's buttons the block is taller than the top part, so it grows upwards instead
            // (Cane 20/12: the Play / More info pills were cut in half)
            Column(Modifier.align(Alignment.BottomStart).wrapContentHeight(Alignment.Bottom, unbounded = true).padding(start = 40.dp, bottom = 10.dp).widthIn(max = 440.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                // original size; shrinks a little into its corner while the trailer plays (Cane 19/12)
                // Cane 24/12 (as Samsung/LG): it shrinks only when the summary has gone, at the same moment and pace as the slide down
                val ls by animateFloatAsState(if (hideDesc) 0.8f else 1f, tween(TV_SLIDE_MS, easing = TV_SLIDE_EASE), label = "logo")
                LogoView(m, 340.dp, 110.dp, Modifier.graphicsLayer { scaleX = ls; scaleY = ls; transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 1f) }, fontSize = 34)
                AnimatedVisibility(!hideDesc, enter = fadeIn(cineTween()) + expandVertically(tween(TV_SLIDE_MS, easing = TV_SLIDE_EASE)), exit = fadeOut(cineTween()) + shrinkVertically(tween(TV_SLIDE_MS, easing = TV_SLIDE_EASE))) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            m.yearText?.let { TvDim(it) }; m.runtime?.let { TvDim(it) }; TvImdb(m)
                        }
                        // genres on their own single line under year/time/IMDb (never wrapped next to them, Cane 19/12)
                        m.genres?.takeIf { it.isNotEmpty() }?.let { Text(it.take(3).joinToString(" · "), color = Color.White.copy(alpha = 0.6f), fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                        m.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 14.sp, lineHeight = 19.sp, maxLines = 3, overflow = TextOverflow.Ellipsis) }
                    }
                }
                // the hero's buttons (Cane 19/12: the first title had none and ▲ could not get back to it): Play + More info act on the
                // title shown here; ▲ from the first row comes back to Play
                // both grey until focused (Cane 19/12)
                // the pills are never cut (Cane 25/12: Play came in with flat edges, then popped to its full shape): the text above makes room without
                // clipping them, and the room around them (taken back by the offset) holds the focused pill, which is 6 % bigger, while the fade draws them
                AnimatedVisibility(heroMode, Modifier.offset(x = -PILL_ROOM, y = 2.dp),
                    enter = fadeIn(tween(260, delayMillis = 160)) + expandVertically(tween(420, easing = FastOutSlowInEasing), clip = false),
                    exit = fadeOut(tween(160)) + shrinkVertically(cineTween(), clip = false)) {
                    Row(Modifier.padding(horizontal = PILL_ROOM, vertical = 2.dp).focusProperties { enter = { playFr } }.focusGroup().onPreviewKeyEvent { e ->
                        // ▼ from the hero buttons goes to the first poster explicitly (Cane 23/12: the frame went down and vanished)
                        // a request that does not throw is not enough: go on until a poster really holds the focus (Cane 25/12)
                        if (e.key == Key.DirectionDown && e.type == KeyEventType.KeyDown) {
                            if (firstRow >= 0 && toRows?.isActive != true) toRows = heroScope.launch {
                                if (list.layoutInfo.visibleItemsInfo.none { it.index == firstRow }) list.scrollToItem(firstRow)
                                for (n in 0 until 12) { runCatching { rowFr.requestFocus() }; delay(50); if (TvFocusMemo.held && TvFocusMemo.lastKey != null) break }
                            }
                            true
                        } else false
                    }, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        TvPill(t("play"), Icons.Filled.PlayArrow, false, Modifier.focusRequester(playFr).tvPageTop().memoFocus()) { tvPlay(m) }
                        TvPill(tr("Thông tin", "More info"), null, false, Modifier.memoFocus()) { TvNav.open(m) }
                    }
                }
            }
        }

        // ---- bottom half: the rows, fixed in place. Posters as big as fits: the focused row whole + the next row's title, none of
        // its posters (Cane 19/12); they grow downwards only, the rows still start at topH. Row = head + 10·sc + 1.5·128·sc + 10·sc.
        val rowsH = h - topH
        val sc = cineScale(h)
        val viewH = minOf(rowsH, (2f * CINE_HEAD + 2f + 212f * sc).dp)   // clipped right under the next row's title
        var firstSet by remember { mutableStateOf(false) }
        DisposableEffect(tk) { onDispose { TvTabMemo.save(tk, list) } }
        val scope = rememberCoroutineScope()
        var atRow by remember { mutableIntStateOf(-1) }
        LaunchedEffect(TvPageTop.tick) { if (TvPageTop.tick != tick0) { if (list.firstVisibleItemIndex != 0) list.scrollToItem(0); atRow = -1 } }   // opened from the menu: rows from the top
        CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides CineNoScroll, LocalLiteScale provides sc) {
            // coming back to the rows (from the hero buttons or the menu) lands on the poster that was left, not the first one (Cane 19/12):
            // each row does that itself (LiteRowList). No focusRestorer here: it took the focus for the row as a whole, so no poster had the frame (Cane 25/12)
            LazyColumn(Modifier.fillMaxWidth().height(viewH).offset { IntOffset(0, topH.roundToPx()) }, state = list,
                contentPadding = PaddingValues(bottom = 420.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                itemsIndexed(rowKeys, key = { _, k -> k }) { i, k ->
                    Box(Modifier.onFocusChanged { if (it.hasFocus) { heroMode = false; if (atRow != i) { atRow = i; scope.launch { list.animateScrollToItem(i) } } } }
                        .then(if (i == firstRow) Modifier.onPreviewKeyEvent { e ->
                            // ▲ from the first row: back to the hero (its buttons come back first, then take focus)
                            if (e.key == Key.DirectionUp && e.type == KeyEventType.KeyDown) {
                                heroMode = true; scope.launch { withFrameNanos { }; withFrameNanos { }; runCatching { playFr.requestFocus() } }; true
                            } else false
                        } else Modifier)) {
                        LiteHomeRow(k, filter, if (i == firstRow) rowFr else null, onEmpty = { filled -= k }) { if (k !in filled) filled += k; if (!firstSet) firstSet = true }
                    }
                }
            }
        }
        // the screen opens on the hero's Play button (its featured title), like a hero; ▼ goes to the rows
        LaunchedEffect(firstSet, hero != null) { if (firstSet && hero != null && TvFocusMemo.last == null && !TvBarPreview.active) { delay(200); tvAutoFocus(playFr) } }
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
private object CineNoScroll : androidx.compose.foundation.gestures.BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float = 0f
}
