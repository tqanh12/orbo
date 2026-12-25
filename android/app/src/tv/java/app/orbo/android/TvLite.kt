package app.orbo.android

import androidx.compose.foundation.focusGroup
import androidx.activity.compose.BackHandler
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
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
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.input.key.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
/**
 * "Orbo Lite" TV interface (Cane 18/12, APP_SPEC 16.10): the first TV layout, kept for people who want it simple and light
 * (left icon menu; the big area at the top shows the focused title's backdrop + info; plain posters, no wide cards, no trailers).
 * Fixed vs the old one: moving over the menu never opens a page (OK opens it), Back goes to the menu and never leaves the app.
 */
/** The top-left item of the page shown next to the menu: where OK / ▶ on a menu item lands (Cane 19/12). [tick] counts menu opens. */
private fun liteKey(t: Int): String? = when (t) { 1 -> TvTabMemo.key(null); 2 -> TvTabMemo.key("movie"); 3 -> TvTabMemo.key("series"); else -> null }

object TvPageTop {
    var fr: FocusRequester? = null
    var tick by mutableIntStateOf(0)
}
@Composable
fun Modifier.tvPageTop(): Modifier {
    val r = remember { FocusRequester() }
    DisposableEffect(r) { TvPageTop.fr = r; onDispose { if (TvPageTop.fr === r) TvPageTop.fr = null } }
    return this.focusRequester(r)
}

object LiteFeature {
    var meta by mutableStateOf<Meta?>(null)
    private val full = HashMap<String, Meta>()
    private var job: Job? = null
    fun clearLang() { job?.cancel(); full.clear(); meta = null }
    fun focus(m: Meta) {
        if (meta?.id == m.id) return
        meta = full[m.id] ?: m
        job?.cancel()
        job = App.scope.launch {
            delay(350)
            if (!full.containsKey(m.id) && (m.background == null || m.description.isNullOrEmpty())) {
                val f = withContext(Dispatchers.IO) { MetaPrefetch.get(m.id, App.lang) ?: runCatching { AddonClient.meta(App.addons, m.type, m.imdbID) }.getOrNull() }
                if (f != null) { val merged = m.merged(f); if (full.size > 200) full.clear(); full[m.id] = merged; if (meta?.id == m.id) meta = merged }
            }
        }
    }
}

private data class LiteTab(val icon: ImageVector, val label: () -> String)
private val liteTabs = listOf(LiteTab(Icons.Outlined.Search) { t("search") }, LiteTab(Icons.Outlined.Home) { t("home") }, LiteTab(Icons.Outlined.Movie) { t("films") },
    LiteTab(Icons.Outlined.Tv) { t("series") }, LiteTab(Icons.Outlined.BookmarkBorder) { t("myList") }, LiteTab(Icons.Outlined.Settings) { t("settings") })

/** Lite main screen: left icon menu (labels while it has focus) + the chosen page. */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun TvLiteMain(cine: Boolean = false) {
    var tab by rememberSaveable { mutableIntStateOf(1) }
    var menuFocus by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    val tabFr = remember { List(liteTabs.size) { FocusRequester() } }
    val p = App.current ?: return
    LaunchedEffect(App.currentID) { withContext(Dispatchers.IO) { App.syncCatalogRows() } }
    BackHandler(TvNav.stack.isEmpty() && !menu && !menuFocus) { runCatching { tabFr[tab].requestFocus() } }   // bar already focused: Back goes on to the exit dialog
    CastInbox()
    LaunchedEffect(DeepLink.open) { DeepLink.open?.let { DeepLink.open = null; tvOpenLink(it) } }
    LaunchedEffect(DeepLink.search) { if (DeepLink.search != null) { TvNav.stack.clear(); tab = 0 } }
    val covered = TvNav.stack.isNotEmpty() || Nav.stack.isNotEmpty()
    LaunchedEffect(covered) { if (!covered) { delay(60); TvFocusMemo.restore(force = true) } }
    // same as Orbo's bar: focusing a menu item previews its page, OK enters it (Cane 18/12)
    val fm = androidx.compose.ui.platform.LocalFocusManager.current
    val scope = rememberCoroutineScope()
    var pending by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(pending) { val i = pending ?: return@LaunchedEffect; delay(300); if (i != tab) { TvTabMemo.note(liteKey(tab)); TvBarPreview.active = true; TvFocusMemo.last = null; tab = i } }
    // OK or ▶ on a menu item: that page, always on its top-left item (Cane 19/12), never where it was left
    fun open(i: Int) {
        // the page that is already open: back to where it was left (Cane 23/12); another page always starts on its top-left item
        if (i == tab && TvFocusMemo.last != null && !TvBarPreview.active) { pending = null; scope.launch { delay(100); TvFocusMemo.restore(force = true) }; return }
        // another tab / Settings and back: that page's own place, not the top-left item (Cane 24/12, replaces the 19/12 rule)
        val snap = liteKey(i)?.let { TvTabMemo.m[it] }?.takeIf { it.focus && it.title != null }
        if (i != tab) TvTabMemo.note(liteKey(tab))
        pending = null; TvBarPreview.active = false; TvFocusMemo.last = null; tab = i
        if (snap != null) { scope.launch { delay(160); if (!TvTabMemo.restore(snap.title!!)) { TvPageTop.tick++; delay(100); val r = TvPageTop.fr; if (r == null || runCatching { r.requestFocus() }.isFailure) fm.moveFocus(androidx.compose.ui.focus.FocusDirection.Right) } }; return }
        TvPageTop.tick++
        scope.launch { delay(160); val r = TvPageTop.fr; if (r == null || runCatching { r.requestFocus() }.isFailure) fm.moveFocus(androidx.compose.ui.focus.FocusDirection.Right) }
    }
    Box(Modifier.fillMaxSize().onPreviewKeyEvent { e ->   // the remote's search key opens Search
        if (e.type == KeyEventType.KeyDown && e.nativeKeyEvent.keyCode == android.view.KeyEvent.KEYCODE_SEARCH) { TvNav.stack.clear(); tab = 0; true } else false }) {
        Row(Modifier.fillMaxSize()) {
            Spacer(Modifier.width(76.dp))
            BoxWithConstraints(Modifier.weight(1f).fillMaxHeight()) {
              CompositionLocalProvider(LocalTvPosterW provides if (cine) 128.dp * cineScale(maxHeight) else null) {
                key(App.currentID, tab) {
                    when (tab) {
                        0 -> TvSearch()
                        1 -> if (cine) CineHomePage(null, 76.dp) else LiteHomePage(null)
                        2 -> if (cine) CineHomePage("movie", 76.dp) else LiteHomePage("movie")
                        3 -> if (cine) CineHomePage("series", 76.dp) else LiteHomePage("series")
                        4 -> TvMyList()
                        else -> TvSettings()
                    }
                }
              }
            }
        }
        val w by animateDpAsState(if (menuFocus) 240.dp else 76.dp, tween(180), label = "menu")
        Column(Modifier.fillMaxHeight().width(w).background(Brush.horizontalGradient(listOf(Color.Black.copy(alpha = if (menuFocus) 0.97f else 0.85f), Color.Black.copy(alpha = if (menuFocus) 0.85f else 0f))))
            .focusProperties { enter = { tabFr[tab] } }.focusGroup().onFocusChanged { menuFocus = it.hasFocus; TvBarPreview.menu = it.hasFocus; if (!it.hasFocus) { pending = null; TvBarPreview.active = false } }.padding(vertical = 26.dp, horizontal = 14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(Modifier.fillMaxWidth().tvClick(RoundedCornerShape(10.dp), 1.04f) { menu = true }.padding(4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                TvAvatar(p, 40.dp)
                if (menuFocus) Text(p.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
            Spacer(Modifier.weight(1f))
            liteTabs.forEachIndexed { i, tb ->
                var f by remember { mutableStateOf(false) }
                Row(Modifier.fillMaxWidth().focusRequester(tabFr[i]).onFocusChanged { f = it.isFocused; if (it.isFocused) pending = i }
                    // ▶ on a menu item = OK: opens that page and goes into it (Cane 19/12)
                    .onPreviewKeyEvent { e -> if (e.key == Key.DirectionRight && e.type == KeyEventType.KeyDown) { open(i); true } else false }
                    .tvClick(RoundedCornerShape(10.dp), 1f, ring = false) { open(i) }
                    .background(if (f) Color.White else Color.Transparent).padding(horizontal = 10.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    val c = if (f) Color.Black else if (tab == i) Color.White else Color.White.copy(alpha = 0.55f)
                    Icon(tb.icon, null, tint = c, modifier = Modifier.size(26.dp))
                    if (menuFocus) Text(tb.label(), color = c, fontSize = 18.sp, fontWeight = if (tab == i) FontWeight.Bold else FontWeight.Medium, maxLines = 1)
                }
            }
            Spacer(Modifier.weight(1.4f))
        }
        if (menu) TvAvatarMenu(p) { menu = false; runCatching { tabFr[tab].requestFocus() } }
        TvStackHost()
    }
}

// ---------------- Home

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun LiteHomePage(filter: String?) {
    val p = App.current ?: return
    val rowKeys = remember(App.rev, p.id, filter) { App.arrangedKeys(p, p.homeRows.filter { it.on }.map { it.key }) }
    LaunchedEffect(App.currentID, filter) {
        if (LiteFeature.meta != null && (filter == null || LiteFeature.meta?.type == filter)) return@LaunchedEffect
        val pool = withContext(Dispatchers.IO) { runCatching {
            val kid = if (p.kid) p.kidMaxAge else null
            (SharedTop10.load(filter == "series", kid, p.onlyReleased, App.lang) + if (filter == null) SharedTop10.load(true, kid, p.onlyReleased, App.lang) else emptyList()).take(16)
        }.getOrDefault(emptyList()) }
        App.unhidden(pool).randomOrNull()?.let { LiteFeature.focus(it) }
    }
    val first = remember { FocusRequester() }
    val pageTop = remember { FocusRequester() }
    DisposableEffect(pageTop) { TvPageTop.fr = pageTop; onDispose { if (TvPageTop.fr === pageTop) TvPageTop.fr = null } }
    var firstSet by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        LiteFeatureArea(Modifier.fillMaxWidth().fillMaxHeight(0.52f))
        // the focused row always sits right under the info area: its title first, whole posters, nothing of the row above (Cane 18/12)
        // Cane 18/12 (real TV): the rows flickered up and down while resting on a Top 10 card: the automatic "bring into view" kept
        // fighting the layout. Now the column never scrolls by itself (spec = 0); the row that takes focus is scrolled to the top
        // ONCE, by its index, so its title sits right under the info area, whole posters, nothing of the row above.
        val tk = remember(filter) { TvTabMemo.key(filter) }
        val snap0 = remember { TvTabMemo.m[tk] }
        val list = androidx.compose.foundation.lazy.rememberLazyListState(snap0?.idx ?: 0, snap0?.off ?: 0)
        DisposableEffect(tk) { onDispose { TvTabMemo.save(tk, list) } }
        val scope = rememberCoroutineScope()
        var atRow by remember { mutableIntStateOf(-1) }
        CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides LiteNoScroll) {
            LazyColumn(Modifier.fillMaxWidth().weight(1f), state = list, contentPadding = PaddingValues(bottom = 420.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                itemsIndexed(rowKeys, key = { _, k -> k }) { i, k ->
                    Box(Modifier.onFocusChanged { if (it.hasFocus && atRow != i) { atRow = i; scope.launch { list.animateScrollToItem(i) } } }) {
                        LiteHomeRow(k, filter, if (!firstSet) first else if (i == 0) pageTop else null) { if (!firstSet) { firstSet = true } }
                    }
                }
            }
        }
    }
    LaunchedEffect(firstSet) { if (firstSet && TvFocusMemo.last == null && !TvBarPreview.active) { delay(200); tvAutoFocus(first) } }
}

/** Big area at the top: backdrop + logo/title + info of the focused title (no trailer in Lite). */
@Composable
fun LiteFeatureArea(modifier: Modifier) {
    val m = LiteFeature.meta
    Box(modifier) {
        Crossfade(m?.bgURL, animationSpec = tween(400), label = "bg") { url ->
            Box(Modifier.fillMaxSize()) {
                // the picture itself fades to fully transparent at its left and bottom edges (alpha mask on the image), so there is
                // never a visible edge where it ends, whatever the page colour behind it (Cane 18/12, real TV)
                if (url != null) OImage(url, Modifier.fillMaxHeight().fillMaxWidth(0.78f).align(Alignment.TopEnd)
                    .graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
                    .drawWithContent {
                        drawContent()
                        drawRect(Brush.horizontalGradient(0f to Color.Transparent, 0.12f to Color.Black.copy(alpha = 0.25f), 0.5f to Color.Black), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
                        drawRect(Brush.verticalGradient(0.55f to Color.Black, 1f to Color.Transparent), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
                    }, maxPx = 1600, alignment = Alignment.TopCenter)
            }
        }
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0.18f to Theme.bg, 0.55f to Theme.bg.copy(alpha = 0.35f), 1f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.55f to Color.Transparent, 1f to Theme.bg)))
        if (m != null) Column(Modifier.align(Alignment.BottomStart).padding(start = 40.dp, bottom = 18.dp).widthIn(max = 520.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            LogoView(m, 340.dp, 110.dp, fontSize = 34)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                m.yearText?.let { TvDim(it) }; m.runtime?.let { TvDim(it) }; TvImdb(m)
                m.genres?.takeIf { it.isNotEmpty() }?.let { TvDim(it.take(3).joinToString(" · ")) }
            }
            m.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 15.sp, lineHeight = 20.sp, maxLines = 3, overflow = TextOverflow.Ellipsis) }
        }
    }
}

/** Poster size of the Lite rows: 1 in Lite, smaller in UI 3 so the focused row, the next row's title and a strip of its posters fit (Cane 19/12). */
val LocalLiteScale = staticCompositionLocalOf { 1f }

@Composable
private fun LiteRowHead(s: String) = Text(s, color = Color.White, fontSize = (19 * LocalLiteScale.current.coerceAtLeast(0.85f)).sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 40.dp, bottom = 8.dp, top = 6.dp))

/** One home row, same keys, sources and filters as the phone (APP_SPEC 4.5): continue, Top 10s, add-on catalogs, providers. */
@Composable
fun LiteHomeRow(key: String, filter: String?, firstFr: FocusRequester?, onEmpty: () -> Unit = {}, onFirstReady: () -> Unit) {
    val p = App.current ?: return
    val lang = App.lang; val kid = p.kid
    when {
        key == "continue" -> if (filter == null) LiteContinueRow(firstFr, onEmpty, onFirstReady)
        key == "topMovies" -> if (filter != "series") LiteMetaRow(if (kid) tr("Top 10 phim cho bé", "Top 10 movies for kids") else t("top10MoviesToday"), "top|m|$kid|$lang", true, firstFr, onEmpty, onFirstReady) { SharedTop10.load(false, if (kid) p.kidMaxAge else null, p.onlyReleased, lang) }
        key == "topSeries" -> if (filter != "movie") LiteMetaRow(if (kid) tr("Top 10 series cho bé", "Top 10 series for kids") else t("top10SeriesToday"), "top|s|$kid|$lang", true, firstFr, onEmpty, onFirstReady) { SharedTop10.load(true, if (kid) p.kidMaxAge else null, p.onlyReleased, lang) }
        key == "netflixMovies" -> if (filter != "series" && !kid) LiteMetaRow(t("top10Movies"), "nf|m", true, firstFr, onEmpty, onFirstReady) { liteFiltered(Top10.load(false), p, false) }
        key == "netflixSeries" -> if (filter != "movie" && !kid) LiteMetaRow(t("top10Series"), "nf|s", true, firstFr, onEmpty, onFirstReady) { liteFiltered(Top10.load(true), p, false) }
        key.startsWith("prov:") -> if (Tmdb.key.isNotEmpty() && !kid) key.drop(5).toIntOrNull()?.let { id -> Tmdb.providers.firstOrNull { it.first == id }?.let { pv ->
            LiteMetaRow(t("topOn", pv.second), "prov|$id|$lang", true, firstFr, onEmpty, onFirstReady) { liteFiltered(Tmdb.topOn(id, lang), p, false) } } }
        key.startsWith("cat:") -> App.catalogRows.firstOrNull { it.key == key }?.let { c ->
            val label = ((c.cat.name ?: "") + " " + c.cat.id).lowercase()
            val isTop = listOf("top", "rank", "hạng", "netflix", "trending", "popular", "thịnh hành", "phổ biến").any { it in label }
            if ((filter == null || filter == c.cat.type) && !(kid && isTop))
                LiteMetaRow(App.catalogLabel(c.cat, p.showTypeSuffix), "${p.id}|$key|$lang", false, firstFr, onEmpty, onFirstReady, cached = { App.unhidden(AddonClient.cachedCatalog(c.addon, c.cat)) }) {
                    var all = AddonClient.catalog(c.addon, c.cat)
                    if (all.size in 1..23) all = all + AddonClient.catalog(c.addon, c.cat, skip = all.size).filter { n -> all.none { it.id == n.id } }
                    liteFiltered(all, p, c.addon.isCinesense)
                }
        }
    }
}

private suspend fun liteFiltered(l: List<Meta>, p: Prof, cinesense: Boolean): List<Meta> {
    var r = l
    if (p.kid) r = Kids.filter(r, p.kidMaxAge)
    if (!cinesense && p.onlyReleased) r = Released.filter(r)
    return r
}

private object LiteRowMemo { val m = java.util.concurrent.ConcurrentHashMap<String, List<Meta>>() }
fun liteLangReset() { LiteRowMemo.m.clear(); LiteFeature.clearLang() }

@Composable
fun LiteMetaRow(title: String, memo: String, ranked: Boolean, firstFr: FocusRequester?, onEmpty: () -> Unit, onFirstReady: () -> Unit, cached: (() -> List<Meta>)? = null, load: suspend () -> List<Meta>) {
    var items by remember(memo) { mutableStateOf(LiteRowMemo.m[memo] ?: (if (App.current?.kid == true) null else cached?.invoke()) ?: emptyList()) }
    var loaded by remember(memo) { mutableStateOf(items.isNotEmpty()) }
    LaunchedEffect(memo, App.reloadTick) {
        val r = withContext(Dispatchers.IO) { runCatching { load() }.getOrDefault(emptyList()) }
        val l = App.unhidden(r).let { if (ranked) it.take(10) else it }
        if (l.isNotEmpty() || items.isEmpty()) items = l
        loaded = true; if (items.isNotEmpty()) LiteRowMemo.m[memo] = items
    }
    if (loaded && (items.isEmpty() || (!ranked && items.size < 5))) { LaunchedEffect(Unit) { onEmpty() }; return }
    val sc = LocalLiteScale.current
    val w = 128.dp * sc
    Column {
        LiteRowHead(title)
        if (items.isEmpty()) Row(Modifier.padding(start = 40.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) { repeat(6) { SkeletonCard(w) } }
        else {
            LaunchedEffect(Unit) { onFirstReady() }
            LiteRowList(memo, items.size, if (ranked) 6.dp else 14.dp, firstFr) { i, em ->
                    val m = items[i]
                    if (ranked && sc < 1f) RankedSlot(i + 1, w, tuckK = 0.3f) { LitePoster(m, w, em, expand = true) }   // UI 3: Orbo's hollow number behind the poster, tucked less: the poster grows on focus (Cane 19/12)
                    else if (ranked) Row(verticalAlignment = Alignment.Bottom) {
                        Text("${i + 1}", fontFamily = RankFont, fontSize = (118 * sc).sp, color = Color.White.copy(alpha = 0.9f), modifier = Modifier.offset(y = 18.dp * sc).padding(end = 2.dp))
                        LitePoster(m, w, em, expand = true)
                    } else LitePoster(m, w, em, expand = true)
            }
        }
    }
}

/** Lite poster: plain poster, grows a little with a white ring on focus (never opens wide, no trailer); feeds the top info area. */
@Composable
fun LitePoster(m: Meta, w: Dp, modifier: Modifier = Modifier, @Suppress("UNUSED_PARAMETER") expand: Boolean = false, progress: Double? = null, badge: String? = null, onClick: (() -> Unit)? = null) {
    val fb = if (m.id.startsWith("tt")) "https://images.metahub.space/poster/medium/${m.imdbID}/img" else null
    Box(modifier.memoFocus(m.id).width(w).height(w * 1.5f)
        .tvClick(RoundedCornerShape(8.dp), 1.1f, onFocus = { LiteFeature.focus(m) }) { onClick?.invoke() ?: TvNav.open(m) }.background(Theme.surface)) {
        Text(m.name, color = Theme.text, fontSize = 12.sp, modifier = Modifier.padding(6.dp))
        if (!m.poster.isNullOrEmpty() || fb != null) OImage(m.poster?.takeIf { it.isNotEmpty() }?.hiRes() ?: fb, Modifier.fillMaxSize(), maxPx = 420, fallback = fb)
        if (badge != null) Text(badge, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.align(Alignment.TopStart).padding(6.dp).background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 2.dp))
        if (progress != null) ProgressBar(progress, Modifier.fillMaxWidth().align(Alignment.BottomStart), 4.dp)
    }
}

@Composable
private fun LiteContinueRow(firstFr: FocusRequester?, onEmpty: () -> Unit, onFirstReady: () -> Unit) {
    val p = App.current ?: return
    val items = remember(App.rev) { val seen = mutableSetOf<String>(); val hid = App.hiddenIds(); p.history.filter { !it.completed && it.progress > 0.02 && it.progress < 0.95 && it.imdb !in hid && seen.add(it.imdb) }.take(15) }
    if (items.isEmpty()) { LaunchedEffect(Unit) { onEmpty() }; return }
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { onFirstReady() }
    Column {
        LiteRowHead(t("history"))
        LiteRowList("continue|${p.id}", items.size, 14.dp, firstFr) { i, em ->
                val h = items[i]
                val m = Meta(h.imdb, h.type, h.name, h.poster)
                val ep = if (h.type == "series") h.videoID.split(":").takeIf { it.size >= 3 }?.let { "S${it[1]} E${it[2]}" } else null
                Box {
                    LitePoster(m, 128.dp * LocalLiteScale.current, em, expand = true, progress = h.progress, badge = ep) {
                        if (busy == null) { busy = h.videoID; scope.launch { try { launchContinue(h, m) } finally { busy = null } } } }
                    if (busy == h.videoID) TvSpinner(Modifier.align(Alignment.Center))
                }
        }
    }
}

/** The Lite home column never scrolls on its own: rows are scrolled to by index when they take focus (no back-and-forth). */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
private object LiteNoScroll : androidx.compose.foundation.gestures.BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float = 0f
}

/** Scrolls only as much as needed to keep the item (plus [margin]) on screen; 0 while it is already visible. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
class LiteMinScroll(private val margin: Float, private val cardMargin: Float = margin, private val card: Float = Float.MAX_VALUE) : androidx.compose.foundation.gestures.BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float {
        val m = if (size >= card) cardMargin else margin   // a poster / episode has its text under it: keep that in sight too
        val start = offset - m; val end = offset + size + m
        return when { start < 0f -> start; end > containerSize -> minOf(end - containerSize, start); else -> 0f }
    }
}

/** Scroll position of every Lite / Orbo row by its key, so a row comes back where IT was (switching tabs, coming back from a page). */
object TvRowScroll {
    val m = HashMap<String, Pair<Int, Int>>()
    /** ... and the poster that had the focus there: a row that is built again must not start from the one before it (it went back one poster each time, 25/12). */
    val at = HashMap<String, Int>()
}

/**
 * A Lite row with its own memory (Cane 18/12): coming from another row lands on the first fully visible poster of THIS row (its start
 * when untouched), never the poster in the same column; the row keeps its own scroll position.
 * [rowFr]: a requester of the page for this row (▼ from the hero). It sits on that same poster, never on poster 1: once the row has
 * been moved sideways poster 1 does not exist any more and asking for it did nothing (Cane 25/12: stuck on the hero).
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun LiteRowList(key: String, count: Int, spacing: Dp, rowFr: FocusRequester? = null, item: @Composable (Int, Modifier) -> Unit) {
    val saved = TvRowScroll.m[key]
    val state = androidx.compose.foundation.lazy.rememberLazyListState(saved?.first ?: 0, saved?.second ?: 0)
    DisposableEffect(key) { onDispose { TvRowScroll.m[key] = state.firstVisibleItemIndex to state.firstVisibleItemScrollOffset } }
    val ownFr = remember { FocusRequester() }
    val enterFr = rowFr ?: ownFr
    // where focus lands when it comes back into the row: the poster it left, while that one is still on screen (Cane 20/12: in the
    // Top 10 row of UI 3 the number sticks out left of the poster, so "first card not under the padding" was the NEXT one: ▲▼ moved
    // focus one rank on); otherwise the first card that is at least half on screen
    var last by remember(key) { mutableIntStateOf(TvRowScroll.at[key] ?: -1) }
    val firstVis by remember { derivedStateOf {
        val vis = state.layoutInfo.visibleItemsInfo
        if (vis.isEmpty() && last in 0 until count) last else   // not laid out yet
        vis.firstOrNull { it.index == last && it.offset + it.size / 2 >= 0 }?.index
            ?: vis.firstOrNull { it.offset + it.size / 2 >= 0 }?.index ?: state.firstVisibleItemIndex } }
    // the row moves only when the focused poster would leave the screen (Android TV's default "pivot" scrolled it on every step,
    // which made the row shake next to the growing poster, Cane 18/12)
    val margin = with(androidx.compose.ui.platform.LocalDensity.current) { 40.dp.toPx() }
    // UI 3 (Cane 19/12): Orbo's movement – the focused poster stays at the left and the row slides left under it
    val cine = LocalLiteScale.current < 1f
    val lead = with(androidx.compose.ui.platform.LocalDensity.current) { 40.dp.toPx() }
    val spec = remember(margin, cine) { if (cine) LeadSpec(lead) else LiteMinScroll(margin) }
    CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides spec) {
        LazyRow(state = state, modifier = Modifier.fillMaxWidth().focusProperties { enter = { enterFr } }.focusGroup(),
            contentPadding = PaddingValues(start = 40.dp, end = if (cine) 400.dp else 40.dp, top = 10.dp * LocalLiteScale.current, bottom = 10.dp * LocalLiteScale.current), horizontalArrangement = Arrangement.spacedBy(spacing * LocalLiteScale.current)) {
            items(count) { i -> item(i, (if (i == firstVis) Modifier.focusRequester(enterFr) else Modifier).onFocusChanged { if (it.hasFocus) { last = i; TvRowScroll.at[key] = i } }) }
        }
    }
}

// ---------------- My List
