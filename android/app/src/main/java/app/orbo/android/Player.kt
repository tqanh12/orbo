package app.orbo.android

import android.app.Activity
import android.content.pm.ActivityInfo
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.delay

/** What to play: the stream, one external subtitle (already chosen), and where to resume. */
data class PlayRequest(val url: String, val title: String, val videoID: String, val item: Item, val subtitle: String?, val startMs: Long)

private fun subMime(u: String): String = when {
    Regex("\\.vtt(\\?|$)", RegexOption.IGNORE_CASE).containsMatchIn(u) -> MimeTypes.TEXT_VTT
    Regex("\\.(ass|ssa)(\\?|$)", RegexOption.IGNORE_CASE).containsMatchIn(u) -> MimeTypes.TEXT_SSA
    else -> MimeTypes.APPLICATION_SUBRIP
}

/** Internal player (Media3 / ExoPlayer): MP4, MKV, HLS, external subtitles, resume and progress every 10 s. */
@Composable
fun PlayerScreen(req: PlayRequest, onProgress: (posMs: Long, durMs: Long, final: Boolean) -> Unit, onExit: () -> Unit) {
    val ctx = LocalContext.current
    val player = remember {
        ExoPlayer.Builder(ctx).build().also { p ->
            val b = MediaItem.Builder().setUri(req.url)
            if (req.subtitle != null) b.setSubtitleConfigurations(listOf(
                MediaItem.SubtitleConfiguration.Builder(Uri.parse(req.subtitle)).setMimeType(subMime(req.subtitle)).setSelectionFlags(C.SELECTION_FLAG_DEFAULT).build()))
            p.setMediaItem(b.build())
            if (req.startMs > 30_000) p.seekTo(req.startMs)
            p.prepare(); p.playWhenReady = true
        }
    }
    // landscape + immersive while playing
    DisposableEffect(Unit) {
        val act = ctx as? Activity
        act?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        val ctl = act?.window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        ctl?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        ctl?.hide(WindowInsetsCompat.Type.systemBars())
        onDispose {
            ctl?.show(WindowInsetsCompat.Type.systemBars())
            act?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }
    LaunchedEffect(player) { while (true) { delay(10_000); onProgress(player.currentPosition, player.duration.coerceAtLeast(0), false) } }
    DisposableEffect(player) { onDispose { onProgress(player.currentPosition, player.duration.coerceAtLeast(0), true); player.release() } }
    BackHandler { onExit() }
    Box(Modifier.fillMaxSize()) {
        AndroidView(modifier = Modifier.fillMaxSize(), factory = { c -> PlayerView(c).apply { this.player = player; useController = true; keepScreenOn = true } })
    }
}
