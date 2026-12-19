package app.orbo.android

import android.view.TextureView
import androidx.annotation.OptIn
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

/**
 * Trailers played by the app's own player (Cane 19/12): the YouTube page stopped mid-trailer and went black, and its first trailer
 * had no sound. The video's file addresses come from YouTube's player API as the VR app asks for them (no page, no ads, no overlays);
 * ExoPlayer then plays the best H.264 video up to 1080p together with the best AAC audio, to the end, with sound. If anything fails
 * before the first frame, [TrailerView] falls back to the YouTube page.
 */
object TrailerStreams {
    class Pick(val video: String, val audio: String, val w: Int, val h: Int)
    private const val VER = "1.65.10"
    const val UA = "com.google.android.apps.youtube.vr.oculus/$VER (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    private val memo = HashMap<String, Pair<Long, Pick>>()
    private val failed = HashSet<String>()
    fun markFailed(key: String) { synchronized(failed) { failed.add(key) } }
    fun didFail(key: String) = synchronized(failed) { key in failed }

    suspend fun get(key: String): Pick? = withContext(Dispatchers.IO) {
        synchronized(memo) { memo[key]?.takeIf { System.currentTimeMillis() - it.first < 3_600_000 }?.second }?.let { return@withContext it }
        runCatching {
            val body = JSONObject().put("videoId", key).put("contentCheckOk", true).put("racyCheckOk", true)
                .put("context", JSONObject().put("client", JSONObject().put("clientName", "ANDROID_VR").put("clientVersion", VER)
                    .put("deviceMake", "Oculus").put("deviceModel", "Quest 3").put("androidSdkVersion", 32).put("userAgent", UA)
                    .put("osName", "Android").put("osVersion", "12L").put("hl", "en").put("gl", "US")))
            val req = Request.Builder().url("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
                .header("User-Agent", UA).header("X-YouTube-Client-Name", "28").header("X-YouTube-Client-Version", VER)
                .post(body.toString().toRequestBody("application/json".toMediaType())).build()
            val j = Net.client.newCall(req).execute().use { r -> if (!r.isSuccessful) return@runCatching null; JSONObject(r.body?.string() ?: return@runCatching null) }
            if (j.optJSONObject("playabilityStatus")?.optString("status") != "OK") return@runCatching null
            val fmts = j.optJSONObject("streamingData")?.optJSONArray("adaptiveFormats") ?: return@runCatching null
            var v: JSONObject? = null; var a: JSONObject? = null
            for (i in 0 until fmts.length()) {
                val f = fmts.getJSONObject(i); val mime = f.optString("mimeType"); if (!f.has("url")) continue
                if (mime.startsWith("video/mp4") && "avc1" in mime) {
                    val hh = f.optInt("height"); if (hh > 1080) continue
                    if (v == null || hh > v.optInt("height") || (hh == v.optInt("height") && f.optInt("bitrate") > v.optInt("bitrate"))) v = f
                } else if (mime.startsWith("audio/mp4")) {
                    if (a == null || f.optInt("bitrate") > a.optInt("bitrate")) a = f
                }
            }
            if (v == null || a == null) null
            else Pick(v.getString("url"), a.getString("url"), v.optInt("width", 1920), v.optInt("height", 1080))
        }.getOrNull()?.also { p -> synchronized(memo) { if (memo.size > 60) memo.clear(); memo[key] = System.currentTimeMillis() to p } }
    }
}

/**
 * The app-player trailer in a [bw] x [bh] dp box. [zoomBars]: a 21:9 picture with black bars inside the file is enlarged so the
 * picture itself covers the box (bars outside, nothing of the picture cut when the box has the picture's own shape); off = the
 * whole file covers the box. [onFail] = nothing could be played (the caller uses the YouTube page instead).
 */
@OptIn(UnstableApi::class)
@Composable
fun TrailerExo(key: String, zoomBars: Boolean, live: Boolean, onPlaying: () -> Unit, onEnded: () -> Unit, onFail: () -> Unit) {
    val ctx = LocalContext.current
    var pick by remember(key) { mutableStateOf<TrailerStreams.Pick?>(null) }
    var aspect by remember(key) { mutableFloatStateOf(16f / 9f) }
    var vid by remember(key) { mutableStateOf<VideoSize?>(null) }
    val playCb = rememberUpdatedState(onPlaying); val endCb = rememberUpdatedState(onEnded); val failCb = rememberUpdatedState(onFail)
    LaunchedEffect(key) {
        if (zoomBars) aspect = TrailerAspect.of(key)
        pick = TrailerStreams.get(key) ?: run { TrailerStreams.markFailed(key); failCb.value(); null }
    }
    val p = pick ?: return
    val player = remember(key, p) {
        val http = DefaultHttpDataSource.Factory().setUserAgent(TrailerStreams.UA).setAllowCrossProtocolRedirects(true)
        ExoPlayer.Builder(ctx).build().apply {
            setMediaSource(MergingMediaSource(
                ProgressiveMediaSource.Factory(http).createMediaSource(MediaItem.fromUri(p.video)),
                ProgressiveMediaSource.Factory(http).createMediaSource(MediaItem.fromUri(p.audio))))
            volume = 1f; playWhenReady = false   // waits on its first frame; sound and motion start only when it is shown (Cane 19/12: sound came before the picture)
            prepare(); seekTo(4000)   // same start as before: skips studio logos
        }
    }
    var shown by remember(key) { mutableStateOf(false) }
    DisposableEffect(player) {
        val l = object : Player.Listener {
            override fun onRenderedFirstFrame() { if (!shown) { shown = true; playCb.value() } }
            override fun onVideoSizeChanged(s: VideoSize) { if (s.width > 0 && s.height > 0) vid = s }
            override fun onPlayerError(e: PlaybackException) { if (shown) endCb.value() else { TrailerStreams.markFailed(key); failCb.value() } }
            override fun onPlaybackStateChanged(st: Int) { if (st == Player.STATE_ENDED) endCb.value() }
        }
        player.addListener(l)
        onDispose { player.removeListener(l); player.release() }
    }
    LaunchedEffect(shown, live) { if (shown && live) player.play() else if (!live) player.pause() }
    // ~2 s before the end: back to the picture (no last black frames); nothing after 12 s = the YouTube page instead
    LaunchedEffect(player) {
        var waited = 0
        while (true) {
            delay(500); waited += 500
            if (!shown && waited > 12_000) { TrailerStreams.markFailed(key); failCb.value(); break }
            val d = player.duration
            if (shown && d > 10_000 && player.currentPosition > 1000 && d - player.currentPosition < 2000) { player.pause(); endCb.value(); break }
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize().clipToBounds(), contentAlignment = Alignment.Center) {
        val bw = maxWidth.value; val bh = maxHeight.value
        val va = vid?.let { it.width.toFloat() * it.pixelWidthHeightRatio / it.height } ?: (p.w.toFloat() / p.h)
        // width of the whole video frame: cover the box with the picture (zoomBars) or with the frame
        val wv = if (zoomBars) maxOf(bw, bh * maxOf(aspect, va), bh * va) else maxOf(bw, bh * va)
        AndroidView({ c -> TextureView(c).also { player.setVideoTextureView(it) } }, Modifier.requiredSize(wv.dp, (wv / va).dp))
    }
}
