package app.orbo.android

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.view.View
import android.view.ViewGroup
import android.webkit.WebChromeClient
import android.webkit.WebView
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import androidx.lifecycle.repeatOnLifecycle
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.launch

/** Android TV home screen "Continue watching" (Watch Next, APP_SPEC 16.8): the profile's unfinished titles, rewritten when the app leaves the screen. */
object TvWatchNext {
    fun sync(c: Context) {
        val p = App.current ?: return
        val hid = App.hiddenIds()
        val items = run { val seen = mutableSetOf<String>(); p.history.filter { !it.completed && it.progress > 0.02 && it.progress < 0.95 && it.imdb !in hid && seen.add(it.imdb) }.take(10) }
        val prefs = c.getSharedPreferences("orbo-tv", 0)
        App.scope.launch(Dispatchers.IO) {
            runCatching {
                prefs.getString("watchNextIds", "")!!.split(",").mapNotNull { it.toLongOrNull() }.forEach { id ->
                    runCatching { c.contentResolver.delete(TvContractCompat.buildWatchNextProgramUri(id), null, null) } }
                val ids = items.mapNotNull { h ->
                    val ep = h.type == "series" && h.videoID.split(":").size >= 3
                    val link = Uri.Builder().scheme("orbo").authority("open").appendQueryParameter("id", h.imdb).appendQueryParameter("type", h.type)
                        .appendQueryParameter("vid", h.videoID).appendQueryParameter("name", h.name).appendQueryParameter("poster", h.poster ?: "").build()
                    val b = WatchNextProgram.Builder()
                        .setType(if (ep) TvContractCompat.PreviewPrograms.TYPE_TV_EPISODE else TvContractCompat.PreviewPrograms.TYPE_MOVIE)
                        .setWatchNextType(TvContractCompat.WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE)
                        .setLastEngagementTimeUtcMillis(h.watchedAt.toLong())
                        .setLastPlaybackPositionMillis((h.position * 1000).toInt())
                        .setDurationMillis((h.duration * 1000).toInt())
                        .setTitle(h.name)
                        .setInternalProviderId(h.videoID)
                        .setIntentUri(link)
                    if (ep) h.videoID.split(":").let { b.setSeasonNumber(it[1].toIntOrNull() ?: 0).setEpisodeNumber(it[2].toIntOrNull() ?: 0) }
                    h.poster?.takeIf { it.startsWith("http") }?.let { b.setPosterArtUri(Uri.parse(it.hiRes())).setPosterArtAspectRatio(TvContractCompat.PreviewPrograms.ASPECT_RATIO_2_3) }
                    runCatching { c.contentResolver.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, b.build().toContentValues()) }.getOrNull()?.let { u -> runCatching { android.content.ContentUris.parseId(u) }.getOrNull() }
                }
                prefs.edit().putString("watchNextIds", ids.joinToString(",")).apply()
            }
        }
    }
}

/** orbo://open?... from the TV home row: open the title and continue playing at the saved position. */
suspend fun tvOpenLink(u: Uri) {
    val id = u.getQueryParameter("id") ?: return; val type = u.getQueryParameter("type") ?: "movie"
    val m = Meta(id, type, u.getQueryParameter("name") ?: "", u.getQueryParameter("poster")?.ifEmpty { null })
    TvNav.open(m)
    val vid = u.getQueryParameter("vid") ?: return
    App.current?.history?.firstOrNull { it.videoID == vid }?.let { h -> launchContinue(h, m) }
}

/** Phone -> TV hand-over ("Cast to Orbo TV", APP_SPEC 16.7): the phone sends over the Wi-Fi ([TvLan]); nothing is polled. */
@Composable
fun CastInbox() {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    LaunchedEffect(App.email) { if (App.email != null) TvLan.start(ctx) }
    val item = TvLan.inbox
    LaunchedEffect(item, App.currentID) {
        val it = item ?: return@LaunchedEffect
        if (App.current == null) return@LaunchedEffect
        TvLan.inbox = null
        var m = Meta(it.optString("id"), it.optString("type", "movie"), it.optString("name"), it.optString("poster").takeIf { s -> s.startsWith("http") })
        val vid = it.optString("videoID", m.id); val pos = it.optDouble("position", 0.0)
        App.showToast(tr("Từ điện thoại: ", "From your phone: ") + m.name)
        TvNav.stack.clear(); TvNav.open(m)
        val url = it.optString("url").takeIf { u -> u.startsWith("http") }
        if (url != null) {   // same link as the phone: starts at once, the TV's own player decodes DTS / TrueHD
            withContext(Dispatchers.IO) { AddonClient.meta(App.addons, m.type, m.imdbID) }?.let { full -> m = m.merged(full) }
            startPlay(PlayRequest(m, vid, it.optString("title").ifEmpty { m.name }, url, pos))
        } else {
            val h = HistItem(vid, m.imdbID, if (m.isSeries) "series" else "movie", m.name, m.poster, System.currentTimeMillis().toDouble(), pos, it.optDouble("duration", 0.0), false)
            launchContinue(h, m)
        }
    }
}

/**
 * YouTube trailer inside the focused card / Home hero (Netflix-style preview). Never takes D-pad focus.
 * Fit (Cane 18/12, real TV): the 16:9 player is sized in Kotlin from the box's own size in dp (= the WebView's CSS px) to COVER
 * the box, centred, with no extra zoom: the whole width of the trailer stays visible when the box is wider than 16:9 (only the
 * top/bottom edges are cut), and only the two sides are cut when the box is narrower. Nothing is measured in JS any more: the
 * old 1920 px page made the WebView report a 1920 px window, so only the top-left quarter showed (and a letterboxed trailer
 * looked black). YouTube still picks HD from the physical size (dp x density).
 * The page reports when the video REALLY plays (the box shows it only then) and stops ~2 s before the end (no end screen).
 * A desktop user agent gives the desktop embed, which has no big centre play/pause icon.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
/** [zoomBars] = zoom a 21:9 trailer (letterbox baked into the 16:9 video) to fill the box; off for the full-screen Trailer button (Cane 19/12: shown as is). */
fun TrailerView(key: String, modifier: Modifier = Modifier, zoomBars: Boolean = true, live: Boolean = true, onPlaying: () -> Unit = {}, onEnded: () -> Unit = {}, onAspect: (Float) -> Unit = {}) {
    androidx.compose.foundation.layout.BoxWithConstraints(modifier) {
        val bw = maxWidth.value; val bh = maxHeight.value
        if (bw <= 0f || bh <= 0f || bw.isInfinite() || bh.isInfinite()) return@BoxWithConstraints
        // leaving the app (Home button): the trailer stops at once, no sound in the background (Cane 19/12)
        val life by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
        val endNow = rememberUpdatedState(onEnded)
        if (!life.isAtLeast(Lifecycle.State.STARTED)) { LaunchedEffect(Unit) { endNow.value() }; return@BoxWithConstraints }
        // the app's own player first (plays to the end, with sound); the YouTube page only if that can't play this trailer
        var web by remember(key) { mutableStateOf(TrailerStreams.didFail(key)) }
        if (web) androidx.compose.foundation.layout.Box(Modifier.fillMaxSize()) {
            TrailerWeb(key, bw, bh, zoomBars, onPlaying, onEnded)
            if (TrailerDebug.on) TrailerDebugLine("YouTube page · why: " + (TrailerDebug.why[key] ?: "?"))
        }
        else TrailerExo(key, zoomBars, live, onPlaying, onEnded, onAspect) { web = true }
    }
}

/** 16:9 player that covers a [w] x [h] dp box, centred: (width, height, left, top) in CSS px. */
internal fun trailerCover(w: Float, h: Float): FloatArray {
    val pw: Float; val ph: Float
    if (w / h > 16f / 9f) { pw = w; ph = w * 9f / 16f } else { ph = h; pw = h * 16f / 9f }
    return floatArrayOf(pw, ph, (w - pw) / 2f, (h - ph) / 2f)
}

/**
 * CSS + JS put into YouTube's own embed page (Cane 18/12, real TV): only the <video> is left, covering the box (object-fit: cover,
 * centred, no extra zoom); every YouTube layer (title bar, channel logo, play/pause bezel, captions, "more videos", end screen,
 * spinner, watermark) is hidden. The page reports "playing" only once frames really move, keeps the video playing if YouTube pauses
 * it, stops ~2 s before the end, gives up after 10 s without playing, and also when the picture stops moving for 5 s mid-way
 * (YouTube sometimes stops sending the stream: it used to stay black, Cane 19/12) – back to the picture in every case.
 */
private const val TRAILER_CSS = "html,body{margin:0!important;padding:0!important;background:#000!important;overflow:hidden!important}" +
    "body *{visibility:hidden!important}video{visibility:visible!important}" +
    "#movie_player>*:not(.html5-video-container){display:none!important;opacity:0!important;visibility:hidden!important}" +
    ".ytp-chrome-top,.ytp-chrome-bottom,.ytp-gradient-top,.ytp-gradient-bottom,.ytp-bezel,.ytp-bezel-text-wrapper,.ytp-pause-overlay,.ytp-watermark,.ytp-ce-element,.ytp-endscreen-content,.ytp-spinner,.ytp-caption-window-container,.ytp-cards-teaser,.ytp-paid-content-overlay,.ytp-large-play-button,.ytp-cued-thumbnail-overlay,.ytp-title,.ytp-youtube-button,.ytp-impression-link,.ytp-error,.ytp-contextmenu,.ytp-tooltip{display:none!important}" +
    ".html5-video-container{position:fixed!important;left:0!important;top:0!important;width:100vw!important;height:100vh!important}" +
    "video{position:fixed!important;left:0!important;top:0!important;width:100vw!important;height:100vh!important;object-fit:cover!important;transform-origin:50% 50%!important}"

/** YouTube keeps "muted" in its own storage; write "volume 100, not muted" before its player starts (first trailer was silent, Cane 19/12). */
private const val TRAILER_VOL = "(function(){try{var n=Date.now(),d=JSON.stringify({volume:100,muted:false});" +
    "localStorage.setItem('yt-player-volume',JSON.stringify({data:d,expiration:n+2592000000,creation:n}));" +
    "sessionStorage.setItem('yt-player-volume',JSON.stringify({data:d,creation:n}));}catch(e){}})();"

private val TRAILER_JS = """(function(){if(window.__orbo)return;window.__orbo=1;
var st=document.createElement('style');st.id='orboCss';st.textContent='$TRAILER_CSS';(document.head||document.documentElement).appendChild(st);
var shown=false,done=false,tries=0,lastT=-1,still=0;
function end(){if(done)return;done=true;try{var v=document.querySelector('video');if(v)v.pause();}catch(e){}OrboT.ended();}
setInterval(function(){if(done)return;tries++;
 var p=document.getElementById('movie_player');
 if(!document.getElementById('orboCss')){st.id='orboCss';(document.head||document.documentElement).appendChild(st);}
 if(p&&!window.__orboQ&&p.setPlaybackQualityRange){window.__orboQ=1;try{p.unloadModule('captions');}catch(e){}try{p.setPlaybackQualityRange('hd1080','hd1080');}catch(e){}}
 try{var all=document.body?document.body.getElementsByTagName('*'):[];for(var i=0;i<all.length;i++){var e=all[i];if(e.tagName==='VIDEO'){e.style.setProperty('visibility','visible','important');}else if(e.style.visibility!=='hidden'){e.style.setProperty('visibility','hidden','important');}}}catch(e){}
 var v=document.querySelector('video');
 if(v&&window.__orboZ>1.001)v.style.setProperty('transform','scale('+window.__orboZ+')','important');
 try{if(p&&p.isMuted&&p.isMuted()){p.unMute();p.setVolume(100);}}catch(e){}
 if(v&&(v.muted||v.volume<1)){v.muted=false;v.volume=1;}
 if(v){if(v.paused&&!v.ended){v.muted=false;try{var r=v.play();if(r&&r.catch)r.catch(function(){});}catch(e){}}
  if(!shown&&!v.paused&&v.currentTime>0.3&&v.readyState>=3){shown=true;setTimeout(function(){OrboT.playing();},300);}
  var d=v.duration;if(v.ended||(shown&&d>10&&v.currentTime>1&&d-v.currentTime<2))end();
  if(shown){if(Math.abs(v.currentTime-lastT)<0.01){still++;if(still>20)end();}else still=0;lastT=v.currentTime;}}
 else if(shown){still++;if(still>20)end();}
 if(!shown&&tries>40)end();
},250);})();"""

/**
 * Real picture aspect of a trailer whose 16:9 file has black bars baked in (21:9 films, Cane 18/12): YouTube's own frame grabs
 * (hq1-3.jpg = frames at 25/50/75 %, 480x360 with the 16:9 picture in the middle 270 rows) are scanned for dark rows; the
 * tallest picture of the three wins, so a dark scene never zooms too much. 16/9 when there are no bars or nothing could be read.
 */
object TrailerAspect {
    private val memo = HashMap<String, Float>()
    suspend fun of(key: String): Float = memo[key] ?: withContext(Dispatchers.IO) {
        var rows = 0
        for (i in 1..3) runCatching {
            val b = java.net.URL("https://i.ytimg.com/vi/$key/hq$i.jpg").openStream().use { android.graphics.BitmapFactory.decodeStream(it) } ?: return@runCatching
            val w = b.width; val h = b.height; val px = IntArray(w)
            var first = -1; var last = -1
            for (y in 0 until h) {
                b.getPixels(px, 0, w, 0, y, w, 1)
                var sum = 0L; var n = 0
                var x = 0; while (x < w) { val c = px[x]; sum += (((c shr 16) and 255) * 3 + ((c shr 8) and 255) * 6 + (c and 255)) / 10; n++; x += 4 }
                if (sum / n > 18) { if (first < 0) first = y; last = y }
            }
            b.recycle()
            if (first >= 0) rows = maxOf(rows, last - first + 1)
        }
        val a = if (rows <= 0) 16f / 9f else (480f / rows).coerceIn(16f / 9f, 2.8f)
        val r = if (a < 1.9f) 16f / 9f else a   // small differences = no bars (rounding, dark edges)
        memo[key] = r; r
    }
    fun remember(key: String, a: Float) { synchronized(memo) { memo[key] = a } }
    /** Share of the frame's height that is picture (1 = no black bars): rows brighter than black, only when the dark bands above
     *  and below are about equal (a dark scene is not a letterbox). */
    fun pictureShare(b: android.graphics.Bitmap): Float {
        val w = b.width; val h = b.height; if (w < 8 || h < 8) return 1f
        val px = IntArray(w); var first = -1; var last = -1
        for (y in 0 until h) {
            b.getPixels(px, 0, w, 0, y, w, 1)
            var sum = 0L; var n = 0
            var x = 0; while (x < w) { val c = px[x]; sum += (((c shr 16) and 255) * 3 + ((c shr 8) and 255) * 6 + (c and 255)) / 10; n++; x += 2 }
            if (sum / n > 18) { if (first < 0) first = y; last = y }
        }
        if (first < 0) return 1f
        val top = first; val bottom = h - 1 - last
        if (top < h * 0.04f || kotlin.math.abs(top - bottom) > h * 0.04f) return 1f
        return (last - first + 1).toFloat() / h
    }
    /** Extra zoom so a letterboxed picture of aspect [a] covers a [w] x [h] box after object-fit: cover. */
    fun zoom(a: Float, w: Float, h: Float): Float { val s = maxOf(w / 16f, h / 9f); val contentH = s * 16f / a; return maxOf(1f, h / contentH) }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun TrailerWeb(key: String, bw: Float, bh: Float, zoomBars: Boolean, onPlaying: () -> Unit, onEnded: () -> Unit) {
    var aspect by remember(key) { mutableStateOf(16f / 9f) }
    LaunchedEffect(key) { if (zoomBars) aspect = TrailerAspect.of(key) }
    val zoom = TrailerAspect.zoom(aspect, bw, bh)
    val zoomNow = rememberUpdatedState(zoom)
    // YouTube's embed page is opened as the WebView's own page (not inside an iframe), so the CSS/JS above can reach its player.
    // The WebView is exactly the box, so the video's object-fit: cover fits it whatever its size (card growing included).
    val url = "https://www.youtube-nocookie.com/embed/$key?autoplay=1&controls=0&disablekb=1&fs=0&iv_load_policy=3&modestbranding=1&playsinline=1&rel=0&mute=0&start=4&cc_load_policy=0&enablejsapi=1&origin=https%3A%2F%2Forbo-tv.pages.dev&widget_referrer=https%3A%2F%2Forbo-tv.pages.dev%2F"
    val endCb = rememberUpdatedState(onEnded)
    val playCb = rememberUpdatedState(onPlaying)
    AndroidView({ c -> WebView(c).apply {
        layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        isFocusable = false; isFocusableInTouchMode = false; descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        setBackgroundColor(android.graphics.Color.BLACK); setLayerType(View.LAYER_TYPE_HARDWARE, null)
        settings.javaScriptEnabled = true; settings.mediaPlaybackRequiresUserGesture = false; settings.domStorageEnabled = true
        settings.useWideViewPort = false; settings.loadWithOverviewMode = false; settings.textZoom = 100
        setInitialScale(0)
        // desktop Chrome: the desktop embed (no mobile centre button)
        settings.userAgentString = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
        isVerticalScrollBarEnabled = false; isHorizontalScrollBarEnabled = false
        addJavascriptInterface(object {
            @android.webkit.JavascriptInterface fun ended() { post { endCb.value() } }
            @android.webkit.JavascriptInterface fun playing() { post { playCb.value() } }
        }, "OrboT")
        // no grey play / pause icon from the WebView's default video poster
        webChromeClient = object : WebChromeClient() { override fun getDefaultVideoPoster(): android.graphics.Bitmap = android.graphics.Bitmap.createBitmap(1, 1, android.graphics.Bitmap.Config.ARGB_8888) }
        webViewClient = object : android.webkit.WebViewClient() {
            override fun onPageStarted(v: WebView, u: String?, f: android.graphics.Bitmap?) { v.evaluateJavascript(TRAILER_VOL, null); v.postDelayed({ v.evaluateJavascript("window.__orboZ=${zoomNow.value};" + TRAILER_JS, null) }, 300) }
            override fun onPageFinished(v: WebView, u: String?) { v.evaluateJavascript("window.__orboZ=${zoomNow.value};" + TRAILER_JS, null) }
            // never leave the embed (no clicks reach it anyway)
            override fun shouldOverrideUrlLoading(v: WebView, r: android.webkit.WebResourceRequest) = !r.url.host.orEmpty().contains("youtube")
        }
        // YouTube refuses embeds with no referrer (error 153): send the Orbo site as the page that embeds it
        loadUrl(url, mapOf("Referer" to "https://orbo-tv.pages.dev/"))
    } }, Modifier.fillMaxSize(), update = { v -> v.evaluateJavascript("window.__orboZ=$zoom", null) }, onRelease = { w -> w.loadUrl("about:blank"); w.destroy() })
}

