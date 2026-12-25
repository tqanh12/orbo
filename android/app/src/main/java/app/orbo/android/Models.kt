package app.orbo.android

import org.json.JSONArray
import org.json.JSONObject

const val CINESENSE = "https://cinesense.cinesense.workers.dev"
/** Addon links saved before the move to Cloudflare still carry the old host: only the host is rewritten. */
/** Saved to the account with the old host: apps released before the move find the Cinesense link by it. */
fun cineLegacy(u: String) = if (u.startsWith(CINESENSE)) "https://cinesense-eta.vercel.app" + u.removePrefix(CINESENSE) else u
fun cineHost(u: String) = if (u.startsWith("https://cinesense-eta.vercel.app")) CINESENSE + u.removePrefix("https://cinesense-eta.vercel.app") else u
const val CINEMETA = "https://v3-cinemeta.strem.io"

data class Video(val id: String, val season: Int, val episode: Int, val title: String, val released: String? = null, val thumbnail: String? = null, val overview: String? = null)

data class Meta(
    val id: String, val type: String, val name: String, val poster: String? = null, val background: String? = null, val logo: String? = null,
    val description: String? = null, val releaseInfo: String? = null, val imdbRating: String? = null, val runtime: String? = null, val year: String? = null,
    val originalName: String? = null, val genres: List<String>? = null, val cast: List<String>? = null, val videos: List<Video>? = null, val fromCinesense: Boolean = false,
) {
    val imdbID get() = id.substringBefore(":")
    val isSeries get() = type == "series"
    val yearText get() = year ?: releaseInfo
    /** First 4-digit year of [yearText] (stream filter, movies only). */
    val yearInt: Int? get() = yearText?.let { Regex("(19|20)\\d{2}").find(it)?.value?.toInt() }

    fun merged(o: Meta): Meta {
        var m = this
        fun empty(s: String?) = s.isNullOrEmpty()
        if (o.fromCinesense) {
            if (!empty(o.logo)) m = m.copy(logo = o.logo)
            if (!empty(o.description)) m = m.copy(description = o.description)
            if (!o.genres.isNullOrEmpty()) m = m.copy(genres = o.genres)
            if (o.name.isNotEmpty()) m = m.copy(name = o.name)
            m = m.copy(fromCinesense = true)
        }
        if (empty(m.poster)) m = m.copy(poster = o.poster)
        if (empty(m.background)) m = m.copy(background = o.background)
        if (empty(m.logo)) m = m.copy(logo = o.logo)
        if (empty(m.description)) m = m.copy(description = o.description)
        m = m.copy(releaseInfo = m.releaseInfo ?: o.releaseInfo, imdbRating = m.imdbRating ?: o.imdbRating, runtime = m.runtime ?: o.runtime, year = m.year ?: o.year,
            genres = m.genres ?: o.genres, cast = m.cast ?: o.cast, originalName = m.originalName ?: o.originalName)
        val ov = o.videos
        if (!ov.isNullOrEmpty()) {
            val seen = (m.videos ?: emptyList()).map { it.id }.toMutableSet()
            val all = (m.videos ?: emptyList()).toMutableList()
            for (v in ov) if (seen.add(v.id)) all.add(v)
            m = m.copy(videos = all)
        }
        return m
    }

    fun toJson(): JSONObject = JSONObject().put("id", id).put("type", type).put("name", name).put("poster", poster ?: JSONObject.NULL).put("background", background ?: JSONObject.NULL)
        .put("logo", logo ?: JSONObject.NULL).put("description", description ?: JSONObject.NULL).put("releaseInfo", releaseInfo ?: JSONObject.NULL).put("imdbRating", imdbRating ?: JSONObject.NULL)
        .put("runtime", runtime ?: JSONObject.NULL).put("year", year ?: JSONObject.NULL).put("originalName", originalName ?: JSONObject.NULL)
        .put("genres", genres?.toJson() ?: JSONObject.NULL).put("cast", cast?.toJson() ?: JSONObject.NULL)
        .put("videos", videos?.toJsonArr { JSONObject().put("id", it.id).put("season", it.season).put("episode", it.episode).put("title", it.title).put("released", it.released ?: JSONObject.NULL).put("thumbnail", it.thumbnail ?: JSONObject.NULL).put("overview", it.overview ?: JSONObject.NULL) } ?: JSONObject.NULL)
        .put("fromCinesense", fromCinesense)

    companion object {
        fun parse(o: JSONObject, cine: Boolean = false): Meta? {
            val id = o.str("id") ?: return null
            val vids = o.optJSONArray("videos")?.objs()?.mapNotNull { v ->
                val vid = v.str("id") ?: return@mapNotNull null
                val s = v.optInt("season", -1); val e = v.optInt("episode", v.optInt("number", -1))
                if (s < 0 || e < 0) null else Video(vid, s, e, v.str("title") ?: v.str("name") ?: "", v.str("released"), v.str("thumbnail"), v.str("overview") ?: v.str("description"))
            }
            return Meta(id, o.str("type") ?: "movie", o.str("name") ?: "", o.str("poster")?.replace("http://", "https://"), o.str("background"), o.str("logo"), o.str("description"),
                o.str("releaseInfo"), o.str("imdbRating"), o.str("runtime"), o.str("year"), o.str("originalName"),
                o.optJSONArray("genres")?.strings(), o.optJSONArray("cast")?.strings(), vids, cine || o.optBoolean("fromCinesense"))
        }
    }
}

data class CatalogDef(val type: String, val id: String, val name: String?, val searchable: Boolean, val searchOnly: Boolean, val requiresExtra: Boolean)

data class Addon(
    val id: String, val name: String, val base: String, val catalogs: List<CatalogDef>, val provides: List<String>,
    val builtin: Boolean = false, val disabled: Boolean = false, val about: String? = null, val logo: String? = null,
) {
    fun has(r: String) = r in provides
    val isCinesense get() = base.startsWith(CINESENSE)
    fun toJson(): JSONObject = JSONObject().put("id", id).put("name", name).put("base", cineLegacy(base)).put("provides", provides.toJson()).put("builtin", builtin)
        .put("disabled", disabled).put("about", about ?: JSONObject.NULL).put("logo", logo ?: JSONObject.NULL)
        .put("catalogs", catalogs.toJsonArr { JSONObject().put("type", it.type).put("id", it.id).put("name", it.name ?: JSONObject.NULL).put("searchable", it.searchable).put("searchOnly", it.searchOnly).put("requiresExtra", it.requiresExtra) })

    companion object {
        fun parse(o: JSONObject): Addon = Addon(o.optString("id"), o.optString("name"), cineHost(o.optString("base")),
            o.optJSONArray("catalogs").objs().map { CatalogDef(it.optString("type"), it.optString("id"), it.str("name"), it.optBoolean("searchable"), it.optBoolean("searchOnly"), it.optBoolean("requiresExtra")) },
            o.optJSONArray("provides").strings(), o.optBoolean("builtin"), o.optBoolean("disabled"), o.str("about"), o.str("logo"))
        val openSubtitles = Addon("org.stremio.opensubtitlesv3", "OpenSubtitles", "https://opensubtitles-v3.strem.io", emptyList(), listOf("subtitles"), true)
        val cinemeta = Addon("com.linvo.cinemeta", "Cinemeta", CINEMETA, listOf(CatalogDef("movie", "top", "Popular movies", true, false, false), CatalogDef("series", "top", "Popular series", true, false, false)), listOf("catalog", "meta"), true)
    }
}

data class SubItem(val id: String, val url: String, val lang: String, val addon: String, val matched: Boolean = false, val headers: Map<String, String>? = null,
                   val stream: Boolean = false, val bitmap: Boolean = false, val forced: Boolean = false)

data class StreamItem(val addon: String, val name: String, val detail: String, val url: String?, val infoHash: String? = null, val subs: List<SubItem> = emptyList(),
                      val filename: String? = null, val videoSize: Long? = null, val videoHash: String? = null, val headers: Map<String, String>? = null, val nzbUrl: String? = null) {
    val playable get() = url != null && (url.startsWith("http://", true) || url.startsWith("https://", true) || url.startsWith("orbo-debrid://"))
    /** Debrid link (APP_SPEC "Only debrid links"; same rule as iOS StreamItem.isDebrid). */
    val isDebrid: Boolean get() {
        val u = url ?: return false
        if (u.startsWith("orbo-debrid://")) return true
        return DEBRID_NAME.containsMatchIn(name.lowercase()) || DEBRID_URL.containsMatchIn(u.lowercase())
    }
    companion object {
        val DEBRID_NAME = Regex("""\[(rd|tb|ad|pm|dl|ed|oc|pio|pkp)[+⚡ ]|\b(rd|tb|ad|pm|dl|ed|oc)\s?(\+|⚡)|debrid|torbox|premiumize|offcloud""")
        val DEBRID_URL = Regex("""real-?debrid|torbox|alldebrid|premiumize|debrid-?link|offcloud|easydebrid|/resolve/|/playback/|/streaming_provider/""")
    }
}

data class Saved(val id: String, val type: String, val name: String, val poster: String?) {
    fun meta() = Meta(id, type, name, poster)
    fun toJson(): JSONObject = JSONObject().put("id", id).put("type", type).put("name", name).put("poster", poster ?: JSONObject.NULL)
    companion object { fun parse(o: JSONObject) = Saved(o.optString("id"), o.optString("type", "movie"), o.optString("name"), o.str("poster")) }
}

data class HistItem(val videoID: String, val imdb: String, val type: String, val name: String, val poster: String?, val watchedAt: Double, val position: Double,
                    val duration: Double, val completed: Boolean, val favorite: Boolean? = null, val rating: Int? = null,
                    /** Watch-time log (APP_SPEC "Watch-time log"): seconds really played since the last event + local day / hour. Queued events only. */
                    val secs: Double? = null, val day: String? = null, val hour: Int? = null) {
    val progress get() = if (duration > 0) minOf(1.0, position / duration) else 0.0
    fun toJson(): JSONObject = JSONObject().put("videoID", videoID).put("imdb", imdb).put("type", type).put("name", name).put("poster", poster ?: JSONObject.NULL)
        .put("watchedAt", watchedAt).put("position", position).put("duration", duration).put("completed", completed)
        .also { if (favorite != null) it.put("favorite", favorite); if (rating != null) it.put("rating", rating)
            if (secs != null) it.put("secs", secs); if (day != null) it.put("day", day); if (hour != null) it.put("hour", hour) }
    companion object {
        fun parse(o: JSONObject) = HistItem(o.optString("videoID"), o.optString("imdb"), o.optString("type", "movie"), o.optString("name"), o.str("poster"), o.optDouble("watchedAt", 0.0),
            o.optDouble("position", 0.0), o.optDouble("duration", 0.0), o.optBoolean("completed"),
            if (o.has("favorite") && !o.isNull("favorite")) o.optBoolean("favorite") else null, if (o.has("rating") && !o.isNull("rating")) o.optInt("rating") else null,
            if (o.has("secs") && !o.isNull("secs")) o.optDouble("secs") else null, o.str("day"), if (o.has("hour") && !o.isNull("hour")) o.optInt("hour") else null)
    }
}

/** Watch history sync (APP_SPEC 9.12, same rule as iOS HistSync / web mergeHistory). The profile is still uploaded whole, so a device
 *  with an older copy could wipe what another device just watched. Every pull merges this device's history with the account's: per
 *  videoID the newer watchedAt wins (same time: the finished one, else the account's), titles deleted after their last watch are
 *  dropped, newest first, at most 200. If that differs from the account, the profile is uploaded again. */
object HistSync {
    const val CAP = 200
    private const val DEL_CAP = 100
    fun mergeDel(a: Map<String, Double>, b: Map<String, Double>): Map<String, Double> {
        val all = HashMap(a); for ((k, v) in b) all[k] = maxOf(v, all[k] ?: v)
        if (all.size <= DEL_CAP) return all
        return all.entries.sortedWith(compareByDescending<Map.Entry<String, Double>> { it.value }.thenBy { it.key }).take(DEL_CAP).associate { it.key to it.value }
    }
    fun merge(local: List<HistItem>, remote: List<HistItem>, deleted: Map<String, Double>): List<HistItem> {
        val by = LinkedHashMap<String, HistItem>()
        for (r in remote) if (r.videoID !in by) by[r.videoID] = r
        for (l in local) {
            val r = by[l.videoID]
            if (r == null || l.watchedAt > r.watchedAt || (l.watchedAt == r.watchedAt && l.completed && !r.completed)) by[l.videoID] = l
        }
        return by.values.filter { h -> deleted[h.videoID]?.let { it < h.watchedAt } ?: true }
            .sortedWith(compareByDescending<HistItem> { it.watchedAt }.thenBy { it.videoID }).take(CAP)
    }
}

/** Source chosen for a series (APP_SPEC "Same source for the next episode"); same JSON as iOS SeriesPick, kept in the profile's `seriesPicks` by IMDb id. */
data class SeriesPick(val addon: String = "", val group: String = "", val res: Int = 0, val hdr: Boolean = false, val dv: Boolean = false, val codec: String = "",
                      val debrid: Boolean = false, val sub: String? = null, val at: Double = 0.0) {
    fun toJson(): JSONObject = JSONObject().put("addon", addon).put("group", group).put("res", res).put("hdr", hdr).put("dv", dv).put("codec", codec).put("debrid", debrid).put("at", at)
        .also { if (sub != null) it.put("sub", sub) }
    companion object {
        fun parse(o: JSONObject) = SeriesPick(o.optString("addon"), o.optString("group"), o.optInt("res"), o.optBoolean("hdr"), o.optBoolean("dv"), o.optString("codec"),
            o.optBoolean("debrid"), o.str("sub"), o.optDouble("at", 0.0))
    }
}

data class HomeRow(val key: String, val on: Boolean) {
    fun toJson(): JSONObject = JSONObject().put("key", key).put("on", on)
    companion object {
        val defaults = listOf(HomeRow("continue", true), HomeRow("topMovies", true), HomeRow("topSeries", true), HomeRow("prov:337", false), HomeRow("prov:9", false), HomeRow("prov:1899", false),
            HomeRow("prov:350", false), HomeRow("netflixMovies", false), HomeRow("netflixSeries", false))
        fun merged(saved: List<HomeRow>): List<HomeRow> {
            val out = saved.filter { s -> s.key.startsWith("cat:") || defaults.any { it.key == s.key } }.toMutableList()
            for (d in defaults) if (out.none { it.key == d.key }) out.add(d)
            return out
        }
        fun parse(a: JSONArray?) = a.objs().map { HomeRow(it.optString("key"), it.optBoolean("on")) }
    }
}

data class StreamPrefs(val mode: String = "highest", val regex: String = "", val fallback: Boolean = true, val timeout: Double = 3.0, val scope: String = "all",
                       val allowedAddons: List<String> = emptyList(), val reuseLast: Boolean = false, val allowP2P: Boolean = false,
                       val onlyDebrid: Boolean = false) {
    fun toJson(): JSONObject = JSONObject().put("mode", mode).put("regex", regex).put("fallback", fallback).put("timeout", timeout).put("scope", scope)
        .put("allowedAddons", allowedAddons.toJson()).put("reuseLast", reuseLast).put("allowP2P", allowP2P).put("onlyDebrid", onlyDebrid)
    companion object {
        fun parse(o: JSONObject?) = if (o == null) StreamPrefs() else StreamPrefs(o.optString("mode", "highest"), o.optString("regex"), o.optBoolean("fallback", true),
            o.optDouble("timeout", 3.0), o.optString("scope", "all"), o.optJSONArray("allowedAddons").strings(), o.optBoolean("reuseLast", false), o.optBoolean("allowP2P", false), o.optBoolean("onlyDebrid", false))
    }
}

/** Profile = thin typed wrapper over the Supabase row JSON, so keys written by iOS/web are never lost. */
class Prof(val j: JSONObject) {
    var id: String get() = j.optString("id"); set(v) { j.put("id", v) }
    var name: String get() = j.optString("name", "Profile"); set(v) { j.put("name", v) }
    var language: String get() = j.optString("language", "en"); set(v) { j.put("language", v) }
    var primarySub: String get() = j.optString("primarySub", language); set(v) { j.put("primarySub", v) }
    var secondarySub: String? get() = j.str("secondarySub"); set(v) { j.put("secondarySub", v ?: JSONObject.NULL) }
    var preferredSubs: List<String> get() = j.optJSONArray("preferredSubs").strings(); set(v) { j.put("preferredSubs", v.toJson()) }
    val subPriority: List<String> get() { val l = preferredSubs.ifEmpty { listOfNotNull(primarySub, secondarySub) }; return l.filter { it.isNotBlank() }.distinct() }
    var cinesenseToken: String? get() = j.str("cinesenseToken"); set(v) { j.put("cinesenseToken", v ?: JSONObject.NULL) }
    var appKey: String? get() = j.str("appKey"); set(v) { j.put("appKey", v ?: JSONObject.NULL) }
    var cinesenseNote: String? get() = j.str("cinesenseNote"); set(v) { j.put("cinesenseNote", v ?: JSONObject.NULL) }
    var addons: List<Addon> get() = j.optJSONArray("addons")?.objs()?.map { Addon.parse(it) } ?: listOf(Addon.openSubtitles); set(v) { j.put("addons", v.toJsonArr { it.toJson() }) }
    var stream: StreamPrefs get() = StreamPrefs.parse(j.optJSONObject("stream")); set(v) { j.put("stream", v.toJson()) }
    var lastLinks: Map<String, String> get() = j.optJSONObject("lastLinks")?.let { o -> o.keys().asSequence().associateWith { o.optString(it) } } ?: emptyMap()
        set(v) { j.put("lastLinks", JSONObject(v)) }
    var seriesPicks: Map<String, SeriesPick> get() = j.optJSONObject("seriesPicks")?.let { o -> o.keys().asSequence().mapNotNull { k -> o.optJSONObject(k)?.let { k to SeriesPick.parse(it) } }.toMap() } ?: emptyMap()
        set(v) { j.put("seriesPicks", JSONObject().also { o -> v.forEach { (k, p) -> o.put(k, p.toJson()) } }) }
    var watchlist: List<Saved> get() = j.optJSONArray("watchlist").objs().map { Saved.parse(it) }; set(v) { j.put("watchlist", v.toJsonArr { it.toJson() }) }
    var favorites: List<Saved> get() = j.optJSONArray("favorites").objs().map { Saved.parse(it) }; set(v) { j.put("favorites", v.toJsonArr { it.toJson() }) }
    var hidden: List<Saved> get() = j.optJSONArray("hidden").objs().map { Saved.parse(it) }; set(v) { j.put("hidden", v.toJsonArr { it.toJson() }) }
    var history: List<HistItem> get() = j.optJSONArray("history").objs().map { HistItem.parse(it) }; set(v) { j.put("history", v.toJsonArr { it.toJson() }) }
    /** Titles removed from the watch history (videoID -> ms), so an older copy on another device does not bring them back (APP_SPEC 9.12). */
    var histDel: Map<String, Double> get() = j.optJSONObject("histDel")?.let { o -> o.keys().asSequence().associateWith { o.optDouble(it, 0.0) } } ?: emptyMap()
        set(v) { j.put("histDel", JSONObject(v)) }
    var pending: List<HistItem> get() = j.optJSONArray("pending").objs().map { HistItem.parse(it) }; set(v) { j.put("pending", v.toJsonArr { it.toJson() }) }
    var createdAt: Long get() = j.optLong("createdAt", 0L); set(v) { j.put("createdAt", v) }
    /** Order of creation (APP_SPEC 3.8): createdAt, or for older profiles their oldest watch, or a fixed point before the field shipped. */
    val createdKey: Long get() = createdAt.takeIf { it > 0 } ?: history.map { it.watchedAt.toLong() }.filter { it > 0 }.minOrNull() ?: LEGACY_CREATED
    var kid: Boolean get() = j.optBoolean("kid"); set(v) { j.put("kid", v) }
    var kidMaxAge: Int get() = j.optInt("kidMaxAge", 12); set(v) { j.put("kidMaxAge", v) }
    var homeRows: List<HomeRow> get() = if (j.optInt("homeRowsV", 1) < 3) HomeRow.defaults else HomeRow.merged(HomeRow.parse(j.optJSONArray("homeRows")))
        set(v) { j.put("homeRowsV", 3); j.put("homeRows", v.toJsonArr { it.toJson() }) }
    /** true once the user has moved a Home row or switched one on or off: from then on the rows are shown exactly in the saved order (APP_SPEC 4.5). */
    var rowsCustom: Boolean get() = j.optJSONObject("prefs")?.optBoolean("rowsCustom") == true
        set(v) { val o = j.optJSONObject("prefs") ?: JSONObject(); if (v) o.put("rowsCustom", true) else o.remove("rowsCustom"); j.put("prefs", o) }
    var subOffsets: Map<String, Double> get() = j.optJSONObject("subOffsets")?.let { o -> o.keys().asSequence().associateWith { o.optDouble(it) } } ?: emptyMap(); set(v) { j.put("subOffsets", JSONObject(v)) }
    var avatar: Int get() = j.optInt("avatar", 12); set(v) { j.put("avatar", v) }
    var pin: String? get() = j.str("pin"); set(v) { j.put("pin", v ?: JSONObject.NULL) }
    var showTypeSuffix: Boolean get() = j.optBoolean("showTypeSuffix"); set(v) { j.put("showTypeSuffix", v) }
    var onlyReleased: Boolean get() = j.optBoolean("onlyReleased", false); set(v) { j.put("onlyReleased", v) }
    var heroKeys: List<String> get() = j.optJSONArray("heroKeys").strings(); set(v) { j.put("heroKeys", v.toJson()) }
    var ratings: Map<String, Int> get() = j.optJSONObject("ratings")?.let { o -> o.keys().asSequence().associateWith { o.optInt(it) } } ?: emptyMap(); set(v) { j.put("ratings", JSONObject(v)) }
    var libSort: String get() = j.optString("libSort", "added"); set(v) { j.put("libSort", v) }
    var posterScale: Double get() = maxOf(1.05, j.optDouble("posterScale", 1.2)); set(v) { j.put("posterScale", v) }
    var onlyPreferredSubs: Boolean get() = j.optBoolean("onlyPreferredSubs"); set(v) { j.put("onlyPreferredSubs", v) }
    var continuePortrait: Boolean get() = j.optBoolean("continuePortrait", true); set(v) { j.put("continuePortrait", v) }
    var autoSubs: Boolean get() = j.optBoolean("autoSubs", true); set(v) { j.put("autoSubs", v) }
    var preferLooseSubs: Boolean get() = j.optBoolean("preferLooseSubs", true); set(v) { j.put("preferLooseSubs", v) }
    var searchRows: List<HomeRow> get() = HomeRow.parse(j.optJSONArray("searchRows")); set(v) { j.put("searchRows", v.toJsonArr { it.toJson() }) }
    var linkedServices: List<String> get() = j.optJSONArray("linkedServices").strings(); set(v) { j.put("linkedServices", v.toJson()) }

    companion object {
        fun create(name: String, lang: String): Prof {
            val j = JSONObject().put("id", java.util.UUID.randomUUID().toString().uppercase()).put("name", name).put("language", lang).put("primarySub", "")
                .put("secondarySub", JSONObject.NULL).put("avatar", 12 + (Math.random() * 16).toInt()).put("hue", 0.55 + Math.random() * 0.25)
                .put("createdAt", System.currentTimeMillis()).put("kid", false).put("kidMaxAge", 12).put("onlyReleased", false).put("homeRowsV", 3)
            val p = Prof(j)
            p.preferredSubs = emptyList() // no subtitle language by default (APP_SPEC 3.8): the player lists every language
            p.addons = listOf(Addon.openSubtitles)
            return p
        }
    }
}

/** Same constant as iOS Profile.legacyCreated / web LEGACY_CREATED (2026-12-13). */
const val LEGACY_CREATED = 1_797_000_000_000L
