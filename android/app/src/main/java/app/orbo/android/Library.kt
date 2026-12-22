package app.orbo.android

import androidx.compose.animation.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gitems
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import java.text.Normalizer

/** Safari-style pull to refresh: threshold 80dp, spokes follow the pull, haptic at the threshold. */
class PullCtl(val thresholdPx: Float, val onRefresh: suspend () -> Unit, val scope: CoroutineScope) {
    var pull by mutableFloatStateOf(0f); var refreshing by mutableStateOf(false)
    val conn = object : NestedScrollConnection {
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
            if (pull > 0 && available.y < 0 && !refreshing) { val c = maxOf(available.y, -pull); pull += c; return Offset(0f, c) }
            return Offset.Zero
        }
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
            if (available.y > 0 && source == NestedScrollSource.UserInput && !refreshing) { val b = pull; pull += available.y * 0.55f; if (b < thresholdPx && pull >= thresholdPx) Haptic.tap(); return Offset(0f, available.y) }
            return Offset.Zero
        }
        override suspend fun onPreFling(available: Velocity): Velocity {
            if (pull >= thresholdPx && !refreshing) { refreshing = true; scope.launch { onRefresh(); refreshing = false; pull = 0f } } else if (!refreshing) pull = 0f
            return Velocity.Zero
        }
    }
}

@Composable
fun PullSpinner(c: PullCtl, finalY: androidx.compose.ui.unit.Dp, modifier: Modifier = Modifier) {
    val t = (c.pull / c.thresholdPx).coerceIn(0f, 1f); val ready = c.refreshing || t >= 1f
    val y = if (c.refreshing) finalY else (-54).dp + (finalY + 54.dp) * t
    Box(modifier.offset(y = y).alpha(if (c.refreshing) 1f else minOf(1f, c.pull / (c.thresholdPx / 2)))) { SpokeSpinner(t, ready, Modifier.size(44.dp)) }
}

@Composable
fun LibraryScreen() {
    val p = App.current ?: return
    var type by remember { mutableStateOf("all") }; var sortMenu by remember { mutableStateOf(false) }; var downloads by remember { mutableStateOf(false) }; var sources by remember { mutableStateOf(false) }
    val items = remember(App.rev, type) {
        var l = p.watchlist
        if (type != "all") l = l.filter { it.type == type }
        when (p.libSort) { "az" -> l.sortedBy { it.name.lowercase() }; "za" -> l.sortedByDescending { it.name.lowercase() }; "old" -> l.reversed(); else -> l }.map { it.meta() }.let { App.unhidden(it) }
    }
    val dens = LocalDensity.current; val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding()) {
        Row(Modifier.padding(horizontal = 16.dp).padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(t("myList"), color = Theme.text, fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Icon(Icons.Outlined.Storage, null, tint = Color.White, modifier = Modifier.padding(end = 16.dp).size(24.dp).tap { Haptic.tap(); sources = true })
            Icon(Icons.Outlined.FileDownload, null, tint = Color.White, modifier = Modifier.size(24.dp).tap { Haptic.tap(); downloads = true })
        }
        Row(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Pill(t("all"), type == "all") { type = "all" }; Pill(t("films"), type == "movie") { type = "movie" }; Pill(t("series"), type == "series") { type = "series" }
            Spacer(Modifier.weight(1f))
            Box { Icon(Icons.Filled.SwapVert, null, tint = Color.White, modifier = Modifier.frost(CircleShape, 0.45f).tap { Haptic.tap(); sortMenu = true }.padding(8.dp).size(22.dp))
                DropdownMenu(sortMenu, { sortMenu = false }) { listOf(t("sortAdded") to "added", t("sortOld") to "old", "A → Z" to "az", "Z → A" to "za").forEach { (l, v) -> DropdownMenuItem({ Text((if (p.libSort == v) "✓ " else "") + l) }, { App.mutate { it.libSort = v }; sortMenu = false }) } } }
        }
        if (items.isEmpty()) Box(Modifier.fillMaxSize(), Alignment.Center) { Text(t("empty"), color = Theme.text.copy(alpha = 0.6f)) }
        else Box(Modifier.fillMaxSize()) {
            val pw = (100 * App.posterScale).dp   // same poster size setting as Home
            LazyVerticalGrid(GridCells.Adaptive(pw), Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 100.dp), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                gitems(items, key = { it.id }) { m -> PosterCard(m, pw) { Nav.open(it) } }
            }
        }
    }
    if (downloads) Sheet({ downloads = false }, full = false) { DownloadsContent() }
    if (sources) Sheet({ sources = false }) { SourcesPage { sources = false } }
}

object Relevance {
    fun norm(s: String): String {
        val f = Normalizer.normalize(s.lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "").replace("đ", "d")
        return f.map { if (it.isLetterOrDigit()) it else ' ' }.joinToString("").split(" ").filter { it.isNotEmpty() }.joinToString(" ")
    }
    fun score(title: String, query: String): Int {
        val t = norm(title); val q = norm(query); if (q.isEmpty() || t.isEmpty()) return 0
        if (t == q) return 100; if (t.startsWith(q)) return 80
        val tw = t.split(" ").toSet(); val qw = q.split(" ")
        if (qw.all { it in tw }) return 60; if (q in t) return 40
        val tl = t.split(" "); if (qw.all { w -> tl.any { it.startsWith(w) } }) return 30
        return if (qw.any { it in tw }) 15 else 0
    }
}

enum class SearchFolder { Hidden }

@Composable
fun SearchScreen() {
    val cfgW = LocalConfiguration.current.screenWidthDp
    val p = App.current ?: return
    var q by remember { mutableStateOf("") }; var committed by remember { mutableStateOf("") }
    var movies by remember { mutableStateOf<List<Meta>>(emptyList()) }; var series by remember { mutableStateOf<List<Meta>>(emptyList()) }; var hidden by remember { mutableStateOf<List<Meta>>(emptyList()) }
    var recommended by remember { mutableStateOf<List<Meta>>(emptyList()) }; var suggestions by remember { mutableStateOf<List<Tmdb.Suggestion>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }; var done by remember { mutableStateOf(false) }; var filter by remember { mutableStateOf("all") }
    var focused by remember { mutableStateOf(false) }; var lastKey by remember { mutableStateOf("") }
    val focus = LocalFocusManager.current; val scope = rememberCoroutineScope()
    val recentKey = "recentSearches.${p.id}"   // per profile (the old "recentSearches" list was shared by all profiles)
    var recentRaw by remember(recentKey) { App.prefs.edit().remove("recentSearches").apply(); mutableStateOf(App.prefs.getString(recentKey, "") ?: "") }
    val recent = recentRaw.split("\n").filter { it.isNotEmpty() }
    val isQuery = q.trim().length >= 2; val hasCommitted = committed.length >= 2
    val wide = LocalConfiguration.current.screenWidthDp > 700

    fun commit() {
        focus.clearFocus(); suggestions = emptyList(); committed = q.trim()
        if (committed.length >= 2) { recentRaw = (listOf(committed) + recent.filter { !it.equals(committed, true) }).take(8).joinToString("\n"); App.prefs.edit().putString(recentKey, recentRaw).apply() }
    }
    LaunchedEffect(Unit) { if (recommended.isEmpty()) { withContext(Dispatchers.IO) { var r = Tmdb.trending(App.lang); if (r.isEmpty()) r = AddonClient.catalog(Addon.cinemeta, Addon.cinemeta.catalogs[0]); recommended = App.unhidden(r) } } }
    LaunchedEffect(q) { if (q.trim().length < 2) committed = "" }
    // keyboard closed with the system Back / swipe: the field lets go of focus too (no blinking caret left behind)
    val imeOpen = WindowInsets.ime.getBottom(androidx.compose.ui.platform.LocalDensity.current) > 0
    var imeWasOpen by remember { mutableStateOf(false) }
    LaunchedEffect(imeOpen) { if (imeOpen) imeWasOpen = true else if (imeWasOpen && focused) { imeWasOpen = false; focus.clearFocus() } }
    LaunchedEffect(q, focused) {
        val tq = q.trim()
        if (wide) { if (tq.length >= 2) { delay(250); if (committed != tq) committed = tq }; return@LaunchedEffect }
        if (tq.length < 2 || !focused) { suggestions = emptyList(); return@LaunchedEffect }
        delay(220); suggestions = withContext(Dispatchers.IO) { Tmdb.suggest(tq, App.lang) }
    }
    LaunchedEffect(committed, App.reloadTick, App.lang, App.currentID) {
        val term = committed
        if (term.length < 2) { series = emptyList(); movies = emptyList(); hidden = emptyList(); searching = false; done = false; lastKey = ""; return@LaunchedEffect }
        val key = "$term|${App.currentID}|${App.reloadTick}|${App.lang}"; if (key == lastKey && done) return@LaunchedEffect
        searching = true; done = false; delay(if (wide) 50 else 300)
        val cats = App.searchCats.filter { App.searchEnabled(it.key) }
        val plain = term.all { it.code < 128 }
        val cine = cats.filter { it.addon.isCinesense }
        val main = if (plain || cine.isEmpty()) Addon.cinemeta.catalogs.filter { it.searchable }.map { App.CatRow(App.catKey(Addon.cinemeta, it), Addon.cinemeta, it) } else cine
        val vi = term.any { it.code in 0x1EA0..0x1EF9 || it in "đĐơƠưƯăĂ" }
        val sl = if (vi) "vi" else null
        val other = cats.filter { !it.addon.isCinesense && !it.addon.builtin }
        val age = if (p.kid) p.kidMaxAge else null
        val slots = MutableList(main.size) { emptyList<Meta>() }
        fun merged(isSeries: Boolean): List<Meta> { val seen = mutableSetOf<String>(); val out = mutableListOf<Meta>(); main.forEachIndexed { i, c -> if ((c.cat.type == "series") == isSeries) for (m in slots[i]) if (seen.add(m.id)) out += m }; return out }
        coroutineScope {
            val h = async(Dispatchers.IO) { other.pmap { AddonClient.catalog(it.addon, it.cat, search = term) }.flatten().distinctBy { it.id } }
            main.mapIndexed { i, c -> async(Dispatchers.IO) { i to AddonClient.catalog(c.addon, c.cat, search = term, langOverride = sl).filter { !it.poster.isNullOrEmpty() } } }.forEach { d ->
                val (i, metas) = d.await(); slots[i] = if (age == null) metas else Kids.filter(metas, age); series = App.unhidden(merged(true)); movies = App.unhidden(merged(false))
            }
            var hr = h.await(); if (age != null) hr = Kids.filter(hr, age); hidden = App.unhidden(hr)
        }
        lastKey = key; searching = false; done = true
    }
    val merged = remember(movies, series, filter, committed) {
        val out = mutableListOf<Meta>(); val seen = mutableSetOf<String>()
        val a = if (filter == "series") emptyList() else movies; val b = if (filter == "movie") emptyList() else series
        for (i in 0 until maxOf(a.size, b.size)) for (m in listOfNotNull(a.getOrNull(i), b.getOrNull(i))) if (seen.add(m.id)) out += m
        out.withIndex().sortedWith(compareByDescending<IndexedValue<Meta>> { maxOf(Relevance.score(it.value.name, committed), it.value.originalName?.let { n -> Relevance.score(n, committed) } ?: 0) }.thenByDescending { it.value.imdbRating?.toDoubleOrNull() ?: 0.0 }.thenBy { it.index }).map { it.value }
    }
    var hiddenPage by remember { mutableStateOf(false) }
    // the big title scrolls away with the results, the field stays at the top (web: only the field is sticky)
    var titleCollapse by remember { mutableFloatStateOf(0f) }; val titleH = with(LocalDensity.current) { 52.dp.toPx() }
    val titleConn = remember(titleH) { object : NestedScrollConnection {
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
            if (available.y < 0f && titleCollapse < 1f) { val n = (titleCollapse - available.y / titleH).coerceAtMost(1f); val used = (titleCollapse - n) * titleH; titleCollapse = n; return Offset(0f, -used) }
            return Offset.Zero
        }
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
            if (available.y > 0f && titleCollapse > 0f) { val n = (titleCollapse - available.y / titleH).coerceAtLeast(0f); titleCollapse = n }
            return Offset.Zero
        }
    } }
    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding().nestedScroll(titleConn), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(t("search"), color = Theme.text, fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 16.dp).padding(top = 8.dp).layout { m, c -> val pl = m.measure(c); val h = (pl.height * (1f - titleCollapse)).toInt(); layout(pl.width, h) { pl.place(0, -(pl.height - h)) } }.graphicsLayer { alpha = 1f - titleCollapse })
        Row(Modifier.padding(horizontal = 16.dp).fillMaxWidth().frost(CircleShape, 0.5f).padding(horizontal = 16.dp, vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.Search, null, tint = Color.White.copy(alpha = 0.7f))
            BasicTextField(q, { q = it }, Modifier.weight(1f).onFocusChanged { focused = it.isFocused }, singleLine = true, textStyle = TextStyle(color = Color.White, fontSize = 17.sp), cursorBrush = SolidColor(Color.White),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { commit() }),
                decorationBox = { f -> if (q.isEmpty()) Text(t("searchPlaceholder"), color = Color.White.copy(alpha = 0.5f), fontSize = 16.sp); f() })
            if (q.isNotEmpty()) Icon(Icons.Filled.Cancel, null, tint = Color.White.copy(alpha = 0.5f), modifier = Modifier.tap { q = ""; committed = "" })
        }
        if (hasCommitted && !(focused && isQuery) && !wide) Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) { Pill(t("all"), filter == "all") { filter = "all" }; Pill(t("films"), filter == "movie") { filter = "movie" }; Pill(t("series"), filter == "series") { filter = "series" } }
        when {
            focused && q.isEmpty() && !hasCommitted && recent.isNotEmpty() -> Column(Modifier.fillMaxSize().padding(horizontal = 16.dp).tap { focus.clearFocus() }, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row { Text(t("recent"), color = Theme.text, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f)); Text(t("clear"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { recentRaw = ""; App.prefs.edit().putString(recentKey, "").apply() }) }
                recent.forEach { s -> Row(Modifier.fillMaxWidth().tap { q = s; commit() }.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) { Icon(Icons.Outlined.History, null, tint = Theme.text.copy(alpha = 0.5f)); Text(s, color = Theme.text) } }
            }
            focused && isQuery && !wide -> LazyColumn(Modifier.fillMaxSize()) {
                items(suggestions, key = { it.id }) { sg ->
                    Row(Modifier.fillMaxWidth().tap { focus.clearFocus(); suggestions = emptyList(); scope.launch { val m = withContext(Dispatchers.IO) { Tmdb.metaFor(sg) }; if (m != null) Nav.open(m) else q = sg.title } }.padding(horizontal = 16.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        OImage(sg.poster, Modifier.size(34.dp, 50.dp).clip(RoundedCornerShape(4.dp)).background(Color.White.copy(alpha = 0.08f)), maxPx = 120)
                        Column(Modifier.weight(1f)) { Text(sg.title, color = Theme.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(listOf(sg.year, t(if (sg.kind == "tv") "series" else "films")).filter { it.isNotEmpty() }.joinToString(" · "), color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp) }
                        Icon(Icons.Filled.NorthWest, null, tint = Theme.text.copy(alpha = 0.4f), modifier = Modifier.size(16.dp))
                    }
                }
                item { Row(Modifier.fillMaxWidth().tap { commit() }.padding(horizontal = 16.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) { Icon(Icons.Filled.Search, null, tint = Theme.text, modifier = Modifier.width(34.dp)); Text(t("showAll", q), color = Theme.text, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) } }
            }
            else -> LazyColumn(Modifier.fillMaxSize().tap { if (focused && q.isEmpty()) focus.clearFocus() }, contentPadding = PaddingValues(horizontal = 16.dp, vertical = 0.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (!hasCommitted) { item { Text(t("recommended"), color = Theme.text, fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }; items(recommended.distinctBy { it.id }, key = { it.id }) { SearchRow(it) } }
                else if (searching && !done && movies.isEmpty() && series.isEmpty()) item { Box(Modifier.fillMaxWidth().padding(top = 40.dp), Alignment.Center) { CircularProgressIndicator(color = Color.White) } }
                else {
                    if (merged.isEmpty()) item { Text(t("noResults"), color = Theme.text.copy(alpha = 0.6f), modifier = Modifier.padding(top = 20.dp)) }
                    else if (wide) {
                        item { PadRow(tr("Kết quả hàng đầu", "Top results"), merged.take(12)) }; item { PadRow(t("films"), movies) }; item { PadRow(t("series"), series) }
                    } else {
                        val w = (100 * App.posterScale).dp; val n = maxOf(2, ((cfgW - 32 + 10) / (100 * App.posterScale + 10)).toInt())   // same poster size as Home
                        items(merged.chunked(n), key = { r -> r.first().id }) { row -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) { row.forEach { m -> Box { PosterCard(m, w) { Nav.open(it) }
                            Text(t(if (m.type == "series") "series" else "films"), color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(5.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 6.dp, vertical = 3.dp)) } } } }
                    }
                    item { Text(t("searchHiddenAddons"), color = Color.White, fontSize = 13.sp, textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline, modifier = Modifier.padding(top = 6.dp).tap { hiddenPage = true }) }
                    item { Spacer(Modifier.height(100.dp)) }
                }
            }
        }
    }
    if (hiddenPage) androidx.activity.compose.BackHandler { hiddenPage = false }
    AnimatedVisibility(hiddenPage, enter = slideInHorizontally { it }, exit = slideOutHorizontally { it }) {
        Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding()) {
            Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Filled.ArrowBack, null, tint = Color.White, modifier = Modifier.tap { hiddenPage = false }); Spacer(Modifier.width(12.dp)); Text(t("searchHiddenAddons"), color = Theme.text, fontSize = 20.sp, fontWeight = FontWeight.Bold) }
            LazyColumn(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) { if (hidden.isEmpty()) item { Text(t("noResults"), color = Theme.text.copy(alpha = 0.6f)) }; items(hidden, key = { it.id }) { SearchRow(it) } }
        }
    }
}

@Composable
private fun PadRow(title: String, items: List<Meta>) {
    if (items.isEmpty()) return
    Column(Modifier.padding(bottom = 18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, color = Theme.text, fontSize = 22.sp, fontWeight = FontWeight.Bold)
        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) { items(items, key = { it.id }) { PosterCard(it) { m -> Nav.open(m) } } }
    }
}

@Composable
fun SearchRow(m: Meta) {
    var menu by remember { mutableStateOf(false) }
    if (menu) HoldMenu(posterMenu(m)) { menu = false }
    Row(Modifier.fillMaxWidth().tapOrHold({ menu = true }) { Haptic.tap(); Nav.open(m) }, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        FocusImage(m.bgURL, Modifier.size(138.dp, 78.dp).clip(RoundedCornerShape(10.dp)).background(Theme.surface).glassRim(RoundedCornerShape(10.dp)), 0.4f, 600)
        Column(Modifier.weight(1f)) { Text(m.name, color = Theme.text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis); m.yearText?.let { Text(it, color = Theme.text.copy(alpha = 0.5f), fontSize = 12.sp) } }
        Box(Modifier.size(40.dp).frost(CircleShape, 0.5f), Alignment.Center) { Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(20.dp)) }
    }
}
