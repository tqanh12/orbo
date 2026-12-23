package app.orbo.android

import kotlinx.coroutines.*
import java.util.concurrent.ConcurrentHashMap

data class StreamInfo(val res: Int = 0, val hdr: Boolean = false, val dv: Boolean = false, val codec: String = "", val sizeGB: Double = 0.0, val likelyPlayable: Boolean = true, val audio: String = "") {
    val label: String get() {
        val p = mutableListOf<String>()
        if (res >= 2160) p += "4K" else if (res > 0) p += "${res}p"
        if (dv) p += "Dolby Vision" else if (hdr) p += "HDR"
        if (codec.isNotEmpty()) p += codec
        if (audio.isNotEmpty()) p += audio
        if (sizeGB > 0) p += String.format(java.util.Locale.US, "%.1f GB", sizeGB)
        return p.joinToString(" · ")
    }
}

val StreamItem.text get() = "$name $detail"
val StreamItem.info: StreamInfo get() {
    val t = text.lowercase()
    fun has(p: String) = Regex(p).containsMatchIn(t)
    val res = when { has("2160p|\\b4k\\b|\\buhd\\b") -> 2160; has("1440p") -> 1440; has("1080p|\\bfhd\\b") -> 1080; has("720p") -> 720; has("480p|\\bsd\\b") -> 480; else -> 0 }
    val codec = when { has("av1") -> "AV1"; has("hevc|x265|h\\.?265") -> "HEVC"; has("x264|h\\.?264|\\bavc\\b") -> "H.264"; else -> "" }
    val m = Regex("(\\d+(?:[.,]\\d+)?)\\s?(gb|gib|mb|mib)").find(t)
    val gb = m?.let { val n = it.groupValues[1].replace(",", ".").toDoubleOrNull() ?: 0.0; if (it.groupValues[2].startsWith("m")) n / 1024 else n } ?: 0.0
    val au = listOfNotNull(when { has("truehd") -> "TrueHD"; has("dts.?x\\b") -> "DTS:X"; has("dts.?hd|dts.?ma") -> "DTS-HD"; has("\\bddp|dd\\+|e-?ac-?3|dolby digital plus") -> "DD+"; else -> null },
        if (has("atmos")) "Atmos" else null).joinToString(" ")   // same rules as iOS
    val ext = url?.substringBefore("?")?.substringAfterLast('.', "")?.lowercase() ?: ""
    return StreamInfo(res, has("hdr"), has("dolby.?vision|\\bdovi\\b|\\bdv\\b"), codec, gb, !(ext in listOf("mkv", "avi", "wmv", "flv", "webm", "ts") || codec == "AV1"), au)
}
val StreamItem.score: Double get() { val i = info; return (if (i.likelyPlayable) 1_000_000 else 0) + i.res * 100.0 + (if (i.dv) 30 else 0) + (if (i.hdr) 20 else 0) + (if (i.codec == "HEVC") 5 else 0) + (if ("Atmos" in i.audio) 3 else 0) + minOf(i.sizeGB, 99.0) * 0.01 }

/** Release group of the file ("Show.S01E02.1080p.WEB.h264-NTb.mkv" -> "ntb"); same rule as iOS. Empty if none. */
private val groupRx = Regex("(?i)(?:s\\d{1,2}e\\d{1,3}|\\d{3,4}p|x26[45]|h\\.?26[45]|hevc|web|bluray|hdtv)\\S*-([a-z0-9]{2,15})(?:\\.(?:mkv|mp4|avi|m4v|ts))?(?![a-z0-9.])")
private val notGroups = setOf("dl", "rip", "hd", "sdr", "hdr", "x264", "x265", "h264", "h265", "hevc", "web", "ma", "audio", "dts", "uhd", "mkv", "mp4")
val StreamItem.releaseGroup: String get() {
    for (l in listOf(filename ?: "") + detail.split("\n") + listOf(name)) {
        if (l.isEmpty()) continue
        val g = groupRx.find(l)?.groupValues?.get(1)?.lowercase() ?: continue
        if (g !in notGroups) return g
    }
    return ""
}

object StreamPicker {
    /** The source used for a series, remembered for its next episodes. */
    fun makePick(s: StreamItem, old: SeriesPick?): SeriesPick { val i = s.info
        return (old ?: SeriesPick()).copy(addon = s.addon, group = s.releaseGroup, res = i.res, hdr = i.hdr, dv = i.dv, codec = i.codec, debrid = s.isDebrid) }
    /** How close a stream is to the remembered one: release group counts most, then quality, then addon (same weights as iOS). */
    fun pickScore(s: StreamItem, p: SeriesPick): Int { val i = s.info; var sc = 0
        if (p.group.isNotEmpty() && s.releaseGroup == p.group) sc += 8
        if (p.res > 0 && i.res == p.res) sc += 4
        if (s.addon == p.addon) sc += 2
        if (i.dv == p.dv && i.hdr == p.hdr) sc += 1
        if (s.isDebrid == p.debrid) sc += 1
        if (p.codec.isNotEmpty() && i.codec == p.codec) sc += 1
        return sc }
    /** Streams like the remembered one first (score >= 6), best match first; the rest keep their order. */
    fun pickFirst(list: List<StreamItem>, pick: SeriesPick?): List<StreamItem> {
        if (pick == null || pick.addon.isEmpty()) return list
        val good = list.mapIndexed { i, s -> Triple(i, s, pickScore(s, pick)) }.filter { it.third >= 6 }.sortedWith(compareBy({ -it.third }, { it.first })).map { it.second }
        return good + list.filter { s -> good.none { it === s } }
    }
    fun order(all: List<StreamItem>, prefs: StreamPrefs, pick: SeriesPick? = null): List<StreamItem> = pickFirst(baseOrder(all, prefs), pick)
    private fun baseOrder(all: List<StreamItem>, prefs: StreamPrefs): List<StreamItem> {
        val direct = all.filter { it.playable }
        return when (prefs.mode) {
            "first" -> direct
            "regex" -> { val rx = runCatching { Regex(prefs.regex, RegexOption.IGNORE_CASE) }.getOrNull(); val m = direct.filter { rx?.containsMatchIn(it.text) == true }; m + direct.filter { it !in m } }
            else -> direct.sortedByDescending { it.score }
        }
    }
}

/** Smart stream filter + merge (APP_SPEC 5.6d; same rules as iOS StreamFilter and web). Never returns an empty list when the input was not empty. */
object StreamFilter {
    private val epRx = Regex("(?i)\\bs(\\d{1,2})\\s?e(\\d{1,3})\\b")
    private val seasonRx = Regex("(?i)\\bs(\\d{1,2})\\b(?!\\s?e\\d)")
    private val yearRx = Regex("(?i)(?<!\\d)(?<!\\d[.,])(19\\d{2}|20\\d{2})(?!\\d)(?!\\s?(?:kbps|mbps|mb|gb|hz|p\\b|k\\b))")
    private fun texts(s: StreamItem) = listOf(s.filename ?: "") + s.detail.split("\n") + listOf(s.name)

    fun wrongEpisode(s: StreamItem, season: Int, episode: Int): Boolean {
        val eps = mutableListOf<Pair<Int, Int>>(); val seasons = mutableListOf<Int>()
        for (t in texts(s)) { if (t.isEmpty()) continue
            epRx.findAll(t).forEach { m -> eps += m.groupValues[1].toInt() to m.groupValues[2].toInt() }
            seasonRx.findAll(t).forEach { m -> seasons += m.groupValues[1].toInt() } }
        if (eps.isEmpty() && seasons.isEmpty()) return false
        return eps.none { it.first == season && it.second == episode } && season !in seasons
    }
    fun wrongYear(s: StreamItem, year: Int, title: String?): Boolean {
        val tl = (title ?: "").lowercase(); val ys = mutableSetOf<Int>()
        for (t in texts(s)) { if (t.isEmpty()) continue; yearRx.findAll(t).forEach { m -> val y = m.groupValues[1].toInt(); if (!tl.contains(y.toString())) ys += y } }
        return ys.isNotEmpty() && ys.none { Math.abs(it - year) <= 1 }
    }
    fun clean(list: List<StreamItem>, type: String, id: String, year: Int?, title: String?): List<StreamItem> {
        if (list.size < 2) return list
        var kept = list
        val parts = id.split(":")
        if (type == "series" && parts.size >= 3 && parts[parts.size - 2].toIntOrNull() != null && parts.last().toIntOrNull() != null) {
            val se = parts[parts.size - 2].toInt(); val ep = parts.last().toInt()
            kept = kept.filter { !wrongEpisode(it, se, ep) }
        } else if (type == "movie" && year != null && year > 1900) kept = kept.filter { !wrongYear(it, year, title) }
        if (kept.isEmpty()) kept = list
        val out = ArrayList<StreamItem>(); val index = HashMap<String, Int>()
        for (s in kept) {
            val keys = mutableListOf<String>()
            if (s.url != null) keys += "u:" + s.url else if (!s.infoHash.isNullOrEmpty()) keys += "h:" + s.infoHash.lowercase()
            val f = s.filename?.lowercase(); val z = s.videoSize
            if (!f.isNullOrEmpty() && z != null) keys += "f:$f|$z|" + (s.url?.let { runCatching { java.net.URI(it).host }.getOrNull() } ?: "")
            val i = keys.firstNotNullOfOrNull { index[it] }
            if (i != null) {
                var m = out[i]
                m = m.copy(filename = m.filename ?: s.filename, videoSize = m.videoSize ?: s.videoSize, videoHash = m.videoHash ?: s.videoHash,
                    subs = m.subs + s.subs.filter { x -> m.subs.none { it.url == x.url } })
                if (s.addon != m.addon && !m.detail.contains("＋ " + s.addon)) m = m.copy(detail = m.detail + (if (m.detail.isEmpty()) "" else "\n") + "＋ " + s.addon)
                out[i] = m
                keys.forEach { index[it] = i }
            } else { keys.forEach { index[it] = out.size }; out += s }
        }
        return out
    }
}

object StreamMemo {
    private val m = ConcurrentHashMap<String, Pair<Long, List<StreamItem>>>()
    fun get(k: String): List<StreamItem>? = m[k]?.takeIf { System.currentTimeMillis() - it.first < 600_000 && it.second.isNotEmpty() }?.second
    fun set(k: String, v: List<StreamItem>) { if (v.isEmpty()) return; val now = System.currentTimeMillis(); m.entries.removeIf { now - it.value.first > 600_000 }; m[k] = now to v }   // expired lists used to stay all session
    fun clear() = m.clear()
}

/** Profile toggle "Only debrid links" (off by default): keep only streams that go through a debrid service. Applied after the memo. */
fun debridOnly(items: List<StreamItem>): List<StreamItem> = if (App.current?.stream?.onlyDebrid == true) items.filter { it.isDebrid } else items

/** Collect streams from the addons; returns after `wait` seconds if at least one is in, else keeps waiting (max 25 s). */
suspend fun collectStreams(addons: List<Addon>, type: String, id: String, wait: Double, year: Int? = null, title: String? = null): List<StreamItem> = coroutineScope {
    val list = addons.filter { it.has("stream") }
    if (list.isEmpty()) return@coroutineScope emptyList()
    val key = list.joinToString(",") { it.base } + "|$type|$id"
    StreamMemo.get(key)?.let { return@coroutineScope debridOnly(it) }
    val results = ConcurrentHashMap<Int, List<StreamItem>>()
    list.forEachIndexed { i, a -> launch(Dispatchers.IO) { results[i] = AddonClient.streams(listOf(a), type, id) } }
    val start = System.currentTimeMillis()
    while (true) {
        delay(150)
        val items = results.entries.sortedBy { it.key }.flatMap { it.value }
        val el = (System.currentTimeMillis() - start) / 1000.0
        if (results.size == list.size || (el >= wait && items.isNotEmpty()) || el > 25) { val full = StreamFilter.clean(Debrid.expand(items), type, id, year, title); StreamMemo.set(key, full); coroutineContext.cancelChildren(); return@coroutineScope debridOnly(full) }
    }
    @Suppress("UNREACHABLE_CODE") emptyList()
}

// ---- Snapshots (last seen lists saved on disk so Home paints at once)
object Snap {
    fun save(key: String, metas: List<Meta>) {
        if (metas.isEmpty()) return
        val sp = Net.ctx.getSharedPreferences("orbo-snap", 0)
        // SharedPreferences keep the whole file in RAM and rewrite it on each save: old keys (renamed rows, other languages) must not pile up
        if (sp.all.size > 120) sp.edit().clear().apply()
        sp.edit().putString(key, metas.toJsonArr { it.toJson() }.toString()).apply()
    }
    fun load(key: String): List<Meta> = runCatching {
        Net.ctx.getSharedPreferences("orbo-snap", 0).getString(key, null)?.let { s -> org.json.JSONArray(s).objs().mapNotNull { Meta.parse(it) } }
    }.getOrNull() ?: emptyList()
}

val Meta.bgURL: String? get() {
    if (!background.isNullOrEmpty()) return background.hiRes()
    if (id.startsWith("tt")) return "https://images.metahub.space/background/medium/$imdbID/img"
    return poster
}
