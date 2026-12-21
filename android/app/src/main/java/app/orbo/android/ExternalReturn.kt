package app.orbo.android

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

/** What an external player (VLC / MX) was asked to play: when the app comes back, the user is asked how far they got (APP_SPEC 6.1, same flow as web). */
class ExtPending(val meta: Meta, val videoID: String, val title: String, val start: Double, val at: Long, val duration: Double)

object ExtReturn {
    var pending by mutableStateOf<ExtPending?>(null)
    var ask by mutableStateOf<ExtPending?>(null)

    /** TMDB episode runtimes of the title being viewed (set by Detail), checked first for the slider length (APP_SPEC 6.1b). */
    var tmdb: Pair<String, TmdbInfo?>? = null

    fun begin(req: PlayRequest) {
        val h = App.current?.history?.firstOrNull { it.videoID == req.videoID }?.duration?.takeIf { it > 0 }
        val ep = req.meta.videos?.firstOrNull { it.id == req.videoID }
        val t = tmdb?.takeIf { it.first == req.meta.id }?.second?.episodeStills?.get(ep?.season)?.get(ep?.episode)?.runtime?.takeIf { it > 0 }?.let { it * 60.0 }
        val dur = t ?: h ?: runtimeSeconds(req.meta.runtime) ?: if (req.meta.isSeries) 45 * 60.0 else 110 * 60.0
        pending = ExtPending(req.meta, req.videoID, req.title, req.start, System.currentTimeMillis(), dur)
    }
    /** "165 min", "2h 45m", "1h" -> seconds. */
    private fun runtimeSeconds(r: String?): Double? {
        if (r.isNullOrBlank()) return null
        val h = Regex("(\\d+)\\s*h").find(r)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        val m = Regex("(\\d+)\\s*m").find(r)?.groupValues?.get(1)?.toIntOrNull() ?: 0
        return (h * 3600 + m * 60).toDouble().takeIf { it > 0 }
    }
    /** App is in front again: ask once, but not for a player that was only opened for a moment. */
    fun onResume() { val p = pending ?: return; if (ask == null && System.currentTimeMillis() - p.at > 15_000) { ask = p; pending = null } else if (System.currentTimeMillis() - p.at > 15_000) pending = null }

    fun finished(p: ExtPending) {
        App.record(p.meta, p.videoID, p.duration, p.duration)
        // series: "continue watching" moves on to the next episode
        val l = p.meta.videos?.sortedWith(compareBy({ if (it.season == 0) 999 else it.season }, { it.episode }))
        val i = l?.indexOfFirst { it.id == p.videoID } ?: -1
        l?.getOrNull(i + 1)?.takeIf { i >= 0 }?.let { App.record(p.meta, it.id, p.duration * 0.03, p.duration) }
        ask = null
    }
    fun partial(p: ExtPending, pos: Double) { App.record(p.meta, p.videoID, pos, p.duration); ask = null }
}

private fun clock(s: Double): String { val t = s.toInt(); return if (t >= 3600) "%d:%02d:%02d".format(t / 3600, t / 60 % 60, t % 60) else "%d:%02d".format(t / 60, t % 60) }

@Composable
fun ExternalReturnAsk() {
    val p = ExtReturn.ask ?: return
    var step by remember(p) { mutableIntStateOf(0) }
    var pos by remember(p) { mutableFloatStateOf(p.start.toFloat().coerceIn(0f, p.duration.toFloat())) }
    Dialog({ }, DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false)) {
        Column(Modifier.fillMaxWidth().frost(androidx.compose.foundation.shape.RoundedCornerShape(28.dp), 0.92f).padding(22.dp), verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            if (step == 0) {
                Text(tr("Bạn đã xem xong chưa?", "Did you finish watching?"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                Text(p.title, color = Color.White.copy(alpha = 0.7f), fontSize = 15.sp, maxLines = 2)
                Capsule(tr("Đã xem xong", "Finished"), null, true, Modifier.fillMaxWidth()) { ExtReturn.finished(p) }
                Capsule(tr("Chưa xong", "Not yet"), null, false, Modifier.fillMaxWidth()) { step = 1 }
            } else {
                Text(tr("Bạn xem đến đâu?", "Where did you stop?"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                Text(clock(pos.toDouble()) + " / " + clock(p.duration), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Slider(pos, { pos = it }, valueRange = 0f..p.duration.toFloat(), colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.25f)))
                Capsule(tr("Lưu", "Save"), null, true, Modifier.fillMaxWidth()) { ExtReturn.partial(p, pos.toDouble()) }
            }
        }
    }
}
