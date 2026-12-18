package app.orbo.android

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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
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

/** What the big area at the top of Home shows: the title that has focus (Netflix TV), else a hero pick. */
object TvFeature {
    var meta by mutableStateOf<Meta?>(null)
    /** YouTube key of the trailer playing behind the info area (after the remote rests ~3 s on a title; setting "tvTrailers"). */
    var trailer by mutableStateOf<String?>(null)
    private val full = HashMap<String, Meta>()
    private val trailers = HashMap<String, String>()
    private var job: Job? = null
    val trailersOn get() = App.prefs.getBoolean("tvTrailers", true)
    fun focus(m: Meta) {
        if (meta?.id == m.id && (trailer != null || job?.isActive == true)) return
        meta = full[m.id] ?: m; trailer = null
        job?.cancel()
        job = App.scope.launch {
            delay(450)   // load the full meta (backdrop, description) once the remote rests on a title
            if (!full.containsKey(m.id) && (m.background == null || m.description.isNullOrEmpty())) {
                val f = withContext(Dispatchers.IO) { MetaPrefetch.get(m.id, App.lang) ?: AddonClient.meta(App.addons, m.type, m.imdbID) }
                if (f != null) { val merged = m.merged(f); if (full.size > 200) full.clear(); full[m.id] = merged; if (meta?.id == m.id) meta = merged }
            }
            if (!trailersOn || !m.imdbID.startsWith("tt")) return@launch
            delay(2500)
            val k = trailers[m.id] ?: withContext(Dispatchers.IO) { runCatching { TmdbDetail.load(m.imdbID, m.isSeries, App.lang, emptyList())?.trailers?.firstOrNull()?.key }.getOrNull() }
                ?: withContext(Dispatchers.IO) { if (App.lang == "en") null else runCatching { TmdbDetail.load(m.imdbID, m.isSeries, "en", emptyList())?.trailers?.firstOrNull()?.key }.getOrNull() }
                ?: return@launch
            trailers[m.id] = k
            if (meta?.id == m.id && Nav.stack.isEmpty()) trailer = k
        }
    }
    fun stop() { job?.cancel(); trailer = null }
}

private data class Tab(val icon: ImageVector, val label: () -> String)
private val tabs = listOf(Tab(Icons.Outlined.Search) { t("search") }, Tab(Icons.Outlined.Home) { t("home") }, Tab(Icons.Outlined.Movie) { t("films") },
    Tab(Icons.Outlined.Tv) { t("series") }, Tab(Icons.Outlined.BookmarkBorder) { t("myList") }, Tab(Icons.Outlined.Settings) { t("settings") })

/** Main screen: Netflix-TV left menu (icons; expands with labels while it has focus) + the chosen page. */
@Composable
fun TvMain() {
    var tab by rememberSaveable { mutableIntStateOf(1) }
    var menuFocus by remember { mutableStateOf(false) }
    val p = App.current ?: return
    LaunchedEffect(App.currentID) { withContext(Dispatchers.IO) { App.syncCatalogRows() } }
    BackHandler(TvNav.stack.isEmpty() && tab != 1) { tab = 1 }
    CastInbox()
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(owner) {   // no trailer sound once the app leaves the screen
        val obs = androidx.lifecycle.LifecycleEventObserver { _, e -> if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) TvFeature.stop() }
        owner.lifecycle.addObserver(obs); onDispose { owner.lifecycle.removeObserver(obs) }
    }
    LaunchedEffect(DeepLink.open) { DeepLink.open?.let { DeepLink.open = null; tvOpenLink(it) } }
    LaunchedEffect(DeepLink.search) { if (DeepLink.search != null) { TvNav.stack.clear(); tab = 0 } }
    LaunchedEffect(tab) { if (tab > 3) TvFeature.stop() }
    Box(Modifier.fillMaxSize().onPreviewKeyEvent { e ->   // the remote's search key opens Search
        if (e.type == KeyEventType.KeyDown && e.nativeKeyEvent.keyCode == android.view.KeyEvent.KEYCODE_SEARCH) { TvNav.stack.clear(); tab = 0; true } else false }) {
        Row(Modifier.fillMaxSize()) {
            Spacer(Modifier.width(76.dp))
            Box(Modifier.weight(1f).fillMaxHeight()) {
                key(App.currentID, tab) {
                    when (tab) {
                        0 -> TvSearch()
                        1 -> TvHomePage(null)
                        2 -> TvHomePage("movie")
                        3 -> TvHomePage("series")
                        4 -> TvMyList()
                        else -> TvSettings()
                    }
                }
            }
        }
        val w by animateDpAsState(if (menuFocus) 240.dp else 76.dp, tween(180), label = "menu")
        Column(Modifier.fillMaxHeight().width(w).background(Brush.horizontalGradient(listOf(Color.Black.copy(alpha = if (menuFocus) 0.97f else 0.85f), Color.Black.copy(alpha = if (menuFocus) 0.85f else 0f))))
            .onFocusChanged { menuFocus = it.hasFocus }.padding(vertical = 26.dp, horizontal = 14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(Modifier.fillMaxWidth().tvClick(RoundedCornerShape(10.dp), 1.04f) { App.currentID = null }.padding(4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                TvAvatar(p, 40.dp)
                if (menuFocus) Text(p.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
            Spacer(Modifier.weight(1f))
            tabs.forEachIndexed { i, tb ->
                var f by remember { mutableStateOf(false) }
                Row(Modifier.fillMaxWidth().onFocusChanged { f = it.isFocused; if (it.isFocused) tab = i }.tvClick(RoundedCornerShape(10.dp), 1f, ring = false) { tab = i }
                    .background(if (f) Color.White else Color.Transparent).padding(horizontal = 10.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    val c = if (f) Color.Black else if (tab == i) Color.White else Color.White.copy(alpha = 0.55f)
                    Icon(tb.icon, null, tint = c, modifier = Modifier.size(26.dp))
                    if (menuFocus) Text(tb.label(), color = c, fontSize = 18.sp, fontWeight = if (tab == i) FontWeight.Bold else FontWeight.Medium, maxLines = 1)
                }
            }
            Spacer(Modifier.weight(1.4f))
        }
        TvStackHost()
        TvOverlayPrompt()   // first launch: ask for "Display over other apps" (APP_SPEC 16.7)
    }
}

// ---------------- Home

@Composable
fun TvHomePage(filter: String?) {
    val p = App.current ?: return
    val rowKeys = remember(App.rev, filter) { App.arrangedKeys(p, p.homeRows.filter { it.on }.map { it.key }) }
    LaunchedEffect(App.currentID, filter) {
        if (TvFeature.meta != null && (filter == null || TvFeature.meta?.type == filter)) return@LaunchedEffect
        val pool = withContext(Dispatchers.IO) { runCatching {
            val kid = if (p.kid) p.kidMaxAge else null
            (SharedTop10.load(filter == "series", kid, p.onlyReleased, App.lang) + if (filter == null) SharedTop10.load(true, kid, p.onlyReleased, App.lang) else emptyList()).take(16)
        }.getOrDefault(emptyList()) }
        App.unhidden(pool).randomOrNull()?.let { TvFeature.focus(it) }
    }
    val first = remember { FocusRequester() }
    var firstSet by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        TvFeatureArea(Modifier.fillMaxWidth().fillMaxHeight(0.52f))
        LazyColumn(Modifier.fillMaxWidth().weight(1f), contentPadding = PaddingValues(bottom = 60.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            itemsIndexed(rowKeys, key = { _, k -> k }) { i, k ->
                TvHomeRow(k, filter, if (!firstSet) first else null) { if (!firstSet) { firstSet = true } }
            }
        }
    }
    LaunchedEffect(firstSet) { if (firstSet) { delay(200); runCatching { first.requestFocus() } } }
}

/** Backdrop + logo/title + info of the focused title; Play and More info act on it. */
@Composable
fun TvFeatureArea(modifier: Modifier) {
    val m = TvFeature.meta
    Box(modifier) {
        Crossfade(m?.bgURL, animationSpec = tween(400), label = "bg") { url ->
            Box(Modifier.fillMaxSize()) {
                if (url != null) OImage(url, Modifier.fillMaxHeight().fillMaxWidth(0.78f).align(Alignment.TopEnd), maxPx = 1600, alignment = Alignment.TopCenter)
            }
        }
        val tk = TvFeature.trailer
        if (tk != null && Nav.stack.isEmpty() && TvNav.stack.isEmpty()) key(tk) {
            var shown by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) { delay(1200); shown = true }   // let YouTube start before covering the still
            val a by androidx.compose.animation.core.animateFloatAsState(if (shown) 1f else 0f, tween(700), label = "trailer")
            TrailerView(tk, Modifier.fillMaxHeight().fillMaxWidth(0.78f).align(Alignment.TopEnd).graphicsLayer { alpha = a })
        }
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0.18f to Theme.bg, 0.55f to Theme.bg.copy(alpha = 0.35f), 1f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.55f to Color.Transparent, 1f to Theme.bg)))
        if (m != null) Column(Modifier.align(Alignment.BottomStart).padding(start = 40.dp, bottom = 18.dp).widthIn(max = 520.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            LogoView(m, 340.dp, 110.dp, fontSize = 34)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                m.yearText?.let { TvDim(it) }; m.runtime?.let { TvDim(it) }; m.imdbRating?.let { IMDbBadge(it) }
                m.genres?.takeIf { it.isNotEmpty() }?.let { TvDim(it.take(3).joinToString(" · ")) }
            }
            m.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 15.sp, lineHeight = 20.sp, maxLines = 3, overflow = TextOverflow.Ellipsis) }
        }
    }
}

@Composable
private fun RowHead(s: String) = Text(s, color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 40.dp, bottom = 8.dp, top = 6.dp))

/** One home row, same keys, sources and filters as the phone (APP_SPEC 4.5): continue, Top 10s, add-on catalogs, providers. */
@Composable
fun TvHomeRow(key: String, filter: String?, firstFr: FocusRequester?, onFirstReady: () -> Unit) {
    val p = App.current ?: return
    val lang = App.lang; val kid = p.kid
    when {
        key == "continue" -> TvContinueRow(firstFr, onFirstReady)
        key == "topMovies" -> if (filter != "series") TvMetaRow(if (kid) tr("Top 10 phim cho bé", "Top 10 movies for kids") else t("top10MoviesToday"), "top|m|$kid|$lang", true, firstFr, onFirstReady) { SharedTop10.load(false, if (kid) p.kidMaxAge else null, p.onlyReleased, lang) }
        key == "topSeries" -> if (filter != "movie") TvMetaRow(if (kid) tr("Top 10 series cho bé", "Top 10 series for kids") else t("top10SeriesToday"), "top|s|$kid|$lang", true, firstFr, onFirstReady) { SharedTop10.load(true, if (kid) p.kidMaxAge else null, p.onlyReleased, lang) }
        key == "netflixMovies" -> if (filter != "series" && !kid) TvMetaRow(t("top10Movies"), "nf|m", true, firstFr, onFirstReady) { filtered(Top10.load(false), p, false) }
        key == "netflixSeries" -> if (filter != "movie" && !kid) TvMetaRow(t("top10Series"), "nf|s", true, firstFr, onFirstReady) { filtered(Top10.load(true), p, false) }
        key.startsWith("prov:") -> if (Tmdb.key.isNotEmpty() && !kid) key.drop(5).toIntOrNull()?.let { id -> Tmdb.providers.firstOrNull { it.first == id }?.let { pv ->
            TvMetaRow(t("topOn", pv.second), "prov|$id|$lang", true, firstFr, onFirstReady) { filtered(Tmdb.topOn(id, lang), p, false) } } }
        key.startsWith("cat:") -> App.catalogRows.firstOrNull { it.key == key }?.let { c ->
            val label = ((c.cat.name ?: "") + " " + c.cat.id).lowercase()
            val isTop = listOf("top", "rank", "hạng", "netflix", "trending", "popular", "thịnh hành", "phổ biến").any { it in label }
            if ((filter == null || filter == c.cat.type) && !(kid && isTop))
                TvMetaRow(App.catalogLabel(c.cat, p.showTypeSuffix), "${p.id}|$key|$lang", false, firstFr, onFirstReady, cached = { App.unhidden(AddonClient.cachedCatalog(c.addon, c.cat)) }) {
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

@Composable
fun TvMetaRow(title: String, memo: String, ranked: Boolean, firstFr: FocusRequester?, onFirstReady: () -> Unit, cached: (() -> List<Meta>)? = null, load: suspend () -> List<Meta>) {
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
    val w = 128.dp
    Column {
        RowHead(title)
        if (items.isEmpty()) Row(Modifier.padding(start = 40.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) { repeat(6) { SkeletonCard(w) } }
        else {
            LaunchedEffect(Unit) { onFirstReady() }
            LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(if (ranked) 6.dp else 14.dp)) {
                itemsIndexed(items, key = { _, m -> m.id }) { i, m ->
                    val fm = if (i == 0 && firstFr != null) Modifier.focusRequester(firstFr) else Modifier
                    if (ranked) Row(verticalAlignment = Alignment.Bottom) {
                        Text("${i + 1}", fontFamily = RankFont, fontSize = 118.sp, color = Color.White.copy(alpha = 0.9f), modifier = Modifier.offset(y = 18.dp).padding(end = 2.dp))
                        TvPoster(m, w, fm, expand = true)
                    } else TvPoster(m, w, fm, expand = true)
                }
            }
        }
    }
}

/**
 * Poster for the remote. In rows ([expand]) the focused poster opens into a landscape card (backdrop, logo, year, rating, genres),
 * like Netflix TV (Cane 18/12); grids keep plain posters.
 */
@Composable
fun TvPoster(m: Meta, w: Dp, modifier: Modifier = Modifier, expand: Boolean = false, progress: Double? = null, badge: String? = null, onClick: (() -> Unit)? = null) {
    val fb = if (m.id.startsWith("tt")) "https://images.metahub.space/poster/medium/${m.imdbID}/img" else null
    var f by remember { mutableStateOf(false) }
    val open = expand && f
    val h = w * 1.5f
    val width by animateDpAsState(if (open) h * 16f / 9f else w, tween(220), label = "card")
    Box(modifier.width(width).height(h).onFocusChanged { f = it.isFocused }
        .tvClick(RoundedCornerShape(8.dp), if (expand) 1.04f else 1.1f, onFocus = { TvFeature.focus(m) }) { onClick?.invoke() ?: TvNav.open(m) }.background(Theme.surface)) {
        Text(m.name, color = Theme.text, fontSize = 12.sp, modifier = Modifier.padding(6.dp))
        if (!m.poster.isNullOrEmpty() || fb != null) OImage(m.poster?.takeIf { it.isNotEmpty() }?.hiRes() ?: fb, Modifier.width(w).fillMaxHeight(), maxPx = 420, fallback = fb)
        if (open) {
            val full = TvFeature.meta?.takeIf { it.id == m.id } ?: m
            full.bgURL?.let { OImage(it, Modifier.fillMaxSize(), maxPx = 900) }
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.35f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.85f))))
            Column(Modifier.align(Alignment.BottomStart).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                LogoView(full, 200.dp, 54.dp, fontSize = 20)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    full.yearText?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 13.sp) }
                    full.runtime?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 13.sp) }
                    full.imdbRating?.let { IMDbBadge(it) }
                }
                full.genres?.takeIf { it.isNotEmpty() }?.let { Text(it.take(3).joinToString(" · "), color = Color.White.copy(alpha = 0.7f), fontSize = 12.sp, maxLines = 1) }
                if (badge != null) Text(badge, color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
        } else if (badge != null) Text(badge, color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, modifier = Modifier.align(Alignment.TopStart).padding(6.dp).background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 2.dp))
        if (progress != null) ProgressBar(progress, Modifier.fillMaxWidth().align(Alignment.BottomStart), 4.dp)
    }
}

@Composable
private fun TvContinueRow(firstFr: FocusRequester?, onFirstReady: () -> Unit) {
    val p = App.current ?: return
    val items = remember(App.rev) { val seen = mutableSetOf<String>(); val hid = App.hiddenIds(); p.history.filter { !it.completed && it.progress > 0.02 && it.progress < 0.95 && it.imdb !in hid && seen.add(it.imdb) }.take(15) }
    if (items.isEmpty()) return
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { onFirstReady() }
    Column {
        RowHead(t("history"))
        LazyRow(contentPadding = PaddingValues(horizontal = 40.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            itemsIndexed(items, key = { _, h -> h.videoID }) { i, h ->
                val m = Meta(h.imdb, h.type, h.name, h.poster)
                val ep = if (h.type == "series") h.videoID.split(":").takeIf { it.size >= 3 }?.let { "S${it[1]} E${it[2]}" } else null
                Box {
                    TvPoster(m, 128.dp, if (i == 0 && firstFr != null) Modifier.focusRequester(firstFr) else Modifier, expand = true, progress = h.progress, badge = ep) {
                        if (busy == null) { busy = h.videoID; scope.launch { try { launchContinue(h, m) } finally { busy = null } } } }
                    if (busy == h.videoID) TvSpinner(Modifier.align(Alignment.Center))
                }
            }
        }
    }
}

// ---------------- My List

@Composable
fun TvMyList() {
    val p = App.current ?: return
    val items = remember(App.rev) { val hid = App.hiddenIds(); p.watchlist.filter { it.id !in hid }.map { it.meta() } }
    Column(Modifier.fillMaxSize().padding(top = 30.dp)) {
        TvTitle(t("myList"), Modifier.padding(start = 40.dp, bottom = 16.dp))
        if (items.isEmpty()) TvDim(tr("Chưa có gì. Mở một phim và chọn \"Danh sách\".", "Nothing yet. Open a title and choose \"My List\"."), Modifier.padding(start = 40.dp))
        val fr = remember { FocusRequester() }
        LazyVerticalGrid(GridCells.Adaptive(128.dp), contentPadding = PaddingValues(horizontal = 40.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            items(items, key = { it.id }) { m -> TvPoster(m, 128.dp, if (m == items.first()) Modifier.focusRequester(fr) else Modifier) }
        }
        LaunchedEffect(items.size) { delay(200); runCatching { fr.requestFocus() } }
    }
}

// ---------------- Search (same routing as the phone, APP_SPEC 7.2)

@Composable
fun TvSearch() {
    val p = App.current ?: return
    var q by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Meta>>(emptyList()) }
    var recommended by remember { mutableStateOf<List<Meta>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    val fr = remember { FocusRequester() }
    LaunchedEffect(DeepLink.search) { DeepLink.search?.let { q = it; DeepLink.search = null } }
    val voice = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult()) { r ->
        r.data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.let { q = it } }
    fun listen() = runCatching { voice.launch(android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, App.lang)) }.onFailure { App.showToast(tr("TV này không có nhận giọng nói", "No voice input on this TV")) }
    LaunchedEffect(Unit) { delay(150); runCatching { fr.requestFocus() }; if (recommended.isEmpty()) recommended = withContext(Dispatchers.IO) { App.unhidden(Tmdb.trending(App.lang).ifEmpty { AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0]) }) } }
    LaunchedEffect(q) {
        val term = q.trim(); if (term.length < 2) { results = emptyList(); searching = false; return@LaunchedEffect }
        delay(450); searching = true
        results = withContext(Dispatchers.IO) { tvSearch(term, p) }
        searching = false
    }
    Column(Modifier.fillMaxSize().padding(top = 30.dp)) {
        Row(Modifier.padding(horizontal = 40.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            TvButton("", Icons.Filled.Mic) { listen() }
            Box(Modifier.width(520.dp)) { TvField(tr("Tìm phim, series…", "Search titles…"), q, { q = it }, Modifier.focusRequester(fr), onDone = { }) }
            if (searching) TvSpinner()
        }
        Spacer(Modifier.height(18.dp))
        val list = if (q.trim().length >= 2) results else recommended
        if (q.trim().length < 2) RowHead(tr("Đang thịnh hành", "Trending"))
        LazyVerticalGrid(GridCells.Adaptive(128.dp), contentPadding = PaddingValues(horizontal = 40.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            items(list, key = { it.id }) { m -> TvPoster(m, 128.dp) }
        }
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
