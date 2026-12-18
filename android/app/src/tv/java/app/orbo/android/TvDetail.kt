package app.orbo.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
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
    LaunchedEffect(Unit) { delay(120); runCatching { playFr.requestFocus() } }
    val playerOpen = Nav.stack.isNotEmpty()
    LaunchedEffect(playerOpen) { if (!playerOpen) { delay(150); runCatching { playFr.requestFocus() } } }

    Box(Modifier.fillMaxSize().background(Theme.bg)) {
        OImage(meta.bgURL, Modifier.fillMaxWidth(0.8f).fillMaxHeight(0.85f).align(Alignment.TopEnd), maxPx = 1800, alignment = Alignment.TopCenter)
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0.2f to Theme.bg, 0.6f to Theme.bg.copy(alpha = 0.5f), 1f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.45f to Color.Transparent, 0.85f to Theme.bg)))
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 60.dp)) {
            item {
                Column(Modifier.fillMaxWidth().heightIn(min = h * 0.78f).padding(start = 60.dp, top = 60.dp, end = 60.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    LogoView(meta, 420.dp, 130.dp, fontSize = 40)
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        meta.yearText?.let { TvDim(it, size = 17) }; meta.runtime?.let { TvDim(it, size = 17) }; meta.imdbRating?.let { IMDbBadge(it) }
                        if (meta.isSeries && seasons.isNotEmpty()) TvDim("${seasons.count { it > 0 }} " + t("season").lowercase(), size = 17)
                    }
                    meta.genres?.takeIf { it.isNotEmpty() }?.let { TvDim(it.take(4).joinToString(" · "), size = 16) }
                    meta.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.88f), fontSize = 17.sp, lineHeight = 23.sp, maxLines = 4, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 640.dp)) }
                    meta.cast?.takeIf { it.isNotEmpty() }?.let { TvDim(tr("Diễn viên: ", "Cast: ") + it.take(4).joinToString(", "), size = 15) }
                    if (resume) ProgressBar(hist!!.progress, Modifier.width(260.dp).padding(top = 4.dp))
                    Spacer(Modifier.height(6.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        TvButton(if (resolving) t("findingSources") else playLabel, Icons.Filled.PlayArrow, Modifier.focusRequester(playFr)) { if (!resolving) startPick(playVideo, playTitle, false) }
                        if (resume) TvButton(tr("Xem từ đầu", "From the start"), Icons.Filled.Replay) {
                            App.mutate { pr -> pr.history = pr.history.map { x -> if (x.videoID == playVideo) x.copy(position = 0.0) else x } }; startPick(playVideo, playTitle, false) }
                        TvButton(t("streams"), Icons.Outlined.Cloud) { startPick(playVideo, playTitle, true) }
                        val inList = App.inWatchlist(meta)
                        TvButton(t("myList"), if (inList) Icons.Filled.Check else Icons.Filled.Add) { App.toggleWatchlist(meta) }
                        val r = App.rating(meta)
                        TvButton("", if (r == 1) Icons.Filled.ThumbDown else Icons.Outlined.ThumbDown) { App.rate(meta, 1) }
                        TvButton("", if (r == 2) Icons.Filled.ThumbUp else Icons.Outlined.ThumbUp) { App.rate(meta, 2) }
                        TvButton("", if (r == 3) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder) { App.rate(meta, 3) }
                    }
                }
            }
            if (meta.isSeries && eps.isNotEmpty()) {
                item {
                    LazyRow(contentPadding = PaddingValues(horizontal = 60.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(seasons) { s ->
                            var f by remember { mutableStateOf(false) }
                            Text(if (s == 0) tr("Đặc biệt", "Specials") else t("season") + " " + s, color = if (f) Color.Black else Color.White, fontSize = 16.sp, fontWeight = if (s == season) FontWeight.Bold else FontWeight.Normal,
                                modifier = Modifier.onFocusChanged { f = it.isFocused; if (it.isFocused) season = s }.tvClick(RoundedCornerShape(20.dp), 1.04f, ring = false) { season = s }
                                    .background(if (f) Color.White else if (s == season) Color.White.copy(alpha = 0.2f) else Color.Transparent).padding(horizontal = 16.dp, vertical = 8.dp))
                        }
                    }
                }
                item {
                    LazyRow(contentPadding = PaddingValues(horizontal = 60.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        items(eps.filter { it.season == season }.sortedBy { it.episode }, key = { it.id }) { v ->
                            val eh = p?.history?.firstOrNull { it.videoID == v.id }
                            val title = "${meta.name} · S${v.season}E${v.episode}"
                            Column(Modifier.width(260.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).tvClick(RoundedCornerShape(8.dp), 1.06f) { startPick(v.id, title, false) }.background(Theme.surface)) {
                                    OImage(v.thumbnail ?: meta.bgURL, Modifier.fillMaxSize(), maxPx = 700)
                                    if (eh != null) ProgressBar(if (eh.completed) 1.0 else eh.progress, Modifier.fillMaxWidth().align(Alignment.BottomStart))
                                }
                                Text("${v.episode}. ${v.title}", color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                v.overview?.let { Text(it, color = Color.White.copy(alpha = 0.6f), fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis) }
                            }
                        }
                    }
                }
            }
            if (similar.isNotEmpty()) item {
                Column {
                    Text(t("moreLikeThis"), color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 60.dp, top = 16.dp, bottom = 4.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = 60.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        items(similar.take(20), key = { it.id }) { m -> TvPoster(m, 128.dp) }
                    }
                }
            }
        }
        picker?.let { (vid, title) -> TvStreamPicker(meta, vid, title, streams, loadingStreams, hist) { picker = null } }
    }
}

/** Manual stream list (right panel), same ordering as the phone (StreamPicker / debrid-only rule). */
@Composable
private fun TvStreamPicker(meta: Meta, videoID: String, title: String, all: List<StreamItem>, loading: Boolean, hist: HistItem?, onClose: () -> Unit) {
    BackHandler { onClose() }
    val list = remember(all) { StreamPicker.pickFirst(debridOnly(all.filter { it.playable }), App.seriesPick(meta)) }
    val fr = remember { FocusRequester() }
    LaunchedEffect(list.isNotEmpty()) { if (list.isNotEmpty()) { delay(100); runCatching { fr.requestFocus() } } }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f))) {
        Column(Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(560.dp).background(Color(0xF2101014)).padding(28.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(t("streams"), color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            TvDim(title, size = 15)
            if (list.isEmpty()) { if (loading) TvSpinner() else TvDim(t("noStreams")) }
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
