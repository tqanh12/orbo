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
 * High quality (Cane 18/12): the page is laid out 1920 px wide and scaled down to the view, so YouTube sees a big player and
 * picks HD (plus vq=hd1080 as a hint); the 16:9 video is cropped to fill the box.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun TrailerView(key: String, modifier: Modifier = Modifier, onPlaying: () -> Unit = {}, onEnded: () -> Unit = {}) {
    // YouTube IFrame API player (Cane 18/12): the page reports when the video REALLY plays (the card shows it only then, so YouTube's
    // loading spinner / start icon / title bar are never seen) and stops ~2 s before the end (no end screen, no channel logo).
    // The video is centred and fills the frame; it is enlarged a little (1.14x, evenly on every side, never shifted) only to cut off
    // YouTube's title bar and corner logo, which an embedded player cannot turn off.
    // Layout done in JS from the WebView's REAL size (no 1920 px page scaled by the WebView, which left the video shifted / not filling
    // on the TV): the player is laid out at 1920x1080 (so YouTube picks HD) and scaled to COVER the frame, centred, plus 12 % more to cut off
    // YouTube's title bar and corner logo. A desktop user agent gives the desktop embed, which has no big centre play/pause icon.
    val html = """<html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body{margin:0;width:100%;height:100%;background:#000;overflow:hidden}
        #w{position:absolute;left:0;top:0;width:1920px;height:1080px;transform-origin:0 0}#w iframe,#p{width:1920px;height:1080px;border:0;pointer-events:none}</style></head>
        <body><div id="w"><div id="p"></div></div>
        <script>var pl,shown=false,done=false,w=document.getElementById('w');
        function fit(){var W=window.innerWidth,H=window.innerHeight;if(!W||!H)return;var s=Math.max(W/1920,H/1080)*1.12;
          w.style.transform='translate('+((W-1920*s)/2)+'px,'+((H-1080*s)/2)+'px) scale('+s+')';}
        fit();window.addEventListener('resize',fit);setTimeout(fit,300);setTimeout(fit,1200);
        function end(){if(!done){done=true;try{pl.pauseVideo();}catch(x){}OrboT.ended();}}
        function onYouTubeIframeAPIReady(){pl=new YT.Player('p',{host:'https://www.youtube-nocookie.com',videoId:'$key',width:1920,height:1080,
          playerVars:{autoplay:1,controls:0,modestbranding:1,rel:0,playsinline:1,iv_load_policy:3,disablekb:1,fs:0,cc_load_policy:0,showinfo:0,start:4,origin:'https://orbo-tv.pages.dev'},
          events:{onReady:function(e){fit();try{e.target.setPlaybackQuality('hd1080');}catch(x){}e.target.playVideo();},
                  onStateChange:function(e){if(e.data===1&&!shown){shown=true;setTimeout(function(){OrboT.playing();},700);}if(e.data===0)end();}}});
          setInterval(function(){try{var d=pl.getDuration(),t=pl.getCurrentTime();if(d>0&&t>0&&d-t<2)end();}catch(x){}},250);}
        </script><script src="https://www.youtube.com/iframe_api"></script></body></html>"""
    val endCb = androidx.compose.runtime.rememberUpdatedState(onEnded)
    val playCb = androidx.compose.runtime.rememberUpdatedState(onPlaying)
    AndroidView({ c -> WebView(c).apply {
        layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        isFocusable = false; isFocusableInTouchMode = false; descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        setBackgroundColor(android.graphics.Color.BLACK); setLayerType(View.LAYER_TYPE_HARDWARE, null)
        settings.javaScriptEnabled = true; settings.mediaPlaybackRequiresUserGesture = false; settings.domStorageEnabled = true
        settings.useWideViewPort = false; settings.loadWithOverviewMode = false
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
    } }, modifier, onRelease = { w -> w.loadUrl("about:blank"); w.destroy() })
}
