package app.orbo.android

import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.focusProperties
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*

private fun clockTv(sec: Double): String { val s = sec.toInt(); return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60) }

/** Title page for the remote (APP_SPEC 16.4): same data and play logic as the phone DetailScreen (5.2, 5.6): auto-pick or the stream list. */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun TvDetail(base: Meta, autoPlay: Boolean = false) {
    val scope = rememberCoroutineScope()
    val lang = App.lang; val p = App.current
    var meta by remember { mutableStateOf(DetailMemo.get(base.id, lang)?.first ?: MetaPrefetch.get(base.id, lang)?.let { base.merged(it) } ?: base) }
    var similar by remember { mutableStateOf(DetailMemo.get(base.id, lang)?.third ?: emptyList()) }
    var season by remember { mutableIntStateOf(1) }
    var resolving by remember { mutableStateOf(false) }
    var picker by remember { mutableStateOf<Pair<String, String>?>(null) }   // videoID, title
    var streams by remember { mutableStateOf<List<StreamItem>>(emptyList()) }
    var loadingStreams by remember { mutableStateOf(false) }
    var loaded by remember { mutableStateOf(false) }
    LaunchedEffect(base.id, lang) {
        withContext(Dispatchers.IO) {
            AddonClient.meta(App.addons, base.type, base.imdbID)?.let { meta = meta.merged(it) }
            val info = runCatching { TmdbDetail.load(base.imdbID, base.isSeries, lang, meta.videos?.map { it.season }?.distinct() ?: emptyList()) }.getOrNull()
            info?.extraVideos?.takeIf { it.isNotEmpty() }?.let { ex ->
                val have = meta.videos ?: emptyList()
                meta = meta.copy(videos = have.map { v -> ex.firstOrNull { it.season == v.season && it.episode == v.episode }?.let { e -> v.copy(title = if (v.title.isBlank() || v.title.startsWith("Episode")) e.title else v.title, thumbnail = v.thumbnail ?: e.thumbnail, overview = v.overview ?: e.overview) } ?: v } +
                    ex.filter { e -> have.none { it.season == e.season && it.episode == e.episode } })
            }
            similar = App.unhidden(runCatching { TmdbDetail.similar(base.imdbID, base.isSeries, lang) }.getOrDefault(emptyList()))
            DetailMemo.set(base.id, lang, meta, info, similar)
        }
        loaded = true
    }
    val lastHist = p?.history?.filter { it.imdb == meta.imdbID && it.videoID != meta.id }?.maxByOrNull { it.watchedAt } ?: p?.history?.filter { it.imdb == meta.imdbID }?.maxByOrNull { it.watchedAt }
    val today = remember { java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date()) }
    val eps = (meta.videos ?: emptyList()).filter { !(p?.onlyReleased ?: false) || it.released == null || it.released.take(10) <= today }
    // play target (spec 5.1.4): last watched episode, resumed if unfinished, else the episode after it; no history = S1E1
    val mainEps = eps.filter { it.season > 0 }.sortedWith(compareBy({ it.season }, { it.episode }))
    val nextAfterDone = if (meta.isSeries && lastHist?.completed == true) mainEps.indexOfFirst { it.id == lastHist.videoID }.let { i -> if (i >= 0 && i + 1 < mainEps.size) mainEps[i + 1] else null } else null
    val hist = if (nextAfterDone != null) (p?.history?.firstOrNull { it.videoID == nextAfterDone.id } ?: HistItem(videoID = nextAfterDone.id, imdb = meta.imdbID, type = meta.type, name = meta.name, poster = meta.poster, watchedAt = 0.0, position = 0.0, duration = 0.0, completed = false)) else lastHist
    val seasons = eps.map { it.season }.distinct().sortedWith(compareBy { if (it == 0) Int.MAX_VALUE else it })
    LaunchedEffect(seasons.size, hist?.videoID) {
        val s = hist?.videoID?.split(":")?.getOrNull(1)?.toIntOrNull()
        season = if (s != null && s in seasons) s else seasons.firstOrNull { it > 0 } ?: seasons.firstOrNull() ?: 1
    }

    fun startPick(videoID: String, title: String, manual: Boolean) {
        val prefs = p?.stream ?: StreamPrefs()
        val start = p?.history?.firstOrNull { it.videoID == videoID }?.let { if (it.progress < 0.95) it.position else 0.0 } ?: 0.0
        if (!manual && prefs.reuseLast) p?.lastLinks?.get(videoID)?.let { startPlay(PlayRequest(meta, videoID, title, it, start, emptyList(), true)); return }
        val addons = App.addons.filter { prefs.allowedAddons.isEmpty() || it.id in prefs.allowedAddons }
        if (!manual && prefs.mode != "manual") {
            resolving = true
            scope.launch {
                val all = withContext(Dispatchers.IO) { collectStreams(addons, meta.type, videoID, prefs.timeout) }
                resolving = false
                val ranked = StreamPicker.order(all, prefs, App.seriesPick(meta)); val first = ranked.firstOrNull()
                if (first?.url != null) startPlay(PlayRequest(meta, videoID, title, first.url, start, ranked, prefs.fallback, first.subs, first))
                else { streams = all; loadingStreams = false; picker = videoID to title }
            }
        } else {
            picker = videoID to title; streams = emptyList(); loadingStreams = true
            scope.launch { streams = withContext(Dispatchers.IO) { collectStreams(addons, meta.type, videoID, 25.0) }; loadingStreams = false }
        }
    }
    fun firstEpisode(): Video? = hist?.let { h -> eps.firstOrNull { it.id == h.videoID } } ?: eps.filter { it.season > 0 }.minWithOrNull(compareBy({ it.season }, { it.episode }))
    val playVideo = if (meta.isSeries) (hist?.videoID ?: firstEpisode()?.id ?: meta.id) else meta.id
    val playTitle = if (meta.isSeries) eps.firstOrNull { it.id == playVideo }?.let { "${meta.name} · S${it.season}E${it.episode}" } ?: meta.name else meta.name
    val resume = hist != null && hist.position > 30 && hist.progress < 0.95
    val playLabel = if (resume) {
        val v = eps.firstOrNull { it.id == hist!!.videoID }
        if (meta.isSeries && v != null) tr("Tiếp tục S${v.season} E${v.episode}", "Resume S${v.season} E${v.episode}") else tr("Tiếp tục · ${clockTv(hist!!.position)}", "Resume · ${clockTv(hist!!.position)}")
    } else t("play")

    // "Play" on the Home hero (APP_SPEC 16.4): open the page and start right away, same pick as the Play button
    LaunchedEffect(loaded) { if (autoPlay && loaded) startPick(playVideo, playTitle, false) }
    val h = LocalConfiguration.current.screenHeightDp.dp
    val playFr = remember { FocusRequester() }
    // Trailer button (Cane 18/12): the title's YouTube trailer full screen, same player as the cards (TMDB videos, cached)
    var trailerKey by remember(meta.id) { mutableStateOf<String?>(null) }
    var trailerOpen by remember { mutableStateOf<String?>(null) }
    val trailerFr = remember { FocusRequester() }
    val seasonFr = remember { FocusRequester() }; val epFr = remember { FocusRequester() }; val simFr = remember { FocusRequester() }
    LaunchedEffect(meta.imdbID) {
        if (!meta.imdbID.startsWith("tt")) return@LaunchedEffect
        trailerKey = withContext(Dispatchers.IO) { runCatching { trailerKeyOf(TmdbDetail.load(meta.imdbID, meta.isSeries, App.lang, emptyList()), meta.imdbID) }.getOrNull()
            ?: if (App.lang == "en") null else runCatching { trailerKeyOf(TmdbDetail.load(meta.imdbID, meta.isSeries, "en", emptyList()), meta.imdbID) }.getOrNull() }
    }
    var descOpen by remember { mutableStateOf(false) }; val descFr = remember { FocusRequester() }
    val playerOpen = Nav.stack.isNotEmpty()
    LaunchedEffect(Unit) { delay(120); if (Nav.stack.isEmpty()) runCatching { playFr.requestFocus() } }   // never pull focus from an open player
    LaunchedEffect(playerOpen) { if (!playerOpen) { delay(150); runCatching { playFr.requestFocus() } } }

    Box(Modifier.fillMaxSize().background(Theme.bg)) {
        OImage(meta.bgURL, Modifier.fillMaxSize(), maxPx = 1800, alignment = Alignment.TopCenter)
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Theme.bg.copy(alpha = 0.88f), 0.38f to Theme.bg.copy(alpha = 0.6f), 0.72f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.4f to Color.Transparent, 0.66f to Theme.bg.copy(alpha = 0.75f), 0.96f to Theme.bg)))
        val pageState = androidx.compose.foundation.lazy.rememberLazyListState()
        // the page scrolls only when the focused item is not in sight: Android TV's own rule puts it at 30 % of the height, so the page opened with its title scrolled away
        val rowSpec = androidx.compose.foundation.gestures.LocalBringIntoViewSpec.current; val dens = androidx.compose.ui.platform.LocalDensity.current
        val pageSpec = remember(dens) { with(dens) { LiteMinScroll(12.dp.toPx(), 84.dp.toPx(), 100.dp.toPx()) } }
        CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides pageSpec) {
        LazyColumn(Modifier.fillMaxSize(), state = pageState, contentPadding = PaddingValues(bottom = 60.dp)) {
            item {
              Box(Modifier.fillMaxWidth()) {
                meta.poster?.let { OImage(it, Modifier.align(Alignment.TopEnd).padding(top = 36.dp, end = 60.dp).width(150.dp).aspectRatio(2f / 3f).background(Theme.surface, RoundedCornerShape(10.dp)).clip(RoundedCornerShape(10.dp)), maxPx = 600) }
                Column(Modifier.fillMaxWidth().heightIn(min = h * 0.6f).padding(start = 60.dp, top = 24.dp, end = 60.dp), verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.Bottom)) {
                    var logoSub by remember(meta.id) { mutableStateOf<String?>(null) }
                    LogoView(meta, 420.dp, 130.dp, fontSize = 40, onSub = { logoSub = it })
                    logoSub?.let { Text(it, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, style = androidx.compose.ui.text.TextStyle(shadow = androidx.compose.ui.graphics.Shadow(Color.Black.copy(alpha = 0.9f), androidx.compose.ui.geometry.Offset(0f, 1f), 8f))) }   // Cane 31/12: localized name under an original-language logo
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        meta.yearText?.let { TvDim(it, size = 17) }; meta.runtime?.let { TvDim(it, size = 17) }; TvImdb(meta)
                        if (meta.isSeries && seasons.isNotEmpty()) TvDim(seasonCount(seasons.count { it > 0 }), size = 17)
                        meta.genres?.takeIf { it.isNotEmpty() }?.let { TvDim(it.take(3).joinToString(" · "), size = 17) }
                    }
                    meta.description?.takeIf { it.isNotEmpty() }?.let { d ->
                        // two lines; OK opens the whole text + cast in a panel (Cane 25/12, layout 4)
                        var over by remember(d) { mutableStateOf(false) }
                        Column(Modifier.widthIn(max = 640.dp).focusRequester(descFr).tvClick(RoundedCornerShape(10.dp), 1f) { descOpen = true }.padding(horizontal = 8.dp, vertical = 6.dp)) {
                            Text(d, color = Color.White.copy(alpha = 0.88f), fontSize = 17.sp, lineHeight = 23.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, onTextLayout = { over = it.hasVisualOverflow })
                            if (over) Text(tr("Xem thêm", "More"), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                    if (resume) ProgressBar(hist!!.progress, Modifier.width(260.dp).padding(top = 4.dp))
                    Spacer(Modifier.height(6.dp))
                    // ▲ from the seasons always lands on Play, never on the button that happens to sit above (Cane 19/12)
                    Row(Modifier.focusProperties { enter = { d -> if (d == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else playFr } }.offset(x = (-8).dp).horizontalScroll(rememberScrollState()).padding(horizontal = 8.dp).onFocusChanged { if (it.hasFocus) scope.launch { withFrameNanos { }; pageState.animateScrollToItem(0) } }.focusGroup(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        TvButton(if (resolving) t("findingSources") else playLabel, Icons.Filled.PlayArrow, Modifier.focusRequester(playFr)) { if (!resolving) startPick(playVideo, playTitle, false) }
                        if (resume) TvButton(tr("Xem từ đầu", "From the start"), Icons.Filled.Replay) {
                            App.mutate { pr -> pr.history = pr.history.map { x -> if (x.videoID == playVideo) x.copy(position = 0.0) else x } }; startPick(playVideo, playTitle, false) }
                        // no Streams button (Cane 18/12): Play opens the source list unless Settings > Playback picks the best source itself
                        trailerKey?.let { k -> TvButton(tr("Trailer", "Trailer"), Icons.Filled.Movie, Modifier.focusRequester(trailerFr)) { trailerOpen = k } }
                        val inList = App.inWatchlist(meta)
                        TvButton(t("myList"), if (inList) Icons.Filled.Check else Icons.Filled.Add) { App.toggleWatchlist(meta) }
                        TvRateButton(meta)
                    }
                }
              }
            }
            if (meta.isSeries && eps.isNotEmpty()) {
                item {
                    // ▼ into the seasons lands on the SELECTED season, not the one under the button above (Cane 19/12)
                    CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides rowSpec) { LazyRow(Modifier.focusProperties { enter = { seasonFr } }.focusGroup(), contentPadding = PaddingValues(horizontal = 60.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(seasons) { s ->
                            var f by remember { mutableStateOf(false) }
                            Text(if (s == 0) tr("Đặc biệt", "Specials") else t("season") + " " + s, color = if (f) Color.Black else Color.White, fontSize = 16.sp, fontWeight = if (s == season) FontWeight.Bold else FontWeight.Normal,
                                modifier = (if (s == season) Modifier.focusRequester(seasonFr) else Modifier).onFocusChanged { f = it.isFocused; if (it.isFocused) season = s }.tvClick(RoundedCornerShape(20.dp), 1.04f, ring = false) { season = s }
                                    .background(if (f) Color.White else if (s == season) Color.White.copy(alpha = 0.2f) else Color.Transparent).padding(horizontal = 16.dp, vertical = 8.dp))
                        }
                    } }
                }
                item {
                    // ▼ into the episodes lands on the first fully visible episode (left edge), not the one under the season above (Cane 19/12)
                    val epState = androidx.compose.foundation.lazy.rememberLazyListState()
                    LaunchedEffect(season) { epState.scrollToItem(0) }
                    val epFirst by remember { derivedStateOf { epState.layoutInfo.visibleItemsInfo.firstOrNull { it.offset >= -8 }?.index ?: epState.firstVisibleItemIndex } }
                    CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides rowSpec) { LazyRow(Modifier.focusProperties { enter = { if (eps.any { it.season == season }) epFr else FocusRequester.Default }; if (similar.isEmpty()) down = FocusRequester.Cancel }.focusGroup(), state = epState, contentPadding = PaddingValues(horizontal = 60.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        itemsIndexed(eps.filter { it.season == season }.sortedBy { it.episode }, key = { _, v -> v.id }) { idx, v ->
                            val eh = p?.history?.firstOrNull { it.videoID == v.id }
                            val title = "${meta.name} · S${v.season}E${v.episode}"
                            Column(Modifier.width(260.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Box((if (idx == epFirst) Modifier.focusRequester(epFr) else Modifier).fillMaxWidth().aspectRatio(16f / 9f).tvClick(RoundedCornerShape(8.dp), 1.06f) { startPick(v.id, title, false) }.background(Theme.surface)) {
                                    OImage(v.thumbnail ?: meta.bgURL, Modifier.fillMaxSize(), maxPx = 700)
                                    if (eh != null) ProgressBar(if (eh.completed) 1.0 else eh.progress, Modifier.fillMaxWidth().align(Alignment.BottomStart))
                                }
                                Text("${v.episode}. ${v.title}", color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                v.overview?.let { Text(it, color = Color.White.copy(alpha = 0.6f), fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis) }
                            }
                        }
                    } }
                }
            }
            if (similar.isNotEmpty()) item {
                Column {
                    Text(t("moreLikeThis"), color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 60.dp, top = 16.dp, bottom = 4.dp))
                    // ▼ into "More like this" lands on the first visible poster, not the one under the button above (Cane 19/12)
                    val simState = androidx.compose.foundation.lazy.rememberLazyListState()
                    val simFirst by remember { derivedStateOf { simState.layoutInfo.visibleItemsInfo.firstOrNull { it.offset >= -8 }?.index ?: simState.firstVisibleItemIndex } }
                    CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides rowSpec) { LazyRow(Modifier.focusProperties { enter = { simFr }; down = FocusRequester.Cancel }.focusGroup(), state = simState, contentPadding = PaddingValues(horizontal = 60.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        itemsIndexed(similar.take(20), key = { _, m -> m.id }) { i, m -> TvPoster(m, 128.dp, if (i == simFirst) Modifier.focusRequester(simFr) else Modifier) }
                    } }
                }
            }
        }
        }
        picker?.let { (vid, title) -> TvStreamPicker(meta, vid, title, streams, loadingStreams, hist) { picker = null; scope.launch { delay(80); if (Nav.stack.isEmpty()) runCatching { (if (meta.isSeries && vid != playVideo) epFr else playFr).requestFocus() } } } }
        if (descOpen) {
            val fr = remember { FocusRequester() }
            fun close() { descOpen = false; scope.launch { delay(80); runCatching { descFr.requestFocus() } } }
            BackHandler { close() }
            LaunchedEffect(Unit) { delay(80); runCatching { fr.requestFocus() } }
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)).focusProperties { exit = { if (it == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else FocusRequester.Cancel } }.focusGroup()) {
                Column(Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(560.dp).background(Color(0xF2101014)).padding(28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(meta.name, color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
                    TvDim(listOfNotNull(meta.yearText, meta.runtime).plus(meta.genres.orEmpty().take(4)).joinToString("  ·  "), size = 15)
                    Text(meta.description.orEmpty(), color = Color.White.copy(alpha = 0.92f), fontSize = 17.sp, lineHeight = 25.sp, modifier = Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()))
                    meta.cast?.takeIf { it.isNotEmpty() }?.let { TvDim(tr("Diễn viên", "Cast"), size = 14); Text(it.joinToString(", "), color = Color.White, fontSize = 16.sp) }
                    TvButton(tr("Đóng", "Close"), Icons.Filled.Check, Modifier.focusRequester(fr)) { close() }
                }
            }
        }
        trailerOpen?.let { k ->
            val fr = remember { FocusRequester() }
            fun close() { trailerOpen = null; scope.launch { delay(80); runCatching { trailerFr.requestFocus() } } }
            BackHandler { close() }
            LaunchedEffect(k) { delay(50); runCatching { fr.requestFocus() } }
            // full screen; holds focus so the page behind never moves; OK / Back close it, it also closes itself ~2 s before the end
            Box(Modifier.fillMaxSize().background(Color.Black).focusRequester(fr)
                .onPreviewKeyEvent { e -> if (e.key == androidx.compose.ui.input.key.Key.Back) false else { if (e.type == androidx.compose.ui.input.key.KeyEventType.KeyUp && (e.key == androidx.compose.ui.input.key.Key.DirectionCenter || e.key == androidx.compose.ui.input.key.Key.Enter)) close(); true } }
                .focusable()) {
                TrailerView(k, Modifier.fillMaxSize(), zoomBars = false, onEnded = { close() })
            }
        }
    }
}

/** Manual stream list (right panel), same ordering as the phone (StreamPicker / debrid-only rule). */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun TvStreamPicker(meta: Meta, videoID: String, title: String, all: List<StreamItem>, loading: Boolean, hist: HistItem?, onClose: () -> Unit) {
    BackHandler { onClose() }
    val list = remember(all) { StreamPicker.pickFirst(debridOnly(all.filter { it.playable }), App.seriesPick(meta)) }
    val fr = remember { FocusRequester() }
    val hold = remember { FocusRequester() }   // no source (yet): the panel itself holds the focus, or the remote would press the buttons of the page behind it
    LaunchedEffect(list.isNotEmpty()) { delay(if (list.isNotEmpty()) 100L else 30L); runCatching { (if (list.isNotEmpty()) fr else hold).requestFocus() } }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)).focusProperties { exit = { if (it == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else FocusRequester.Cancel } }.focusGroup()) {
        Column(Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(560.dp).background(Color(0xF2101014)).padding(28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(t("streams"), color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            TvDim(title, size = 15)
            if (list.isEmpty()) Box(Modifier.focusRequester(hold).focusable()) { if (loading) TvSpinner() else TvDim(noSource()) }
            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(list.take(80)) { s ->
                    val label = s.info.label
                    TvRow(s.addon + " · " + label.ifEmpty { s.name }, sub = s.detail.take(160), modifier = if (s == list.first()) Modifier.focusRequester(fr) else Modifier) {
                        val start = hist?.takeIf { it.videoID == videoID && it.progress < 0.95 }?.position ?: 0.0
                        onClose(); startPlay(PlayRequest(meta, videoID, title, s.url!!, start, list, true, s.subs, s))
                    }
                }
            }
        }
    }
}


/**
 * Rating like Netflix TV (Cane 18/12, APP_SPEC 16.8): one thumbs-up button showing the current rating; OK opens three choices in place
 * (icon + label: Not for me / I like this / I love this), focus starts on the current one, ◀▶ stay inside, OK saves, Back closes.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun TvRateButton(meta: Meta) {
    val r = App.rating(meta)
    var open by remember { mutableStateOf(false) }
    var back by remember { mutableIntStateOf(0) }
    var goDir by remember { mutableStateOf<androidx.compose.ui.focus.FocusDirection?>(null) }
    val fm = androidx.compose.ui.platform.LocalFocusManager.current
    val btnFr = remember { FocusRequester() }
    val optFr = remember { List(3) { FocusRequester() } }
    val icon = when (r) { 1 -> Icons.Filled.ThumbDown; 2 -> Icons.Filled.ThumbUp; 3 -> Icons.Filled.Favorite; else -> Icons.Outlined.ThumbUp }
    if (!open) {
        TvButton("", icon, Modifier.focusRequester(btnFr)) { open = true }
        LaunchedEffect(back) { if (back > 0) { delay(60); runCatching { btnFr.requestFocus(); goDir?.let { fm.moveFocus(it) }; goDir = null } } }   // closed: focus returns to the button (then on in the direction pressed)
        return
    }
    fun close() { open = false; back++ }
    androidx.activity.compose.BackHandler { close() }
    val whole = remember { androidx.compose.foundation.relocation.BringIntoViewRequester() }   // all three choices in sight, not only the focused one
    LaunchedEffect(Unit) { delay(60); runCatching { optFr[(if (r in 1..3) r else 2) - 1].requestFocus() }; delay(60); runCatching { whole.bringIntoView() } }
    Row(Modifier.bringIntoViewRequester(whole).background(Color.White.copy(alpha = 0.12f), RoundedCornerShape(50)).padding(6.dp)
        .onPreviewKeyEvent { e -> if (e.key == androidx.compose.ui.input.key.Key.DirectionUp && e.type == androidx.compose.ui.input.key.KeyEventType.KeyDown) { close(); true } else false }   // nothing above the buttons: `exit` is never asked for ▲
        .focusProperties { exit = { d -> if (d == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else { if (d != androidx.compose.ui.focus.FocusDirection.Right) { goDir = d; close() }; FocusRequester.Cancel } } }   // ◀ past the first choice / ▲ / ▼ close the choices and move on (Cane 19/12); ▶ past the last stays
        .focusGroup(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        listOf(Triple(1, Icons.Filled.ThumbDown, tr("Không hợp", "Not for me")), Triple(2, Icons.Filled.ThumbUp, tr("Thích", "I like this")), Triple(3, Icons.Filled.Favorite, tr("Rất thích", "I love this")))
            .forEachIndexed { i, (v, ic, label) ->
                var f by remember { mutableStateOf(false) }
                Column(Modifier.focusRequester(optFr[i]).onFocusChanged { f = it.isFocused }
                    .tvClick(RoundedCornerShape(50), 1.04f, ring = false) { App.rate(meta, v); close() }
                    .background(if (f) Color.White else Color.Transparent, RoundedCornerShape(50)).padding(horizontal = 14.dp, vertical = 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Icon(ic, null, tint = if (f) Color.Black else if (r == v) Color(0xFFFF2D93) else Color.White, modifier = Modifier.size(24.dp))
                    Text(label, color = if (f) Color.Black else Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                }
            }
    }
}
