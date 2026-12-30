package app.orbo.android

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.drawText
import androidx.compose.ui.graphics.StrokeJoin
import org.json.JSONObject
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.blur
import androidx.compose.ui.zIndex
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import dev.chrisbanes.haze.*

@Composable
fun IMDbBadge(rating: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("IMDb", color = Color.Black, fontSize = 10.sp, fontWeight = FontWeight.Black, modifier = Modifier.clip(RoundedCornerShape(3.dp)).background(Theme.imdb).padding(horizontal = 4.dp, vertical = 1.5.dp))
        Text(rating, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    }
}

/** One Glass hero page: textless portrait art on a phone, backdrop on a tablet; the lower part blurs into black (web .ghero). */
@Composable
fun HeroArt(meta: Meta?, wide: Boolean, modifier: Modifier = Modifier) {
    Box(modifier.background(Color(0xFF202024))) {
        if (meta == null) return@Box
        if (wide) {
            FocusImage(meta.bgURL, Modifier.fillMaxSize(), 0.38f)
            Box(Modifier.fillMaxSize().fadeInDown(0.54f)) { FocusImage(meta.bgURL, Modifier.fillMaxSize().blur(22.dp), 0.38f, 600) }
        } else {
            var art by remember(meta.id) { mutableStateOf(TmdbDetail.portraitMemo(meta.imdbID)) }
            var tried by remember(meta.id) { mutableStateOf(art != null) }
            LaunchedEffect(meta.id) { if (!tried) { art = withContext(Dispatchers.IO) { TmdbDetail.portraitArt(meta.imdbID, meta.isSeries) }; tried = true } }
            val u = art ?: meta.poster?.hiRes()
            if (tried && u != null) {
                OImage(u, Modifier.fillMaxSize(), 1200, alignment = Alignment.TopCenter)
                Box(Modifier.fillMaxSize().fadeInDown(0.54f)) { OImage(u, Modifier.fillMaxSize().blur(22.dp), 500, alignment = Alignment.TopCenter, fade = 0) }
            }
        }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color.Black.copy(alpha = 0.42f), 0.2f to Color.Transparent, 0.46f to Color.Transparent, 0.7f to Color.Black.copy(alpha = 0.45f), 0.94f to Color.Black.copy(alpha = 0.92f), 1f to Color.Black)))
    }
}

/** Logo, meta line, two lines of text and the Play + (+) buttons: centred on a phone, bottom left on a tablet. */
@Composable
fun HeroInfo(meta: Meta, wide: Boolean, modifier: Modifier = Modifier) {
    val al = if (wide) Alignment.Start else Alignment.CenterHorizontally
    Column(modifier.padding(horizontal = 22.dp), horizontalAlignment = al, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        LogoView(meta, maxWidth = if (wide) 320.dp else 300.dp, maxHeight = 118.dp, alignment = if (wide) Alignment.BottomStart else Alignment.BottomCenter)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            val kind = tr(if (meta.isSeries) "Phim bộ" else "Phim", if (meta.isSeries) "TV Show" else "Movie")
            Text(listOf(kind) .plus((meta.genres ?: emptyList()).take(2)).joinToString(" · "), color = Color.White.copy(alpha = 0.92f), fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
            App.rev; if (App.prefs.getBoolean("rate_imdb", true)) meta.imdbRating?.let { IMDbBadge(it) }
        }
        meta.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.8f), fontSize = 15.sp, lineHeight = 20.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = if (wide) androidx.compose.ui.text.style.TextAlign.Start else androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.widthIn(max = 560.dp)) }
        Row(Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            PlayPill(t("play")) { Nav.open(meta) }
            val inList = App.inWatchlist(meta)
            GlassCircle(50.dp, onClick = { App.toggleWatchlist(meta) }) { Icon(if (inList) Icons.Filled.Check else Icons.Filled.Add, null, tint = Color.White, modifier = Modifier.size(24.dp)) }
        }
    }
}

@Composable
fun HeroView(meta: Meta?, height: Dp) {
    val wide = LocalConfiguration.current.screenWidthDp > 700
    Box(Modifier.fillMaxWidth().height(height)) {
        if (meta == null) {   // loading: grey page with a sweeping light band, not black
            Box(Modifier.fillMaxSize().shimmer(Color(0xFF202024)))
            Column(Modifier.align(Alignment.BottomCenter).padding(bottom = 60.dp).padding(horizontal = 22.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(180.dp, 44.dp).clip(RoundedCornerShape(8.dp)).shimmer()); Box(Modifier.size(140.dp, 14.dp).clip(RoundedCornerShape(7.dp)).shimmer())
                Box(Modifier.size(210.dp, 50.dp).clip(CircleShape).shimmer())
            }
            return@Box
        }
        HeroArt(meta, wide, Modifier.fillMaxSize().tap { Nav.open(meta) })
        HeroInfo(meta, wide, Modifier.align(if (wide) Alignment.BottomStart else Alignment.BottomCenter).padding(bottom = 46.dp))
    }
}

class PullState {
    var pull by mutableFloatStateOf(0f); var refreshing by mutableStateOf(false)
    var y by mutableFloatStateOf(0f); var showPills by mutableStateOf(true)
}

@Composable
fun HomeScreen() {
    val cfg = LocalConfiguration.current; val dens = LocalDensity.current
    val landscape = cfg.screenWidthDp > cfg.screenHeightDp
    val heroH = (cfg.screenHeightDp * (if (landscape) 0.8f else 0.78f)).dp
    val list = rememberLazyListState(); val scope = rememberCoroutineScope()
    var filter by remember { mutableStateOf<String?>(null) }
    var heroes by remember { mutableStateOf<List<Meta>>(emptyList()) }
    val ps = remember { PullState() }; val topHaze = remember { HazeState() }
    var showDownloads by remember { mutableStateOf(false) }; var showNotifs by remember { mutableStateOf(false) }
    LaunchedEffect(AppLinks.openDownloads) { if (AppLinks.openDownloads) { AppLinks.openDownloads = false; showDownloads = true } }   // app shortcut / download notification
    val p = App.current ?: return

    suspend fun loadHero(replace: Boolean = true) {
        val cur = App.current ?: return
        val cats = App.catalogRows
        val keys = cur.heroKeys.ifEmpty { listOf("topMovies", "topSeries") }
        val kidAge = if (cur.kid) cur.kidMaxAge else null
        var pool = keys.pmap { k ->
            when (k) {
                "topMovies" -> SharedTop10.load(false, kidAge, cur.onlyReleased, App.lang).take(10)
                "topSeries" -> SharedTop10.load(true, kidAge, cur.onlyReleased, App.lang).take(10)
                "netflixMovies" -> if (cur.kid) emptyList() else Top10.load(false).take(10)
                "netflixSeries" -> if (cur.kid) emptyList() else Top10.load(true).take(10)
                else -> cats.firstOrNull { it.key == k }?.let { AddonClient.catalog(it.addon, it.cat).take(10) } ?: emptyList()
            }
        }.flatten()
        if (pool.isEmpty()) { val on = cur.homeRows.filter { it.on }.map { it.key }.toSet(); pool = cats.filter { it.key in on }.take(2).pmap { AddonClient.catalog(it.addon, it.cat).take(10) }.flatten() }
        if (pool.isEmpty()) pool = Tmdb.trending(App.lang).take(10)
        if (pool.isEmpty()) pool = AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0]).take(10)
        if (cur.kid) pool = Kids.filter(pool, cur.kidMaxAge)
        if (cur.onlyReleased) pool = Released.filter(pool)
        pool = App.unhidden(pool)
        val picks = pool.shuffled().distinctBy { it.id }.take(8)
        val addons = App.addons
        // the first slide alone goes on screen at once (Cane 22/12), the other seven load after it
        suspend fun full1(m: Meta) = AddonClient.meta(addons, m.type, m.id)?.let { m.merged(it) } ?: m
        val head = picks.firstOrNull()?.let { full1(it) }
        if (head != null && heroes.isEmpty()) heroes = listOf(head)
        val full = listOfNotNull(head) + picks.drop(1).pmap { full1(it) }
        Snap.save("hero3-${cur.id}-${App.lang}-${cur.onlyReleased}-${cur.heroKeys.joinToString(",").hashCode()}", full)
        if (replace || heroes.isEmpty()) heroes = full
    }

    LaunchedEffect(App.currentID) {
        if (heroes.isEmpty() && !p.kid) Snap.load("hero3-${p.id}-${App.lang}-${p.onlyReleased}-${p.heroKeys.joinToString(",").hashCode()}").takeIf { it.isNotEmpty() }?.let { heroes = it }
        withContext(Dispatchers.IO) { App.syncCatalogRows(); loadHero(heroes.isEmpty()) }
        delay(4000)
        withContext(Dispatchers.IO) { MetaPrefetch.run(heroes) }
    }
    val lang = App.lang
    LaunchedEffect(App.reloadTick) { if (App.reloadTick > 0) withContext(Dispatchers.IO) { loadHero(true) } }

    // scroll tracking: y, header pills (hide on scroll down, show on scroll up)
    var last by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(list) {
        snapshotFlow { if (list.firstVisibleItemIndex <= 1) list.firstVisibleItemScrollOffset.toFloat() + (if (list.firstVisibleItemIndex == 1) 0f else 0f) else 100000f }.collect { y ->
            ps.y = y
            if (y <= 10) ps.showPills = true else { val d = y - last; if (d > 6) ps.showPills = false else if (d < -6) ps.showPills = true }
            last = y
        }
    }
    // hero first (Cane 22/12): the rows below only start loading once the first hero slide is on screen (or after 2.5 s at the latest)
    var rowsGo by remember { mutableStateOf(false) }
    LaunchedEffect(heroes.isNotEmpty()) { if (heroes.isNotEmpty()) rowsGo = true else { delay(2500); rowsGo = true } }
    val rowKeys = remember(App.rev, p.id, filter) { App.arrangedKeys(p, p.homeRows.filter { it.on }.map { it.key }) }

    Box(Modifier.fillMaxSize().background(Theme.bg)) {
        LazyColumn(Modifier.fillMaxSize().haze(topHaze), list, contentPadding = PaddingValues(bottom = 110.dp)) {
            item { HeroPager(heroes, heroH) }
            item { Spacer(Modifier.height(8.dp)) }
            if (rowsGo) items(rowKeys, key = { it }) { k -> HomeRow(k, filter) }
        }
        HomeTopBar(topHaze, ps, filter, { filter = if (filter == it) null else it }, { showDownloads = true }, { showNotifs = true })
    }
    if (showDownloads) Sheet({ showDownloads = false }, full = false) { DownloadsContent() }
    if (showNotifs) Sheet({ showNotifs = false }, full = false) { NotificationsContent() }
}

@Composable
private fun HeroPager(heroes: List<Meta>, height: Dp) {
    if (heroes.isEmpty()) { HeroView(null, height); return }
    val wide = LocalConfiguration.current.screenWidthDp > 700
    val n = heroes.size; val dens = LocalDensity.current
    val pager = rememberPagerState(initialPage = if (n > 1) 5000 - 5000 % n else 0) { if (n > 1) 10000 else 1 }
    val prog = remember { Animatable(0f) }
    // the running fill of the current dot is the timer: it fills in 8 s, then the next page comes
    LaunchedEffect(n, pager.settledPage) {
        if (n <= 1) return@LaunchedEffect
        prog.snapTo(0f); prog.animateTo(1f, tween(8000, easing = LinearEasing))
        while (MenuState.open > 0) delay(500)
        pager.animateScrollToPage(pager.currentPage + 1, animationSpec = tween(450))
    }
    val nudge = with(dens) { 46.dp.toPx() }
    Box(Modifier.fillMaxWidth().height(height)) {
        // pictures are stacked: the next one waits under the current one, a little to the side; the current one slides away and fades
        HorizontalPager(pager, Modifier.fillMaxSize(), pageSpacing = 0.dp, beyondViewportPageCount = 1) { i ->
            val o = (pager.currentPage - i) + pager.currentPageOffsetFraction
            HeroArt(heroes[i % n], wide, Modifier.fillMaxSize().zIndex(1f - kotlin.math.abs(o)).graphicsLayer {
                if (o > 0f) { alpha = (1f - o).coerceIn(0f, 1f) } else if (o < 0f) { translationX = o * size.width - o * nudge }
            }.tap { Nav.open(heroes[i % n]) })
        }
        // logo, text and buttons stay in place: they fade out while swiping and the next ones fade in
        val f = pager.currentPageOffsetFraction
        val idx = if (kotlin.math.abs(f) < 0.5f) pager.currentPage else pager.currentPage + (if (f > 0) 1 else -1)
        val a = (kotlin.math.abs(kotlin.math.abs(f) * 2f - 1f)).coerceIn(0f, 1f)
        if (n > 1) key(idx) { HeroInfo(heroes[((idx % n) + n) % n], wide, Modifier.align(if (wide) Alignment.BottomStart else Alignment.BottomCenter).padding(bottom = 46.dp).graphicsLayer { alpha = a }) }
        else HeroInfo(heroes[0], wide, Modifier.align(if (wide) Alignment.BottomStart else Alignment.BottomCenter).padding(bottom = 46.dp))
        if (n > 1) PageDots(n, pager.currentPage % n, { prog.value }, Modifier.align(Alignment.BottomCenter).padding(bottom = 16.dp))
    }
}

@Composable
private fun HomeTopBar(haze: HazeState, ps: PullState, filter: String?, onFilter: (String) -> Unit, onDownloads: () -> Unit, onNotifs: () -> Unit) {
    val a = (ps.y / 120f).coerceIn(0f, 1f)
    val updateBuild = App.prefs.getInt("updateBuild", 0)
    val wide = LocalConfiguration.current.screenWidthDp > 700
    // transparent over the hero, turning into frosted glass as content scrolls under it: iOS = .regularMaterial + black 35 %
    // (it used to be a flat grey #2A2A2E with no blur, much lighter than the iOS glass; Cane 19/12)
    Box(Modifier.fillMaxWidth()) {
    if (a > 0f) Box(Modifier.matchParentSize().graphicsLayer { alpha = a }
        .hazeChild(haze, style = HazeStyle(backgroundColor = Theme.bg, tint = HazeTint(Color(0xFF26262B).copy(alpha = 0.62f)), blurRadius = 30.dp, noiseFactor = 0f))
        .drawBehind { drawRect(Color.Black.copy(alpha = 0.35f)) })
    Column(Modifier.fillMaxWidth().statusBarsPadding().padding(top = 6.dp, bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("ORBO", color = Theme.text, fontSize = if (wide) 32.sp else 22.sp, fontFamily = OrboThin, fontWeight = FontWeight.Thin, letterSpacing = if (wide) 6.sp else 4.sp, modifier = Modifier.weight(1f))
            Icon(Icons.Outlined.FileDownload, null, tint = Color.White, modifier = Modifier.size(24.dp).tap { Haptic.tap(); onDownloads() })
            Icon(if (updateBuild > 0) Icons.Filled.NotificationsActive else Icons.Outlined.Notifications, null, tint = if (updateBuild > 0) Color(0xFFFFC857) else Color.White, modifier = Modifier.size(24.dp).tap { Haptic.tap(); onNotifs() })
        }
    }
    }
}

// ---------------- rows
@Composable
fun HomeRow(key: String, filter: String?) {
    val p = App.current ?: return; val lang = App.lang; val hasKey = Tmdb.key.isNotEmpty(); val isKid = p.kid
    when {
        key == "continue" -> ContinueRow()
        key == "topMovies" -> if (filter != "series") {
            if (isKid) Top10Row(tr("Top 10 phim cho bé", "Top 10 movies for kids"), "kid-m", true) { SharedTop10.load(false, p.kidMaxAge, p.onlyReleased, lang) }
            else Top10Row(t("top10MoviesToday"), "m", true) { SharedTop10.load(false, null, p.onlyReleased, lang) }
        }
        key == "topSeries" -> if (filter != "movie") {
            if (isKid) Top10Row(tr("Top 10 series cho bé", "Top 10 series for kids"), "kid-s", true) { SharedTop10.load(true, p.kidMaxAge, p.onlyReleased, lang) }
            else Top10Row(t("top10SeriesToday"), "s", true) { SharedTop10.load(true, null, p.onlyReleased, lang) }
        }
        key == "netflixMovies" -> if (filter != "series" && !isKid) Top10Row(t("top10Movies"), "nm") { Top10.load(false) }
        key == "netflixSeries" -> if (filter != "movie" && !isKid) Top10Row(t("top10Series"), "ns") { Top10.load(true) }
        key.startsWith("cat:") -> App.catalogRows.firstOrNull { it.key == key }?.let { c ->
            val label = ((c.cat.name ?: "") + " " + c.cat.id).lowercase()
            val isTop = listOf("top", "rank", "hạng", "netflix", "trending", "popular", "thịnh hành", "phổ biến").any { it in label }
            if ((filter == null || filter == c.cat.type) && !(isKid && isTop)) CatalogRow(c.addon, c.cat)
        }
        key.startsWith("prov:") -> if (hasKey && !isKid) key.drop(5).toIntOrNull()?.let { id -> Tmdb.providers.firstOrNull { it.first == id }?.let { pv -> Top10Row(t("topOn", pv.second), "prov$id") { Tmdb.topOn(id, lang) } } }
    }
}

@Composable
fun RowTitle(s: String) = Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) { Text(s, color = Theme.text, fontSize = 21.sp, fontWeight = FontWeight.Bold); Text(" ›", color = Color.White.copy(alpha = 0.5f), fontSize = 21.sp, fontWeight = FontWeight.SemiBold) }

@Composable
fun CatalogRow(addon: Addon, cat: CatalogDef) {
    val memoKey = "${App.currentID}|${addon.id}|${cat.type}|${cat.id}|${App.lang}"
    var items by remember(memoKey) { mutableStateOf<List<Meta>>(RowMemo.get(memoKey) ?: if (App.current?.kid == true) emptyList() else App.unhidden(AddonClient.cachedCatalog(addon, cat))) }
    var loaded by remember(memoKey) { mutableStateOf(items.isNotEmpty() || RowMemo.isDone(memoKey) || RowMemo.knownCount(memoKey) >= 0) }
    LaunchedEffect(items) { if (items.isNotEmpty()) RowMemo.put(memoKey, items) }
    var rawCount by remember { mutableIntStateOf(0) }; var pages by remember { mutableIntStateOf(1) }; var exhausted by remember { mutableStateOf(false) }
    val p = App.current ?: return
    var loadingMore by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    suspend fun loadMore() {
        if (loadingMore || exhausted || pages >= 5 || rawCount < 5) return
        loadingMore = true
        try {
            var more = withContext(Dispatchers.IO) { AddonClient.catalog(addon, cat, skip = rawCount) }
            val known = items.map { it.id }.toSet(); more = more.filter { it.id !in known }
            if (more.isEmpty()) { exhausted = true; return }
            rawCount += more.size; pages += 1
            if (p.kid) more = Kids.filter(more, p.kidMaxAge)
            if (!addon.isCinesense && p.onlyReleased) more = Released.filter(more)
            items = items + App.unhidden(more)
        } finally { loadingMore = false }
    }
    LaunchedEffect(addon.id, cat.id, cat.type, p.onlyReleased, p.id, App.reloadTick, App.lang) {
        if (items.isEmpty() && !p.kid) { val old = AddonClient.cachedCatalog(addon, cat); if (old.isNotEmpty()) { items = App.unhidden(old); loaded = true } }
        var all = withContext(Dispatchers.IO) { AddonClient.catalog(addon, cat) }
        if (all.isEmpty()) { delay(1500); all = withContext(Dispatchers.IO) { AddonClient.catalog(addon, cat) } }
        rawCount = all.size; pages = 1; exhausted = false
        if (p.kid) all = Kids.filter(all, p.kidMaxAge)
        if (!addon.isCinesense && p.onlyReleased) all = Released.filter(all)
        all = App.unhidden(all)
        if (items.map { it.id } != all.map { it.id }) items = all
        loaded = true; RowMemo.done(memoKey); RowMemo.saveCount(memoKey, items.size)
        var g = 0
        while (items.size < 24 && !exhausted && pages < 5 && g < 5) { val b = items.size; loadMore(); g++; if (items.size == b && exhausted) break }
    }
    if (items.size >= 5 || !loaded || (items.isEmpty() && RowMemo.knownCount(memoKey) >= 5)) Column(Modifier.padding(bottom = 22.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RowTitle(App.catalogLabel(cat, p.showTypeSuffix))
        if (items.isEmpty()) Row(Modifier.padding(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) { repeat(3) { SkeletonCard() } }
        val st = rememberLazyListState()
        LazyRow(state = st, contentPadding = PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            items(items, key = { it.id }) { m -> PosterCard(m) { Nav.open(it) }; if (m.id == items.lastOrNull()?.id) LaunchedEffect(m.id) { loadMore() } }
        }
    }
}

object RowMemo { private val m = java.util.concurrent.ConcurrentHashMap<String, List<Meta>>(); fun get(k: String) = m[k]; fun put(k: String, v: List<Meta>) { m[k] = v }
    private val d = java.util.concurrent.ConcurrentHashMap.newKeySet<String>(); fun done(k: String) { d.add(k) }; fun isDone(k: String) = k in d
    private val cp get() = Net.ctx.getSharedPreferences("orbo-rowcounts", 0)
    fun knownCount(k: String): Int = cp.getInt(k, -1)
    fun saveCount(k: String, n: Int) { cp.edit().putInt(k, n).apply() } }

// ---------------- Top 10
@Composable
fun Top10Row(title: String, id: String, shared: Boolean = false, load: suspend () -> List<Meta>) {
    val memoKey = "top|${App.currentID}|$id|${App.lang}"
    var items by remember(memoKey) { mutableStateOf<List<Meta>>(RowMemo.get(memoKey) ?: if (App.current?.kid == true) emptyList() else Snap.load("top4-${App.currentID}-${App.lang}-$title")) }; var loaded by remember(memoKey) { mutableStateOf(items.isNotEmpty()) }
    LaunchedEffect(items) { if (items.isNotEmpty()) RowMemo.put(memoKey, items) }
    val p = App.current ?: return
    val w = (100 * App.posterScale).dp
    LaunchedEffect(id, p.onlyReleased, App.reloadTick, App.lang, p.id) {
        val snapKey = "top4-${p.id}-${App.lang}-$title"
        if (items.isEmpty() && !p.kid) Snap.load(snapKey).takeIf { it.isNotEmpty() }?.let { items = it; loaded = true }
        var r = withContext(Dispatchers.IO) { load() }
        if (!shared) { if (p.kid) r = Kids.filter(r, p.kidMaxAge); if (p.onlyReleased) r = Released.filter(r) }
        items = App.unhidden(r).take(10); loaded = true
        if (shared) WidgetFeed.top(id.endsWith("s"), items)   // Home-screen widget (APP_SPEC 17.1)
        if (!p.kid) Snap.save(snapKey, items)
    }
    if (items.isNotEmpty() || !loaded) Column(Modifier.padding(bottom = 22.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RowTitle(title)
        if (items.isEmpty()) Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) { repeat(3) { SkeletonCard(w) } }
        App.rev; val showTitles = App.prefs.getBoolean("showTitles", false)
        LazyRow(contentPadding = PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(w * 0.1f), verticalAlignment = Alignment.Bottom) {
            itemsIndexed(items, key = { _, m -> m.id }) { i, m ->
                val size = w.value * 1.45f
                Row(verticalAlignment = Alignment.Top) {
                    RankNumber(i + 1, size, w * 1.5f, w * (if (i >= 9) 0.52f else 0.27f), showTitles)
                    PosterCard(m, w) { Nav.open(it) }
                }
            }
        }
    }
}

/** Rank numeral: glyph baseline sits exactly on the poster's bottom edge (font metrics never shift it), tucked `overlap` under the poster. */
@Composable
fun RankNumber(n: Int, size: Float, height: androidx.compose.ui.unit.Dp, overlap: androidx.compose.ui.unit.Dp, showTitles: Boolean = false) {
    val dens = LocalDensity.current
    val sizePx = with(dens) { size.sp.toPx() }
    val ls = if (n >= 10) -0.09f else 0f
    val strokeP = remember(n, size) { android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { typeface = android.graphics.Typeface.create(android.graphics.Typeface.SANS_SERIF, android.graphics.Typeface.BOLD); textSize = sizePx; letterSpacing = ls; style = android.graphics.Paint.Style.STROKE; strokeWidth = with(dens) { 5.dp.toPx() }; strokeJoin = android.graphics.Paint.Join.ROUND; color = android.graphics.Color.WHITE } }
    val fillP = remember(n, size) { android.graphics.Paint(strokeP).apply { style = android.graphics.Paint.Style.FILL; strokeWidth = 0f; color = Theme.bg.toArgb() } }
    val textW = strokeP.measureText("$n")
    val wDp = with(dens) { (textW - overlap.toPx()).coerceAtLeast(0f).toDp() }
    androidx.compose.foundation.Canvas(Modifier.size(wDp, height).layout { m, c -> val p = m.measure(c); layout(p.width, p.height) { p.place(0, 0) } }) {
        // measured on iOS: the outline's outer bottom edge sits 0.092 x poster width above the poster bottom (not flush)
        val y = this.size.height - this.size.height * 0.0613f - 2.5.dp.toPx()
        drawContext.canvas.nativeCanvas.apply { drawText("$n", 0f, y, strokeP); drawText("$n", 0f, y, fillP) }
    }
}

object Top10 {
    private val urls = listOf("https://www.netflix.com/tudum/top10/data/all-weeks-global.tsv", "https://top10.netflix.com/data/all-weeks-global.tsv")
    private fun clean(t: String): String = t.split(" // ").first().replace(Regex(":\\s*(Season|Limited Series|Part|Volume|Chapter)\\b.*$", RegexOption.IGNORE_CASE), "").trim()
    private suspend fun raw(): List<Triple<String, Boolean, Double>> {
        var text: String? = null
        for (u in urls) { text = Net.get(u, timeout = 40); if (text != null) break }
        val t = text ?: return emptyList()
        val lines = t.split("\n").filter { it.isNotEmpty() }.map { it.split("\t") }
        if (lines.isEmpty()) return emptyList()
        val head = lines.first().map { it.trim() }
        val iw = head.indexOf("week"); val it = head.indexOf("show_title"); val ic = head.indexOf("category")
        if (iw < 0 || it < 0 || ic < 0) return emptyList()
        val iv = head.indexOf("weekly_views"); val ih = head.indexOf("weekly_hours_viewed"); val ir = head.indexOf("weekly_rank")
        val rows = lines.drop(1).filter { it.size >= head.size - 1 }
        val latest = rows.maxOfOrNull { it[iw] } ?: ""
        return rows.filter { it[iw] == latest }.map { r ->
            val views = if (iv >= 0) r.getOrNull(iv)?.toDoubleOrNull() ?: 0.0 else 0.0
            val hours = if (ih >= 0) r.getOrNull(ih)?.toDoubleOrNull() ?: 0.0 else 0.0
            val rank = if (ir >= 0) r.getOrNull(ir)?.toDoubleOrNull() ?: 0.0 else 0.0
            Triple(r[it], r[ic].startsWith("TV"), if (views > 0) views else if (hours > 0) hours else 1000 - rank)
        }
    }
    suspend fun load(series: Boolean): List<Meta> {
        val top = raw().filter { it.second == series }.sortedByDescending { it.third }.take(14)
        val type = if (series) "series" else "movie"; val cat = Addon.cinemeta.catalogs[if (series) 1 else 0]
        return top.pmap { tt -> val q = clean(tt.first); val res = AddonClient.catalog(Addon.cinemeta, cat, search = q); res.firstOrNull { it.name.equals(q, true) && it.type == type } ?: res.firstOrNull() }.filterNotNull()
    }
}

// ---------------- Continue watching
@Composable
fun ContinueRow() {
    val p = App.current ?: return
    val items = remember(App.rev) { val seen = mutableSetOf<String>(); val hid = App.hiddenIds(); p.history.filter { !it.completed && it.position > 30 && it.progress < 0.95 && it.imdb !in hid && seen.add(it.imdb) }.take(15) }
    if (items.isEmpty()) return
    Column(Modifier.padding(bottom = 22.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RowTitle(t("history"))
        LazyRow(contentPadding = PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) { items(items, key = { it.videoID }) { ContinueCard(it) } }
    }
}

/** Rounded progress bar, violet on a light track (Continue watching card, episode thumbnails). */
@Composable
fun PurpleBar(progress: Double, modifier: Modifier = Modifier, h: Dp = 4.dp) {
    Box(modifier.height(h).clip(CircleShape).background(Color.White.copy(alpha = 0.25f))) { Box(Modifier.fillMaxWidth(progress.toFloat().coerceIn(0.03f, 1f)).fillMaxHeight().background(Color(0xFF6D5DFC))) }
}

@Composable
fun ProgressBar(progress: Double, modifier: Modifier = Modifier, h: Dp = 3.dp) {
    Box(modifier.height(h).background(Color.White.copy(alpha = 0.25f))) { Box(Modifier.fillMaxWidth(progress.toFloat().coerceIn(0f, 1f)).fillMaxHeight().background(Brush.horizontalGradient(Theme.heritageBar))) }
}

@Composable
fun ContinueCard(h: HistItem) {
    val m = Meta(h.imdb, h.type, h.name, h.poster)
    val portrait = false   // Glass: Continue watching is always landscape (web .cw.land)
    val w = if (portrait) (100 * App.posterScale).dp else minOf(270f, LocalConfiguration.current.screenWidthDp * 0.62f).dp   // 62 % of the screen, at most 270 (same as iOS)
    var resolving by remember { mutableStateOf(false) }; var menu by remember { mutableStateOf(false) }; var rate by remember { mutableStateOf(false) }; var sheet by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope(); App.rev; val showTitles = App.prefs.getBoolean("showTitles", false)
    val isEp = h.type == "series" && h.videoID.split(":").size >= 3
    val epLabel = if (isEp) h.videoID.split(":").let { "S${it[1]} E${it[2]}" } else null
    var epVideo by remember { mutableStateOf<Video?>(null) }
    LaunchedEffect(h.videoID) { if (isEp && !portrait) epVideo = AddonClient.meta(App.addons, "series", m.imdbID)?.videos?.firstOrNull { it.id == h.videoID } }
    Column(Modifier.width(w)) {
        Box(Modifier.width(w).height(if (portrait) w * 1.5f else w * 9 / 16).clip(RoundedCornerShape(14.dp)).background(Theme.surface).tapOrHold({ menu = true }) { if (!resolving) { resolving = true; scope.launch { launchContinue(h, m, detailFirst = true); resolving = false } } }) {
            if (portrait) { if (m.poster != null) OImage(m.poster.hiRes(), Modifier.fillMaxSize(), maxPx = (w.value * 3).toInt()) }
            else {
                FocusImage(listOf(epVideo?.thumbnail, m.bgURL, m.poster), Modifier.fillMaxSize(), 0.4f, 800)   // episode still when it arrives; else the film's backdrop, else the poster
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.5f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.75f))))
                Column(Modifier.align(Alignment.BottomStart).padding(start = 14.dp, end = 14.dp, bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    epLabel?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 11.sp, fontWeight = FontWeight.Bold) }
                    Text(h.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    epVideo?.title?.takeIf { isEp && it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.7f), fontSize = 12.sp, maxLines = 1) }
                }
                if (h.duration > 0) { val s = maxOf(0, (h.duration - h.position).toInt()); val hr = s / 3600; val mn = (s % 3600) / 60
                    Text((if (hr > 0) tr("${hr}g ${mn}p ", "${hr}h ${mn}m ") else tr("${maxOf(mn, 1)}p ", "${maxOf(mn, 1)}m ")) + tr("còn lại", "left"), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.align(Alignment.TopEnd).padding(top = 8.dp, end = 46.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 8.dp, vertical = 4.dp)) }
            }
            if (portrait || resolving) Box(Modifier.align(Alignment.Center).size(46.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)).border(1.5.dp, Color.White, CircleShape), Alignment.Center) {
                if (resolving) CircularProgressIndicator(Modifier.size(22.dp), Color.White, strokeWidth = 2.dp) else Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(24.dp)) }
            Box(Modifier.align(Alignment.TopEnd).padding(8.dp).size(30.dp).frost(CircleShape, 0.45f).tap { Haptic.tap(); sheet = true }, Alignment.Center) { Icon(Icons.Filled.MoreHoriz, null, tint = Color.White, modifier = Modifier.size(18.dp)) }
            if (!portrait) PurpleBar(h.progress, Modifier.align(Alignment.BottomStart).padding(start = 14.dp, end = 14.dp, bottom = 14.dp).fillMaxWidth())   // inset, under the episode name, purple (Cane 21/12)
            Box(Modifier.matchParentSize().glassRim(RoundedCornerShape(14.dp)))
            if (menu) HoldMenu(listOf(MenuItem(t("details")) { Nav.open(m) }, MenuItem(t(if (App.inWatchlist(m)) "removeFromList" else "addToList")) { App.toggleWatchlist(m) }, MenuItem(t("markWatched")) { App.markWatched(m) },
                MenuItem(t("rate") + " ▸") { rate = true }, MenuItem(tr("Xóa tiến độ xem", "Remove watch progress")) { App.clearProgressFor(h.imdb) }, MenuItem(t("removeRow")) { App.removeFromContinue(h.imdb) }, MenuItem(t("hideTitle"), true) { App.hide(m) })) { menu = false }
            if (rate) HoldMenu(listOf(MenuItem(t("dislike"), icon = Icons.Filled.ThumbDown) { App.rate(m, 1) }, MenuItem(t("like"), icon = Icons.Filled.ThumbUp) { App.rate(m, 2) }, MenuItem(t("love"), icon = Icons.Filled.Favorite) { App.rate(m, 3) })) { rate = false }
        }
        if (portrait) {
            ProgressBar(h.progress, Modifier.width(w))
            // portrait only (like iOS): details | options under the poster; the landscape card has none
            Row(Modifier.width(w).clip(RoundedCornerShape(6.dp)).background(Color(0xFF1A1D2E).copy(alpha = 0.9f)), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f).height(36.dp).tap { Nav.open(m) }, Alignment.Center) { Icon(Icons.Outlined.Info, null, tint = Color.White.copy(alpha = 0.9f), modifier = Modifier.size(20.dp)) }
                Box(Modifier.size(1.dp, 20.dp).background(Color.White.copy(alpha = 0.25f)))
                Box(Modifier.weight(1f).height(36.dp).tap { sheet = true }, Alignment.Center) { Icon(Icons.Filled.MoreHoriz, null, tint = Color.White.copy(alpha = 0.9f), modifier = Modifier.size(22.dp)) }
            }
        }
        if (showTitles) Text(h.name, color = Theme.text.copy(alpha = 0.85f), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 5.dp))
    }
    if (sheet) ContinueOptions(h, m) { sheet = false }
}

/** The (…) sheet of a portrait Continue-watching card (same rows as iOS ContinueCard.optionsSheet). */
@Composable
private fun ContinueOptions(h: HistItem, m: Meta, close: () -> Unit) {
    Sheet(close, full = false) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(h.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        }
        @Composable fun row(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, act: () -> Unit) {
            Row(Modifier.fillMaxWidth().tap { close(); act() }.padding(horizontal = 22.dp, vertical = 13.dp), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, null, tint = Color.White, modifier = Modifier.size(24.dp)); Text(title, color = Color.White, fontSize = 16.sp)
            }
        }
        row(Icons.Outlined.Info, t("details")) { Nav.open(m) }
        row(Icons.Outlined.FileDownload, t("download")) { Nav.push(Route.Detail(m, autoDownload = true)) }
        row(Icons.Outlined.ThumbDown, t("dislike")) { App.rate(m, 1) }
        row(Icons.Outlined.ThumbUp, t("like")) { App.rate(m, 2) }
        row(Icons.Outlined.FavoriteBorder, t("love")) { App.rate(m, 3) }
        row(Icons.Outlined.RestartAlt, tr("Xóa tiến độ xem", "Remove watch progress")) { App.clearProgressFor(h.imdb) }
        row(Icons.Outlined.Cancel, t("removeRow")) { App.removeFromContinue(h.imdb) }
        Spacer(Modifier.height(24.dp))
    }
}

/** Resume with the link used last time (else rank the addons' streams), keeping the saved position. */
suspend fun launchContinue(h: HistItem, base: Meta, detailFirst: Boolean = false) {
    // detailFirst (phone/tablet card, widget, shortcut): the title's detail page is pushed under the player, so leaving the player lands on it (Cane 30/12, same as iOS)
    fun playIt(r: PlayRequest) { if (detailFirst) Nav.open(r.meta); startPlay(r) }
    var meta = base; val addons = App.addons; val vid = h.videoID; val start = if (h.progress < 0.95) h.position else 0.0
    val full = withContext(Dispatchers.IO) { AddonClient.meta(addons, base.type, base.imdbID) }
    if (full != null) meta = meta.merged(full)
    val p = App.current ?: return
    p.lastLinks[vid]?.let { link -> playIt(PlayRequest(meta, vid, base.name, link, start, emptyList(), true)); return }
    val prefs = p.stream
    val list = addons.filter { prefs.allowedAddons.isEmpty() || it.id in prefs.allowedAddons }
    val all = withContext(Dispatchers.IO) { collectStreams(list, base.type, vid, prefs.timeout, meta.yearInt, meta.name) }
    val ranked = StreamPicker.order(all, prefs, App.seriesPick(meta))
    val first = ranked.firstOrNull()
    if (first?.url != null) playIt(PlayRequest(meta, vid, base.name, first.url, start, ranked, prefs.fallback, first.subs, first)) else Nav.open(base)
}


/** Shared Top 10 snapshot built daily by Cinesense (same list on every device); cached 6 h, stale copy used when offline. */
object SharedTop10 {
    private fun cache() = Net.ctx.getSharedPreferences("orbo-top10", 0)
    private suspend fun snapshot(lang: String): JSONObject? {
        val k = "top10shared2-$lang"; val c = cache()
        val old = c.getString(k, null)?.let { runCatching { JSONObject(it) }.getOrNull() }
        if (old != null && System.currentTimeMillis() - c.getLong("$k-at", 0) < 6 * 3600_000L) return old
        val b = Backend.access ?: return old
        val body = withContext(Dispatchers.IO) { Net.get("$CINESENSE/api/app/top10?lang=$lang", mapOf("Authorization" to "Bearer $b"), fresh = true, timeout = 25) } ?: return old
        val o = runCatching { JSONObject(body) }.getOrNull()
        if (o == null || (!o.has("movie") && !o.has("tv"))) return old
        c.edit().putString(k, body).putLong("$k-at", System.currentTimeMillis()).apply()
        return o
    }
    suspend fun load(series: Boolean, kidMaxAge: Int?, onlyReleased: Boolean, lang: String): List<Meta> {
        val s = snapshot(lang) ?: return emptyList()
        val kids = s.optJSONObject("kids")
        val arr = if (kidMaxAge != null) (if (series) kids?.optJSONArray("tv") else kids?.optJSONArray(if (kidMaxAge <= 7) "movieG" else if (kidMaxAge <= 12) "moviePG" else "moviePG13"))
                  else s.optJSONArray(if (series) "tv" else "movie")
        arr ?: return emptyList()
        val today = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date())
        val out = ArrayList<Meta>()
        for (i in 0 until arr.length()) {
            val it = arr.optJSONObject(i) ?: continue
            val imdb = it.optString("imdb"); val poster = it.optString("poster")
            if (imdb.isEmpty() || poster.isEmpty()) continue
            if (onlyReleased) { val d = it.optString("date"); if (d.isEmpty() || d > today) continue }
            if (kidMaxAge != null && (it.optBoolean("adult") || !it.has("age") || it.optInt("age") > kidMaxAge)) continue
            // hero art: the snapshot's own TMDB backdrop at w1280, the same image and size Cinesense catalogs give (spec 4.8)
            val bd = it.optString("backdrop").takeIf { b -> b.isNotEmpty() && b != "null" }
            out.add(Meta(imdb, if (series) "series" else "movie", it.optString("title"), "https://image.tmdb.org/t/p/w342$poster", background = bd?.let { b -> "https://image.tmdb.org/t/p/w1280$b" }))
        }
        return out
    }
}
