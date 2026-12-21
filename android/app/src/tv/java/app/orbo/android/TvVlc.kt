package app.orbo.android

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.delay
import org.videolan.libvlc.LibVLC
import org.videolan.libvlc.Media
import org.videolan.libvlc.MediaPlayer
import org.videolan.libvlc.util.VLCVideoLayout

/**
 * libVLC as the second TV player (APP_SPEC 16.12), like Stremio's "VLC": used when ExoPlayer shows no picture (some boxes, e.g. Xiaomi TV Box 3S)
 * or when Settings > Playback > Player is "VLC". Basic on purpose: play / pause, seek, audio + subtitle track, progress saved to the history.
 */
object TvVlc {
    /** Players that fell back to VLC: identity of the PlayRequest -> position (s) to resume at. */
    private val fallback = mutableStateMapOf<Int, Double>()
    fun mode() = App.prefs.getString("tvPlayer", "auto") ?: "auto"
    fun take(req: PlayRequest, pos: Double) { fallback[System.identityHashCode(req)] = pos }
    /** Start position when this request plays in VLC, else null (ExoPlayer). */
    fun startFor(req: PlayRequest): Double? = fallback[System.identityHashCode(req)] ?: if (mode() == "vlc") req.start else null
}

@Composable
fun TvVlcPlayer(req: PlayRequest, onExit: () -> Unit) {
    val ctx = LocalContext.current
    val lib = remember { LibVLC(ctx, arrayListOf("--network-caching=4000", "--no-drop-late-frames", "--no-skip-frames", "--audio-time-stretch")) }
    val mp = remember { MediaPlayer(lib) }
    val layout = remember { VLCVideoLayout(ctx) }
    var playing by remember { mutableStateOf(true) }
    var pos by remember { mutableLongStateOf(0L) }
    var len by remember { mutableLongStateOf(0L) }
    var hud by remember { mutableStateOf<String?>(null) }
    var showBar by remember { mutableStateOf(false) }
    val fr = remember { FocusRequester() }
    fun save() { if (len > 0) App.record(req.meta, req.videoID, pos / 1000.0, len / 1000.0) }
    DisposableEffect(Unit) {
        mp.attachViews(layout, null, true, false)
        val m = Media(lib, Uri.parse(req.url))
        m.addOption(":http-user-agent=Orbo/1.0"); m.addOption(":network-caching=4000")
        if (req.start > 5) m.addOption(":start-time=${req.start.toLong()}")
        mp.media = m; m.release()
        // the first external subtitle in a preferred language; embedded tracks stay selectable with ▼
        val prio = App.current?.subPriority?.filter { it != "unknown" } ?: emptyList()
        req.extraSubs.firstOrNull { s -> s.url.startsWith("http") && prio.any { Langs.matches(s.lang, it) } }?.let { runCatching { mp.addSlave(org.videolan.libvlc.interfaces.IMedia.Slave.Type.Subtitle, Uri.parse(it.url), true) } }
        mp.play()
        onDispose { save(); runCatching { mp.stop(); mp.detachViews(); mp.release(); lib.release() } }
    }
    LaunchedEffect(Unit) { delay(80); runCatching { fr.requestFocus() }; var n = 0
        while (true) { delay(500); pos = mp.time.coerceAtLeast(0); len = mp.length.coerceAtLeast(0); playing = mp.isPlaying; if (++n % 40 == 0) save() } }
    LaunchedEffect(hud) { if (hud != null) { delay(2200); hud = null } }
    LaunchedEffect(showBar, pos) { if (showBar) { delay(3500); showBar = false } }
    BackHandler { onExit() }
    fun seek(ms: Long) { mp.time = (mp.time + ms).coerceAtLeast(0); showBar = true }
    fun cycleAudio() { val t = mp.audioTracks?.filter { it.id >= 0 } ?: return; if (t.size < 2) { hud = tr("Chỉ có một âm thanh", "Only one audio track"); return }
        val n = t[(t.indexOfFirst { it.id == mp.audioTrack } + 1) % t.size]; mp.audioTrack = n.id; hud = n.name }
    fun cycleSub() { val t = mp.spuTracks ?: return; if (t.isEmpty()) { hud = tr("Không có phụ đề", "No subtitles"); return }
        val i = t.indexOfFirst { it.id == mp.spuTrack }; val n = if (i + 1 >= t.size) null else t[i + 1]
        mp.spuTrack = n?.id ?: -1; hud = n?.name ?: tr("Tắt phụ đề", "Subtitles off") }
    Box(Modifier.fillMaxSize().background(Color.Black).focusRequester(fr).focusable().onPreviewKeyEvent { e ->
        if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
        when (e.key) {
            Key.DirectionCenter, Key.Enter, Key.NumPadEnter, Key.MediaPlayPause, Key.Spacebar -> { if (mp.isPlaying) mp.pause() else mp.play(); showBar = true; true }
            Key.MediaPlay -> { mp.play(); true }
            Key.MediaPause -> { mp.pause(); showBar = true; true }
            Key.DirectionLeft, Key.MediaRewind -> { seek(-10_000); true }
            Key.DirectionRight, Key.MediaFastForward -> { seek(10_000); true }
            Key.DirectionUp -> { cycleAudio(); true }
            Key.DirectionDown -> { cycleSub(); true }
            else -> false
        }
    }) {
        AndroidView({ layout }, Modifier.fillMaxSize())
        hud?.let { Text2(it, Modifier.align(Alignment.TopCenter).padding(top = 40.dp)) }
        if (showBar || !playing) Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 60.dp, vertical = 18.dp)) {
            Text2(req.title)
            Box(Modifier.fillMaxWidth().padding(vertical = 10.dp).height(4.dp).background(Color.White.copy(alpha = 0.25f))) {
                Box(Modifier.fillMaxWidth(if (len > 0) (pos.toFloat() / len).coerceIn(0f, 1f) else 0f).fillMaxHeight().background(Color.White))
            }
            Text2("${fmt(pos)} / ${fmt(len)}   ·   ▲ ${tr("âm thanh", "audio")}   ▼ ${tr("phụ đề", "subtitles")}   ◀ ▶ 10s", Modifier.alpha(0.7f))
        }
    }
}

private fun fmt(ms: Long): String { val s = ms / 1000; return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s % 3600 / 60, s % 60) else "%d:%02d".format(s / 60, s % 60) }

@Composable
private fun Text2(s: String, modifier: Modifier = Modifier) = androidx.compose.material3.Text(s, color = Color.White, fontSize = 18.sp, modifier = modifier.background(Color.Transparent))
