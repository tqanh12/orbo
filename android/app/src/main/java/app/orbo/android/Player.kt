package app.orbo.android

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.WindowManager
import androidx.annotation.OptIn
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.*
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.*

private fun subMime(u: String) = when { u.substringBefore("?").endsWith(".vtt") -> MimeTypes.TEXT_VTT; u.substringBefore("?").endsWith(".ass") || u.substringBefore("?").endsWith(".ssa") -> MimeTypes.TEXT_SSA; else -> MimeTypes.APPLICATION_SUBRIP }
private fun clock(ms: Long): String { val s = (ms / 1000).toInt().coerceAtLeast(0); return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60) }

@OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(req: PlayRequest, onExit: () -> Unit) {
    val ctx = LocalContext.current; val act = ctx as Activity
    val scope = rememberCoroutineScope()
    val p = App.current
    var cur by remember { mutableStateOf(req) }
    var streamIdx by remember { mutableIntStateOf(0) }
    var subs by remember { mutableStateOf<List<SubItem>>(emptyList()) }
    var controls by remember { mutableStateOf(true) }
    var playing by remember { mutableStateOf(true) }
    var pos by remember { mutableLongStateOf(0L) }; var dur by remember { mutableLongStateOf(0L) }
    var buffering by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var panel by remember { mutableStateOf<String?>(null) }
    var seeking by remember { mutableStateOf<Float?>(null) }
    var hint by remember { mutableStateOf<String?>(null) }
    var fit by remember { mutableStateOf(true) }
    var speed by remember { mutableFloatStateOf(1f) }
    var tick by remember { mutableIntStateOf(0) }

    // orientation + immersive
    DisposableEffect(Unit) {
        act.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        act.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val c = WindowInsetsControllerCompat(act.window, act.window.decorView); c.hide(WindowInsetsCompat.Type.systemBars()); c.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        onDispose { act.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED; act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON); c.show(WindowInsetsCompat.Type.systemBars()) }
    }

    val player = remember {
        val http = DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(true).setUserAgent("Orbo/1.0")
        ExoPlayer.Builder(ctx).setMediaSourceFactory(DefaultMediaSourceFactory(http)).build().apply { playWhenReady = true }
    }
    DisposableEffect(Unit) { onDispose { player.release() } }

    // subtitles: stream's own + subtitle addons, filtered/ordered by the profile's languages
    LaunchedEffect(cur.videoID) {
        val prefs = p?.subPriority ?: emptyList()
        fun rank(l: String) = prefs.indexOfFirst { Langs.matches(l, it) }
        val net = if (cur.offline) emptyList() else withContext(Dispatchers.IO) { runCatching { AddonClient.subtitles(App.addons, cur.meta.type, cur.videoID) }.getOrDefault(emptyList()) }
        val all = (cur.extraSubs + net).filter { !it.bitmap }
        val use = if (p?.onlyPreferredSubs == true || prefs.isNotEmpty()) all.filter { rank(it.lang) >= 0 } else all
        val best = use.sortedBy { rank(it.lang).let { r -> if (r < 0) 99 else r } }.distinctBy { rank(it.lang) }.take(4)
        subs = best
    }

    fun load(r: PlayRequest, keepPos: Long? = null) {
        val items = subs.map { s -> MediaItem.SubtitleConfiguration.Builder(android.net.Uri.parse(s.url)).setMimeType(subMime(s.url)).setLanguage(s.lang).setLabel(Langs.name(s.lang)).build() }
        val mi = MediaItem.Builder().setUri(r.url).setSubtitleConfigurations(items).build()
        player.setMediaItem(mi, keepPos ?: (r.start * 1000).toLong()); player.prepare(); player.playWhenReady = true
    }
    var loadedKey by remember { mutableStateOf("") }
    LaunchedEffect(cur.url, subs.size) {
        val k = cur.url + "|" + subs.size
        if (k != loadedKey) { loadedKey = k; load(cur, if (loadedKey.isNotEmpty() && player.currentPosition > 0) player.currentPosition else null) }
    }

    // first matching sub on by default
    LaunchedEffect(subs) {
        val first = subs.firstOrNull()
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setPreferredTextLanguage(first?.lang).setIgnoredTextSelectionFlags(0)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, first == null || p?.autoSubs == false).build()
    }

    DisposableEffect(player) {
        val l = object : Player.Listener {
            override fun onIsPlayingChanged(b: Boolean) { playing = b }
            override fun onPlaybackStateChanged(s: Int) { buffering = s == Player.STATE_BUFFERING; if (s == Player.STATE_READY) dur = player.duration.coerceAtLeast(0); if (s == Player.STATE_ENDED) { App.record(cur.meta, cur.videoID, dur / 1000.0, dur / 1000.0); onExit() } }
            override fun onPlayerError(e: PlaybackException) {
                val next = cur.streams.filter { it.playable }.getOrNull(streamIdx + 1)
                if (cur.fallback && next != null) { streamIdx++; cur = cur.copy(url = next.url!!, extraSubs = next.subs, chosen = next); App.rememberLink(cur.videoID, cur.url); App.showToast(tr("Nguồn lỗi, thử nguồn khác", "Source failed, trying another")) }
                else error = e.errorCodeName
            }
        }
        player.addListener(l); onDispose { player.removeListener(l) }
    }

    // progress ticker + save
    LaunchedEffect(Unit) {
        var n = 0
        while (true) { delay(500); pos = player.currentPosition; if (player.duration > 0) dur = player.duration; tick++
            if (++n % 20 == 0 && dur > 0 && pos > 5000) App.record(cur.meta, cur.videoID, pos / 1000.0, dur / 1000.0) }
    }
    DisposableEffect(Unit) { onDispose { if (dur > 0 && player.currentPosition > 5000) App.record(cur.meta, cur.videoID, player.currentPosition / 1000.0, dur / 1000.0); App.scope.launch(Dispatchers.IO) { runCatching { App.flushHistory() } } } }
    LaunchedEffect(controls, playing, panel, tick / 6) { if (controls && playing && panel == null) { delay(3500); controls = false } }

    // next episode
    val nextEp = remember(cur.videoID) { if (!cur.meta.isSeries) null else cur.meta.videos?.sortedWith(compareBy({ if (it.season == 0) 999 else it.season }, { it.episode }))?.let { l -> val i = l.indexOfFirst { it.id == cur.videoID }; if (i >= 0) l.getOrNull(i + 1) else null } }
    fun playNext(v: Video) { scope.launch {
        App.record(cur.meta, cur.videoID, dur / 1000.0, dur / 1000.0)
        val prefs = p?.stream ?: StreamPrefs()
        val all = withContext(Dispatchers.IO) { collectStreams(App.addons, cur.meta.type, v.id, prefs.timeout) }
        val ranked = StreamPicker.order(all, prefs); val f = ranked.firstOrNull() ?: return@launch
        streamIdx = 0; cur = PlayRequest(cur.meta, v.id, "${cur.meta.name} · S${v.season}E${v.episode}", f.url!!, 0.0, ranked, prefs.fallback, f.subs, f); App.rememberLink(v.id, f.url)
    } }

    fun exit() { onExit() }
    BackHandler { if (panel != null) panel = null else exit() }

    Box(Modifier.fillMaxSize().background(Color.Black)
        .pointerInput(Unit) { detectTapGestures(onTap = { controls = !controls }, onDoubleTap = { o ->
            val left = o.x < size.width / 2; player.seekTo((player.currentPosition + if (left) -10_000 else 10_000).coerceAtLeast(0)); hint = if (left) "−10" else "+10"; Haptic.tick() }) }
        .pointerInput(Unit) { detectVerticalDragGestures { change, dy ->
            val right = change.position.x > size.width / 2
            if (right) { val am = ctx.getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager; if (kotlin.math.abs(dy) > 8) { am.adjustStreamVolume(android.media.AudioManager.STREAM_MUSIC, if (dy < 0) android.media.AudioManager.ADJUST_RAISE else android.media.AudioManager.ADJUST_LOWER, 0); hint = tr("Âm lượng ", "Volume ") + (am.getStreamVolume(android.media.AudioManager.STREAM_MUSIC) * 100 / am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)) + "%" } }
            else { val lp = act.window.attributes; val b = ((if (lp.screenBrightness < 0) 0.5f else lp.screenBrightness) - dy / 1200f).coerceIn(0.02f, 1f); lp.screenBrightness = b; act.window.attributes = lp; hint = tr("Độ sáng ", "Brightness ") + (b * 100).toInt() + "%" }
        } }) {
        AndroidView({ c -> PlayerView(c).apply { useController = false; this.player = player; setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
            subtitleView?.setApplyEmbeddedStyles(true); subtitleView?.setFractionalTextSize(0.0533f) } }, Modifier.fillMaxSize(), update = { it.resizeMode = if (fit) AspectRatioFrameLayout.RESIZE_MODE_FIT else AspectRatioFrameLayout.RESIZE_MODE_ZOOM })
        if (buffering && error == null) CircularProgressIndicator(Modifier.align(Alignment.Center).size(44.dp), Color.White, strokeWidth = 3.dp)
        hint?.let { h -> Text(h, color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold, modifier = Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = 0.6f), androidx.compose.foundation.shape.RoundedCornerShape(12.dp)).padding(14.dp)); LaunchedEffect(h, tick / 4) { delay(900); hint = null } }
        error?.let { e -> Column(Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = 0.8f), androidx.compose.foundation.shape.RoundedCornerShape(16.dp)).padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(tr("Không phát được", "Can't play this") + " ($e)", color = Color.White); Spacer(Modifier.height(10.dp)); Capsule(tr("Đóng", "Close")) { exit() } } }

        if (controls && error == null) {
            Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.35f)))
            Row(Modifier.align(Alignment.TopStart).fillMaxWidth().statusBarsPadding().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Close, null, tint = Color.White, modifier = Modifier.size(28.dp).tap { exit() })
                Text(cur.title, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, modifier = Modifier.padding(horizontal = 16.dp).weight(1f))
                Icon(if (fit) Icons.Filled.FitScreen else Icons.Filled.AspectRatio, null, tint = Color.White, modifier = Modifier.size(26.dp).tap { fit = !fit })
                Spacer(Modifier.width(18.dp))
                Icon(Icons.Filled.Speed, null, tint = Color.White, modifier = Modifier.size(26.dp).tap { panel = "speed" })
                Spacer(Modifier.width(18.dp))
                Icon(Icons.Filled.Subtitles, null, tint = Color.White, modifier = Modifier.size(26.dp).tap { panel = "subs" })
                Spacer(Modifier.width(18.dp))
                Icon(Icons.Filled.Audiotrack, null, tint = Color.White, modifier = Modifier.size(26.dp).tap { panel = "audio" })
            }
            Row(Modifier.align(Alignment.Center), horizontalArrangement = Arrangement.spacedBy(48.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Replay10, null, tint = Color.White, modifier = Modifier.size(44.dp).tap { player.seekTo((player.currentPosition - 10_000).coerceAtLeast(0)); Haptic.tick() })
                Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(64.dp).tap { if (player.isPlaying) player.pause() else player.play(); Haptic.tap() })
                Icon(Icons.Filled.Forward10, null, tint = Color.White, modifier = Modifier.size(44.dp).tap { player.seekTo(player.currentPosition + 10_000); Haptic.tick() })
            }
            Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding().padding(horizontal = 24.dp, vertical = 14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(clock(((seeking ?: (if (dur > 0) pos.toFloat() / dur else 0f)) * dur).toLong()), color = Color.White, fontSize = 12.sp)
                    Slider(seeking ?: (if (dur > 0) pos.toFloat() / dur else 0f), { seeking = it }, Modifier.weight(1f).padding(horizontal = 8.dp), onValueChangeFinished = { seeking?.let { player.seekTo((it * dur).toLong()) }; seeking = null },
                        colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f)))
                    Text("-" + clock((dur - pos).coerceAtLeast(0)), color = Color.White, fontSize = 12.sp)
                }
                if (nextEp != null) Row(Modifier.align(Alignment.End).padding(top = 4.dp).background(Color.White.copy(alpha = 0.18f), androidx.compose.foundation.shape.CircleShape).tap { playNext(nextEp) }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.SkipNext, null, tint = Color.White, modifier = Modifier.size(20.dp)); Text(" " + t("nextEpisode"), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
        if (panel != null) {
            Box(Modifier.matchParentSize().tap { panel = null })
            Column(Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(280.dp).background(Color(0xE60B0F35)).statusBarsPadding().padding(16.dp)) {
                val opts: List<Pair<String, () -> Unit>> = when (panel) {
                    "speed" -> listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 2f).map { s -> (if (s == speed) "✓ " else "") + s + "x" to { speed = s; player.setPlaybackSpeed(s); panel = null } }
                    "subs" -> listOf(t("off") to { player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build(); panel = null }) +
                        player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }.mapIndexed { i, g -> (g.mediaTrackGroup.getFormat(0).let { f -> f.label ?: Langs.name(f.language ?: "") .ifEmpty { "#${i + 1}" } }) to {
                            player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false).setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, 0)).build(); panel = null } }
                    else -> player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }.mapIndexed { i, g -> (g.mediaTrackGroup.getFormat(0).let { f -> (f.label ?: Langs.name(f.language ?: "").ifEmpty { "#${i + 1}" }) + (if (g.isSelected) " ✓" else "") }) to {
                        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, 0)).build(); panel = null } }
                }
                if (opts.isEmpty()) Text(tr("Không có", "None"), color = Color.White.copy(alpha = 0.6f))
                opts.forEach { (l, a) -> Text(l, color = Color.White, fontSize = 16.sp, modifier = Modifier.fillMaxWidth().tap { Haptic.select(); a() }.padding(vertical = 12.dp)) }
            }
        }
    }
}
