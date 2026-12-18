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
fun TrailerView(key: String, modifier: Modifier = Modifier) {
    val html = """<html><head><meta name="viewport" content="width=1920"><style>html,body{margin:0;width:1920px;height:100%;background:#000;overflow:hidden}
        #f{position:absolute;left:50%;top:50%;width:max(1920px,calc(100vh*16/9));aspect-ratio:16/9;height:auto;transform:translate(-50%,-50%) scale(1.12);border:0}</style></head>
        <body><iframe id="f" src="https://www.youtube-nocookie.com/embed/$key?autoplay=1&controls=0&modestbranding=1&rel=0&playsinline=1&iv_load_policy=3&disablekb=1&fs=0&start=4&vq=hd1080" allow="autoplay; encrypted-media"></iframe></body></html>"""
    AndroidView({ c -> WebView(c).apply {
        layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        isFocusable = false; isFocusableInTouchMode = false; descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        setBackgroundColor(android.graphics.Color.BLACK); setLayerType(View.LAYER_TYPE_HARDWARE, null)
        settings.javaScriptEnabled = true; settings.mediaPlaybackRequiresUserGesture = false; settings.domStorageEnabled = true
        settings.useWideViewPort = true; settings.loadWithOverviewMode = true
        isVerticalScrollBarEnabled = false; isHorizontalScrollBarEnabled = false
        webChromeClient = WebChromeClient()
        loadDataWithBaseURL("https://orbo-tv.pages.dev/", html, "text/html", "utf-8", null)
    } }, modifier, onRelease = { w -> w.loadUrl("about:blank"); w.destroy() })
}
