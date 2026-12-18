package app.orbo.android

import android.content.Context
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.Tv
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.mediarouter.media.MediaRouteSelector
import androidx.mediarouter.media.MediaRouter
import com.google.android.gms.cast.MediaInfo
import com.google.android.gms.cast.MediaLoadRequestData
import com.google.android.gms.cast.MediaMetadata
import com.google.android.gms.cast.MediaSeekOptions
import com.google.android.gms.cast.MediaTrack
import com.google.android.gms.cast.TextTrackStyle
import com.google.android.gms.cast.CastMediaControlIntent
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.OptionsProvider
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.SessionProvider
import com.google.android.gms.cast.framework.media.RemoteMediaClient
import com.google.android.gms.common.images.WebImage
import kotlinx.coroutines.launch

// Google Cast (APP_SPEC 17.5): phone -> Chromecast / Android TV / Google TV through Google's Default Media Receiver.
// Same flow as iOS: cast button in the player, device list, the TV fetches the link itself, main subtitle as WebVTT via the web app's Cloudflare function /api/vtt (not Vercel).

/** Referenced from the manifest (OPTIONS_PROVIDER_CLASS_NAME). */
class CastOptions : OptionsProvider {
    override fun getCastOptions(ctx: Context): com.google.android.gms.cast.framework.CastOptions =
        com.google.android.gms.cast.framework.CastOptions.Builder()
            .setReceiverApplicationId(CastMediaControlIntent.DEFAULT_MEDIA_RECEIVER_APPLICATION_ID)
            .setStopReceiverApplicationWhenEndingSession(true).build()
    override fun getAdditionalSessionProviders(ctx: Context): List<SessionProvider>? = null
}

object OrboCast {
    var device by mutableStateOf<String?>(null)
    var playing by mutableStateOf(false)
    val routes = mutableStateListOf<MediaRouter.RouteInfo>()
    /** The open player sets this: a session that starts while it is open sends the current video. */
    var onConnected: (() -> Unit)? = null
    private var ctx: CastContext? = null
    private val selector by lazy { MediaRouteSelector.Builder().addControlCategory(CastMediaControlIntent.categoryForCast(CastMediaControlIntent.DEFAULT_MEDIA_RECEIVER_APPLICATION_ID)).build() }
    private val router get() = MediaRouter.getInstance(Net.ctx)

    /** Lazily, on the main thread; null without Google Play services. */
    fun context(): CastContext? {
        if (ctx == null) ctx = runCatching { CastContext.getSharedInstance(Net.ctx) }.getOrNull()?.also { c ->
            c.sessionManager.addSessionManagerListener(listener, CastSession::class.java)
            c.sessionManager.currentCastSession?.let { s -> device = s.castDevice?.friendlyName; s.remoteMediaClient?.registerCallback(mediaCb) }
        }
        return ctx
    }
    val available get() = context() != null
    val connected get() = context()?.sessionManager?.currentCastSession?.isConnected == true
    private val client: RemoteMediaClient? get() = context()?.sessionManager?.currentCastSession?.remoteMediaClient

    private val mediaCb = object : RemoteMediaClient.Callback() {
        override fun onStatusUpdated() { val st = client?.playerState; playing = st == com.google.android.gms.cast.MediaStatus.PLAYER_STATE_PLAYING || st == com.google.android.gms.cast.MediaStatus.PLAYER_STATE_BUFFERING }
    }

    private val listener = object : SessionManagerListener<CastSession> {
        override fun onSessionStarted(s: CastSession, id: String) { device = s.castDevice?.friendlyName; s.remoteMediaClient?.registerCallback(mediaCb); onConnected?.invoke() }
        override fun onSessionResumed(s: CastSession, wasSuspended: Boolean) { device = s.castDevice?.friendlyName; s.remoteMediaClient?.registerCallback(mediaCb) }
        override fun onSessionEnded(s: CastSession, error: Int) { device = null; playing = false }
        override fun onSessionStarting(s: CastSession) {}
        override fun onSessionStartFailed(s: CastSession, error: Int) { App.showToast(tr("Không kết nối được TV", "Could not connect to the TV")) }
        override fun onSessionEnding(s: CastSession) {}
        override fun onSessionResuming(s: CastSession, id: String) {}
        override fun onSessionResumeFailed(s: CastSession, error: Int) {}
        override fun onSessionSuspended(s: CastSession, reason: Int) {}
    }

    private val routerCb = object : MediaRouter.Callback() {
        override fun onRouteAdded(r: MediaRouter, route: MediaRouter.RouteInfo) = sync()
        override fun onRouteRemoved(r: MediaRouter, route: MediaRouter.RouteInfo) = sync()
        override fun onRouteChanged(r: MediaRouter, route: MediaRouter.RouteInfo) = sync()
    }
    private fun sync() { routes.clear(); routes.addAll(router.routes.filter { !it.isDefault && it.isEnabled && it.matchesSelector(selector) }) }

    fun startDiscovery() { if (!available) return; router.addCallback(selector, routerCb, MediaRouter.CALLBACK_FLAG_REQUEST_DISCOVERY); sync() }
    fun stopDiscovery() { runCatching { router.removeCallback(routerCb) } }
    fun select(r: MediaRouter.RouteInfo) { router.selectRoute(r) }

    fun contentType(url: String, mkv: Boolean): String = when (url.substringBefore("?").substringAfterLast('.', "").lowercase()) {
        "m3u8" -> "application/x-mpegURL"; "mpd" -> "application/dash+xml"; "webm" -> "video/webm"; "mkv" -> "video/x-matroska"
        "mp4", "m4v", "mov" -> "video/mp4"; else -> if (mkv) "video/x-matroska" else "video/mp4"
    }

    fun load(url: String, title: String, subtitle: String?, poster: String?, startSec: Double, sub: SubItem?, subName: String?) {
        val c = client ?: return
        val md = MediaMetadata(if (subtitle == null) MediaMetadata.MEDIA_TYPE_MOVIE else MediaMetadata.MEDIA_TYPE_TV_SHOW)
        md.putString(MediaMetadata.KEY_TITLE, title)
        subtitle?.let { md.putString(MediaMetadata.KEY_SUBTITLE, it) }
        poster?.let { md.addImage(WebImage(Uri.parse(it))) }
        val b = MediaInfo.Builder(url).setStreamType(MediaInfo.STREAM_TYPE_BUFFERED).setContentType(contentType(url, false)).setMetadata(md)
        var active: LongArray? = null
        if (sub != null) {
            val vtt = "https://orbo-tv.pages.dev/api/vtt?u=" + Uri.encode(sub.url) + "&lang=" + Uri.encode(sub.lang)
            b.setMediaTracks(listOf(MediaTrack.Builder(1, MediaTrack.TYPE_TEXT).setSubtype(MediaTrack.SUBTYPE_SUBTITLES).setContentId(vtt)
                .setContentType("text/vtt").setName(subName ?: sub.lang).setLanguage(sub.lang).build()))
            b.setTextTrackStyle(TextTrackStyle().apply { backgroundColor = 0x00000000; edgeType = TextTrackStyle.EDGE_TYPE_OUTLINE; edgeColor = 0xFF000000.toInt() })
            active = longArrayOf(1)
        }
        val req = MediaLoadRequestData.Builder().setMediaInfo(b.build()).setAutoplay(true).setCurrentTime((startSec * 1000).toLong())
        active?.let { req.setActiveTrackIds(it) }
        c.load(req.build())
    }

    fun togglePause() { val c = client ?: return; if (playing) c.pause() else c.play() }
    fun seekBy(sec: Double) { val c = client ?: return; c.seek(MediaSeekOptions.Builder().setPosition(maxOf(0L, c.approximateStreamPosition + (sec * 1000).toLong())).build()) }
    val positionSec: Double get() = (client?.approximateStreamPosition ?: 0L) / 1000.0
    fun stop() { context()?.sessionManager?.endCurrentSession(true) }
}

/** Either kind of TV session: Orbo TV over the Wi-Fi or a Google Cast session. */
object CastHub {
    val active get() = OrboLan.target != null || OrboCast.device != null
    val device get() = OrboLan.target?.name ?: OrboCast.device
    val playing get() = if (OrboLan.target != null) OrboLan.playing else OrboCast.playing
    fun toggle() { if (OrboLan.target != null) App.scope.launch { OrboLan.toggle() } else OrboCast.togglePause() }
    fun seekBy(s: Double) { if (OrboLan.target != null) App.scope.launch { OrboLan.seekBy(s) } else OrboCast.seekBy(s) }
    fun disconnect() { if (OrboLan.target != null) App.scope.launch { OrboLan.stop() } else OrboCast.stop() }
}

/** Netflix-style cast button for the top-right corner (detail page, player): opens the one device list. */
@Composable
fun CastCorner(modifier: Modifier = Modifier) {
    var open by remember { mutableStateOf(false) }
    Box(modifier.size(36.dp).clip(CircleShape).background(Color(0xFF3A3A3C)).tap { open = true }, Alignment.Center) {
        Icon(if (CastHub.active) Icons.Filled.CastConnected else Icons.Filled.Cast, null, tint = Color.White, modifier = Modifier.size(20.dp))
    }
    if (open) CastPicker { open = false }
}

/**
 * One device list for everything (no AppCompat dialogs). The Wi-Fi is searched only while this list is open:
 * Orbo TVs of this account first (they open Orbo and play with the TV's own player), then Chromecasts / Google TVs.
 */
@Composable
fun CastPicker(onDismiss: () -> Unit) {
    DisposableEffect(Unit) { OrboCast.startDiscovery(); OrboLan.startDiscovery(); onDispose { OrboCast.stopDiscovery(); OrboLan.stopDiscovery() } }
    Sheet(onDismiss, full = false) {
        Column(Modifier.fillMaxWidth().padding(20.dp).padding(bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(tr("Truyền tới TV", "Cast to TV"), color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(bottom = 8.dp))
            if (CastHub.active) {
                Text(tr("Đang kết nối: ", "Connected: ") + CastHub.device, color = Theme.text)
                Capsule(tr("Ngắt kết nối", "Disconnect")) { CastHub.disconnect(); onDismiss() }
            } else {
                @Composable fun row(name: String, sub: String, onTap: () -> Unit) =
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).tap(onClick = onTap).padding(horizontal = 6.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Icon(Icons.Outlined.Tv, null, tint = Color.White)
                        Column { Text(name, color = Color.White, fontSize = 16.sp); Text(sub, color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp) }
                    }
                for (tv in OrboLan.tvs) row(tv.name, tr("App Orbo · phát bằng player của TV", "Orbo app · plays with the TV's own player")) {
                    if (OrboCast.connected) OrboCast.stop()
                    OrboLan.target = tv; onDismiss(); OrboLan.onSelected?.invoke()
                }
                if (OrboCast.available) for (r in OrboCast.routes) row(r.name, "Chromecast") { OrboCast.select(r); onDismiss() }
                if (OrboLan.tvs.isEmpty() && OrboCast.routes.isEmpty()) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    androidx.compose.material3.CircularProgressIndicator(Modifier.size(18.dp), Color.White, strokeWidth = 2.dp)
                    Text(tr("Đang tìm TV trong cùng mạng Wi-Fi…", "Looking for TVs on this Wi-Fi…"), color = Theme.text.copy(alpha = 0.75f))
                }
                if (!OrboCast.available) Text(tr("Máy này không có Google Play services nên chỉ thấy TV có app Orbo.", "No Google Play services on this device, so only TVs with the Orbo app show up."), color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp)
            }
        }
    }
}

/** Over the player while the video plays on the TV. */
@Composable
fun CastingOverlay(title: String, poster: String?, onStop: () -> Unit, onClose: () -> Unit) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (poster != null) OImage(poster, Modifier.fillMaxSize().blur(30.dp), maxPx = 400)
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.65f)))
        Icon(Icons.Filled.Close, null, tint = Color.White, modifier = Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(16.dp).size(28.dp).tap { onClose() })
        Column(Modifier.align(Alignment.Center).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Icon(Icons.Outlined.Tv, null, tint = Theme.brand, modifier = Modifier.size(44.dp))
            Text(title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Text(tr("Đang phát trên ", "Playing on ") + (CastHub.device ?: "TV"), color = Color.White.copy(alpha = 0.75f), fontSize = 15.sp)
            Row(horizontalArrangement = Arrangement.spacedBy(40.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Replay10, null, tint = Color.White, modifier = Modifier.size(34.dp).tap { CastHub.seekBy(-10.0) })
                Icon(if (CastHub.playing) Icons.Filled.PauseCircle else Icons.Filled.PlayCircle, null, tint = Color.White, modifier = Modifier.size(64.dp).tap { CastHub.toggle() })
                Icon(Icons.Filled.Forward10, null, tint = Color.White, modifier = Modifier.size(34.dp).tap { CastHub.seekBy(10.0) })
            }
            Capsule(tr("Dừng truyền, xem tiếp trên máy này", "Stop casting, continue here")) { onStop() }
        }
    }
}
