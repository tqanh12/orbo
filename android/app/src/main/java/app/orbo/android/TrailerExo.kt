package app.orbo.android

import android.view.TextureView
import androidx.annotation.OptIn
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.background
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
/** Settings > Playback "Trailer diagnostics" (key tvTrailerDebug, off): a small line on the trailer says which player runs it and why (Cane 19/12). */
object TrailerDebug {
    var on by mutableStateOf(false)   // not in Settings any more (Cane 20/12: a test tool, not for users); set true in code to debug
    val why = java.util.concurrent.ConcurrentHashMap<String, String>()   // key -> why the app player was not used
    val client = java.util.concurrent.ConcurrentHashMap<String, String>()   // key -> which YouTube app identity got the files
}

/** The trailer key of a TMDB detail, remembering which title it belongs to (the IMDb trailer is looked up by title). */
fun trailerKeyOf(d: TmdbInfo?, imdb: String): String? = d?.trailers?.firstOrNull()?.key?.also { if (imdb.startsWith("tt")) TrailerStreams.imdbOf[it] = imdb }

object TrailerStreams {
    class Pick(val video: String, val audio: String?, val w: Int, val h: Int, val ua: String, val client: String, val thumbShare: Float? = null)
    /** One YouTube app identity asked for the file addresses. Tried in order: YouTube started answering the VR app with
     *  "Sign in to confirm you're not a bot" (LOGIN_REQUIRED, Cane's TV 19/12), the Android app still gets ready-to-play urls. */
    private class Client(val name: String, val id: String, val ver: String, val ua: String, val extra: JSONObject.() -> Unit)
    private val clients = listOf(
        // tested from Cane's home network 20/12: IOS + ANDROID files play to the end; ANDROID_VR files 403 in the middle
        Client("IOS", "5", "20.10.4", "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)") {
            put("deviceMake", "Apple"); put("deviceModel", "iPhone16,2"); put("osName", "iPhone"); put("osVersion", "18.3.2.22D82") },
        Client("ANDROID", "3", "20.10.38", "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip") {
            put("androidSdkVersion", 34); put("osName", "Android"); put("osVersion", "14") },
        Client("ANDROID_VR", "28", "1.65.10", "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip") {
            put("deviceMake", "Oculus"); put("deviceModel", "Quest 3"); put("androidSdkVersion", 32); put("osName", "Android"); put("osVersion", "12L") },
    )
    const val UA = "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"
    private val memo = HashMap<String, Pair<Long, Pick>>()
    private val failed = HashSet<String>()
    fun markFailed(key: String, why: String = "?") { synchronized(failed) { failed.add(key) }; TrailerDebug.why.putIfAbsent(key, why) }
    fun didFail(key: String) = synchronized(failed) { key in failed }

    /** A visitor id from YouTube (like a fresh browser gets), sent with every ask; kept for the app's run. */
    /** YouTube key -> IMDb id of its title (filled where the keys are looked up, [trailerKeyOf]). */
    val imdbOf = java.util.concurrent.ConcurrentHashMap<String, String>()

    /** IMDb's own trailer file for the title (Cane's TV 20/12: YouTube refused every app identity, bot check / 403). A plain mp4 on
     *  IMDb's video servers, up to 1080p, no ads, no bot check. Same query as IMDb's site (graphql, latestTrailer). */
    private fun askImdb(imdb: String): Result<Pick> {
        val q = "query T(\$id: ID!) { title(id: \$id) { latestTrailer { thumbnail { url } playbackURLs { displayName { value } videoMimeType url } } } }"
        val body = JSONObject().put("operationName", "T").put("query", q).put("variables", JSONObject().put("id", imdb))
        val req = Request.Builder().url("https://api.graphql.imdb.com/").header("x-imdb-client-name", "imdb-web-next-localized")   // the a2z host answers 403 (tested from Cane's home network 20/12)
            .header("User-Agent", BROWSER_UA).post(body.toString().toRequestBody("application/json".toMediaType())).build()
        val j = Net.client.newCall(req).execute().use { r -> if (!r.isSuccessful) return Result.failure(Exception("HTTP ${r.code}")); JSONObject(r.body?.string() ?: "{}") }
        val tr = j.optJSONObject("data")?.optJSONObject("title")?.optJSONObject("latestTrailer")
        val urls = tr?.optJSONArray("playbackURLs") ?: return Result.failure(Exception("no trailer"))
        // IMDb's thumbnail is a frame of this file: its black bars tell the picture's shape before anything plays
        val thumb = tr.optJSONObject("thumbnail")?.optString("url")?.takeIf { it.startsWith("http") }?.let { u ->
            runCatching { Net.client.newCall(Request.Builder().url(u.replace(Regex("\\._V1_.*\\.jpg$"), "._V1_SX480_.jpg")).build()).execute().use { r ->
                r.body?.byteStream()?.let { android.graphics.BitmapFactory.decodeStream(it) } } }.getOrNull()
                ?.let { b -> TrailerAspect.pictureShare(b).also { b.recycle() } } }
        var best: Pair<Int, String>? = null
        for (i in 0 until urls.length()) {
            val u = urls.getJSONObject(i); if (u.optString("videoMimeType") != "MP4") continue
            val name = u.optJSONObject("displayName")?.optString("value") ?: ""
            val h = Regex("(\\d{3,4})p").find(name)?.groupValues?.get(1)?.toIntOrNull() ?: (if (name.equals("SD", true)) 480 else 0)
            if (h > 1080) continue
            if (best == null || h > best.first) best = h to u.optString("url")
        }
        val b = best ?: return Result.failure(Exception("no mp4"))
        val hh = if (b.first > 0) b.first else 1080
        return Result.success(Pick(b.second, null, hh * 16 / 9, hh, BROWSER_UA, "IMDb", thumb))
    }
    private const val BROWSER_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    @Volatile private var visitor: String? = null
    private fun visitorData(): String? {
        visitor?.let { return it }
        return runCatching {
            val body = JSONObject().put("context", JSONObject().put("client", JSONObject().put("clientName", "WEB").put("clientVersion", "2.20241126.01.00").put("hl", "en").put("gl", "US")))
            val req = Request.Builder().url("https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false")
                .post(body.toString().toRequestBody("application/json".toMediaType())).build()
            Net.client.newCall(req).execute().use { r -> JSONObject(r.body?.string() ?: "{}").optJSONObject("responseContext")?.optString("visitorData")?.takeIf { it.isNotEmpty() } }
        }.getOrNull()?.also { visitor = it }
    }

    /** Files for [key] from the first app identity not in [skip] that gets them. A client whose files the player could not play
     *  (403, nothing after 12 s) is skipped on the next try (Cane's TV 19/12: Android client files answered 403). */
    suspend fun get(key: String, skip: Set<String> = emptySet()): Pick? = withContext(Dispatchers.IO) {
        synchronized(memo) { memo[key]?.takeIf { System.currentTimeMillis() - it.first < 3_600_000 && it.second.client !in skip }?.second }?.let { return@withContext it }
        val whys = mutableListOf<String>()
        val imdb = imdbOf[key]
        if (imdb != null && "IMDb" !in skip) {
            val p = runCatching { askImdb(imdb) }.getOrElse { Result.failure(it) }
            p.getOrNull()?.let { pk -> TrailerDebug.why.remove(key); TrailerDebug.client[key] = "IMDb"
                synchronized(memo) { if (memo.size > 60) memo.clear(); memo[key] = System.currentTimeMillis() to pk }; return@withContext pk }
            whys += "IMDb: " + (p.exceptionOrNull()?.message?.take(70) ?: "?")
        }
        val vd = visitorData()
        for (c in clients) {
            if (c.name in skip) continue
            val p = runCatching { ask(key, c, vd) }.getOrElse { Result.failure(it) }
            p.getOrNull()?.let { pk -> TrailerDebug.why.remove(key); TrailerDebug.client[key] = c.name
                synchronized(memo) { if (memo.size > 60) memo.clear(); memo[key] = System.currentTimeMillis() to pk }; return@withContext pk }
            whys += c.name + ": " + (p.exceptionOrNull()?.message?.take(70) ?: "?")
        }
        TrailerDebug.why[key] = (listOfNotNull(TrailerDebug.why[key]?.takeIf { skip.isNotEmpty() }) + whys).joinToString(" | ")
        null
    }

    private fun ask(key: String, c: Client, vd: String?): Result<Pick> {
        val client = JSONObject().put("clientName", c.name).put("clientVersion", c.ver).put("userAgent", c.ua).put("hl", "en").put("gl", "US").apply(c.extra)
        if (vd != null) client.put("visitorData", vd)
        val body = JSONObject().put("videoId", key).put("contentCheckOk", true).put("racyCheckOk", true).put("context", JSONObject().put("client", client))
        val rb = Request.Builder().url("https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
            .header("User-Agent", c.ua).header("X-YouTube-Client-Name", c.id).header("X-YouTube-Client-Version", c.ver)
        if (vd != null) rb.header("X-Goog-Visitor-Id", vd)
        val j = Net.client.newCall(rb.post(body.toString().toRequestBody("application/json".toMediaType())).build()).execute().use { r ->
            if (!r.isSuccessful) return Result.failure(Exception("HTTP ${r.code}")); JSONObject(r.body?.string() ?: "{}") }
        val ps = j.optJSONObject("playabilityStatus")
        if (ps?.optString("status") != "OK") return Result.failure(Exception("${ps?.optString("status")} ${ps?.optString("reason")}"))
        val fmts = j.optJSONObject("streamingData")?.optJSONArray("adaptiveFormats") ?: return Result.failure(Exception("no adaptiveFormats"))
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
        if (v == null || a == null) return Result.failure(Exception("no " + (if (v == null) "H.264 video" else "audio") + " with url"))
        return Result.success(Pick(v.getString("url"), a.getString("url"), v.optInt("width", 1920), v.optInt("height", 1080), c.ua, c.name))
    }
}

/**
 * The app-player trailer in a [bw] x [bh] dp box. [zoomBars]: a 21:9 picture with black bars inside the file is enlarged so the
 * picture itself covers the box (bars outside, nothing of the picture cut when the box has the picture's own shape); off = the
 * whole file covers the box. [onFail] = nothing could be played (the caller uses the YouTube page instead).
 */
@OptIn(UnstableApi::class)
@Composable
fun TrailerExo(key: String, zoomBars: Boolean, live: Boolean, onPlaying: () -> Unit, onEnded: () -> Unit, onAspect: (Float) -> Unit, onFail: () -> Unit, fit: Boolean = false) {
    val ctx = LocalContext.current
    var pick by remember(key) { mutableStateOf<TrailerStreams.Pick?>(null) }
    var aspect by remember(key) { mutableFloatStateOf(16f / 9f) }
    var vid by remember(key) { mutableStateOf<VideoSize?>(null) }
    val playCb = rememberUpdatedState(onPlaying); val endCb = rememberUpdatedState(onEnded); val failCb = rememberUpdatedState(onFail)
    var skip by remember(key) { mutableStateOf(emptySet<String>()) }
    // this client's files could not be played: the next client, then the YouTube page
    fun next(why: String) { val c = pick?.client ?: "?"; TrailerDebug.why[key] = listOfNotNull(TrailerDebug.why[key], "$c ExoPlayer: $why").joinToString(" | "); pick = null; skip = skip + c }
    LaunchedEffect(key) { if (zoomBars) aspect = TrailerAspect.of(key) }
    LaunchedEffect(key, skip) {
        pick = TrailerStreams.get(key, skip) ?: run { TrailerStreams.markFailed(key, TrailerDebug.why[key] ?: "no streams"); failCb.value(); null }
    }
    val p = pick ?: return
    val player = remember(key, p) {
        // the same HTTP client as the API ask: YouTube ties the file urls to the asking IP; a second stack (IPv4 vs IPv6) got 403 on
        // Cane's TV while the same urls played from a PC on the same network (20/12)
        val http = androidx.media3.datasource.okhttp.OkHttpDataSource.Factory(Net.client).setUserAgent(p.ua)
        ExoPlayer.Builder(ctx).build().apply {
            val v = ProgressiveMediaSource.Factory(http).createMediaSource(MediaItem.fromUri(p.video))
            setMediaSource(if (p.audio == null) v else MergingMediaSource(v, ProgressiveMediaSource.Factory(http).createMediaSource(MediaItem.fromUri(p.audio))))   // IMDb: one file with sound
            volume = 1f; playWhenReady = false   // waits on its first frame; sound and motion start only when it is shown (Cane 19/12: sound came before the picture)
            prepare(); seekTo(4000)   // same start as before: skips studio logos
        }
    }
    var shown by remember(key) { mutableStateOf(false) }
    var tv by remember(key) { mutableStateOf<TextureView?>(null) }
    val aspectCb = rememberUpdatedState(onAspect)
    // the black bars baked into THIS file (Cane 20/12: an IMDb 21:9 trailer is a 16:9 file with bars; the YouTube thumbnails
    // belong to another upload): read from the first frame while it still waits hidden, and from IMDb's own thumbnail; the larger
    // picture share wins (a dark first frame must not zoom in too far)
    // Cane 20/12: a trailer can open with a full-screen studio intro (Netflix) and only then turn 21:9, so frames are read again
    // during the first ~15 s of playback; the first real letterbox (bars 4-20 % each side, equal) sets the shape, and the box/zoom
    // follow smoothly. A frame without bars never undoes it (dark scenes, intros).
    LaunchedEffect(shown, p) {
        if (!shown || !zoomBars) return@LaunchedEffect
        val fa = p.w.toFloat() / p.h
        fun ok(s: Float?) = s != null && s in 0.6f..0.92f
        fun adopt(share: Float) { val a = (fa / share).coerceIn(16f / 9f, 2.8f); if (kotlin.math.abs(a - aspect) > 0.05f) { aspect = a; TrailerAspect.remember(key, a); aspectCb.value(a) } }
        var best = p.thumbShare?.takeIf { ok(it) }
        if (best != null) adopt(best)
        else if (p.client == "IMDb" && aspect > 16f / 9f + 0.05f) { aspect = 16f / 9f; aspectCb.value(aspect) }   // the YouTube upload's shape is not this file's
        var played = 0L; var lastPos = -1L
        while (played < 15_000) {
            delay(if (played == 0L) 120 else 1200)
            val pos = player.currentPosition; if (lastPos >= 0 && pos > lastPos) played += pos - lastPos; if (lastPos < 0) played = 1; lastPos = pos
            val s = tv?.getBitmap(320, 180)?.let { b -> TrailerAspect.pictureShare(b).also { b.recycle() } }
            if (ok(s) && (best == null || s!! < best - 0.02f)) { best = s; adopt(s!!) }
            if (best != null && played > 1) break   // shape known
        }
    }
    var errText by remember(key) { mutableStateOf("") }
    var tick by remember(key) { mutableIntStateOf(0) }
    DisposableEffect(player) {
        val l = object : Player.Listener {
            override fun onRenderedFirstFrame() { if (!shown) { shown = true; playCb.value() } }
            override fun onVideoSizeChanged(s: VideoSize) { if (s.width > 0 && s.height > 0) vid = s }
            override fun onPlayerError(e: PlaybackException) { errText = e.errorCodeName + " " + (e.cause?.message?.take(60) ?: ""); if (shown) endCb.value() else next(errText) }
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
            tick++
            if (!shown && waited > 12_000) { next("no picture after 12 s"); break }
            val d = player.duration
            if (shown && d > 10_000 && player.currentPosition > 1000 && d - player.currentPosition < 2000) { player.pause(); endCb.value(); break }
        }
    }
    val aspectA by androidx.compose.animation.core.animateFloatAsState(aspect, androidx.compose.animation.core.tween(700), label = "zoom")
    BoxWithConstraints(Modifier.fillMaxSize().clipToBounds(), contentAlignment = Alignment.Center) {
        val bw = maxWidth.value; val bh = maxHeight.value
        val va = vid?.let { it.width.toFloat() * it.pixelWidthHeightRatio / it.height } ?: (p.w.toFloat() / p.h)
        // width of the whole video frame: cover the box with the picture (zoomBars) or with the frame
        val wv = if (fit) minOf(bw, bh * va) else if (zoomBars) maxOf(bw, bh * maxOf(aspectA, va), bh * va) else maxOf(bw, bh * va)
        AndroidView({ c -> TextureView(c).also { tv = it; player.setVideoTextureView(it) } }, Modifier.requiredSize(wv.dp, (wv / va).dp))
        if (TrailerDebug.on) { tick
            fun clk(ms: Long) = if (ms < 0) "--" else "%d:%02d".format(ms / 60000, ms / 1000 % 60)
            TrailerDebugLine("App player (${TrailerDebug.client[key] ?: "?"}) · ${p.h}p · ${clk(player.currentPosition)}/${clk(player.duration)} · state ${player.playbackState}" + (if (errText.isNotEmpty()) " · $errText" else ""), Modifier.align(Alignment.TopStart))
        }
    }
}

@Composable
fun TrailerDebugLine(s: String, modifier: Modifier = Modifier) = androidx.compose.material3.Text(s, color = androidx.compose.ui.graphics.Color.Yellow, fontSize = androidx.compose.ui.unit.TextUnit(11f, androidx.compose.ui.unit.TextUnitType.Sp),
    modifier = modifier.padding(6.dp).background(androidx.compose.ui.graphics.Color.Black.copy(alpha = 0.7f)).padding(horizontal = 6.dp, vertical = 2.dp))
