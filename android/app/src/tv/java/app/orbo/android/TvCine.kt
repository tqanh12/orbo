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
import androidx.compose.ui.focus.onFocusChanged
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
 * "UI 3" TV interface (Cane 19/12, APP_SPEC 16.11): Lite's menu and poster rows, but the top is a full-bleed cinema screen.
 * Resting 1.5 s on a title plays its trailer edge to edge at the top; the rows sink under it by exactly the height the trailer's
 * picture needs (16:9 sinks more, 21:9 less), so a 21:9 trailer is never zoomed or cropped; the summary fades out, the logo goes down.
 * Moving to another title: the trailer stops, the rows come back up at once, the 1.5 s count starts again.
 */
private object CineKeys {
    private val m = java.util.concurrent.ConcurrentHashMap<String, String>()
    private val none = java.util.Collections.newSetFromMap(java.util.concurrent.ConcurrentHashMap<String, Boolean>())
    fun clear() { m.clear(); none.clear() }
    suspend fun get(x: Meta): String? {
        m[x.id]?.let { return it }; if (x.id in none) return null
        val k = runCatching { TmdbDetail.load(x.imdbID, x.isSeries, App.lang, emptyList())?.trailers?.firstOrNull()?.key }.getOrNull()
            ?: if (App.lang == "en") null else runCatching { TmdbDetail.load(x.imdbID, x.isSeries, "en", emptyList())?.trailers?.firstOrNull()?.key }.getOrNull()
        if (k != null) m[x.id] = k else none.add(x.id)
        return k
    }
}
fun cineLangReset() = CineKeys.clear()

/** One timing for every move on this screen (rows, logo, summary, picture/trailer fades), so nothing jumps (Cane 19/12). */
private const val CINE_MS = 700
private fun <T> cineTween() = tween<T>(CINE_MS, easing = FastOutSlowInEasing)

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun CineHomePage(filter: String?, menuW: androidx.compose.ui.unit.Dp) {
    val p = App.current ?: return
    val rowKeys = remember(App.rev, filter) { App.arrangedKeys(p, p.homeRows.filter { it.on }.map { it.key }) }
    LaunchedEffect(App.currentID, filter) {
        if (LiteFeature.meta != null && (filter == null || LiteFeature.meta?.type == filter)) return@LaunchedEffect
        val pool = withContext(Dispatchers.IO) { runCatching {
            val kid = if (p.kid) p.kidMaxAge else null
            (SharedTop10.load(filter == "series", kid, p.onlyReleased, App.lang) + if (filter == null) SharedTop10.load(true, kid, p.onlyReleased, App.lang) else emptyList()).take(16)
        }.getOrDefault(emptyList()) }
        App.unhidden(pool).randomOrNull()?.let { LiteFeature.focus(it) }
    }
    val m = LiteFeature.meta
    val covered = TvNav.stack.isNotEmpty() || Nav.stack.isNotEmpty()
    var key by remember { mutableStateOf<String?>(null) }
    var aspect by remember { mutableFloatStateOf(16f / 9f) }
    var playing by remember { mutableStateOf(false) }
    var hideDesc by remember { mutableStateOf(false) }
    // a new title (or a page opened on top): trailer off, rows up at once; after 1.5 s of rest the trailer starts (hidden until it plays)
    LaunchedEffect(m?.id, covered) {
        key = null; playing = false; hideDesc = false
        if (m == null || covered || !TvFeature.trailersOn || !m.imdbID.startsWith("tt")) return@LaunchedEffect
        val k = async(Dispatchers.IO) { CineKeys.get(m) }
        delay(1500)
        val kk = k.await() ?: return@LaunchedEffect
        aspect = TrailerAspect.of(kk)   // read from the trailer's thumbnails (cached): how far the rows must sink, before it plays
        key = kk
    }
    LaunchedEffect(playing) { if (playing) { delay(3500); hideDesc = true } }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val fullW = maxWidth + menuW; val h = maxHeight
        val upTop = h * 0.52f
        val picH = fullW / aspect   // height of the trailer's real picture, edge to edge
        val sunk = minOf(picH - 24.dp, h - 46.dp).coerceAtLeast(upTop)
        val rowsTop by animateDpAsState(if (playing) sunk else upTop, cineTween(), label = "rows")
        val picA by animateFloatAsState(if (playing) 0f else 1f, cineTween(), label = "pic")

        // ---- full-bleed layer (also under the menu): backdrop, trailer, scrims. No visible edge anywhere (Cane hates image edges).
        Box(Modifier.fillMaxHeight().layout { ms, c ->
            val extra = menuW.roundToPx(); val w = c.maxWidth + extra
            val pl = ms.measure(c.copy(minWidth = w, maxWidth = w)); layout(c.maxWidth, pl.height) { pl.place(-extra, 0) } }) {
            Crossfade(m?.bgURL, animationSpec = tween(500), label = "bg") { url ->
                if (url != null) OImage(url, Modifier.fillMaxWidth().height(fullW * 9f / 16f).graphicsLayer { alpha = picA; compositingStrategy = CompositingStrategy.Offscreen }
                    .drawWithContent {
                        drawContent()
                        // the picture fades to nothing before the rows start: never a hard bottom edge
                        drawRect(Brush.verticalGradient(0f to Color.Black, (upTop / (fullW * 9f / 16f)) * 0.82f to Color.Black, (upTop / (fullW * 9f / 16f)) * 1.12f to Color.Transparent), blendMode = BlendMode.DstIn)
                    }, maxPx = 1920, alignment = Alignment.TopCenter)
            }
            val k = key
            if (k != null) {
                val ta by animateFloatAsState(if (playing) 1f else 0f, cineTween(), label = "tr")
                // the 16:9 video box is placed so the trailer's real picture starts at the top of the screen; a 21:9 trailer's own black
                // bars fall above the screen / onto the black page below, so nothing is zoomed or cut (Cane 19/12)
                val boxH = fullW * 9f / 16f
                val shift = (boxH - picH) / 2
                TrailerView(k, Modifier.fillMaxWidth().height(boxH).offset { IntOffset(0, -shift.roundToPx()) }.graphicsLayer { alpha = ta },
                    zoomBars = false, onPlaying = { playing = true }, onEnded = { playing = false; key = null })
            }
            // text side darker so logo + summary always read; bottom fades into the page under the rows
            Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Color.Black.copy(alpha = 0.85f), 0.42f to Color.Black.copy(alpha = 0.25f), 0.7f to Color.Transparent)))
            Box(Modifier.fillMaxWidth().height(h).offset { IntOffset(0, (rowsTop - 70.dp).roundToPx()) }
                .background(Brush.verticalGradient(0f to Color.Transparent, 0.12f to Color.Black.copy(alpha = 0.75f), 0.25f to Color.Black)))
        }

        // ---- logo + info + summary, sitting just above the rows and moving down with them
        if (m != null) Box(Modifier.fillMaxWidth().height(rowsTop)) {
            Column(Modifier.align(Alignment.BottomStart).padding(start = 40.dp, bottom = 14.dp).widthIn(max = 520.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LogoView(m, 340.dp, 110.dp, fontSize = 34)
                AnimatedVisibility(!hideDesc, enter = fadeIn(cineTween()) + expandVertically(cineTween()), exit = fadeOut(cineTween()) + shrinkVertically(cineTween())) {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            m.yearText?.let { TvDim(it) }; m.runtime?.let { TvDim(it) }; m.imdbRating?.let { IMDbBadge(it) }
                            m.genres?.takeIf { it.isNotEmpty() }?.let { TvDim(it.take(3).joinToString(" · ")) }
                        }
                        m.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 15.sp, lineHeight = 20.sp, maxLines = 3, overflow = TextOverflow.Ellipsis) }
                    }
                }
            }
        }

        // ---- rows (Lite rows: upright posters, own scroll memory, fixed entry points); the column moves as one block, never re-laid out
        val first = remember { FocusRequester() }
        var firstSet by remember { mutableStateOf(false) }
        val list = androidx.compose.foundation.lazy.rememberLazyListState()
        val scope = rememberCoroutineScope()
        var atRow by remember { mutableIntStateOf(-1) }
        CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides CineNoScroll) {
            LazyColumn(Modifier.fillMaxWidth().height(h - upTop).offset { IntOffset(0, rowsTop.roundToPx()) }, state = list,
                contentPadding = PaddingValues(bottom = 420.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                itemsIndexed(rowKeys, key = { _, k -> k }) { i, k ->
                    Box(Modifier.onFocusChanged { if (it.hasFocus && atRow != i) { atRow = i; scope.launch { list.animateScrollToItem(i) } } }) {
                        LiteHomeRow(k, filter, if (!firstSet) first else null) { if (!firstSet) firstSet = true }
                    }
                }
            }
        }
        LaunchedEffect(firstSet) { if (firstSet && TvFocusMemo.last == null && !TvBarPreview.active) { delay(200); runCatching { first.requestFocus() } } }
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
private object CineNoScroll : androidx.compose.foundation.gestures.BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float = 0f
}
