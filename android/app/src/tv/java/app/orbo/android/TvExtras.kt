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
fun TrailerView(key: String, modifier: Modifier = Modifier, onPlaying: () -> Unit = {}, onEnded: () -> Unit = {}) {
    androidx.compose.foundation.layout.BoxWithConstraints(modifier) {
        val bw = maxWidth.value; val bh = maxHeight.value
        if (bw <= 0f || bh <= 0f || bw.isInfinite() || bh.isInfinite()) return@BoxWithConstraints
        TrailerWeb(key, bw, bh, onPlaying, onEnded)
    }
}

/** 16:9 player that covers a [w] x [h] dp box, centred: (width, height, left, top) in CSS px. */
internal fun trailerCover(w: Float, h: Float): FloatArray {
    val pw: Float; val ph: Float
    if (w / h > 16f / 9f) { pw = w; ph = w * 9f / 16f } else { ph = h; pw = h * 16f / 9f }
    return floatArrayOf(pw, ph, (w - pw) / 2f, (h - ph) / 2f)
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun TrailerWeb(key: String, bw: Float, bh: Float, onPlaying: () -> Unit, onEnded: () -> Unit) {
    val c0 = remember { trailerCover(bw, bh) }
    val html = """<html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body{margin:0;padding:0;width:100%;height:100%;background:#000;overflow:hidden}
        #w{position:absolute;overflow:hidden}#w iframe,#p{position:absolute;left:0;top:0;width:100%;height:100%;border:0;pointer-events:none}</style></head>
        <body><div id="w" style="width:${c0[0]}px;height:${c0[1]}px;left:${c0[2]}px;top:${c0[3]}px"><div id="p"></div></div>
        <script>var pl,shown=false,done=false,w=document.getElementById('w');
        function fit(a,b,l,t){w.style.width=a+'px';w.style.height=b+'px';w.style.left=l+'px';w.style.top=t+'px';}
        function end(){if(!done){done=true;try{pl.pauseVideo();}catch(x){}OrboT.ended();}}
        function onYouTubeIframeAPIReady(){pl=new YT.Player('p',{host:'https://www.youtube-nocookie.com',videoId:'$key',width:'100%',height:'100%',
          playerVars:{autoplay:1,mute:0,controls:0,modestbranding:1,rel:0,playsinline:1,iv_load_policy:3,disablekb:1,fs:0,cc_load_policy:0,showinfo:0,start:4,origin:'https://orbo-tv.pages.dev'},
          events:{onReady:function(e){try{e.target.setPlaybackQuality('hd1080');}catch(x){}e.target.playVideo();},
                  onStateChange:function(e){if(e.data===1&&!shown){shown=true;setTimeout(function(){OrboT.playing();},400);}if(e.data===0)end();}}});
          setInterval(function(){try{var d=pl.getDuration(),t=pl.getCurrentTime();if(d>10&&t>1&&d-t<2)end();}catch(x){}},250);}
        </script><script src="https://www.youtube.com/iframe_api"></script></body></html>"""
    val endCb = rememberUpdatedState(onEnded)
    val playCb = rememberUpdatedState(onPlaying)
    AndroidView({ c -> WebView(c).apply {
        layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        isFocusable = false; isFocusableInTouchMode = false; descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        setBackgroundColor(android.graphics.Color.BLACK); setLayerType(View.LAYER_TYPE_HARDWARE, null)
        settings.javaScriptEnabled = true; settings.mediaPlaybackRequiresUserGesture = false; settings.domStorageEnabled = true
        settings.useWideViewPort = false; settings.loadWithOverviewMode = false; settings.textZoom = 100
        setInitialScale(0)
        // desktop Chrome: the desktop embed has no centre play/pause icon (the mobile one keeps showing it)
        settings.userAgentString = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
        isVerticalScrollBarEnabled = false; isHorizontalScrollBarEnabled = false
        addJavascriptInterface(object {
            @android.webkit.JavascriptInterface fun ended() { post { endCb.value() } }
            @android.webkit.JavascriptInterface fun playing() { post { playCb.value() } }
        }, "OrboT")
        // no grey play / pause icon from the WebView's default video poster
        webChromeClient = object : WebChromeClient() { override fun getDefaultVideoPoster(): android.graphics.Bitmap = android.graphics.Bitmap.createBitmap(1, 1, android.graphics.Bitmap.Config.ARGB_8888) }
        loadDataWithBaseURL("https://orbo-tv.pages.dev/", html, "text/html", "utf-8", null)
    } }, Modifier.fillMaxSize(), update = { v ->
        // the box can change size (card growing): re-cover without reloading the video
        val c = trailerCover(bw, bh)
        v.evaluateJavascript("if(window.fit)fit(${c[0]},${c[1]},${c[2]},${c[3]})", null)
    }, onRelease = { w -> w.loadUrl("about:blank"); w.destroy() })
}

