package app.orbo.android

import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.*
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*

data class PlayRequest(
    val meta: Meta, val videoID: String, val title: String, val url: String, val start: Double, val streams: List<StreamItem> = emptyList(),
    val fallback: Boolean = true, val extraSubs: List<SubItem> = emptyList(), val chosen: StreamItem? = null, val offline: Boolean = false,
)

private val extPlayers = mapOf("vlc" to "org.videolan.vlc", "mx" to "com.mxtech.videoplayer.ad", "mxpro" to "com.mxtech.videoplayer.pro")

/** Opens the internal player, or an external one when the app setting asks for it. */
fun startPlay(req: PlayRequest) {
    if (!req.offline) App.rememberLink(req.videoID, req.url)
    val ext = App.prefs.getString("player", "internal") ?: "internal"
    val pkg = extPlayers[ext]
    if (pkg != null) {
        val c = Net.ctx
        val i = android.content.Intent(android.content.Intent.ACTION_VIEW).setDataAndType(android.net.Uri.parse(req.url), "video/*").setPackage(pkg)
            .putExtra("title", req.title).putExtra("position", (req.start * 1000).toInt()).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
        if (runCatching { c.startActivity(i) }.isSuccess) { ExtReturn.begin(req); return }
    }
    Nav.push(Route.Play(req))
}

private fun fmtTime(sec: Double): String { val s = sec.toInt(); return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60) }

object DetailMemo {
    private val store = HashMap<String, Triple<Meta, TmdbInfo?, List<Meta>>>()
    fun get(id: String, lang: String) = store["$id|$lang"]
    fun set(id: String, lang: String, m: Meta, i: TmdbInfo?, s: List<Meta>) { if (store.size > 60) store.clear(); store["$id|$lang"] = Triple(m, i, s) }
    fun clear() = store.clear()
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun DetailScreen(base: Meta, autoDownload: Boolean, back: () -> Unit) {
    val scope = rememberCoroutineScope()
    val memo = remember { DetailMemo.get(base.id, App.lang) }   // reopened in-session: show everything instantly, refresh quietly
    var meta by remember { mutableStateOf(memo?.first ?: MetaPrefetch.get(base.id, App.lang)?.let { base.merged(it) } ?: base) }
    var info by remember { mutableStateOf<TmdbInfo?>(memo?.second) }
    SideEffect { ExtReturn.tmdb = meta.id to info }
    var similar by remember { mutableStateOf<List<Meta>>(memo?.third ?: emptyList()) }
    var tab by remember { mutableIntStateOf(0) }
    var season by remember { mutableIntStateOf(1) }
    var descOpen by remember { mutableStateOf(false) }
    var resolving by remember { mutableStateOf(false) }
    var pickVideo by remember { mutableStateOf<String?>(null) }
    var pickTitle by remember { mutableStateOf("") }
    var streams by remember { mutableStateOf<List<StreamItem>>(emptyList()) }
    var loadingStreams by remember { mutableStateOf(false) }
    var downloadMode by remember { mutableStateOf(false) }
    var rate by remember { mutableStateOf(false) }
    var ready by remember { mutableStateOf(memo != null || MetaPrefetch.get(base.id, App.lang) != null) }   // false = grey loading page (bars where logo / buttons / text come)
    var extraRatings by remember(base.id) { mutableStateOf<List<Pair<String, String>>>(emptyList()) }
    LaunchedEffect(base.id) { extraRatings = withContext(Dispatchers.IO) { DetailRatings.load(base.imdbID, base.isSeries) } }
    var trailerKey by remember { mutableStateOf<String?>(null) }
    val cfg = LocalConfiguration.current
    val wide = cfg.screenWidthDp > 700
    val lang = App.lang
    val p = App.current

    LaunchedEffect(base.id, lang) {
        withContext(Dispatchers.IO) {
            val full = AddonClient.meta(App.addons, base.type, base.imdbID)
            if (full != null) meta = meta.merged(full)
            val seasons = meta.videos?.map { it.season }?.distinct() ?: emptyList()
            info = TmdbDetail.load(base.imdbID, base.isSeries, lang, seasons)
            similar = App.unhidden(TmdbDetail.similar(base.imdbID, base.isSeries, lang))
        }
        DetailMemo.set(base.id, lang, meta, info, similar); ready = true
        info?.let { i ->
            if (i.extraVideos.isNotEmpty()) {
                val have = (meta.videos ?: emptyList()).associateBy { it.id }
                val vids = (meta.videos ?: emptyList()).map { v -> val e = i.extraVideos.firstOrNull { it.season == v.season && it.episode == v.episode }
                    if (e == null) v else v.copy(title = if (v.title.isBlank() || v.title.startsWith("Episode")) e.title else v.title, thumbnail = v.thumbnail ?: e.thumbnail, overview = v.overview ?: e.overview, released = v.released ?: e.released) } +
                    i.extraVideos.filter { e -> have.values.none { it.season == e.season && it.episode == e.episode } }
                meta = meta.copy(videos = vids)
            }
        }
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

    fun startPick(videoID: String, title: String, manual: Boolean, download: Boolean) {
        val prefs = p?.stream ?: StreamPrefs()
        val start = p?.history?.firstOrNull { it.videoID == videoID }?.let { if (it.progress < 0.95) it.position else 0.0 } ?: 0.0
        pickTitle = title; downloadMode = download
        if (!download && !manual && prefs.reuseLast) p?.lastLinks?.get(videoID)?.let { startPlay(PlayRequest(meta, videoID, title, it, start, emptyList(), true)); return }
        val addons = App.addons.filter { prefs.allowedAddons.isEmpty() || it.id in prefs.allowedAddons }
        if (!manual && !download && prefs.mode != "manual") {
            resolving = true
            scope.launch {
                val all = withContext(Dispatchers.IO) { collectStreams(addons, meta.type, videoID, prefs.timeout, meta.yearInt, meta.name) }
                resolving = false
                val ranked = StreamPicker.order(all, prefs, App.seriesPick(meta))
                val first = ranked.firstOrNull()
                if (first?.url != null) startPlay(PlayRequest(meta, videoID, title, first.url, start, ranked, prefs.fallback, first.subs, first))
                else { streams = all; loadingStreams = false; pickVideo = videoID }
            }
        } else if (download) {
            resolving = true
            scope.launch {
                val all = withContext(Dispatchers.IO) { collectStreams(addons, meta.type, videoID, 25.0, meta.yearInt, meta.name) }
                resolving = false
                val ok = all.filter { it.playable }
                if (ok.size == 1) Downloads.begin(meta, videoID, title, ok[0]) else { streams = all; loadingStreams = false; pickVideo = videoID }
            }
        } else {
            pickVideo = videoID; streams = emptyList(); loadingStreams = true
            scope.launch { streams = withContext(Dispatchers.IO) { collectStreams(addons, meta.type, videoID, 25.0, meta.yearInt, meta.name) }; loadingStreams = false }
        }
    }
    LaunchedEffect(autoDownload) { if (autoDownload) startPick(meta.id, meta.name, false, true) }

    fun firstEpisode(): Video? = hist?.let { h -> eps.firstOrNull { it.id == h.videoID } } ?: eps.filter { it.season > 0 }.minWithOrNull(compareBy({ it.season }, { it.episode }))
    val playVideo: String = if (meta.isSeries) (hist?.videoID ?: firstEpisode()?.id ?: meta.id) else meta.id
    val playTitle: String = if (meta.isSeries) eps.firstOrNull { it.id == playVideo }?.let { "${meta.name} · S${it.season}E${it.episode}" } ?: meta.name else meta.name
    val playLabel = if (hist != null && hist.position > 30 && hist.progress < 0.95) {
        val mins = (hist.position / 60).toInt().coerceAtLeast(1)
        if (meta.isSeries) { val v = eps.firstOrNull { it.id == hist.videoID }; if (v != null) tr("Tiếp tục S${v.season}, T${v.episode} · ${mins}p", "Continue S${v.season} E${v.episode} · ${mins}m") else tr("Tiếp tục · ${mins}p", "Continue · ${mins}m") } else tr("Tiếp tục · ${mins}p", "Continue · ${mins}m")
    } else t("play")

    val descAll = if (meta.fromCinesense && !meta.description.isNullOrEmpty()) meta.description!! else (info?.overview?.ifBlank { null } ?: meta.description).orEmpty()
    Box(Modifier.fillMaxSize().background(Theme.bg)) {
        val detailList = rememberLazyListState()
        // no pull-down past the top (spec 5.1): the stretch/glow overscroll is switched off on this page
        run {   // Glass: the page stretches elastically at the top (no pull-to-reload anywhere)
        LazyColumn(Modifier.fillMaxSize(), state = detailList) {
            item {
                // Glass detail: big art (textless portrait on a phone) that scrolls slower than the page, a blurred lower part, and logo / facts / buttons over it
                val artH = (cfg.screenHeightDp * 0.9f - 57f).dp.coerceAtLeast(420.dp).let { if (wide) minOf(it, 640.dp) else it }
                var art by remember(base.id) { mutableStateOf(TmdbDetail.portraitMemo(base.imdbID)) }
                var tried by remember(base.id) { mutableStateOf(art != null || wide) }
                LaunchedEffect(base.id) { if (!tried) { art = withContext(Dispatchers.IO) { TmdbDetail.portraitArt(base.imdbID, base.isSeries) }; tried = true } }
                val artUrl = if (wide) (meta.background ?: meta.poster) else (art ?: meta.poster ?: meta.background)
                var heroOrigin by remember { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
                var logoRect by remember { mutableStateOf<androidx.compose.ui.geometry.Rect?>(null) }
                var logoSub by remember(meta.id) { mutableStateOf<String?>(null) }
                Box(Modifier.fillMaxWidth().height(artH).background(if (wide) Theme.bg else Color(0xFF202024)).clipToBounds().onGloballyPositioned { heroOrigin = it.positionInWindow() }) {
                    // tablet: landscape art in the right ~66%, cropped sideways around the subject (faces, else saliency), fading to black on its left edge and at the bottom
                    var artBias by remember(artUrl) { mutableStateOf(0f) }
                    var artBiasY by remember(artUrl) { mutableStateOf(0f) }
                    var artReady by remember(artUrl) { mutableStateOf(false) }
                    var scrimA by remember(artUrl) { mutableStateOf(0.4f) }
                    var bgLum by remember(artUrl) { mutableStateOf<Float?>(null) }
                    if (wide && artUrl != null) LaunchedEffect(artUrl) {
                        val bmp = Backdrop.loadBitmap(artUrl, 780)
                        if (bmp == null) { artReady = true; return@LaunchedEffect }
                        val (fx, fy, _) = withContext(Dispatchers.Default) { Backdrop.focalInfo(bmp) }
                        val f = (cfg.screenWidthDp / (artH.value * bmp.width / bmp.height)).coerceIn(0.1f, 1f)   // share of the picture's width that is visible
                        // subject at ~58% of the width (Apple TV style: centre-right)
                        artBias = if (f >= 1f) 0f else (((fx - 0.58f * f).coerceIn(0f, 1f - f)) / (1f - f)) * 2f - 1f
                        // the art is wider than the box: keep the subject's head in view (subject at ~42% of the height) instead of cropping top and bottom evenly
                        val fv = (artH.value / (cfg.screenWidthDp * bmp.height / bmp.width.toFloat())).coerceIn(0.1f, 1f)
                        artBiasY = if (fv >= 1f) 0f else ((((fy - 0.42f * fv).coerceIn(0f, 1f - fv)) / (1f - fv)) * 2f - 1f).coerceAtMost(-0.6f)   // heads are at the top of key art: stay near the top whatever the detector found (it picked a small figure low in Dune)
                        // how bright is the picture behind the text (bottom left)? the darker the picture the lighter the scrim, the brighter the picture the stronger it is
                        val rgb = withContext(Dispatchers.Default) {
                            var sr = 0f; var sg = 0f; var sb = 0f; var n = 0
                            val x0 = (bmp.width * 0.05f).toInt(); val x1 = (bmp.width * 0.5f).toInt(); val y0 = (bmp.height * 0.45f).toInt(); val y1 = bmp.height - 1
                            for (yy in 0 until 12) for (xx in 0 until 24) {
                                val c = bmp.getPixel(x0 + (x1 - x0) * xx / 23, y0 + (y1 - y0) * yy / 11)
                                sr += android.graphics.Color.red(c) / 255f; sg += android.graphics.Color.green(c) / 255f; sb += android.graphics.Color.blue(c) / 255f; n++
                            }
                            floatArrayOf(sr / n, sg / n, sb / n)
                        }
                        val lum = 0.299f * rgb[0] + 0.587f * rgb[1] + 0.114f * rgb[2]
                        scrimA = (0.12f + lum * 0.85f).coerceIn(0.18f, 0.62f)
                        bgLum = lum * (1f - scrimA * 0.9f)   // brightness the text really sits on, after the scrim
                        artReady = true
                    }
                    if (tried && artUrl != null && wide) {
                        val artAlpha by animateFloatAsState(if (artReady) 1f else 0f, tween(250), label = "artAlpha")
                        Box(Modifier.fillMaxSize().graphicsLayer { alpha = artAlpha; translationY = if (detailList.firstVisibleItemIndex == 0) detailList.firstVisibleItemScrollOffset * 0.5f else 0f }) {
                            OImage(artUrl, Modifier.fillMaxSize(), 700, alignment = BiasAlignment(artBias, artBiasY))
                            OImage(artUrl.hiRes(), Modifier.fillMaxSize(), 1500, alignment = BiasAlignment(artBias, artBiasY))
                            // Cane 28/12: instead of a dark halo, the picture itself is blurred in a soft patch around the logo
                            logoRect?.let { r -> Box(Modifier.matchParentSize().graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }.drawWithContent {
                                drawContent()
                                val c = androidx.compose.ui.geometry.Offset(r.center.x - heroOrigin.x, r.center.y - heroOrigin.y - (if (detailList.firstVisibleItemIndex == 0) detailList.firstVisibleItemScrollOffset * 0.5f else 0f) + 0.05f * r.height + 30.dp.toPx())   // centred on the logo, a bit lower so it covers the area below it too; this layer drifts down by scroll*0.5 (half-speed parallax), so that drift is taken off again and the patch stays right behind the logo while scrolling (29/12)
                                val ra = r.width * 0.8f + 20.dp.toPx(); val rb = r.height * 0.85f + 50.dp.toPx()   // an ellipse that follows the logo's size: same margin left and right
                                withTransform({ scale(1f, rb / ra, pivot = c) }) {
                                    drawRect(Brush.radialGradient(0f to Color.Black, 0.55f to Color.Black, 1f to Color.Transparent, center = c, radius = ra), topLeft = androidx.compose.ui.geometry.Offset(-size.width * 3f, -size.height * 6f), size = androidx.compose.ui.geometry.Size(size.width * 7f, size.height * 14f), blendMode = BlendMode.DstIn)
                                }
                            }) { OImage(artUrl, Modifier.fillMaxSize().blur(22.dp), 700, alignment = BiasAlignment(artBias, artBiasY), fade = 0) } }
                            // the art layer drifts down by scroll*0.5 and its bottom then hangs below the clipped hero box: both dark layers end at the VISIBLE bottom (size.height - drift), so the picture is fully faded to the page colour there at every scroll position (29/12, no hard line above the first row)
                            Box(Modifier.matchParentSize().drawBehind { val endY = size.height - (if (detailList.firstVisibleItemIndex == 0) detailList.firstVisibleItemScrollOffset * 0.5f else 0f); drawRect(Brush.verticalGradient(0.48f to Color.Transparent, 0.78f to Color.Black.copy(alpha = 0.55f), 1f to Theme.bg, startY = 0f, endY = endY)) })
                            Box(Modifier.matchParentSize().drawBehind { val endY = size.height - (if (detailList.firstVisibleItemIndex == 0) detailList.firstVisibleItemScrollOffset * 0.5f else 0f); drawRect(Brush.radialGradient(listOf(Color.Black.copy(alpha = scrimA), Color.Transparent), center = androidx.compose.ui.geometry.Offset(0f, endY), radius = size.width * 0.62f)) })
                        }
                    } else if (tried && artUrl != null) {
                        Box(Modifier.fillMaxSize().graphicsLayer { translationY = if (detailList.firstVisibleItemIndex == 0) detailList.firstVisibleItemScrollOffset * 0.5f else 0f }) {
                            OImage(artUrl, Modifier.fillMaxSize(), 700, alignment = Alignment.TopCenter)
                            OImage(artUrl.hiRes(), Modifier.fillMaxSize(), 1500, alignment = Alignment.TopCenter)
                            Box(Modifier.fillMaxSize().fadeInDown((1f - 300f / artH.value).coerceIn(0.5f, 0.85f))) { OImage(artUrl, Modifier.fillMaxSize().blur(26.dp), 500, alignment = Alignment.TopCenter, fade = 0) }
                        }
                    }
                    if (!wide) Box(Modifier.matchParentSize().background(Brush.verticalGradient(0f to Color.Black.copy(alpha = 0.35f), 0.2f to Color.Transparent, 0.5f to Color.Transparent, 0.75f to Color.Black.copy(alpha = 0.5f), 1f to Color.Black)))
                    if (!ready) Column(Modifier.align(Alignment.BottomCenter).padding(horizontal = 20.dp).padding(bottom = 6.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Box(Modifier.size(170.dp, 44.dp).clip(RoundedCornerShape(8.dp)).shimmer()); Box(Modifier.size(130.dp, 12.dp).clip(RoundedCornerShape(6.dp)).shimmer())
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) { Box(Modifier.size(280.dp, 50.dp).clip(CircleShape).shimmer()); Box(Modifier.size(50.dp).clip(CircleShape).shimmer()) }
                        Box(Modifier.fillMaxWidth().height(12.dp).clip(RoundedCornerShape(6.dp)).shimmer()); Box(Modifier.fillMaxWidth(0.86f).height(12.dp).clip(RoundedCornerShape(6.dp)).shimmer())
                    } else Column(if (wide) Modifier.align(Alignment.BottomStart).width(580.dp).padding(start = 60.dp, bottom = 40.dp) else Modifier.align(Alignment.BottomCenter).padding(horizontal = 20.dp).padding(bottom = 6.dp), horizontalAlignment = if (wide) Alignment.Start else Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(if (wide) 16.dp else 12.dp)) {
                        androidx.compose.runtime.CompositionLocalProvider(androidx.compose.material3.LocalTextStyle provides androidx.compose.material3.LocalTextStyle.current.copy(shadow = androidx.compose.ui.graphics.Shadow(Color.Black.copy(alpha = if (wide) 0.6f else 0f), androidx.compose.ui.geometry.Offset(0f, 2f), if (wide) 10f else 0f))) {
                        LogoView(meta, imgModifier = if (wide) Modifier.onGloballyPositioned { logoRect = it.boundsInWindow() } else Modifier, halo = !wide, fit = wide, bgLum = if (wide) bgLum else null, maxWidth = if (wide) 280.dp else 300.dp, maxHeight = if (wide) 110.dp else 118.dp, alignment = if (wide) Alignment.BottomStart else Alignment.BottomCenter, onSub = { logoSub = it })
                        // Cane 31/12: localized name under an original-language logo (shadow only, no blur)
                        logoSub?.let { Text(it, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, textAlign = if (wide) androidx.compose.ui.text.style.TextAlign.Start else androidx.compose.ui.text.style.TextAlign.Center, style = androidx.compose.ui.text.TextStyle(shadow = androidx.compose.ui.graphics.Shadow(Color.Black.copy(alpha = 0.9f), androidx.compose.ui.geometry.Offset(0f, 1f), 8f)), modifier = Modifier.offset(y = (-4).dp)) }
                        val metaRow: @Composable () -> Unit = {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp, if (wide) Alignment.Start else Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            meta.yearText?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 15.sp, modifier = Modifier.align(Alignment.CenterVertically)) }
                            meta.runtime?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 15.sp, modifier = Modifier.align(Alignment.CenterVertically)) }
                            if (App.prefs.getBoolean("rate_imdb", true)) meta.imdbRating?.let { IMDbBadge(it) }
                            extraRatings.forEach { (n, v) -> Row(Modifier.align(Alignment.CenterVertically), horizontalArrangement = Arrangement.spacedBy(4.dp)) { Text(n, color = Color.White.copy(alpha = 0.7f), fontSize = 11.sp, fontWeight = FontWeight.Bold); Text(v, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold) } }
                            Box(Modifier.align(Alignment.CenterVertically)) {
                                val r = App.rating(meta)
                                Box(Modifier.clip(RoundedCornerShape(6.dp)).background(Color.White.copy(alpha = 0.14f)).tap { Haptic.tap(); rate = true }.padding(horizontal = 7.dp, vertical = 4.dp)) {
                                    Icon(when (r) { 1 -> Icons.Filled.ThumbDown; 3 -> Icons.Filled.Favorite; 2 -> Icons.Filled.ThumbUp; else -> Icons.Outlined.ThumbUp }, null, tint = if (r == 3) Color(0xFFFF2D93) else Color.White, modifier = Modifier.size(16.dp))
                                }
                                if (rate) HoldMenu(listOf(MenuItem(t("dislike"), icon = Icons.Filled.ThumbDown) { App.rate(meta, 1) }, MenuItem(t("like"), icon = Icons.Filled.ThumbUp) { App.rate(meta, 2) }, MenuItem(t("love"), icon = Icons.Filled.Favorite) { App.rate(meta, 3) }), { rate = false })
                            }
                        }
                        }
                        if (!wide) metaRow()
                        val gs = (if (meta.fromCinesense) meta.genres else null) ?: info?.genres?.ifEmpty { null } ?: meta.genres ?: emptyList()
                        if (gs.isNotEmpty()) Text(gs.joinToString(" · "), color = Color.White.copy(alpha = 0.7f), fontSize = 14.sp, textAlign = if (wide) androidx.compose.ui.text.style.TextAlign.Start else androidx.compose.ui.text.style.TextAlign.Center)
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {   // Play stretches so the buttons span the full width (web / iOS)
                            val resuming = hist != null && hist.position > 30 && hist.progress < 0.95
                            var playMenu by remember { mutableStateOf(false) }
                            Box(Modifier.weight(1f)) {
                                PlayPill(if (resolving) t("findingSources") else playLabel, Modifier.fillMaxWidth(), wide = false, onHold = { if (resuming) { Haptic.select(); playMenu = true } else startPick(playVideo, playTitle, true, false) }) { if (!resolving) startPick(playVideo, playTitle, false, false) }
                                if (playMenu) HoldMenu(listOf(MenuItem(t("streams")) { startPick(playVideo, playTitle, true, false) }, MenuItem(tr("Xóa tiến độ xem", "Remove watch progress"), true) { App.clearProgressFor(meta.imdbID) }), { playMenu = false })
                            }
                            val inList = App.inWatchlist(meta)
                            GlassCircle(50.dp, onClick = { App.toggleWatchlist(meta) }) { Icon(if (inList) Icons.Filled.Check else Icons.Filled.Add, null, tint = Color.White, modifier = Modifier.size(24.dp)) }
                            if (!meta.isSeries) GlassCircle(50.dp, onClick = { startPick(meta.id, meta.name, false, true) }) { Icon(Icons.Outlined.Download, null, tint = Color.White, modifier = Modifier.size(24.dp)) }
                        }
                        if (wide && descAll.isNotEmpty()) Box(Modifier.fillMaxWidth()) {
                            Text(descAll, color = Color.White.copy(alpha = 0.85f), fontSize = 16.sp, lineHeight = 22.sp, maxLines = if (descOpen) 100 else 3, overflow = TextOverflow.Clip, modifier = Modifier.fillMaxWidth().animateContentSize())
                            if (descAll.length > 130) Text(if (descOpen) t("showLess").uppercase() else t("showMore").uppercase(), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.5.sp,
                                modifier = Modifier.align(Alignment.BottomEnd).background(Brush.horizontalGradient(0f to Color.Transparent, 0.3f to Color.Black)).padding(start = 40.dp).tap { Haptic.select(); descOpen = !descOpen })
                        }
                        if (wide) metaRow()
                    
                        }
}
                }
            }
            if (ready) item {
                Column(Modifier.padding(horizontal = if (wide) 60.dp else 20.dp).padding(top = 14.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    val desc = if (meta.fromCinesense && !meta.description.isNullOrEmpty()) meta.description!! else (info?.overview?.ifBlank { null } ?: meta.description).orEmpty()
                    if (desc.isNotEmpty() && !wide) Box(Modifier.fillMaxWidth()) {
                        Text(desc, color = Color.White.copy(alpha = 0.78f), fontSize = 16.sp, lineHeight = 22.sp, maxLines = if (descOpen) 100 else 2, overflow = TextOverflow.Clip, modifier = Modifier.fillMaxWidth().animateContentSize())
                        if (desc.length > 110) Text(if (descOpen) t("showLess").uppercase() else t("showMore").uppercase(), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold, letterSpacing = 0.5.sp,
                            modifier = Modifier.align(Alignment.BottomEnd).background(Brush.horizontalGradient(0f to Color.Transparent, 0.3f to Color.Black)).padding(start = 40.dp).tap { Haptic.select(); descOpen = !descOpen })
                    }
                    val cast = (meta.cast ?: info?.cast?.map { it.name } ?: emptyList()).take(6)
                    if (cast.isNotEmpty()) Text(t("cast") + ": " + cast.joinToString(", "), color = Theme.text.copy(alpha = 0.6f), fontSize = 13.sp)
                    val tabs = buildList { if (meta.isSeries) add(t("episodes")); add(t("detailsTab")); if (info?.trailers?.isNotEmpty() == true) add(t("trailers")); if (similar.isNotEmpty()) add(t("moreLikeThis")) }
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(22.dp)) {
                        tabs.forEachIndexed { i, x -> Column(Modifier.width(IntrinsicSize.Max).tap { Haptic.select(); tab = i }) {
                            Text(x, color = if (tab == i) Color.White else Color.White.copy(alpha = 0.55f), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                            Box(Modifier.padding(top = 6.dp).height(3.dp).fillMaxWidth().clip(RoundedCornerShape(1.5.dp)).background(if (tab == i) Color.White else Color.Transparent)) } }
                    }
                    val cur = tabs.getOrNull(tab) ?: tabs.first()
                    when (cur) {
                        t("episodes") -> {
                            var seasonMenu by remember { mutableStateOf(false) }
                            Box { Row(Modifier.frost(CircleShape, 0.5f).tap { seasonMenu = true }.padding(horizontal = 18.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(if (season == 0) t("specials") else t("season") + " " + season, color = Color.White, fontSize = 17.sp); Icon(Icons.Filled.UnfoldMore, null, tint = Color.White, modifier = Modifier.padding(start = 6.dp).size(18.dp)) }
                                if (seasonMenu) HoldMenu(seasons.map { sn -> MenuItem(if (sn == 0) t("specials") else t("season") + " " + sn) { season = sn } }, { seasonMenu = false }) }
                            val epCards: @Composable () -> Unit = { eps.filter { it.season == season }.sortedBy { it.episode }.forEach { v ->
                                val h = p?.history?.firstOrNull { it.videoID == v.id }
                                val ex = info?.episodeStills?.get(v.season)?.get(v.episode)
                                val txt = ex?.overview?.ifBlank { null } ?: v.overview ?: ""
                                val ept = "${meta.name} S${v.season}E${v.episode}"
                                var open by remember(v.id) { mutableStateOf(false) }
                                var epMenu by remember(v.id) { mutableStateOf(false) }
                                // every card is the same size (2 lines of summary); MORE opens it with a height animation, long press = pick the source
                                Column((if (wide) Modifier.width(320.dp) else Modifier.fillMaxWidth()).clip(RoundedCornerShape(20.dp)).background(Color.White.copy(alpha = 0.07f)).glassRim(RoundedCornerShape(20.dp), 0.12f)
                                    .tapOrHold({ startPick(v.id, ept, true, false) }) { Haptic.select(); epMenu = true }.padding(10.dp).animateContentSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    val imgM = if (wide) Modifier.fillMaxWidth().aspectRatio(1.6f) else Modifier.size(136.dp, 85.dp)
                                    val imageBox: @Composable () -> Unit = {
                                    Box(imgM.clip(RoundedCornerShape(12.dp)).background(Theme.surface)) {
                                    OImage(ex?.still ?: v.thumbnail, Modifier.fillMaxSize(), 400)
                                    Icon(Icons.Outlined.PlayCircle, null, tint = Color.White.copy(alpha = 0.85f), modifier = Modifier.align(Alignment.Center).size(28.dp))
                                    if (h != null && !h.completed && h.progress > 0.01) PurpleBar(h.progress, Modifier.align(Alignment.BottomStart).padding(8.dp).fillMaxWidth())
                                    if (h?.completed == true) Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(22.dp).background(Color(0xFF6D5DFC), CircleShape).border(1.5.dp, Color.White, CircleShape), contentAlignment = Alignment.Center) { Icon(Icons.Filled.Check, null, tint = Color.White, modifier = Modifier.size(14.dp)) }
                                    }
                                    }
                                    val titleCol: @Composable (Modifier) -> Unit = { m ->
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Text("${v.episode}. ${v.title}", color = Theme.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    ex?.runtime?.let { Text("$it ${t("min")}", color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp) }
                                    }
                                    }
                                    val acts: @Composable () -> Unit = {
                                    Icon(Icons.Outlined.Download, null, tint = Color.White, modifier = Modifier.size(26.dp).tap { startPick(v.id, ept, false, true) })
                                    Box { Icon(Icons.Filled.MoreHoriz, null, tint = Color.White, modifier = Modifier.size(26.dp).tap { epMenu = true })
                                    if (epMenu) HoldMenu(buildList {
                                    add(MenuItem(t("streams")) { startPick(v.id, ept, false, false) })
                                    add(MenuItem(t("download")) { startPick(v.id, ept, false, true) })
                                    if (h != null && !h.completed) add(MenuItem(tr("Xóa tiến độ xem", "Remove watch progress"), true) { App.clearProgress(v.id) })
                                    }, { epMenu = false }) }
                                    }
                                    if (wide) Column(verticalArrangement = Arrangement.spacedBy(10.dp)) { imageBox(); Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) { titleCol(Modifier.weight(1f)); acts() } }
                                    else Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) { imageBox(); titleCol(Modifier.weight(1f)); acts() }
                                    if (txt.isNotEmpty()) Box {
                                        Text(txt, color = Theme.text.copy(alpha = 0.75f), fontSize = 14.sp, lineHeight = 19.sp, minLines = if (wide) 3 else 2, maxLines = if (open) 30 else if (wide) 3 else 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth())
                                        if (txt.length > 90) Text(if (open) t("showLess").uppercase() else t("showMore").uppercase(), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold,
                                            modifier = Modifier.align(Alignment.BottomEnd).background(Color(0xFF1B1B1E)).padding(start = 10.dp).tap { Haptic.select(); open = !open })
                                    }
                                }
                            } }
                            if (wide) Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.Top) { epCards() }
                            else Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { epCards() }
                        }
                        t("detailsTab") -> {
                            info?.tagline?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Theme.text.copy(alpha = 0.7f), fontSize = 14.sp, fontWeight = FontWeight.Medium) }
                            if (info?.cast?.isNotEmpty() == true) {
                                Text(t("castTitle"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                                LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) { items(info!!.cast) { c -> PersonChip(c) } }
                            }
                            if (info?.crew?.isNotEmpty() == true) {
                                Text(t("crew"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                                LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) { items(info!!.crew) { c -> PersonChip(c) } }
                            }
                            if (info?.companies?.isNotEmpty() == true) {
                                Text(t("production"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) { items(info!!.companies) { c ->
                                    Box(Modifier.height(44.dp).clip(RoundedCornerShape(8.dp)).background(Color.White.copy(alpha = 0.9f)).tap { Nav.push(Route.Person(PersonRef(c.id, c.name, true, c.logo))) }.padding(horizontal = 12.dp, vertical = 6.dp), Alignment.Center) {
                                        if (c.logo != null) OImage(c.logo, Modifier.height(30.dp).widthIn(max = 100.dp), 300, ContentScale.Fit) else Text(c.name, color = Color.Black, fontSize = 12.sp) } } }
                            }
                            info?.reviews?.takeIf { it.isNotEmpty() }?.let { rv ->
                                Text(t("reviews"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                                rv.take(4).forEach { r -> Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Color.White.copy(alpha = 0.07f)).padding(12.dp)) {
                                    Text(r.author + (r.rating?.let { "  ★ " + it } ?: ""), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                                    Text(r.text, color = Theme.text.copy(alpha = 0.75f), fontSize = 13.sp, maxLines = 6, overflow = TextOverflow.Ellipsis) } }
                            }
                        }
                        t("trailers") -> info?.trailers?.forEach { tr ->
                            val ctx = LocalContext.current
                            Row(Modifier.fillMaxWidth().tap { if (meta.imdbID.startsWith("tt")) TrailerStreams.imdbOf[tr.key] = meta.imdbID; trailerKey = tr.key }, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Box(Modifier.width(140.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(8.dp)).background(Theme.surface)) { OImage("https://img.youtube.com/vi/${tr.key}/mqdefault.jpg", Modifier.fillMaxSize(), 400); Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.align(Alignment.Center)) }
                                Text(tr.name, color = Color.White, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        else -> {
                            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) { items(similar) { m -> PosterCard(m) { Nav.open(it) } } }
                        }
                    }
                    Spacer(Modifier.height(80.dp))
                }
            }
        }
        }
        // once the page has scrolled, content must not show through the status bar / back button area
        val scrolled by remember { derivedStateOf { detailList.firstVisibleItemIndex > 0 || detailList.firstVisibleItemScrollOffset > 200 } }
        if (scrolled) Box(Modifier.fillMaxWidth().height(WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + 54.dp).background(Brush.verticalGradient(0f to Theme.bg, 0.8f to Theme.bg, 1f to Color.Transparent)))
        Box(Modifier.statusBarsPadding().padding(start = 16.dp, top = 8.dp).size(44.dp).frost(CircleShape, 0.45f).tap { back() }, Alignment.Center) { Icon(Icons.Filled.ChevronLeft, null, tint = Color.White, modifier = Modifier.size(28.dp)) }
        if (!Flavor.tv) CastCorner(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(end = 16.dp, top = 8.dp))   // Netflix-style, APP_SPEC 16.7
        if (resolving) Box(Modifier.align(Alignment.Center).glass(RoundedCornerShape(16.dp), 0.85f).padding(horizontal = 22.dp, vertical = 16.dp)) { Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) { CircularProgressIndicator(Modifier.size(20.dp), Color.White, strokeWidth = 2.dp); Text(t("findingSources"), color = Color.White, fontSize = 14.sp) } }
    }

    trailerKey?.let { k -> TrailerFullscreen(k) { trailerKey = null } }
    pickVideo?.let { vid ->
        Sheet({ pickVideo = null }) { StreamList(streams, loadingStreams, downloadMode, App.seriesPick(meta)) { s ->
            pickVideo = null
            if (downloadMode) Downloads.begin(meta, vid, pickTitle, s) else {
                val start = p?.history?.firstOrNull { it.videoID == vid }?.let { if (it.progress < 0.95) it.position else 0.0 } ?: 0.0
                startPlay(PlayRequest(meta, vid, pickTitle, s.url!!, start, StreamPicker.order(streams, StreamPrefs(), App.seriesPick(meta)), p?.stream?.fallback ?: false, s.subs, s))
            }
        } }
    }
}

@Composable
private fun ActionIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, tint: Color = Color.White, onClick: () -> Unit) {
    Column(Modifier.tap { Haptic.tap(); onClick() }, horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(24.dp)); Text(label, color = Color.White, fontSize = 11.sp, modifier = Modifier.padding(top = 3.dp))
    }
}

@Composable
private fun PersonChip(c: CastItem) {
    Column(Modifier.width(84.dp).tap { Nav.push(Route.Person(PersonRef(c.id, c.name, false, c.photo))) }, horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(72.dp).clip(CircleShape).background(Theme.surface), Alignment.Center) { if (c.photo != null) OImage(c.photo, Modifier.fillMaxSize(), 300) else Icon(Icons.Filled.Person, null, tint = Theme.light) }
        Text(c.name, color = Color.White, fontSize = 12.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        if (c.role.isNotEmpty()) Text(c.role, color = Theme.text.copy(alpha = 0.5f), fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun ColumnScope.StreamList(streams: List<StreamItem>, loading: Boolean, download: Boolean, pick: SeriesPick?, onPick: (StreamItem) -> Unit) {
    val ok = StreamPicker.pickFirst(streams.filter { it.playable }, pick)
    val clip = LocalClipboardManager.current
    Text(t("streams"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 18.dp, vertical = 8.dp))
    if (loading) Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { CircularProgressIndicator(color = Color.White) }
    if (!loading && ok.isEmpty()) Text(noSource(), color = Theme.text.copy(alpha = 0.6f), modifier = Modifier.padding(18.dp))
    LazyColumn(Modifier.fillMaxWidth().weight(1f, fill = false)) {
        items(ok) { s ->
            var menu by remember { mutableStateOf(false) }
            Row(Modifier.fillMaxWidth().tapOrHold({ menu = true }) { onPick(s) }.padding(horizontal = 18.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(s.name, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
                    val l = s.info.label; if (l.isNotEmpty()) Text(l, color = Theme.accent, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                    Text(s.detail, color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
                if (download) Icon(Icons.Filled.Download, null, tint = Color.White)
                if (menu) HoldMenu(listOf(MenuItem(tr("Sao chép link luồng", "Copy stream link")) { clip.setText(AnnotatedString(s.url ?: "")); App.showToast(tr("Đã sao chép link luồng", "Stream link copied")) }), { menu = false })
            }
            HorizontalDivider(color = Color.White.copy(alpha = 0.06f))
        }
    }
    Spacer(Modifier.height(24.dp))
}

@Composable
fun PersonScreen(ref: PersonRef, back: () -> Unit) {
    var info by remember { mutableStateOf(PersonInfo(name = ref.name, photo = ref.photo)) }
    var items by remember { mutableStateOf<List<KnownItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var bioOpen by remember { mutableStateOf(false) }
    val lang = App.lang
    LaunchedEffect(ref.id) {
        if (ref.company) { items = withContext(Dispatchers.IO) { TmdbDetail.known(ref, lang) }.let { App.unhidden(it) }.map { KnownItem(it, "", it.yearText?.take(4) ?: "", null) } }
        else withContext(Dispatchers.IO) { TmdbDetail.person(ref, lang) }.let { info = it.first; val keep = App.unhidden(it.second.map { k -> k.meta }).map { m -> m.id }.toSet(); items = it.second.filter { k -> k.meta.id in keep } }
        loading = false
    }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        LazyColumn(Modifier.fillMaxSize().statusBarsPadding(), contentPadding = PaddingValues(top = 60.dp, start = 18.dp, end = 18.dp, bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.Bottom) {
                    Box(Modifier.size(118.dp, 160.dp).clip(RoundedCornerShape(14.dp)).background(if (ref.company) Color.White.copy(alpha = 0.92f) else Theme.surface), Alignment.Center) { if (info.photo != null) { if (ref.company) OImage(info.photo, Modifier.fillMaxSize().padding(14.dp), 500, ContentScale.Fit) else OImage(info.photo, Modifier.fillMaxSize(), 500) } else Icon(if (ref.company) Icons.Filled.Business else Icons.Filled.Person, null, tint = Theme.light) }
                    Column { Text(info.name, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                        if (info.department.isNotEmpty()) Text(info.department, color = Theme.text.copy(alpha = 0.6f), fontSize = 14.sp) }
                }
            }
            if (info.birthday.isNotEmpty()) item { Text(info.birthday + (if (info.place.isNotEmpty()) " · " + info.place else ""), color = Theme.text.copy(alpha = 0.7f), fontSize = 14.sp) }
            if (info.bio.isNotEmpty()) item { Text(info.bio, color = Theme.text.copy(alpha = 0.85f), fontSize = 14.sp, maxLines = if (bioOpen) 200 else 5, overflow = TextOverflow.Ellipsis, modifier = Modifier.tap { bioOpen = !bioOpen }) }
            if (loading) item { Box(Modifier.fillMaxWidth().padding(20.dp), Alignment.Center) { CircularProgressIndicator(color = Color.White) } }
            val pw = (100 * App.posterScale).dp; val cols = maxOf(2, ((Net.ctx.resources.configuration.screenWidthDp - 40 + 10) / (100 * App.posterScale + 10)).toInt())   // same poster size as Home
            items.chunked(cols).forEach { row ->
                item { Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) { row.forEach { k -> Box { PosterCard(k.meta, pw) { Nav.open(it) } } }; repeat(cols - row.size) { Spacer(Modifier.width(pw)) } } }
            }
        }
        Box(Modifier.statusBarsPadding().padding(12.dp).size(38.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.5f)).tap { back() }, Alignment.Center) { Icon(Icons.Filled.ArrowBack, null, tint = Color.White) }
    }
}

/** Trailer full screen inside the app (landscape, black, app player; the YouTube page only when the app player cannot play it). */
@Composable
fun TrailerFullscreen(key: String, onClose: () -> Unit) {
    val ctx = LocalContext.current
    DisposableEffect(Unit) {
        var a: android.content.Context? = ctx; while (a is android.content.ContextWrapper && a !is android.app.Activity) a = a.baseContext
        val act = a as? android.app.Activity; val old = act?.requestedOrientation
        act?.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        onDispose { act?.let { x -> if (old != null) x.requestedOrientation = old } }
    }
    androidx.compose.ui.window.Dialog(onClose, androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        var started by remember { mutableStateOf(false) }; var live by remember { mutableStateOf(true) }
        Box(Modifier.fillMaxSize().background(Color.Black).tap { live = !live }) {
            TrailerExo(key, false, live, { started = true }, onClose, {}, fit = true) {
                onClose(); runCatching { ctx.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("https://www.youtube.com/watch?v=$key")).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) }
            }
            if (!started) CircularProgressIndicator(Modifier.align(Alignment.Center).size(32.dp), Color.White, strokeWidth = 2.dp)
            Box(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(16.dp).size(44.dp).frost(CircleShape, 0.5f).tap { onClose() }, Alignment.Center) { Icon(Icons.Filled.Close, null, tint = Color.White, modifier = Modifier.size(22.dp)) }
        }
    }
}

/** Extra ratings from MDBList (the toggles under Settings > Appearance; needs the user's key): same sources, labels and formats as iOS loadRatings. */
object DetailRatings {
    private val names = linkedMapOf("letterboxd" to "LB", "metacritic" to "MC", "tmdb" to "TMDB", "tomatoes" to "🍅 RT", "tomatoesaudience" to "🍿", "trakt" to "Trakt")
    suspend fun load(imdb: String, series: Boolean): List<Pair<String, String>> {
        val wanted = names.keys.filter { App.prefs.getBoolean("rate_$it", false) }
        val key = App.prefs.getString("mdblistKey", "") ?: ""
        if (wanted.isEmpty() || key.isEmpty() || !imdb.startsWith("tt")) return emptyList()
        val arr = Net.getJson("https://api.mdblist.com/imdb/${if (series) "show" else "movie"}/$imdb?apikey=$key")?.optJSONArray("ratings") ?: return emptyList()
        val out = mutableListOf<Pair<String, String>>()
        for ((k, n) in names) {
            if (k !in wanted) continue
            val r = (0 until arr.length()).mapNotNull { arr.optJSONObject(it) }.firstOrNull { it.optString("source") == k } ?: continue
            val v = r.optDouble("value", 0.0); if (v <= 0) continue
            out += n to (if (k == "letterboxd" || k == "tmdb") "%.1f".format(java.util.Locale.US, v) else Math.round(v).toInt().toString() + "%")
        }
        return out
    }
}
