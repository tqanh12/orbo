package app.orbo.android

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import org.json.JSONObject
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.focusable
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.*
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import okhttp3.Request

// ---------------- subtitle cues (port of SubtitleParser / StyledSub)
data class Cue(val start: Double, val end: Double, val text: String)
data class Seg(val kind: String, val start: Double, val end: Double)
data class AudioTrack(val id: Int, val title: String, val selected: Boolean, val lang: String)

object SubAlign {
    /** Shift (seconds, iOS sign: embedded start minus addon start) that lines the addon cue starts up with the starts heard from the built-in track; null unless clearly better. */
    fun bestOffset(emb: List<Double>, ext: List<Double>): Double? {
        if (emb.size < 8 || ext.size < 20) return null
        val xs = ext.sorted().toDoubleArray()
        fun nearest(v: Double): Double {
            var lo = 0; var hi = xs.size - 1
            while (lo < hi) { val m = (lo + hi) / 2; if (xs[m] < v) lo = m + 1 else hi = m }
            var best = Math.abs(xs[lo] - v); if (lo > 0) best = minOf(best, Math.abs(xs[lo - 1] - v)); return best
        }
        fun score(d: Double) = emb.count { nearest(it - d) <= 0.3 }
        var bestD = 0.0; var bestS = -1
        for (k in -1200..1200) { val d = k * 0.1; val s = score(d); if (s > bestS || (s == bestS && Math.abs(d) < Math.abs(bestD))) { bestS = s; bestD = d } }
        var rd = bestD; var rs = bestS
        for (k in -5..5) { val d = bestD + k * 0.02; val s = score(d); if (s > rs) { rs = s; rd = d } }
        val base = score(0.0)
        return if (rs.toDouble() / emb.size >= 0.6 && rs >= base + 3) rd else null
    }
}

object SubParser {
    /** Drops "[door slams]", "(sighs)", note lines and "NAME:" speaker labels; null when nothing is left. */
    fun stripSDH(s: String): String? {
        val out = s.split("\n").mapNotNull { l ->
            if ("♪" in l || "♫" in l) return@mapNotNull null
            var t = l.replace(Regex("\\[[^\\]]*\\]|\\([^)]*\\)"), "")
            t = t.replace(Regex("^\\s*[-–]?\\s*[A-Z][A-Z0-9 .'’#-]{1,24}:\\s*"), "").trim()
            if (t.isEmpty() || t == "-" || t == "–") null else t
        }
        return if (out.isEmpty()) null else out.joinToString("\n")
    }
    private val http = OkHttpClient()
    fun normalize(raw: String): String {
        var b = raw
        for (k in listOf("i", "b", "u")) { b = b.replace(Regex("\\{\\\\${k}1\\}"), "<$k>").replace(Regex("\\{\\\\${k}0\\}"), "</$k>") }
        b = b.replace(Regex("\\{[^}]*\\}"), "").replace(Regex("\\\\[Nn]"), "\n")
        return b.replace(Regex("<(?!/?[biu]>)[^>]*>", RegexOption.IGNORE_CASE), "")
    }
    private fun time(s: String): Double? {
        val t = s.trim().split(" ").firstOrNull() ?: return null
        val p = t.replace(",", ".").split(":"); if (p.size < 2) return null
        val n = p.mapNotNull { it.toDoubleOrNull() }; if (n.size != p.size) return null
        return n.fold(0.0) { a, b -> a * 60 + b }
    }
    /** ASS/SSA (APP_SPEC 6.6a): Dialogue lines with the style's and the inline bold / italic / underline / colour; typeset signs (\pos, \move, \p drawings) and Comment lines are dropped.
     *  Android has no libass: this is a text subset (iOS mpv draws ASS with libass). */
    private fun assColor(v: String): String? {   // &HAABBGGRR (or &HBBGGRR&) -> RRGGBB
        val h = v.trim().trim('&').removePrefix("H").removePrefix("h").takeLast(6).padStart(6, '0')
        if (!Regex("[0-9A-Fa-f]{6}").matches(h)) return null
        return h.substring(4, 6) + h.substring(2, 4) + h.substring(0, 2)
    }
    fun parseAss(raw: String): List<Cue> {
        class St(val b: Boolean, val i: Boolean, val c: String?)
        val styles = HashMap<String, St>(); var sFmt = listOf<String>(); var eFmt = listOf<String>(); var sect = ""
        val out = mutableListOf<Cue>()
        for (l0 in raw.replace("\r\n", "\n").replace("\r", "\n").split("\n")) {
            val l = l0.trim()
            if (l.startsWith("[")) { sect = l.lowercase(); continue }
            if (sect.startsWith("[v4") && l.startsWith("Format:")) sFmt = l.substringAfter(":").split(",").map { it.trim().lowercase() }
            else if (sect.startsWith("[v4") && l.startsWith("Style:")) {
                val v = l.substringAfter(":").split(",").map { it.trim() }
                fun f(k: String) = sFmt.indexOf(k).let { if (it >= 0) v.getOrNull(it) else null }
                f("name")?.let { styles[it] = St(f("bold") in listOf("-1", "1"), f("italic") in listOf("-1", "1"), f("primarycolour")?.let { c -> assColor(c) }) }
            } else if (sect == "[events]" && l.startsWith("Format:")) eFmt = l.substringAfter(":").split(",").map { it.trim().lowercase() }
            else if (sect == "[events]" && l.startsWith("Dialogue:") && eFmt.isNotEmpty()) {
                val v = l.substringAfter(":").trimStart().split(",", limit = eFmt.size)
                fun f(k: String) = eFmt.indexOf(k).let { if (it >= 0) v.getOrNull(it) else null }
                val st = time(f("start") ?: continue) ?: continue; val en = time(f("end") ?: continue) ?: continue
                val body = f("text") ?: continue
                if (Regex("\\\\(pos|move|p[1-9]|clip|iclip|org)\\b").containsMatchIn(body)) continue   // typeset sign / drawing
                val sty = styles[f("style")]; var b = sty?.b == true; var i = sty?.i == true; var u = false; var col: String? = sty?.c
                val sb = StringBuilder(); var ob = false; var oi = false; var ou = false; var oc: String? = null
                fun sync() {   // open / close tags so the output matches the state
                    if (oc != col) { if (oc != null) sb.append("</c>"); if (col != null) sb.append("<c#$col>"); oc = col }
                    if (ob != b) { sb.append(if (b) "<b>" else "</b>"); ob = b }
                    if (oi != i) { sb.append(if (i) "<i>" else "</i>"); oi = i }
                    if (ou != u) { sb.append(if (u) "<u>" else "</u>"); ou = u }
                }
                var pos = 0
                for (m in Regex("\\{([^}]*)\\}").findAll(body)) {
                    sb.append(body.substring(pos, m.range.first).replace("\\N", "\n").replace("\\n", "\n").replace("\\h", " ")); pos = m.range.last + 1
                    for (t in Regex("\\\\(\\w+)([^\\\\]*)").findAll(m.groupValues[1])) {
                        val k = t.groupValues[1].lowercase(); val a = t.groupValues[2]
                        when {
                            k == "b" -> b = a.trim().let { it == "1" || it.startsWith("7") || it == "-1" }
                            k == "i" -> i = a.trim() == "1"
                            k == "u" -> u = a.trim() == "1"
                            k == "c" || k == "1c" -> col = assColor(a) ?: col
                            k == "r" -> { b = sty?.b == true; i = sty?.i == true; u = false; col = sty?.c }
                        }
                    }
                    sync()
                }
                sb.append(body.substring(pos).replace("\\N", "\n").replace("\\n", "\n").replace("\\h", " "))
                if (oc != null) sb.append("</c>"); if (ob) sb.append("</b>"); if (oi) sb.append("</i>"); if (ou) sb.append("</u>")
                var txt = sb.toString().trim()
                // the style's own state at the start still has to open
                if (txt.isNotEmpty() && Regex("<[^>]*>").replace(txt, "").isNotBlank()) {
                    if (sty != null && !txt.startsWith("<") ) { val pre = StringBuilder(); if (sty.c != null) pre.append("<c#${sty.c}>"); if (sty.b) pre.append("<b>"); if (sty.i) pre.append("<i>")
                        val post = StringBuilder(); if (sty.i) post.append("</i>"); if (sty.b) post.append("</b>"); if (sty.c != null) post.append("</c>"); txt = pre.toString() + txt + post }
                    out += Cue(st, en, txt)
                }
            }
        }
        return out.sortedBy { it.start }
    }
    fun parse(raw: String): List<Cue> {
        if (raw.contains("[Events]", true) && raw.contains("Dialogue:")) return parseAss(raw)
        val text = raw.replace("\r\n", "\n").replace("\r", "\n").replace(Regex("\n[ \t]+\n"), "\n\n")
        val out = mutableListOf<Cue>()
        for (block in text.split("\n\n")) {
            val lines = block.split("\n").map { it.trim() }
            val i = lines.indexOfFirst { it.contains("-->") }; if (i < 0) continue
            val parts = lines[i].split("-->"); if (parts.size != 2) continue
            val s = time(parts[0]) ?: continue; val e = time(parts[1]) ?: continue
            val body = normalize(lines.drop(i + 1).joinToString("\n")).trim()
            if (body.isNotEmpty()) out += Cue(s, e, body)
        }
        return out
    }
    suspend fun load(url: String, headers: Map<String, String>?): List<Cue> = withContext(Dispatchers.IO) {
        runCatching {
            val d = if (url.startsWith("content://")) Net.ctx.contentResolver.openInputStream(android.net.Uri.parse(url))?.use { it.readBytes() } ?: return@runCatching emptyList()
            else { val rq = Request.Builder().url(url).apply { headers?.forEach { (k, v) -> header(k, v) } }.build()
                http.newCall(rq).execute().use { it.body?.bytes() } ?: return@runCatching emptyList() }
            val s = when {
                d.size > 1 && ((d[0] == 0xFF.toByte() && d[1] == 0xFE.toByte()) || (d[0] == 0xFE.toByte() && d[1] == 0xFF.toByte())) -> String(d, Charsets.UTF_16)
                else -> { val u = String(d, Charsets.UTF_8); if (u.contains('�')) String(d, charset("windows-1252")) else u }
            }.replace("﻿", "")
            parse(s)
        }.getOrDefault(emptyList())
    }
    fun styled(raw: String, bold: Boolean, italic: Boolean, fill: Boolean): AnnotatedString = buildAnnotatedString {
        var b = false; var i = false; var u = false
        var rest = raw
        val re = Regex("</?[biuBIU]>|<c#[0-9A-Fa-f]{6}>|</c>")
        var col: Color? = null
        fun add(t: String) { if (t.isEmpty()) return
            withStyle(SpanStyle(color = col ?: Color.Unspecified, fontWeight = if (b || bold) FontWeight.ExtraBold else FontWeight.SemiBold, fontStyle = if (i || italic) FontStyle.Italic else FontStyle.Normal, textDecoration = if (u) TextDecoration.Underline else null)) { append(t) } }
        while (true) { val m = re.find(rest) ?: break
            add(rest.substring(0, m.range.first)); val tag = m.value.lowercase(); val on = !tag.startsWith("</")
            if (tag.startsWith("<c#")) col = runCatching { Color(android.graphics.Color.parseColor("#" + tag.substring(3, 9))) }.getOrNull()
            else if (tag == "</c>") col = null
            else if (tag.contains("b")) b = on else if (tag.contains("i")) i = on else u = on
            rest = rest.substring(m.range.last + 1) }
        add(rest)
    }
}

/** Watch-time counter of one player session (seconds really played, wall clock, gaps capped) + "subtitle picked by hand" flag. */
class WatchLog { var acc = 0.0; var lastTick = 0L; var subDirty = false
    fun take(): Double { val w = acc; acc = 0.0; return w } }

fun isUnknownSub(s: SubItem): Boolean = if (isEmbeddedSub(s)) s.stream else s.stream || weirdLang(s.lang)
/** A "language" that is a release label, not a language. */
fun weirdLang(l: String): Boolean = l.length > 8 || l.any { !it.isLetter() && it != '-' && it != '_' }
/** Subtitles stored as pictures; once ExoPlayer has parsed a track, the original type is in [androidx.media3.common.Format.codecs]. */
@androidx.annotation.OptIn(UnstableApi::class)
fun isPictureSub(f: androidx.media3.common.Format): Boolean = listOf(f.sampleMimeType, f.codecs).any {
    it == androidx.media3.common.MimeTypes.APPLICATION_VOBSUB || it == androidx.media3.common.MimeTypes.APPLICATION_PGS || it == androidx.media3.common.MimeTypes.APPLICATION_DVBSUBS }
fun isEmbeddedSub(s: SubItem): Boolean = s.url.startsWith("embedded:")

/** Automatic subtitle (same on every platform, Cane 25/12): the first language of [prio] that has a file, and inside it
 *  the stream's own loose files, then the video's built-in tracks, then the subtitle addons (a hash-matched file first). "Prefer loose" still wins. */
fun autoPickSub(list: List<SubItem>, prio: List<String>, preferLoose: Boolean): SubItem? {
    fun own(s: SubItem) = s.stream && !isEmbeddedSub(s)   // a file the source brought along
    if (preferLoose) list.firstOrNull { !isEmbeddedSub(it) && isUnknownSub(it) }?.let { return it }
    for (c in prio) {
        val inLang = if (c == "unknown") list.filter { isUnknownSub(it) } else list.filter { (if (own(it)) !weirdLang(it.lang) else !isUnknownSub(it)) && Langs.matches(it.lang, c) }
        (inLang.firstOrNull { own(it) } ?: inLang.firstOrNull { isEmbeddedSub(it) } ?: inLang.firstOrNull { it.matched } ?: inLang.firstOrNull())?.let { return it }
    }
    return null
}

/** The subtitle picked by hand for a video the last time; [sub] null = switched off. */
class SubPick(val sub: SubItem?)
/** null = not in the list (yet). A built-in track is known by its number, but another source of the same film can have other tracks:
 *  its language has to fit too, otherwise the track of the same language is taken. Same on iOS and in tv-common/src/subs.ts. */
fun findSubPick(url: String, lang: String, subs: List<SubItem>): SubPick? {
    if (url.isEmpty()) return SubPick(null)
    val same = subs.firstOrNull { it.url == url }
    if (!url.startsWith("embedded:")) return same?.let { SubPick(it) }
    if (same != null && same.lang == lang) return SubPick(same)
    if (lang.isEmpty() || lang == "und") return null
    return subs.firstOrNull { isEmbeddedSub(it) && it.lang == lang }?.let { SubPick(it) }
}

private fun clock(s: Double): String { val v = s.toInt().coerceAtLeast(0); return if (v >= 3600) "%d:%02d:%02d".format(v / 3600, v / 60 % 60, v % 60) else "%d:%02d".format(v / 60, v % 60) }

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(req: PlayRequest, onExit: () -> Unit) {
    val ctx = LocalContext.current; val act = ctx as Activity; val scope = rememberCoroutineScope(); val dens = LocalDensity.current
    val prof = App.current; val prefs = App.prefs
    var cur by remember { mutableStateOf(req) }
    var videoID by remember { mutableStateOf(req.videoID) }
    var sources by remember { mutableStateOf(req.streams) }
    var showControls by remember { mutableStateOf(false) }   // the film starts bare: picture + parents guide only (APP_SPEC 6.3)
    var locked by remember { mutableStateOf(false) }
    var panel by remember { mutableStateOf<String?>(null) }
    var ready by remember { mutableStateOf(false) }
    var guide by remember { mutableStateOf<List<Pair<String, String>>>(emptyList()) }; var guideShown by remember { mutableStateOf(false) }; var showGuide by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf<String?>(null) }
    var paused by remember { mutableStateOf(false) }
    var time by remember { mutableDoubleStateOf(req.start) }; var duration by remember { mutableDoubleStateOf(0.0) }   // time starts at the resume position: a source that fails before the first frame hands it to the next source (was 0.0 = restart from the beginning)
    var scrubbing by remember { mutableStateOf(false) }; var scrubVal by remember { mutableFloatStateOf(0f) }
    var fill by remember { mutableStateOf(false) }
    var speed by remember { mutableFloatStateOf(1f) }   // 0.25x–4x (APP_SPEC 6.3); one ExoPlayer per session, so it carries over to other sources/episodes
    var switching by remember { mutableStateOf(false) }
    var hideTick by remember { mutableIntStateOf(0) }
    // subtitles
    var subs by remember { mutableStateOf<List<SubItem>>(emptyList()) }
    var primary by remember { mutableStateOf<SubItem?>(null) }; var secondary by remember { mutableStateOf<SubItem?>(null) }
    var pCues by remember { mutableStateOf<List<Cue>>(emptyList()) }; var sCues by remember { mutableStateOf<List<Cue>>(emptyList()) }
    var subsOn by remember { mutableStateOf(true) }; var bilingual by remember { mutableStateOf(prefs.getBoolean("bilingual", false)) }
    var embeddedText by remember { mutableStateOf("") }
    var userPicked by remember { mutableStateOf(false) }
    var subOffset by remember { mutableDoubleStateOf(prof?.subOffsets?.get(req.videoID) ?: 0.0) }
    var subLang by remember { mutableStateOf("") }
    var subSize by remember(App.rev) { mutableFloatStateOf(prefs.getFloat("subSize", 20f)) }; var subPos by remember(App.rev) { mutableFloatStateOf(prefs.getFloat("subPos", 0.05f)) }
    var audio by remember { mutableStateOf<List<AudioTrack>>(emptyList()) }
    var segments by remember { mutableStateOf<List<Seg>>(emptyList()) }
    var nextCountdown by remember { mutableStateOf<Int?>(null) }; var nextCancelled by remember { mutableStateOf(false) }
    var hud by remember { mutableStateOf<Pair<String, Float>?>(null) }; var hudTick by remember { mutableIntStateOf(0) }
    var flash by remember { mutableStateOf<String?>(null) }; var flashTotal by remember { mutableIntStateOf(10) }; var flashTick by remember { mutableIntStateOf(0) }
    var seekDelta by remember { mutableStateOf<Int?>(null) }; var epSeason by remember { mutableIntStateOf(1) }
    var loadingSources by remember { mutableStateOf(false) }
    val errors = remember { mutableStateListOf<String>() }
    var retryLink by remember { mutableStateOf("") }; var retries by remember { mutableIntStateOf(0) }   // restarts of this link after internal player errors
    var noBuiltIn by remember { mutableStateOf("") }   // the link whose built-in subtitles are left alone after that
    val triedSources = remember { mutableSetOf<String>() }
    val wl = remember { WatchLog() }

    // phone/tablet: screen stays on only while playing/loading; paused or ended: the system's own screen timeout. TV and Quest: always on (APP_SPEC 6.15)
    DisposableEffect(paused) {
        if (!paused || BuildConfig.FLAVOR != "phone") act.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { }
    }
    DisposableEffect(Unit) {
        act.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        val c = WindowInsetsControllerCompat(act.window, act.window.decorView); c.hide(WindowInsetsCompat.Type.systemBars()); c.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        val origB = act.window.attributes.screenBrightness
        onDispose { act.requestedOrientation = uiOrientation(act); act.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON); c.show(WindowInsetsCompat.Type.systemBars())
            val lp = act.window.attributes; lp.screenBrightness = origB; act.window.attributes = lp }
    }

    // TV picture fallbacks (APP_SPEC 16.12): Exo on a SurfaceView first; no picture after ~5 s of playing -> Exo tunnelled (keeps HDR / Dolby Vision, fixes black screens on
    // boxes like the Xiaomi Mi Box and is remembered for this TV); still nothing -> TextureView (SDR). Settings > Playback > Tunnelled playback: Auto / On / Off.
    val tunnelPref = if (Flavor.tv) App.prefs.getString("tvTunnel2", "auto") ?: "auto" else "off"
    var tunnel by remember { mutableStateOf(Flavor.tv && (tunnelPref == "on" || (tunnelPref == "auto" && App.prefs.getBoolean("tvTunnelAuto", false)))) }
    var swapped by remember { mutableStateOf(false) }
    var tunnelBad by remember { mutableStateOf(false) }   // tunnelled playback broke down on this video: not again in this session
    var pcm by remember { mutableStateOf(false) }   // no passthrough: the audio is decoded on the device instead of sent raw to the TV / receiver
    val player: Player = remember(tunnel, pcm) {
        // decoder fallback: a 4K HDR / Dolby Vision track the first decoder refuses is tried on the next one (DV falls back to its HDR10/HEVC base layer)
        val p: Player = ExoPlayer.Builder(ctx, StereoDownmix.factory(ctx, pcm).setEnableDecoderFallback(true).apply { if (Flavor.tv) forceDisableMediaCodecAsynchronousQueueing() })
            .setMediaSourceFactory(StreamTuning.mediaSourceFactory(ctx)).setLoadControl(StreamTuning.loadControl())
            .apply { if (tunnel) setTrackSelector(androidx.media3.exoplayer.trackselection.DefaultTrackSelector(ctx).apply { parameters = buildUponParameters().setTunnelingEnabled(true).build() }) }.build()
        p.playWhenReady = true; p.trackSelectionParameters = p.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
        p
    }
    DisposableEffect(player) { onDispose { player.release() } }
    // TV: sound but a black picture. Only ever lasts for this playback (a TextureView has no HDR / Dolby Vision).
    var compat by remember { mutableStateOf(false) }
    var firstFrame by remember { mutableStateOf(false) }
    DisposableEffect(player) {
        firstFrame = false
        val l = object : Player.Listener { override fun onRenderedFirstFrame() { firstFrame = true } }
        player.addListener(l); onDispose { player.removeListener(l) }
    }
    // No picture after ~5 s of playing (a healthy player reports its first frame at once): "Auto" rebuilds Exo tunnelled at the same position and remembers it for this TV.
    // Tunnelled playback is then trusted as it is: tunnelled MediaCodec does not always report a first frame (Mi Box, 24/12), so "no frame" there is NOT a black picture;
    // falling back from it to a TextureView / reloading is what dropped HDR and showed "Đang dựng player" a few seconds into the film. With "Off" a black picture goes to the TextureView (SDR).
    if (Flavor.tv && !compat && !tunnel) LaunchedEffect(player, firstFrame) {
        if (firstFrame) return@LaunchedEffect
        var n = 0
        while (n < 5) { delay(1000); if (player.isPlaying && player.currentTracks.groups.any { it.type == C.TRACK_TYPE_VIDEO && it.isSelected }) n++ else n = 0 }
        if (tunnelPref != "off" && !tunnelBad) { if (tunnelPref == "auto") App.prefs.edit().putBoolean("tvTunnelAuto", true).apply(); tunnel = true; swapped = true }
        else compat = true
    }
    LaunchedEffect(speed) { player.setPlaybackSpeed(speed) }
    // app in the background with the player open: pause (same as iOS). A player left running for hours keeps downloading and holding its buffer.
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    val bg = remember { BgState() }
    DisposableEffect(owner) {
        val obs = androidx.lifecycle.LifecycleEventObserver { _, e ->
            if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) { player.pause(); bg.at = System.currentTimeMillis(); bg.fg = 0L; bg.tried = false }
            if (e == androidx.lifecycle.Lifecycle.Event.ON_START && bg.at > 0) bg.fg = System.currentTimeMillis() }
        owner.lifecycle.addObserver(obs); onDispose { owner.lifecycle.removeObserver(obs) }
    }

    var syncActive by remember { mutableStateOf(false) }; val syncStarts = remember { mutableListOf<Double>() }; var lastSeekAt by remember { mutableLongStateOf(0L) }; var syncFor by remember { mutableStateOf<String?>(null) }
    /** "Forced only" applies when the audio plays in the language of the main subtitle. */
    fun forcedActive(p: Prof): Boolean {
        if (!prefs.getBoolean("sub_forced", false)) return false
        val main = p.subPriority.firstOrNull { it != "unknown" } ?: return false
        val a = audio.firstOrNull { it.selected }?.lang ?: return false
        return a.isNotEmpty() && Langs.matches(a, main)
    }
    fun refreshAudio() {
        val gs = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
        audio = gs.mapIndexed { i, g -> val f = g.mediaTrackGroup.getFormat(0)
            AudioTrack(i, (f.label ?: Langs.name(f.language ?: "").ifEmpty { "#${i + 1}" }) + (f.channelCount.takeIf { it > 0 }?.let { " · ${it}ch" } ?: ""), g.isSelected, f.language ?: "") }
    }
    fun selectAudio(t: AudioTrack) {
        val g = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }.getOrNull(t.id) ?: return
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, 0)).build(); refreshAudio()
    }
    /** The built-in text tracks this player can show; "embedded:N" keeps the number among all of them. Picture subtitles (DVD VobSub, Blu-ray PGS) are left out:
     *  a VobSub track forced onto ExoPlayer ends the whole film with "Unexpected runtime error", PGS gives cues without text (APP_SPEC 6.11). */
    fun embeddedItems(): List<SubItem> = if (noBuiltIn == cur.url) emptyList() else player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }.mapIndexedNotNull { i, g -> val f = g.mediaTrackGroup.getFormat(0)
        if (!g.isTrackSupported(0) || isPictureSub(f)) return@mapIndexedNotNull null
        val lang = (f.language ?: "und"); SubItem((f.label ?: "#${i + 1}"), "embedded:$i", lang, "Built-in", stream = f.language == null || lang == "und", forced = (f.selectionFlags and C.SELECTION_FLAG_FORCED) != 0) }

    /** What the user picked by hand for this video: [video, subtitle url ("" = subtitles off), language], kept on this device, newest 200 (Cane 25/12: the choice must survive leaving and replaying). */
    fun saveSubPick(vid: String, s: SubItem?) {
        if (vid.isEmpty()) return
        val old = org.json.JSONArray(prefs.getString("subPicks", "[]") ?: "[]"); val n = org.json.JSONArray()
        n.put(org.json.JSONArray().put(vid).put(s?.url ?: "").put(s?.lang ?: ""))
        for (i in 0 until old.length()) { val e = old.optJSONArray(i) ?: continue; if (e.optString(0) != vid && n.length() < 200) n.put(e) }
        prefs.edit().putString("subPicks", n.toString()).apply()
    }
    fun savedSubPick(vid: String): SubPick? {
        val a = org.json.JSONArray(prefs.getString("subPicks", "[]") ?: "[]")
        for (i in 0 until a.length()) { val e = a.optJSONArray(i) ?: continue; if (e.optString(0) == vid) return findSubPick(e.optString(1), e.optString(2), subs) }
        return null
    }

    suspend fun choose(p: SubItem?, s: SubItem?) {
        primary = p; secondary = s; embeddedText = ""
        if (userPicked) { wl.subDirty = true; saveSubPick(videoID, p) }
        val emb = p?.url?.startsWith("embedded:") == true
        val embSel = if (emb) p else if (s?.url?.startsWith("embedded:") == true) s else null   // the one built-in track ExoPlayer can render, as primary or secondary line
        if (embSel != null) {
            val g = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }.getOrNull(embSel.url.removePrefix("embedded:").toInt())
            if (g != null) player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false).setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, 0)).build()
        } else player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
        fun clean(l: List<Cue>) = if (!prefs.getBoolean("sub_stripSDH", false)) l else l.mapNotNull { c -> SubParser.stripSDH(c.text)?.let { c.copy(text = it) } }
        pCues = if (p == null || emb) emptyList() else clean(SubParser.load(p.url, p.headers))
        sCues = if (s == null || s.url.startsWith("embedded:")) emptyList() else clean(SubParser.load(s.url, s.headers))
    }
    /** The series' subtitle language picked by hand ("off" = none), else null; it goes first in the priority (APP_SPEC "Same source for the next episode"). */
    fun seriesSub(): String? = if (cur.meta.isSeries) App.current?.seriesPicks?.get(cur.meta.imdbID)?.sub else null
    fun prio(p: Prof): List<String> { val s = seriesSub(); return if (s == null || s == "off") p.subPriority else listOf(s) + p.subPriority.filter { it != s } }
    fun rank(s: SubItem, prio: List<String>): Int = if (isUnknownSub(s)) prio.indexOf("unknown").let { if (it < 0) 999 else it } else prio.indexOfFirst { Langs.matches(s.lang, it) }.let { if (it < 0) 999 else it }

    suspend fun loadSubs(vid: String, extra: List<SubItem>) {
        val net = if (cur.offline) emptyList() else withContext(Dispatchers.IO) { runCatching { AddonClient.subtitles(App.addons, cur.meta.type, vid) }.getOrDefault(emptyList()) }
        val fresh = extra.map { it.copy(stream = true) } + net
        val seen = mutableSetOf<String>(); val all = mutableListOf<SubItem>()
        fun weird(x: SubItem) = x.lang.length > 8 || x.lang.any { !it.isLetter() && it != '-' && it != '_' }
        val named = fresh.filter { it.stream }.map { it.addon }.toSet()
        for (x in fresh.filter { !(weird(it) && !it.stream && it.addon in named) }) {
            val file = x.url.substringBefore("?").substringAfterLast('/').lowercase()
            val k3 = if ((x.stream || isUnknownSub(x)) && file.length > 4) "n|$file" else "u|" + x.url
            if ("u|" + x.url in seen || k3 in seen) continue
            seen += "u|" + x.url; seen += k3; all += x
        }
        subs = subs.filter { it.url.startsWith("embedded:") } + all
        val p = prof ?: return
        if (userPicked) return
        // picked by hand the last time this video played: wins over every automatic rule, also with automatic subtitles off
        val saved = savedSubPick(vid)
        if (saved?.sub != null) { subsOn = true; choose(saved.sub, null); return }
        if (saved != null || !p.autoSubs || seriesSub() == "off") { subsOn = false; choose(null, null); return }
        if (forcedActive(p)) return   // the embedded-track handler decides: forced track or nothing
        val first = autoPickSub(subs, prio(p), p.preferLooseSubs)
        subsOn = first != null; choose(first, null)
    }

    /** Hands the link to ExoPlayer; a debrid link goes through the local parallel-range proxy when the speed test found a clear gain (APP_SPEC 6.14). */
    fun openMedia(u: String, seek: Double, debrid: Boolean) {
        val tune = DebridTune.active
        if (tune == null || !DebridTune.looksDebrid(u, debrid)) { player.setMediaItem(MediaItem.fromUri(u), (seek * 1000).toLong()); player.prepare(); player.playWhenReady = true; return }
        scope.launch {
            val local = withContext(Dispatchers.IO) { runCatching { RangeProxy.wrap(u, null, tune) }.getOrNull() }
            player.setMediaItem(MediaItem.fromUri(local ?: u), (seek * 1000).toLong()); player.prepare(); player.playWhenReady = true
        }
    }
    fun load(url: String, seek: Double) {
        ready = false; failed = null
        if (url.startsWith("orbo-debrid://")) {
            scope.launch {
                val real = Debrid.resolve(url, videoID)
                if (real == null) {
                    errors += "Debrid: file not available"; triedSources += url
                    val next = sources.filter { it.playable && it.url !in triedSources }.firstOrNull()
                    if (cur.fallback && next != null) { App.showToast(tr("Nguồn lỗi, thử nguồn khác", "Source failed, trying another")); val u = next.url!!; cur = cur.copy(url = u, extraSubs = next.subs, chosen = next); App.rememberLink(videoID, u); load(u, seek) } else failed = "Debrid: file not available"
                } else openMedia(real, seek, true)
            }
        } else openMedia(url, seek, cur.chosen?.isDebrid == true)
    }
    // the player was rebuilt (no picture): start the same video at the same position on the new player
    LaunchedEffect(player) { if (swapped) { swapped = false; load(cur.url, time) } }
    var audioApplied by remember { mutableStateOf(false) }
    LaunchedEffect(ready) {
        if (!ready || audioApplied) return@LaunchedEffect
        delay(600)
        val want = prefs.getString("audioLang", "original") ?: "original"
        val target = if (want == "original") (TmdbDetail.originalLanguage(cur.meta.imdbID, cur.meta.isSeries) ?: "") else want
        if (target.isEmpty()) return@LaunchedEffect
        refreshAudio()
        if (audio.size > 1 && audio.none { it.selected && Langs.matches(it.lang, target) }) audio.firstOrNull { a -> Langs.matches(a.lang, target) && player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }.getOrNull(a.id)?.isTrackSupported(0) == true }?.let { selectAudio(it); audioApplied = true }
    }
    LaunchedEffect(Unit) { load(req.url, req.start) }
    LaunchedEffect(Unit) { loadSubs(req.videoID, req.extraSubs) }
    // fallback sources / extra source list
    LaunchedEffect(Unit) {
        if (sources.isEmpty() && !req.offline) { delay(4000)
            val pf = prof?.stream ?: StreamPrefs()
            val l = App.addons.filter { pf.allowedAddons.isEmpty() || it.id in pf.allowedAddons }
            sources = StreamPicker.order(withContext(Dispatchers.IO) { collectStreams(l, req.meta.type, req.videoID, 6.0) }, StreamPrefs()) }
    }
    // IntroDB
    LaunchedEffect(panel) { if (panel == "sources" && sources.none { it.playable } && !req.offline) { loadingSources = true
        val pf = prof?.stream ?: StreamPrefs()
        sources = StreamPicker.order(withContext(Dispatchers.IO) { collectStreams(App.addons.filter { pf.allowedAddons.isEmpty() || it.id in pf.allowedAddons }, cur.meta.type, videoID, 8.0) }, StreamPrefs()); loadingSources = false } }
    LaunchedEffect(videoID) {
        segments = emptyList(); val parts = videoID.split(":")
        if (parts.size == 3 && parts[0].startsWith("tt") && !req.offline) {
            val j = withContext(Dispatchers.IO) { Net.getJson("https://api.introdb.app/segments?imdb_id=${parts[0]}&season=${parts[1]}&episode=${parts[2]}") } ?: return@LaunchedEffect
            segments = listOf("recap", "intro", "outro").mapNotNull { k -> j.optJSONObject(k)?.let { o -> val a = o.optDouble("start_sec", -1.0); val b = o.optDouble("end_sec", -1.0); if (b > a && a >= 0) Seg(k, a, b) else null } }
        }
    }

    val nextEp = remember(videoID) { if (!cur.meta.isSeries) null else cur.meta.videos?.sortedWith(compareBy({ if (it.season == 0) 999 else it.season }, { it.episode }))?.let { l -> val i = l.indexOfFirst { it.id == videoID }; if (i >= 0) l.getOrNull(i + 1) else null } }
    val currentEp = remember(videoID) { cur.meta.videos?.firstOrNull { it.id == videoID } }
    val episodes = remember(cur.meta) { cur.meta.videos ?: emptyList() }

    fun scheduleHide() { hideTick++ }
    /** Progress save: history + watch-time log (seconds really played since the last save) + the series' remembered source / subtitle. */
    fun saveProgress(pos: Double, dur: Double) {
        App.record(cur.meta, videoID, pos, dur, wl.take())
        if (ready) {
            val sub = if (!wl.subDirty) null else { wl.subDirty = false
                val s = primary; if (s == null || !subsOn) "off" else if (isUnknownSub(s)) "unknown" else App.current?.subPriority?.firstOrNull { it != "unknown" && Langs.matches(s.lang, it) } ?: s.lang }
            App.rememberPick(cur.meta, cur.chosen, sub)
        }
    }
    fun seekTo(s: Double) { player.seekTo((s * 1000).toLong().coerceAtLeast(0)); time = s }
    // Google Cast: a session that starts (or is already on) while the player is open takes over the current video
    // Orbo TV on the Wi-Fi (APP_SPEC 16.7): the TV app plays the same link with its own player
    var castPick by remember { mutableStateOf(false) }; var casting by remember { mutableStateOf(false) }
    fun startCasting() {
        if (cur.offline || casting) return
        val ep = currentEp?.let { "S${it.season} E${it.episode}" + (it.title.takeIf { t -> t.isNotBlank() }?.let { t -> " • $t" } ?: "") }
        val tv = OrboLan.target
        if (tv != null) {
            player.pause(); casting = true
            scope.launch {
                val err = OrboLan.play(tv, cur.meta, videoID, ep?.let { "${cur.meta.name} · $it" } ?: cur.meta.name, cur.url, time, duration)
                if (err != null) { casting = false; OrboLan.target = null; App.showToast(err); player.play() }
            }
            return
        }
        player.pause()
        OrboCast.load(cur.url, cur.meta.name, ep, cur.meta.poster, time, primary, primary?.let { "${it.lang} · ${it.addon}" })
        casting = true
    }
    DisposableEffect(Unit) {
        if (!Flavor.tv) {
            OrboCast.onConnected = { startCasting() }; OrboLan.onSelected = { startCasting() }
            if ((OrboCast.connected || OrboLan.target != null) && !cur.offline) App.scope.launch { delay(1000); startCasting() }
        } else LanRemote.hook = object : LanRemote.Hook {   // the phone's remote buttons while it casts to this TV
            override fun toggle() { if (player.isPlaying) player.pause() else player.play() }
            override fun seekBy(s: Double) { player.seekTo(maxOf(0L, player.currentPosition + (s * 1000).toLong())) }
            override val position get() = player.currentPosition / 1000.0
            override val playing get() = player.isPlaying
            override val title get() = cur.meta.name
            override fun exit() { onExit() }
        }
        onDispose { OrboCast.onConnected = null; OrboLan.onSelected = null; if (Flavor.tv) LanRemote.hook = null }
    }
    LaunchedEffect(OrboCast.device, OrboLan.target) { if (OrboCast.device == null && OrboLan.target == null && casting) casting = false }
    LaunchedEffect(casting, OrboLan.target) { while (casting && OrboLan.target != null) { OrboLan.refresh(); delay(5000) } }   // LAN only, no server
    fun playEpisode(v: Video) { scope.launch {
        switching = true
        // real position; counted as finished only in the last 60 s (like Samsung/LG playEpisode)
        if (ready && duration > 0) saveProgress(if (duration - time <= 60) duration else time, duration)
        ready = false
        val pf = prof?.stream ?: StreamPrefs()
        val all = withContext(Dispatchers.IO) { collectStreams(App.addons.filter { pf.allowedAddons.isEmpty() || it.id in pf.allowedAddons }, cur.meta.type, v.id, pf.timeout) }
        val ranked = StreamPicker.order(all, pf, App.seriesPick(cur.meta)); val f = ranked.firstOrNull()
        if (f?.url == null) { switching = false; App.showToast(noSource()); return@launch }
        videoID = v.id; sources = ranked; nextCancelled = false; nextCountdown = null; userPicked = false; subs = emptyList(); primary = null; secondary = null; pCues = emptyList(); sCues = emptyList()
        cur = PlayRequest(cur.meta, v.id, "${cur.meta.name} S${v.season}E${v.episode}", f.url, 0.0, ranked, pf.fallback, f.subs, f); App.rememberLink(v.id, f.url)
        load(f.url, 0.0); switching = false; loadSubs(v.id, f.subs)
    } }
    fun switchTo(s: StreamItem) { val u = s.url ?: return; val at = time; cur = cur.copy(url = u, extraSubs = s.subs, chosen = s); App.rememberLink(videoID, u); load(u, at) }

    DisposableEffect(player) {
        val l = object : Player.Listener {
            override fun onPlaybackStateChanged(s: Int) { if (s == Player.STATE_READY) { ready = true; duration = player.duration.coerceAtLeast(0) / 1000.0 }
                if (s == Player.STATE_ENDED) { if (nextEp == null) { saveProgress(duration, duration); onExit() } } }
            override fun onIsPlayingChanged(b: Boolean) { paused = !b && player.playbackState != Player.STATE_BUFFERING }
            override fun onTracksChanged(tr: Tracks) { refreshAudio()
                val emb = embeddedItems(); if (emb.isNotEmpty()) { subs = emb + subs.filter { !it.url.startsWith("embedded:") }
                    val p = prof; val saved = if (userPicked) null else savedSubPick(videoID)
                    if (p == null || userPicked) Unit
                    else if (saved != null) { val s = saved.sub; if (s != null && s != primary) { subsOn = true; scope.launch { choose(s, null) } } }   // picked by hand the last time: wins over every automatic rule
                    else if (p.autoSubs && forcedActive(p)) {   // forced mode: forced track in the main language, otherwise no subtitles
                        val main = p.subPriority.firstOrNull { it != "unknown" } ?: ""
                        val f = emb.firstOrNull { it.forced && Langs.matches(it.lang, main) }
                        if (f != null) { subsOn = true; scope.launch { choose(f, null) } } else { subsOn = false; scope.launch { choose(null, null) } }
                    } else if (p.autoSubs && seriesSub() != "off") { val best = autoPickSub(subs, prio(p), p.preferLooseSubs); if (best != null && best != primary) { subsOn = true; scope.launch { choose(best, null) } } } } }   // the built-in tracks arrive after the addons': pick again over the full list
            override fun onCues(c: CueGroup) { embeddedText = c.cues.mapNotNull { it.text?.toString() }.joinToString("\n")
                if (syncActive && embeddedText.isNotEmpty() && player.isPlaying && System.currentTimeMillis() - lastSeekAt > 2000) syncStarts.add(player.currentPosition / 1000.0) }
            override fun onPositionDiscontinuity(o: Player.PositionInfo, n: Player.PositionInfo, reason: Int) { if (reason == Player.DISCONTINUITY_REASON_SEEK) lastSeekAt = System.currentTimeMillis() }
            override fun onPlayerError(e: PlaybackException) {
                // the real reason sits in the cause ("Unexpected runtime error" alone says nothing)
                val why = generateSequence(e.cause) { it.cause }.take(3).lastOrNull()
                errors += "${e.errorCodeName}: ${e.message}" + (why?.let { "\n${it.javaClass.simpleName}: ${it.message}" } ?: "") + (why?.stackTrace?.firstOrNull { f -> f.className.startsWith("androidx.media3") && !f.className.endsWith("Assertions") }?.let { f -> " (${f.className.substringAfterLast('.')}:${f.lineNumber})" } ?: "")
                (player as? ExoPlayer)?.let { x -> errors += listOfNotNull(x.videoFormat?.let { "${it.sampleMimeType} ${it.codecs ?: ""} ${it.width}x${it.height}" }, x.audioFormat?.let { "${it.sampleMimeType} ${it.channelCount}ch" }, if (tunnel) "tunnel" else null, if (pcm) "pcm" else null).joinToString(" · ") }
                // the connection died while the app was in the background: reopen the same link where it was, paused,
                // instead of the loading screen / another source (APP_SPEC 6.12)
                if (ready && bg.recent() && !bg.tried) { bg.tried = true; val at = (time * 1000).toLong(); player.playWhenReady = false; player.seekTo(at); player.prepare(); return }
                // an internal player error, not a bad file: the same link again at the same place, each time without one suspect: tunnelling and
                // built-in subtitles first, then audio passthrough; only then another source (APP_SPEC 6.11)
                if (e.errorCode == PlaybackException.ERROR_CODE_FAILED_RUNTIME_CHECK) {
                    if (retryLink != cur.url) { retryLink = cur.url; retries = 0 }
                    val hadText = primary?.let { isEmbeddedSub(it) } == true || secondary?.let { isEmbeddedSub(it) } == true || syncActive
                    val first = retries == 0 && (tunnel || hadText)
                    if (first || !pcm) {
                        retries++
                        if (player.currentPosition > 0) time = player.currentPosition / 1000.0
                        if (hadText) { noBuiltIn = cur.url; primary = null; secondary = null; embeddedText = ""; subs = subs.filter { !isEmbeddedSub(it) }; scope.launch { loadSubs(videoID, cur.extraSubs) } }
                        audioApplied = false
                        if (first && !tunnel) { player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverridesOfType(C.TRACK_TYPE_TEXT).setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build(); load(cur.url, time) }
                        else { swapped = true; if (first) { tunnelBad = true; tunnel = false } else pcm = true }   // a new player; it loads the link again by itself
                        return
                    }
                }
                triedSources += cur.url
                val next = sources.filter { it.playable && it.url !in triedSources }.firstOrNull()
                if (cur.fallback && next != null) { App.showToast(tr("Nguồn lỗi, thử nguồn khác", "Source failed, trying another")); switchTo(next) } else failed = e.errorCodeName
            }
        }
        player.addListener(l); onDispose { player.removeListener(l) }
    }

    var lastSave by remember { mutableDoubleStateOf(0.0) }
    val skipped = remember { mutableSetOf<Double>() }
    LaunchedEffect(player) { while (true) { delay(250)
        if (ready) { time = player.currentPosition / 1000.0; if (player.duration > 0) duration = player.duration / 1000.0 }
        val nowMs = System.currentTimeMillis()
        if (ready && player.isPlaying && wl.lastTick > 0) wl.acc += ((nowMs - wl.lastTick) / 1000.0).coerceIn(0.0, 1.5)
        wl.lastTick = nowMs
        if (ready && Math.abs(time - lastSave) > 20 && duration > 0) { lastSave = time; saveProgress(time, duration) }
        val seg = segments.firstOrNull { time >= it.start - 1 && time < it.end - 1 }
        if (ready && prefs.getBoolean("autoSkipIntro", false) && seg != null && seg.kind != "outro" && skipped.add(seg.start)) seekTo(seg.end)
        if (ready && prefs.getBoolean("autoNext", false) && nextEp != null && duration > 120 && !nextCancelled) { val rem = duration - time
            if (rem <= 10 && rem > 0.4) nextCountdown = kotlin.math.ceil(rem).toInt() else if (rem <= 0.4) { nextCountdown = null; nextCancelled = true; playEpisode(nextEp) } else nextCountdown = null } else if (nextCountdown != null) nextCountdown = null
    } }
    // auto sync: listen (invisibly) to a built-in text track and shift the addon subtitle to match its timing, only when confident
    LaunchedEffect(primary?.id, ready, pCues.size, subs.size) {
        val p0 = primary ?: return@LaunchedEffect
        if (!ready || !prefs.getBoolean("sub_autoSync", true) || subOffset != 0.0 || p0.url.startsWith("embedded:") || syncFor == p0.id || pCues.isEmpty()) return@LaunchedEffect
        val embs = embeddedItems().filter { !it.bitmap }
        val e = embs.firstOrNull { Langs.matches(it.lang, "en") } ?: embs.firstOrNull() ?: return@LaunchedEffect
        val g = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }.getOrNull(e.url.removePrefix("embedded:").toInt()) ?: return@LaunchedEffect
        syncFor = p0.id; syncStarts.clear(); lastSeekAt = System.currentTimeMillis(); syncActive = true
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false).setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, 0)).build()
        var waited = 0
        try { while (waited < 300 && syncStarts.size < 25) { delay(2000); waited += 2 } } finally {
            syncActive = false
            val keepEmb = primary?.url?.startsWith("embedded:") == true || secondary?.url?.startsWith("embedded:") == true
            if (!keepEmb) player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
        }
        val tol = prefs.getInt("sub_syncTol", 300) / 1000.0
        val r = SubAlign.bestOffset(syncStarts.toList(), pCues.map { it.start })
        if (subOffset == 0.0 && r != null && Math.abs(r) > tol) {
            val v = Math.round(-r * 10) / 10.0   // this player adds the offset to the clock (iOS subtracts it)
            subOffset = v
            App.showToast(tr("Đã đồng bộ phụ đề", "Subtitles synced") + " " + (if (v > 0) "+" else "") + v + "s")
        }
    }
    LaunchedEffect(subOffset) { val vid = videoID; App.mutate { p -> p.subOffsets = if (subOffset == 0.0) p.subOffsets - vid else p.subOffsets + (vid to subOffset) } }
    LaunchedEffect(showControls, paused, panel, hideTick) { if (showControls && !paused && panel == null) { delay(4000); showControls = false } }
    LaunchedEffect(hudTick) { if (hudTick > 0) { delay(900); hud = null } }
    LaunchedEffect(flashTick) { if (flashTick > 0) { delay(700); flash = null } }
    DisposableEffect(player) { onDispose { if (duration > 0 && player.currentPosition > 5000) saveProgress(player.currentPosition / 1000.0, duration); SmartDownloads.playerClosed(); App.scope.launch(Dispatchers.IO) { runCatching { App.flushHistory() } } } }
    // Android TV remote (APP_SPEC 16.6): OK = play/pause (or Skip intro / Next episode when shown), left/right = 10 s, up/down = controls,
    // media keys always work. With the controls up the D-pad moves between buttons; Back closes a panel, then the controls, then the player.
    val rootFr = remember { FocusRequester() }; val playFr = remember { FocusRequester() }; val fm = LocalFocusManager.current
    val tvSkip = remember { arrayOfNulls<() -> Unit>(1) }
    fun tvSeek(d: Int) { seekTo((time + d).coerceIn(0.0, maxOf(duration, 0.0))); val side = if (d < 0) "back" else "fwd"; flashTotal = if (flash == side) flashTotal + kotlin.math.abs(d) else kotlin.math.abs(d); flashTick++; flash = side }
    // hold ◀/▶: accelerating seek, previewed on a bar, applied once on release (APP_SPEC 16.6)
    var tvHold by remember { mutableStateOf<Double?>(null) }
    var revealTop by remember { mutableStateOf(false) }
    val optFr = remember { FocusRequester() }; val panelFr = remember { FocusRequester() }; var tvLast by remember { mutableStateOf("subs") }   // tvLast: the panel that was open, its button gets the focus back
    fun optOf(n: String) = if (tvLast == n) Modifier.focusRequester(optFr) else Modifier
    val barFr = remember { FocusRequester() }   // TV: ▼ opens the controls on the progress bar (Cane 18/12)
    var tvFocused by remember { mutableStateOf(false) }
    var tvRootFocused by remember { mutableStateOf(false) }   // the player itself, not one of its buttons
    var tvBackArmed by remember { mutableStateOf(false) }
    /** TV: the controls open on play/pause (Cane 18/12); only after closing a panel with Back does focus go back to the button that opened it. */
    var tvToOpt by remember { mutableStateOf(false) }
    fun tvToggle() { if (player.isPlaying) player.pause() else player.play(); showControls = true; scheduleHide() }
    fun tvPreview(e: KeyEvent): Boolean {
        if (e.type == KeyEventType.KeyUp && tvHold != null && (e.key == Key.DirectionLeft || e.key == Key.DirectionRight)) { seekTo(tvHold!!); tvHold = null; return true }
        // one Back with the controls up hides them at once, whichever button is focused (Cane 18/12)
        if (e.key == Key.Back) {
            // a panel (subtitles, audio…): one Back closes it straight back to the controls; Compose's own Back would only drop
            // the focus inside the panel and leave it open (Cane 18/12)
            if (panel != null) { if (e.type == KeyEventType.KeyUp) { tvToOpt = true; tvLast = panel!!; panel = null; revealTop = false; showControls = true; scheduleHide() }; return true }
            if (e.type == KeyEventType.KeyDown) { tvBackArmed = showControls && panel == null && !locked; return tvBackArmed }
            if (e.type == KeyEventType.KeyUp && tvBackArmed) { tvBackArmed = false; showControls = false; runCatching { rootFr.requestFocus() }; return true }
            return false
        }
        if (e.type != KeyEventType.KeyDown) return false
        when (e.key) {
            Key.MediaPlayPause, Key.MediaPlay, Key.MediaPause, Key.Spacebar -> { tvToggle(); return true }
            Key.MediaFastForward -> { tvSeek(10); return true }
            Key.MediaRewind -> { tvSeek(-10); return true }
        }
        val horiz = e.key == Key.DirectionLeft || e.key == Key.DirectionRight
        if (panel != null || locked) return false
        if (!showControls && horiz && e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount > 0) {
            val r = e.nativeKeyEvent.repeatCount
            val step = minOf(1.0 + r * 0.25, 30.0)   // ~1 s per repeat at first, faster the longer it is held
            val dir = if (e.key == Key.DirectionLeft) -1 else 1
            tvHold = ((tvHold ?: time) + dir * step).coerceIn(0.0, maxOf(duration, 0.0)); return true
        }
        if (!showControls) return when (e.key) {
            Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> { tvSkip[0]?.invoke() ?: tvToggle(); true }
            Key.DirectionLeft -> { tvSeek(-10); true }
            Key.DirectionRight -> { tvSeek(10); true }
            Key.DirectionUp -> { revealTop = false; showControls = true; scheduleHide(); true }   // options rise from the bottom
            Key.DirectionDown -> { revealTop = true; showControls = true; scheduleHide(); true }  // controls drop from the top
            else -> false
        }
        scheduleHide(); return false
    }
    fun tvLeftover(e: KeyEvent): Boolean {
        if (e.type != KeyEventType.KeyDown) return false
        if (e.key !in listOf(Key.DirectionUp, Key.DirectionDown, Key.DirectionLeft, Key.DirectionRight, Key.DirectionCenter, Key.Enter)) return false
        if (!tvRootFocused) return false   // a button has focus: let the D-pad move between buttons
        if (panel != null) { fm.moveFocus(FocusDirection.Enter); return true }
        if (showControls) { runCatching { playFr.requestFocus() }; return true }
        return false
    }
    if (Flavor.tv) LaunchedEffect(showControls, panel, locked) {
        delay(80)
        runCatching { when { panel != null -> { rootFr.requestFocus(); if (panel == "subs" || runCatching { panelFr.requestFocus() }.isFailure) fm.moveFocus(FocusDirection.Enter) }; showControls && !locked -> (if (Flavor.tv && tvToOpt) optFr else if (Flavor.tv && revealTop) barFr else if (Flavor.tv) playFr else if (revealTop) playFr else optFr).requestFocus().also { tvToOpt = false }; else -> rootFr.requestFocus() } }
    }
    if (Flavor.tv) LaunchedEffect(tvFocused) { if (!tvFocused) { delay(60); runCatching { if (showControls && !locked && panel == null) playFr.requestFocus() else rootFr.requestFocus() } } }
    BackHandler { if (panel != null) { panel = null; scheduleHide() } else if (Flavor.tv && nextCountdown != null) { nextCancelled = true; nextCountdown = null } else if (Flavor.tv && showControls) showControls = false else onExit() }

    val screenW = LocalContext.current.resources.displayMetrics.widthPixels.toFloat(); val screenH = LocalContext.current.resources.displayMetrics.heightPixels.toFloat()
    val am = ctx.getSystemService(android.content.Context.AUDIO_SERVICE) as android.media.AudioManager

    Box(Modifier.fillMaxSize().background(Color.Black).then(if (Flavor.tv) Modifier.onFocusChanged { tvFocused = it.hasFocus; tvRootFocused = it.isFocused }.focusRequester(rootFr).onPreviewKeyEvent { tvPreview(it) }.onKeyEvent { tvLeftover(it) }.focusable() else Modifier)) {
        key(compat) { AndroidView({ c -> (if (compat) android.view.LayoutInflater.from(c).inflate(R.layout.player_texture, null) as PlayerView else PlayerView(c)).apply { useController = false; this.player = player; setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER); subtitleView?.visibility = android.view.View.GONE; setKeepContentOnPlayerReset(true) } },
            Modifier.fillMaxSize(), update = { it.resizeMode = if (fill) AspectRatioFrameLayout.RESIZE_MODE_ZOOM else AspectRatioFrameLayout.RESIZE_MODE_FIT }) }

        // subtitles
        val bottomPad = 12.dp + with(dens) { (subPos * (minOf(screenW, screenH) / dens.density - 120f)).dp }   // fixed: never jumps up with the controls (APP_SPEC 6.3)
        val pText = if (!subsOn) null else if (primary?.url?.startsWith("embedded:") == true) embeddedText.ifEmpty { null } else pCues.firstOrNull { time + subOffset >= it.start && time + subOffset < it.end }?.text
        val secEmbedded = primary?.url?.startsWith("embedded:") != true && secondary?.url?.startsWith("embedded:") == true
        val sText = if (!subsOn || !bilingual) null else if (secEmbedded) embeddedText.ifEmpty { null } else sCues.firstOrNull { time + subOffset >= it.start && time + subOffset < it.end }?.text
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().wrapContentHeight(Alignment.Bottom).padding(bottom = bottomPad).padding(horizontal = 60.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.Bottom)) {
            pText?.let { StyledCue(it, subSize, false) }
            sText?.let { if (prefs.getString("sub2_pos", "below") != "top") StyledCue(it, prefs.getFloat("sub2_size", 18f), true) }
        }

        if (prefs.getString("sub2_pos", "below") == "top") sText?.let { Box(Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 24.dp)) { StyledCue(it, prefs.getFloat("sub2_size", 18f), true) } }

        // gestures
        if (panel == null) Box(Modifier.fillMaxSize()
            .pointerInput(locked) { detectTapGestures(onTap = { showControls = !showControls; if (showControls) scheduleHide() }, onDoubleTap = { o -> if (!locked) {
                val back = o.x < size.width / 2; seekTo(if (back) maxOf(0.0, time - 10) else minOf(duration, time + 10))
                val side = if (back) "back" else "fwd"; flashTotal = if (flash == side) flashTotal + 10 else 10; flashTick++; flash = side; Haptic.tick() } }) }
            .pointerInput(locked) { if (!locked) { var kind: String? = null; var start = 0f; var startX = 0f; var acc = Offset.Zero; var lastMin = 0
                detectDragGestures(onDragStart = { o -> kind = null; acc = Offset.Zero; startX = o.x }, onDragEnd = { if (kind == "seek") seekDelta?.let { d -> seekTo((start + d).toDouble().coerceIn(0.0, duration)) }; seekDelta = null; kind = null; hudTick++ }, onDragCancel = { seekDelta = null; kind = null }) { change, d ->
                    change.consume(); acc += d
                    if (kind == null) { if (kotlin.math.abs(acc.x) < 14 && kotlin.math.abs(acc.y) < 14) return@detectDragGestures
                        if (kotlin.math.abs(acc.x) > kotlin.math.abs(acc.y)) { kind = "seek"; start = time.toFloat(); lastMin = 0 } else { kind = if (startX < size.width / 2) "brightness" else "volume"
                            start = if (kind == "brightness") (act.window.attributes.screenBrightness.takeIf { it >= 0 } ?: 0.5f) else am.getStreamVolume(android.media.AudioManager.STREAM_MUSIC).toFloat() / am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC) } }
                    if (kind == "seek") { val target = (start + acc.x / size.width * 180f).coerceIn(0f, duration.toFloat()); val dd = (target - start).toInt(); seekDelta = dd
                        val mk = ((target - start) / 60).toInt(); if (mk != lastMin) { lastMin = mk; Haptic.tick() } }
                    else { val nv = (start - acc.y / (size.height * 0.6f)).coerceIn(0f, 1f)
                        if (kind == "brightness") { val lp = act.window.attributes; lp.screenBrightness = nv.coerceAtLeast(0.02f); act.window.attributes = lp } else am.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, (nv * am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)).toInt(), 0)
                        hud = (kind ?: "volume") to nv; hudTick++ } } } })

        // HUD
        hud?.let { (k, v) -> Row(Modifier.fillMaxSize().padding(horizontal = 76.dp), verticalAlignment = Alignment.CenterVertically) {
            if (k == "volume") Spacer(Modifier.weight(1f))
            Column(Modifier.background(Color.Black.copy(alpha = 0.5f), CircleShape).padding(vertical = 14.dp, horizontal = 12.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(if (k == "brightness") Icons.Filled.WbSunny else if (v <= 0.01f) Icons.Filled.VolumeOff else Icons.Filled.VolumeUp, null, tint = Color.White)
                Box(Modifier.size(6.dp, 150.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.25f)), Alignment.BottomCenter) { Box(Modifier.fillMaxWidth().height((150 * v).dp).background(Color.White)) } }
            if (k == "brightness") Spacer(Modifier.weight(1f)) } }
        seekDelta?.let { d -> Box(Modifier.fillMaxSize(), Alignment.Center) {
            Text((if (d >= 0) "+" else "-") + (if (kotlin.math.abs(d) >= 60) "%d:%02d".format(kotlin.math.abs(d) / 60, kotlin.math.abs(d) % 60) else "${kotlin.math.abs(d)}s"), color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.offset(y = (-82).dp))
            Text(clock((time + d).coerceIn(0.0, duration)), color = Color.White.copy(alpha = 0.9f), fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.offset(y = 74.dp)) } }
        tvHold?.let { h -> Box(Modifier.fillMaxSize().padding(horizontal = 75.dp, vertical = 40.dp), Alignment.BottomCenter) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                val d = (h - time).toInt()
                Text((if (d >= 0) "+" else "-") + clock(kotlin.math.abs(d).toDouble()) + "   " + clock(h), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.background(Color.Black.copy(alpha = 0.55f), CircleShape).padding(horizontal = 14.dp, vertical = 5.dp))
                Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.3f))) {
                    Box(Modifier.fillMaxWidth(if (duration > 0) (h / duration).toFloat().coerceIn(0f, 1f) else 0f).fillMaxHeight().background(Color.White)) }
            } } }
        flash?.let { f -> Box(Modifier.fillMaxSize()) { Column(Modifier.align(if (f == "back") Alignment.CenterStart else Alignment.CenterEnd).padding(horizontal = 90.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(if (f == "back") Icons.Filled.FastRewind else Icons.Filled.FastForward, null, tint = Color.White, modifier = Modifier.size(34.dp)); Text("$flashTotal s", color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold) } } }

        // skip overlay
        val seg = segments.firstOrNull { time >= it.start - 1 && time < it.end - 1 }; val rem = duration - time
        val nextVisible = nextEp != null && nextCountdown == null && !nextCancelled && duration > 300 && (seg?.kind == "outro" || rem <= 40)
        val skipAct: (() -> Unit)? = if (locked || panel != null || !ready) null else when {
            nextCountdown != null -> fun() { nextCancelled = true; nextCountdown = null; nextEp?.let { playEpisode(it) } }
            nextVisible -> fun() { nextCancelled = true; nextEp?.let { playEpisode(it) } }
            seg != null && (seg.kind != "outro" || nextEp == null) -> { val end = seg.end; fun() { seekTo(end) } }
            else -> null
        }
        tvSkip[0] = skipAct
        if (!locked && panel == null && ready) Box(Modifier.fillMaxSize().padding(end = 40.dp, bottom = if (showControls) 110.dp else 60.dp), Alignment.BottomEnd) {
            when {
                nextCountdown != null -> Column(Modifier.background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(14.dp)).padding(12.dp), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("${t("nextEpIn")} ${nextCountdown}s", color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    if (Flavor.tv) Text(tr("OK: xem ngay  ·  Back: huỷ", "OK: play now  ·  Back: cancel"), color = Color.White.copy(alpha = 0.7f), fontSize = 13.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(t("cancel"), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.glass(CircleShape, 0.6f).tap { nextCancelled = true; nextCountdown = null }.padding(horizontal = 14.dp, vertical = 8.dp))
                        Text(t("playNow"), color = Color.Black, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.clip(CircleShape).background(Color.White).tap { nextCancelled = true; nextCountdown = null; nextEp?.let { playEpisode(it) } }.padding(horizontal = 14.dp, vertical = 8.dp)) } }
                nextVisible -> Row(Modifier.clip(CircleShape).background(Color.White).tap { nextCancelled = true; nextEp?.let { playEpisode(it) } }.padding(horizontal = 18.dp, vertical = 11.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(t("nextEpisode"), color = Color.Black, fontSize = 15.sp, fontWeight = FontWeight.SemiBold); Icon(Icons.Filled.SkipNext, null, tint = Color.Black, modifier = Modifier.padding(start = 6.dp).size(18.dp)) }
                seg != null && (seg.kind != "outro" || nextEp == null) -> Row(Modifier.glass(CircleShape, 0.6f).border(1.dp, Color.White.copy(alpha = 0.5f), CircleShape).tap { seekTo(seg.end) }.padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(t(if (seg.kind == "intro") "skipIntro" else if (seg.kind == "recap") "skipRecap" else "skipOutro"), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold); Icon(Icons.Filled.FastForward, null, tint = Color.White, modifier = Modifier.padding(start = 6.dp).size(18.dp)) }
            }
        }

        // controls
        AnimatedVisibility(showControls && !locked && panel == null,
            enter = fadeIn(tween(200)) + (if (Flavor.tv) slideInVertically(tween(260)) { h -> if (revealTop) -h / 8 else h / 8 } else EnterTransition.None),
            exit = fadeOut(tween(200))) {
            Box(Modifier.fillMaxSize()) {
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.55f), Color.Transparent, Color.Black.copy(alpha = 0.65f)))))
                Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 75.dp).padding(top = 10.dp, bottom = 12.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(14.dp, Alignment.End)) {
                        if (!Flavor.tv) PIcon(Icons.Filled.Lock) { Haptic.medium(); locked = true; showControls = true; scheduleHide() }
                        if (!Flavor.tv && !cur.offline) PIcon(if (CastHub.active) Icons.Filled.CastConnected else Icons.Outlined.Cast) { castPick = true }   // one list: Orbo TV + Chromecast (APP_SPEC 16.7, 17.5)
                        if (!Flavor.tv) PIcon(Icons.Filled.ArrowBack) { onExit() }   // TV: the remote's Back (Cane 18/12)
                    }
                    Spacer(Modifier.weight(1f))
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(cur.meta.name, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                        currentEp?.let { Text("S${it.season} E${it.episode}" + (it.title.takeIf { t -> t.isNotBlank() }?.let { t -> " • $t" } ?: ""), color = Color.White.copy(alpha = 0.8f), fontSize = 15.sp) }
                        // TV (Cane 18/12): the bar takes focus; ◀▶ once = 10 s, held = fast seek that speeds up the longer it is held
                        var barF by remember { mutableStateOf(false) }
                        var barHold by remember { mutableStateOf<Double?>(null) }
                        val barMod = if (!Flavor.tv) Modifier else Modifier.focusRequester(barFr).onFocusChanged { barF = it.isFocused; if (!it.isFocused && barHold != null) { barHold = null; scrubbing = false } }
                            .onKeyEvent { e ->
                                val dir = when (e.key) { Key.DirectionLeft -> -1; Key.DirectionRight -> 1; else -> 0 }
                                if (dir == 0 && e.type == KeyEventType.KeyDown && (e.key == Key.DirectionCenter || e.key == Key.Enter || e.key == Key.NumPadEnter)) { tvToggle(); scheduleHide(); return@onKeyEvent true }   // OK on the bar = pause / play (it did nothing)
                                if (dir == 0) return@onKeyEvent false
                                when (e.type) {
                                    KeyEventType.KeyDown -> { val r = e.nativeKeyEvent.repeatCount
                                        if (r > 0 && duration > 0) { val step = minOf(1.0 + r * 0.25, 30.0)
                                            val h = ((barHold ?: time) + dir * step).coerceIn(0.0, duration); barHold = h; scrubbing = true; scrubVal = (h / duration).toFloat() }
                                        scheduleHide(); true }
                                    KeyEventType.KeyUp -> { val h = barHold
                                        if (h != null) { seekTo(h); barHold = null; scrubbing = false } else tvSeek(dir * 10)
                                        scheduleHide(); true }
                                    else -> false
                                } }.focusProperties { down = playFr }.focusable()   // ▼ from the bar always lands on play/pause (Cane 19/12)
                        Box(barMod) {
                            Slider(if (scrubbing) scrubVal else (if (duration > 0) (time / duration).toFloat() else 0f), { scrubbing = true; scrubVal = it; scheduleHide() }, Modifier.fillMaxWidth().focusProperties { canFocus = !Flavor.tv },
                                onValueChangeFinished = { seekTo(scrubVal * duration); scrubbing = false }, colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f)),
                                thumb = { Box(Modifier.size(if (barF) 20.dp else 12.dp, if (barF) 20.dp else 16.dp).clip(CircleShape).background(Color.White)) },
                                track = { st -> SliderDefaults.Track(st, colors = SliderDefaults.colors(activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f)), thumbTrackGapSize = 0.dp, trackInsideCornerSize = 0.dp, drawStopIndicator = null, modifier = Modifier.height(if (barF) 6.dp else 3.dp)) })
                            if (scrubbing) Text(clock(scrubVal * duration), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.align(Alignment.TopCenter).offset(y = (-34).dp).background(Color.Black.copy(alpha = 0.55f), CircleShape).padding(horizontal = 10.dp, vertical = 4.dp))
                        }
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                            if (Flavor.tv) PIcon(if (paused) Icons.Filled.PlayArrow else Icons.Filled.Pause, modifier = Modifier.focusRequester(playFr)) { if (player.isPlaying) player.pause() else player.play(); scheduleHide() }   // TV: first in the row (Cane 18/12)
                            if (nextEp != null) PIcon(Icons.Filled.SkipNext) { nextEp.let { playEpisode(it) } }
                            PIcon(Icons.Outlined.ClosedCaption, modifier = optOf("subs")) { panel = "subs" }
                            PIcon(Icons.Outlined.VolumeUp, modifier = optOf("audio")) { refreshAudio(); panel = "audio" }
                            PIcon(Icons.Outlined.Cloud, modifier = optOf("sources")) { panel = "sources" }
                            if (speed == 1f) PIcon(Icons.Outlined.Speed, modifier = optOf("speed")) { panel = "speed" }
                            else Box(optOf("speed").size(44.dp).tap { Haptic.tap(); panel = "speed" }, Alignment.Center) { Text(speedLabel(speed) + "x", color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold) }
                            if (!Flavor.tv) PIcon(if (fill) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen) { fill = !fill; scheduleHide() }
                            if (episodes.isNotEmpty()) PIcon(Icons.Outlined.Layers, modifier = optOf("episodes")) { epSeason = currentEp?.season ?: 1; panel = "episodes" }
                            Spacer(Modifier.weight(1f))
                            Text("${clock(time)} / ${clock(duration)}", color = Color.White, fontSize = 16.sp)
                        }
                    }
                }
                if (!Flavor.tv) Row(Modifier.align(Alignment.Center), horizontalArrangement = Arrangement.spacedBy(64.dp), verticalAlignment = Alignment.CenterVertically) {   // TV: no centre ±10 s / play (Cane 18/12)
                    PIcon(Icons.Filled.Replay10, 34) { seekTo(maxOf(0.0, time - 10)); scheduleHide() }
                    PIcon(if (paused) Icons.Filled.PlayArrow else Icons.Filled.Pause, 48, Modifier.focusRequester(playFr)) { if (player.isPlaying) player.pause() else player.play(); scheduleHide() }
                    PIcon(Icons.Filled.Forward10, 34) { seekTo(minOf(duration, time + 10)); scheduleHide() }
                }
            }
        }
        if (locked && showControls) Box(Modifier.fillMaxSize().statusBarsPadding().padding(top = 14.dp, end = 22.dp), Alignment.TopEnd) { PIcon(Icons.Filled.LockOpen) { Haptic.medium(); locked = false; scheduleHide() } }
        if (locked) Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures(onTap = { showControls = !showControls; if (showControls) scheduleHide() }) })

        if (casting) CastingOverlay(cur.meta.name, cur.meta.poster, onStop = {
            if (OrboLan.target != null) scope.launch { val p = OrboLan.stop(); casting = false; if (p > 0) seekTo(p); player.play() }
            else { val p = OrboCast.positionSec; OrboCast.stop(); casting = false; if (p > 0) seekTo(p); player.play() }
        }, onClose = { onExit() })
        if (castPick) CastPicker { castPick = false }
        // panels
        if (panel != null) Box(Modifier.fillMaxSize()) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = if (panel == "subs") 0.88f else 0.45f)).focusProperties { canFocus = !Flavor.tv }.tap { panel = null; scheduleHide() })
            if (panel == "subs") SubsPanel(subs, primary, secondary, subsOn, bilingual, subLang, subOffset, subSize, subPos, prof,
                onClose = { panel = null; scheduleHide() }, onLang = { subLang = it },
                onSubsOn = { on -> subsOn = on; userPicked = true; if (!on) scope.launch { choose(null, null) } else (subs.firstOrNull { !isUnknownSub(it) } ?: subs.firstOrNull())?.let { f -> scope.launch { choose(f, null) } } },
                onPick = { s -> userPicked = true
                    var np = primary; var ns = secondary
                    if (!bilingual) { np = if (primary == s) null else s; ns = null } else if (primary == s) { np = secondary; ns = null } else if (secondary == s) ns = null else if (primary == null) np = s else if (secondary == null) ns = s else ns = s
                    scope.launch { choose(np, ns) } },
                onBilingual = { on -> bilingual = on; prefs.edit().putBoolean("bilingual", on).apply(); if (!on && secondary != null) { userPicked = true; scope.launch { choose(primary, null) } } },
                onOffset = { subOffset = it }, onSize = { d -> val step = d - subSize; subSize = d; prefs.edit().apply { putFloat("subSize", d); if (bilingual) putFloat("sub2_size", (prefs.getFloat("sub2_size", 18f) + step).coerceIn(12f, 40f)) }.apply() }, onPos = { subPos = it; prefs.edit().putFloat("subPos", it).apply() })
            else if (panel == "speed") SpeedPanel(speed, panelFr) { speed = it }
            else Column(Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(if (panel == "episodes") 440.dp else 340.dp).background(Color(0xCC15161C)).padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(when (panel) { "sources" -> t("streams"); "audio" -> t("audio"); else -> t("episodes") }, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                var menu by remember { mutableStateOf(false) }
                if (panel == "episodes") Box { Text(t("season") + " " + epSeason + " ▾", color = Color.White, modifier = Modifier.tap { menu = true }.padding(vertical = 4.dp))
                    if (menu) HoldMenu(episodes.map { it.season }.distinct().sorted().map { sn -> MenuItem(t("season") + " " + sn) { epSeason = sn } }, { menu = false }) }
                Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    when (panel) {
                        "sources" -> { if (sources.none { it.playable }) Text(if (loadingSources) t("findingSources") else noSource(), color = Color.White.copy(alpha = 0.6f)); val shown = sources.filter { it.playable }.take(60); val at = shown.indexOfFirst { it.url == cur.url }.coerceAtLeast(0); shown.forEachIndexed { i, s -> val l = s.info.label; PRow(s.addon + " · " + (l.ifEmpty { s.name }), s.detail, s.url == cur.url, if (i == at) Modifier.focusRequester(panelFr) else Modifier) { switchTo(s); panel = null; scheduleHide() } } }
                        "audio" -> { if (audio.isEmpty()) Text(t("none"), color = Color.White.copy(alpha = 0.6f)); audio.forEachIndexed { i, a -> PRow(a.title, null, a.selected, if (i == audio.indexOfFirst { it.selected }.coerceAtLeast(0)) Modifier.focusRequester(panelFr) else Modifier) { selectAudio(a) } } }
                        else -> { val eps = episodes.filter { it.season == epSeason }.sortedBy { it.episode }; val at = eps.indexOfFirst { it.id == videoID }.coerceAtLeast(0); eps.forEachIndexed { i, v -> EpRow(v, v.id == videoID, cur.meta.background, if (i == at) Modifier.focusRequester(panelFr) else Modifier) { panel = null; playEpisode(v) } } }
                    }
                }
            }
        }

        LaunchedEffect(cur.meta.imdbID) {
            val id = cur.meta.imdbID; if (!id.startsWith("tt")) return@LaunchedEffect
            val body = withContext(Dispatchers.IO) { Net.get("https://api.tiffara.com/titles/$id/parentsGuide", mapOf("Accept" to "application/json"), timeout = 10) } ?: return@LaunchedEffect
            val cats = runCatching { JSONObject(body).optJSONArray("parentsGuide") }.getOrNull() ?: return@LaunchedEffect
            val names = mapOf("SEXUAL_CONTENT" to tr("Khỏa thân", "Nudity"), "VIOLENCE" to tr("Bạo lực", "Violence"), "PROFANITY" to tr("Ngôn từ tục", "Profanity"), "ALCOHOL_DRUGS" to tr("Rượu, ma túy", "Alcohol & drugs"), "FRIGHTENING_INTENSE_SCENES" to tr("Cảnh đáng sợ", "Frightening scenes"))
            val order = mapOf("severe" to 0, "moderate" to 1, "mild" to 2); val lvName = mapOf("severe" to tr("Nặng", "Severe"), "moderate" to tr("Vừa", "Moderate"), "mild" to tr("Nhẹ", "Mild"))
            val out = ArrayList<Triple<Int, String, String>>()
            for (i in 0 until cats.length()) {
                val c = cats.optJSONObject(i) ?: continue; val name = names[c.optString("category").uppercase()] ?: continue; val bd = c.optJSONArray("severityBreakdowns") ?: continue
                var none = 0; var domLv = ""; var domVotes = -1
                for (j in 0 until bd.length()) { val b = bd.optJSONObject(j) ?: continue; val lv = b.optString("severityLevel").lowercase(); val v = b.optInt("voteCount"); if (lv == "none") none = v else if (v > domVotes) { domVotes = v; domLv = lv } }
                val r = order[domLv] ?: continue; if (domVotes <= none) continue
                out.add(Triple(r, name, lvName[domLv] ?: domLv))
            }
            guide = out.sortedBy { it.first }.take(5).map { it.second to it.third }
        }
        // the lines appear one by one from the top, each fading in (APP_SPEC 6.3)
        var guideStep by remember { mutableIntStateOf(0) }
        LaunchedEffect(ready, guide) { if (ready && guide.isNotEmpty() && !guideShown) { guideShown = true; guideStep = 0; showGuide = true
            for (i in 1..guide.size) { delay(if (i == 1) 150 else 450); guideStep = i }
            delay(7000); showGuide = false } }
        AnimatedVisibility(showGuide && guide.isNotEmpty(), Modifier.align(Alignment.TopStart), enter = EnterTransition.None, exit = fadeOut(tween(400))) {
            Row(Modifier.padding(start = 75.dp, top = 24.dp).statusBarsPadding().height(IntrinsicSize.Min)) {
                val barA by animateFloatAsState(if (guideStep > 0) 1f else 0f, tween(450), label = "gbar")
                Box(Modifier.width(3.dp).fillMaxHeight().graphicsLayer { alpha = barA }.background(Color.White)); Spacer(Modifier.width(12.dp))
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) { guide.forEachIndexed { i, (n, l) ->
                    val on = i < guideStep
                    val a by animateFloatAsState(if (on) 1f else 0f, tween(450), label = "g$i")
                    val dy by animateFloatAsState(if (on) 0f else -6f, tween(450), label = "gy$i")
                    Row(Modifier.graphicsLayer { alpha = a; translationY = dy * density }) { Text(n, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp); Text(" · $l", color = Color.White.copy(alpha = 0.65f), fontSize = 15.sp) } } }
            }
        }
        if (switching || (!ready && failed == null)) LoadingView(cur.meta, if (switching) t("findingSources") else t("buildingPlayer"), onExit)
        failed?.let { f -> Column(Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = 0.8f), RoundedCornerShape(12.dp)).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(t("playerFailed"), color = Color.White, fontWeight = FontWeight.Bold); Text(errors.takeLast(3).joinToString("\n").ifEmpty { f }, color = Color.White.copy(alpha = 0.75f), fontSize = 11.sp)
            Text(t("back"), color = Theme.light, modifier = Modifier.tap { onExit() }) } }
    }
}

@Composable
private fun PIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, size: Int = 22, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }   // D-pad focus (TV): white disc behind the icon
    Box(modifier.size(if (Flavor.tv && size > 30) (size + 22).dp else 44.dp).onFocusChanged { f = it.isFocused }.then(if (f) Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.28f)) else Modifier).tap { Haptic.tap(); onClick() }, Alignment.Center) { Icon(icon, null, tint = Color.White, modifier = Modifier.size((size * 1.05f).dp)) }
}

/** "1.5" / "1.25" / "1.0" for the button and chips. */
private fun speedLabel(v: Float): String { var s = "%.2f".format(java.util.Locale.US, v).trimEnd('0'); if (s.endsWith(".")) s += "0"; return s }

/** Speed sheet (APP_SPEC 6.5): big readout, − slider + (steps of 0.05 between 0.25x and 4x) and preset chips, like YouTube. */
@Composable
private fun BoxScope.SpeedPanel(speed: Float, fr: FocusRequester, onSpeed: (Float) -> Unit) {
    fun set(v: Float) = onSpeed((Math.round(v * 20f) / 20f).coerceIn(0.25f, 4f))
    @Composable fun Round(icon: androidx.compose.ui.graphics.vector.ImageVector, onClick: () -> Unit) {
        var f by remember { mutableStateOf(false) }
        Box(Modifier.size(56.dp).onFocusChanged { f = it.isFocused }.clip(CircleShape).background(Color.White.copy(alpha = if (f) 0.35f else 0.12f)).tap { Haptic.tap(); onClick() }, Alignment.Center) { Icon(icon, null, tint = Color.White, modifier = Modifier.size(26.dp)) }
    }
    Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp).widthIn(max = 720.dp).fillMaxWidth()
        .clip(RoundedCornerShape(24.dp)).background(Color(0xFF212121)).padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Box(Modifier.size(50.dp, 5.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.3f)))
        Text("%.2f".format(java.util.Locale.US, speed) + "x", color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Round(Icons.Filled.Remove) { set(speed - 0.05f) }
            Slider(speed, { set(it) }, Modifier.weight(1f).focusProperties { canFocus = !Flavor.tv }, valueRange = 0.25f..4f,
                colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Color.White.copy(alpha = 0.3f)))
            Round(Icons.Filled.Add) { set(speed + 0.05f) }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(0.25f, 0.5f, 0.75f, 1f, 1.25f, 1.5f, 2f, 3f, 4f).forEach { v ->
                var f by remember { mutableStateOf(false) }; val sel = speed == v
                Box((if (sel) Modifier.focusRequester(fr) else Modifier).weight(1f).height(40.dp).onFocusChanged { f = it.isFocused }.clip(CircleShape).then(if (f) Modifier.border(2.dp, Color.White, CircleShape) else Modifier)
                    .background(if (sel) Color.White else Color.White.copy(alpha = 0.12f)).tap { Haptic.select(); set(v) }, Alignment.Center) {
                    Text(speedLabel(v), color = if (sel) Color.Black else Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        Text(tr("1.0 = Bình thường", "1.0 = Normal"), color = Color.White.copy(alpha = 0.6f), fontSize = 12.sp)
    }
}

/** Episode list row (APP_SPEC 6.3): still on the left, title on the right, the summary below it fills the still's height, then "…". */
@Composable
private fun EpRow(v: Video, selected: Boolean, fallback: String?, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    Row(modifier.fillMaxWidth().onFocusChanged { f = it.isFocused }.focusRing(RoundedCornerShape(10.dp)).clip(RoundedCornerShape(10.dp))
        .background(if (selected) Color.White.copy(alpha = 0.14f) else Color.Transparent).tap { Haptic.select(); onClick() }.padding(8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        OImage(v.thumbnail, Modifier.width(128.dp).height(72.dp).clip(RoundedCornerShape(6.dp)).background(Color.White.copy(alpha = 0.08f))
            .then(if (selected) Modifier.border(2.dp, Color.White, RoundedCornerShape(6.dp)) else Modifier), maxPx = 400, fallback = fallback)
        Column(Modifier.weight(1f).height(72.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text("${v.episode}. ${v.title}", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!v.overview.isNullOrBlank()) Text(v.overview, color = Color.White.copy(alpha = 0.65f), fontSize = 12.sp, lineHeight = 15.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** When the player last went to the background / came back (for reopening a link that died meanwhile). */
private class BgState { var at = 0L; var fg = 0L; var tried = false
    fun recent() = at > 0 && (fg == 0L || System.currentTimeMillis() - fg < 15_000) }

@Composable
private fun PRow(title: String, sub: String?, selected: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    var f by remember { mutableStateOf(false) }
    Row(modifier.fillMaxWidth().onFocusChanged { f = it.isFocused }.focusRing(RoundedCornerShape(12.dp)).clip(RoundedCornerShape(12.dp)).background(if (selected) Color.White else Color.White.copy(alpha = 0.1f)).tap { Haptic.select(); onClick() }.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = if (selected) Color.Black else Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            if (sub != null) Text(sub, color = if (selected) Color.Black.copy(alpha = 0.6f) else Color.White.copy(alpha = 0.6f), fontSize = 12.sp, maxLines = 2)
        }
        if (selected) Icon(Icons.Filled.Check, null, tint = Color.Black)
    }
}

@Composable
fun StyledCue(text: String, size: Float, secondary: Boolean) {
    val pr = App.prefs
    fun hex(k: String, d: String) = runCatching { Color(android.graphics.Color.parseColor("#" + (pr.getString(k, d) ?: d))) }.getOrDefault(Color.White)
    val bold = if (secondary) pr.getBoolean("sub2_bold", false) else pr.getBoolean("sub_bold", false)
    val italic = secondary && pr.getBoolean("sub2_italic", true)
    val color = if (secondary) hex("sub2_color", "FFD60A") else hex("sub_color", "FFFFFF").copy(alpha = pr.getFloat("sub_textOp", 1f))
    val outline = pr.getBoolean("sub_outline", true); val shadow = pr.getBoolean("sub_shadow", true)
    val family = when (pr.getString("sub_font", "default")) { "rounded" -> androidx.compose.ui.text.font.FontFamily.SansSerif; "serif" -> androidx.compose.ui.text.font.FontFamily.Serif; "mono" -> androidx.compose.ui.text.font.FontFamily.Monospace; else -> androidx.compose.ui.text.font.FontFamily.Default }
    val a = remember(text, secondary, bold, italic) { SubParser.styled(text, bold = bold, italic = italic, fill = true) }
    val bgOp = pr.getFloat("sub_bgOp", 0f)
    Text(a, color = color, fontSize = size.sp, textAlign = TextAlign.Center, lineHeight = (size * 1.25f).sp, fontFamily = family,
        style = androidx.compose.ui.text.TextStyle(shadow = if (outline || shadow) androidx.compose.ui.graphics.Shadow(Color.Black, Offset(0f, 0f), if (outline) 7f else 4f) else null),
        modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(hex("sub_bg", "000000").copy(alpha = bgOp)).padding(horizontal = 8.dp, vertical = 2.dp))
}

@Composable
private fun LoadingView(meta: Meta, status: String, onExit: () -> Unit) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        OImage((meta.background ?: meta.poster)?.hiRes(), Modifier.fillMaxSize().alpha(0.35f), 1200)
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.7f)))))
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(20.dp, 10.dp), horizontalArrangement = Arrangement.End) { Box(Modifier.size(44.dp).tap { onExit() }, Alignment.Center) { Icon(Icons.Filled.ArrowBack, null, tint = Color.White) } }
        Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            LogoView(meta, maxWidth = 320.dp, maxHeight = 130.dp, alignment = Alignment.Center, fontSize = 34)
            Text(status, color = Color.White.copy(alpha = 0.7f), fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun SubsPanel(subs: List<SubItem>, primary: SubItem?, secondary: SubItem?, subsOn: Boolean, bilingual: Boolean, subLangSel: String, offset: Double, size: Float, pos: Float, prof: Prof?,
    onClose: () -> Unit, onLang: (String) -> Unit, onSubsOn: (Boolean) -> Unit, onPick: (SubItem) -> Unit, onBilingual: (Boolean) -> Unit, onOffset: (Double) -> Unit, onSize: (Float) -> Unit, onPos: (Float) -> Unit) {
    val prio = prof?.subPriority ?: emptyList()
    fun langName(s: SubItem) = if (isUnknownSub(s)) t("unknown") else Langs.all.firstOrNull { Langs.matches(s.lang, it.code) }?.name ?: s.lang.uppercase()
    fun rk(s: SubItem): Int = if (isUnknownSub(s)) prio.indexOf("unknown").let { if (it < 0) 999 else it } else prio.indexOfFirst { Langs.matches(s.lang, it) }.let { if (it < 0) 999 else it }
    // "Only show preferred languages" (profile setting, synced; same as iOS): other languages are left out, subtitles that come with
    // the stream ("unknown") always stay (Cane 18/12: the TV listed every language)
    val only = prof?.onlyPreferredSubs == true && prio.isNotEmpty()
    val ordered = subs.filter { !it.bitmap && (!only || isUnknownSub(it) || rk(it) < 999 || it == primary || it == secondary) }.sortedWith(compareBy({ rk(it) }, { !it.matched }))
    val groups = ordered.groupBy { langName(it) }.toList().sortedBy { (_, v) -> rk(v.first()) }
    val sel = subLangSel.ifEmpty { primary?.let { langName(it) } ?: groups.firstOrNull()?.first ?: "" }
    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(start = 24.dp, end = 24.dp, top = 12.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(t("subtitles"), color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            PillSwitch(subsOn, onSubsOn); Spacer(Modifier.width(14.dp))
            PIcon(Icons.Filled.Close, 22) { onClose() }
        }
        // TV (Cane 19/12, fixed entry points): ◀▶ between the columns lands on the selected language / the chosen subtitle (else the first) /
        // the first style control, never on the row that happens to sit at the same height
        val langFr = remember { FocusRequester() }; val subFr = remember { FocusRequester() }; val styleFr = remember { FocusRequester() }
        val shown = groups.firstOrNull { it.first == sel }?.second ?: emptyList()
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(26.dp)) {
            if (subsOn) {
                Column(Modifier.width(210.dp).focusProperties { enter = { if (groups.isNotEmpty()) langFr else FocusRequester.Default } }.focusGroup(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(t("languages"), color = Color.White.copy(alpha = 0.6f), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { groups.forEachIndexed { gi, (g, l) -> PRow("$g  (${l.size})", null, sel == g, if (sel == g || (gi == 0 && groups.none { it.first == sel })) Modifier.focusRequester(langFr) else Modifier) { onLang(g) } } }
                }
                Column(Modifier.weight(1f).focusProperties { enter = { if (shown.isNotEmpty()) subFr else FocusRequester.Default } }.focusGroup(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(t("subtitles"), color = Color.White.copy(alpha = 0.6f), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                    Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val entry = shown.indexOfFirst { it == primary }.takeIf { it >= 0 } ?: shown.indexOfFirst { it == secondary }.takeIf { it >= 0 } ?: 0
                        shown.forEachIndexed { idx, s ->
                            val mark = if (primary == s) (if (bilingual) "1" else "✓") else if (secondary == s) "2" else null
                            val title = (if (s.matched) s.addon + " · " + t("subMatched") else s.addon) + "  #${idx + 1}"
                            val sub = (if (s.lang == "und") s.id else "${langName(s)} · ${s.id}").let { if (it.length > 44) it.take(20) + "…" + it.takeLast(18) else it }
                            Row((if (idx == entry) Modifier.focusRequester(subFr) else Modifier).fillMaxWidth().focusRing().clip(RoundedCornerShape(12.dp)).background(if (mark != null) Color.White else Color.White.copy(alpha = 0.1f)).tap { Haptic.select(); onPick(s) }.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(title, color = if (mark != null) Color.Black else Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                                    Text(sub, color = if (mark != null) Color.Black.copy(alpha = 0.6f) else Color.White.copy(alpha = 0.6f), fontSize = 12.sp, maxLines = 2) }
                                if (mark == "✓") Icon(Icons.Filled.Check, null, tint = Color.Black) else if (mark != null) Text(mark, color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, modifier = Modifier.size(26.dp).background(Color.Black, CircleShape).padding(top = 3.dp))
                            }
                        }
                    }
                }
            } else Text(t("subsOffNote"), color = Color.White.copy(alpha = 0.6f), fontSize = 16.sp, modifier = Modifier.weight(1f))
            Column(Modifier.width(240.dp).fillMaxHeight().focusProperties { enter = { styleFr } }.focusGroup(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
              Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(t("style"), color = Color.White.copy(alpha = 0.6f), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(t("subDelay"), color = Color.White)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) { Stepper(Icons.Filled.Remove, Modifier.focusRequester(styleFr)) { onOffset(Math.round((offset - 0.1) * 10) / 10.0) }; Text("%+.3fs".format(offset), color = Color.White, fontSize = 16.sp, modifier = Modifier.width(90.dp), textAlign = TextAlign.Center); Stepper(Icons.Filled.Add) { onOffset(Math.round((offset + 0.1) * 10) / 10.0) } }
                Text(t("reset"), color = Color(0xFFFFD60A), modifier = Modifier.focusRing(RoundedCornerShape(6.dp)).tap { onOffset(0.0) })
                Text(t("subSize"), color = Color.White)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) { Stepper(Icons.Filled.Remove) { onSize(maxOf(12f, size - 2)) }; Text("${size.toInt()}", color = Color.White, fontSize = 16.sp, modifier = Modifier.width(60.dp), textAlign = TextAlign.Center); Stepper(Icons.Filled.Add) { onSize(minOf(40f, size + 2)) } }
                Text(t("subPosition"), color = Color.White)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) { Stepper(Icons.Filled.ArrowDownward) { onPos(maxOf(0f, pos - 0.05f)) }; Text("${(pos * 100).toInt()}%", color = Color.White, fontSize = 16.sp, modifier = Modifier.width(60.dp), textAlign = TextAlign.Center); Stepper(Icons.Filled.ArrowUpward) { onPos(minOf(1f, pos + 0.05f)) } }
              }
                Row(verticalAlignment = Alignment.CenterVertically) { Text(t("bilingual"), color = Color.White, fontSize = 15.sp, modifier = Modifier.weight(1f)); PillSwitch(bilingual, onBilingual) }
            }
        }
    }
}

/** Switch whose focus ring is a pill hugging the track (no 48 dp touch padding around it; ring = vector outline, Cane 18/12). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PillSwitch(on: Boolean, onChange: (Boolean) -> Unit) {
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides androidx.compose.ui.unit.Dp.Unspecified) {
        Switch(on, onChange, Modifier.focusRing(RoundedCornerShape(50), 2.dp), colors = IosSwitch)
    }
}

@Composable
private fun Stepper(icon: androidx.compose.ui.graphics.vector.ImageVector, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(modifier.size(44.dp, 40.dp).focusRing(RoundedCornerShape(10.dp)).clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = 0.12f)).tap { Haptic.select(); onClick() }, Alignment.Center) { Icon(icon, null, tint = Color.White) }
}


/** Streaming speed for big debrid files (APP_SPEC "Streaming speed", same goals as MPVCache on iOS).
 *  ExoPlayer's defaults keep only 50 s and at most ~13 MB per video track in flight with HttpURLConnection; a 4K remux (8-10 MB/s) then
 *  stalls every few seconds on a line slower than the file. Here: a byte budget sized to the app heap (largeHeap), up to 5 min read-ahead,
 *  resume after an underrun only with 6 s buffered, one shared OkHttp connection pool (keep-alive, HTTP/2, no disk cache for video),
 *  and more retries on network errors instead of failing over to another source. */
@androidx.annotation.OptIn(UnstableApi::class)
object StreamTuning {
    private val client by lazy {
        okhttp3.OkHttpClient.Builder().connectTimeout(15, java.util.concurrent.TimeUnit.SECONDS).readTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
            .followRedirects(true).followSslRedirects(true).retryOnConnectionFailure(true)
            .connectionPool(okhttp3.ConnectionPool(4, 5, java.util.concurrent.TimeUnit.MINUTES)).build()
    }
    fun mediaSourceFactory(ctx: android.content.Context): DefaultMediaSourceFactory {
        val http = androidx.media3.datasource.okhttp.OkHttpDataSource.Factory(client).setUserAgent("Orbo/1.0")
        val ds = androidx.media3.datasource.DefaultDataSource.Factory(ctx, http)   // file:// (downloads) and content:// still work
        return DefaultMediaSourceFactory(ds).setLoadErrorHandlingPolicy(androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy(8))
    }
    fun loadControl(): androidx.media3.exoplayer.DefaultLoadControl {
        // ExoPlayer keeps buffered media on the Java heap: use at most ~40 % of it (largeHeap is usually 256-512 MB)
        val heap = Runtime.getRuntime().maxMemory()
        val bytes = (heap * 0.4).toLong().coerceIn(48L shl 20, 320L shl 20).toInt()
        return androidx.media3.exoplayer.DefaultLoadControl.Builder()
            .setBufferDurationsMs(20_000, 300_000, 2_000, 6_000)
            .setTargetBufferBytes(bytes)
            .setPrioritizeTimeOverSizeThresholds(false)
            .setBackBuffer(20_000, true)
            .build()
    }
}
