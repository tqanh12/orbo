package app.orbo.android

import org.json.JSONObject

data class PersonRef(val id: Int, val name: String, val company: Boolean, val photo: String?)
data class CastItem(val id: Int, val name: String, val role: String, val photo: String?)
data class Company(val id: Int, val name: String, val logo: String?)
data class Trailer(val id: String, val name: String, val key: String)
data class Review(val id: String, val author: String, val text: String, val rating: Double?)
data class EpMeta(val still: String?, val overview: String?, val runtime: Int?)
data class TmdbInfo(
    val overview: String = "", val tagline: String = "", val genres: List<String> = emptyList(), val cast: List<CastItem> = emptyList(), val crew: List<CastItem> = emptyList(),
    val companies: List<Company> = emptyList(), val trailers: List<Trailer> = emptyList(), val reviews: List<Review> = emptyList(),
    val extraVideos: List<Video> = emptyList(), val episodeStills: Map<Int, Map<Int, EpMeta>> = emptyMap(),
)
data class PersonInfo(val name: String = "", val bio: String = "", val birthday: String = "", val place: String = "", val department: String = "", val photo: String? = null, val movies: Int = 0, val shows: Int = 0, val since: String = "")
data class KnownItem(val meta: Meta, val role: String, val year: String, val rating: Double?)

object TmdbDetail {
    private const val IMG = "https://image.tmdb.org/t/p/"
    private suspend fun findHit(imdb: String, series: Boolean): Triple<String, Int, List<String>>? {
        val f = Tmdb.getObj("/find/$imdb", listOf("external_source=imdb_id")) ?: return null
        val tv = f.optJSONArray("tv_results").objs().firstOrNull(); val mv = f.optJSONArray("movie_results").objs().firstOrNull()
        val pick = if (series) (tv?.let { "tv" to it } ?: mv?.let { "movie" to it }) else (mv?.let { "movie" to it } ?: tv?.let { "tv" to it })
        return pick?.let { (k, o) -> Triple(k, o.optInt("id"), listOf("title", "original_title", "name", "original_name").mapNotNull { o.str(it) }) }
    }
    private suspend fun find(imdb: String, series: Boolean): Pair<String, Int>? = findHit(imdb, series)?.let { it.first to it.second }

    suspend fun load(imdb: String, series: Boolean, lang: String, seasons: List<Int>): TmdbInfo? {
        if (Tmdb.key.isEmpty()) return null
        val (kind, tid) = find(imdb, series) ?: return null
        val d = Tmdb.getObj("/$kind/$tid", listOf("language=$lang", "append_to_response=credits,videos,reviews", "include_video_language=$lang,en,null")) ?: return null
        val cr = d.optJSONObject("credits")
        fun cast(o: JSONObject, role: String) = CastItem(o.optInt("id"), o.optString("name"), role, o.str("profile_path")?.let { IMG + "w185" + it })
        val trailers = d.optJSONObject("videos")?.optJSONArray("results").objs().filter { it.optString("site") == "YouTube" && it.str("key") != null }
            .sortedBy { if (it.optString("type") == "Trailer") 0 else 1 }.take(10).map { Trailer(it.str("id") ?: it.optString("key"), it.str("name") ?: "Trailer", it.optString("key")) }
        val extra = mutableListOf<Video>(); val stills = mutableMapOf<Int, Map<Int, EpMeta>>()
        if (series) {
            val tmdbSeasons = d.optJSONArray("seasons").objs().mapNotNull { if (it.has("season_number")) it.optInt("season_number") else null }
            for (s in (seasons + tmdbSeasons).distinct().sorted().take(16)) {
                val sv = Tmdb.getObj("/tv/$tid/season/$s", listOf("language=$lang")) ?: continue
                val m = mutableMapOf<Int, EpMeta>()
                for (e in sv.optJSONArray("episodes").objs()) {
                    if (!e.has("episode_number")) continue
                    val n = e.optInt("episode_number"); val still = e.str("still_path")?.let { IMG + "w300" + it }
                    m[n] = EpMeta(still, e.str("overview"), if (e.has("runtime") && !e.isNull("runtime")) e.optInt("runtime") else null)
                    extra += Video("$imdb:$s:$n", s, n, e.str("name") ?: "", e.str("air_date"), still, e.str("overview"))
                }
                stills[s] = m
            }
        }
        return TmdbInfo(d.str("overview") ?: "", d.str("tagline") ?: "", d.optJSONArray("genres").objs().mapNotNull { it.str("name") },
            cr?.optJSONArray("cast").objs().take(24).map { cast(it, it.optString("character")) },
            cr?.optJSONArray("crew").objs().filter { it.optString("job") in listOf("Director", "Writer", "Screenplay", "Creator") }.take(8).map { cast(it, it.optString("job")) },
            d.optJSONArray("production_companies").objs().map { Company(it.optInt("id"), it.optString("name"), it.str("logo_path")?.let { l -> IMG + "w185" + l }) },
            trailers,
            d.optJSONObject("reviews")?.optJSONArray("results").objs().take(8).map { Review(it.str("id") ?: java.util.UUID.randomUUID().toString(), it.optString("author"), it.optString("content"), it.optJSONObject("author_details")?.let { a -> if (a.isNull("rating") || !a.has("rating")) null else a.optDouble("rating") }) },
            extra, stills)
    }

    suspend fun similar(imdb: String, series: Boolean, lang: String): List<Meta> {
        if (Tmdb.key.isEmpty()) return emptyList()
        val (kind, tid) = find(imdb, series) ?: return emptyList()
        val d = Tmdb.getObj("/$kind/$tid/recommendations", listOf("language=$lang")) ?: return emptyList()
        val items = d.optJSONArray("results").objs().map { Tmdb.Item(it.optInt("id"), kind, it.str("title") ?: it.str("name") ?: "", it.str("poster_path"), it.optDouble("popularity"), it.str("release_date") ?: it.str("first_air_date"), it) }
        return Tmdb.resolve(items, kind, 16)
    }

    suspend fun originalLanguage(imdb: String, series: Boolean): String? {
        if (Tmdb.key.isEmpty()) return null
        val f = Tmdb.getObj("/find/$imdb", listOf("external_source=imdb_id")) ?: return null
        val tv = f.optJSONArray("tv_results").objs().firstOrNull(); val mv = f.optJSONArray("movie_results").objs().firstOrNull()
        var l = (if (series) tv ?: mv else mv ?: tv)?.str("original_language") ?: return null
        if (l == "cn") l = "zh"; return l
    }

    private val blocked = setOf(10767, 10763, 10764)
    private val selfRole = Regex("\\b(self|himself|herself|themselves|host|presenter|narrator|guest)\\b", RegexOption.IGNORE_CASE)
    private fun realRoles(a: List<JSONObject>) = a.filter { it ->
        val g = it.optJSONArray("genre_ids")?.let { x -> (0 until x.length()).map { i -> x.optInt(i) } } ?: emptyList()
        if (g.any { x -> x in blocked }) return@filter false
        val ch = it.optString("character"); if (ch.isNotEmpty() && selfRole.containsMatchIn(ch)) return@filter false
        (if (it.has("vote_count")) it.optInt("vote_count") else 1) >= 5
    }.sortedByDescending { it.optDouble("popularity") }
    private fun toItem(o: JSONObject, dt: String? = null) = Tmdb.Item(o.optInt("id"), o.str("media_type") ?: dt, o.str("title") ?: o.str("name") ?: "", o.str("poster_path"), o.optDouble("popularity"), o.str("release_date") ?: o.str("first_air_date"), o)

    suspend fun person(ref: PersonRef, lang: String): Pair<PersonInfo, List<KnownItem>> {
        var info = PersonInfo(name = ref.name, photo = ref.photo)
        Tmdb.getObj("/person/${ref.id}", listOf("language=$lang"))?.let { p -> info = info.copy(bio = p.optString("biography"), birthday = p.optString("birthday"), place = p.optString("place_of_birth"), department = p.optString("known_for_department"), photo = p.str("profile_path")?.let { IMG + "w500" + it } ?: info.photo) }
        if (info.bio.isEmpty() && lang != "en") Tmdb.getObj("/person/${ref.id}", listOf("language=en"))?.let { info = info.copy(bio = it.optString("biography")) }
        val all = Tmdb.getObj("/person/${ref.id}/combined_credits", listOf("language=$lang"))?.optJSONArray("cast").objs() ?: return info to emptyList()
        val since = all.mapNotNull { (it.str("release_date") ?: it.str("first_air_date"))?.takeIf { s -> s.length >= 4 }?.take(4) }.minOrNull() ?: ""
        info = info.copy(movies = all.count { it.optString("media_type") == "movie" }, shows = all.count { it.optString("media_type") == "tv" }, since = since)
        val real = realRoles(all)
        val metas = Tmdb.resolve(real.map { toItem(it) }, null, 40)
        val byPoster = real.mapNotNull { o -> o.str("poster_path")?.let { IMG + "w342" + it to o } }.toMap()
        return info to metas.map { m -> val o = m.poster?.let { byPoster[it] }
            KnownItem(m, o?.optString("character") ?: "", (o?.str("release_date") ?: o?.str("first_air_date") ?: "").take(4), o?.optDouble("vote_average")?.takeIf { it > 0 }) }
    }

    suspend fun known(ref: PersonRef, lang: String): List<Meta> {
        if (ref.company) {
            val items = mutableListOf<Tmdb.Item>()
            for (kind in listOf("movie", "tv")) items += Tmdb.getObj("/discover/$kind", listOf("language=$lang", "with_companies=${ref.id}", "sort_by=popularity.desc"))?.optJSONArray("results").objs().take(12).map { toItem(it, kind) } ?: emptyList()
            return Tmdb.resolve(items.sortedByDescending { it.popularity }, null, 24)
        }
        val all = Tmdb.getObj("/person/${ref.id}/combined_credits", listOf("language=$lang"))?.optJSONArray("cast").objs() ?: return emptyList()
        return Tmdb.resolve(realRoles(all).map { toItem(it) }, null, 30)
    }

    private val portraits = java.util.concurrent.ConcurrentHashMap<String, String>()
    fun portraitMemo(imdb: String): String? = portraits[imdb]?.ifEmpty { null }
    /** Textless portrait poster (phone hero / detail art, like web portraitArt); null when TMDB has none. */
    suspend fun portraitArt(imdb: String, series: Boolean): String? {
        portraits[imdb]?.let { return it.ifEmpty { null } }
        if (Tmdb.key.isEmpty()) return null
        val (kind, tid) = find(imdb, series) ?: return null
        val ps = Tmdb.getObj("/$kind/$tid/images", listOf("include_image_language=null"))?.optJSONArray("posters").objs() ?: return null
        val best = ps.filter { it.isNull("iso_639_1") || !it.has("iso_639_1") }.sortedWith(compareByDescending<org.json.JSONObject> { it.optDouble("vote_average") }.thenByDescending { it.optInt("width") }).firstOrNull()?.str("file_path")
        val u = best?.let { IMG + "w780" + it }
        portraits[imdb] = u ?: ""
        return u
    }

    /** TMDB logos best first (language, English, no language; PNG before SVG) with each one's language code (null = none), plus the title's TMDB names. */
    class LogoSet(val logos: List<Pair<String, String?>>, val names: List<String>)
    suspend fun logoSet(imdb: String, series: Boolean, lang: String): LogoSet {
        val none = LogoSet(emptyList(), emptyList())
        if (Tmdb.key.isEmpty()) return none
        val (kind, tid, names) = findHit(imdb, series) ?: return none
        val logos = Tmdb.getObj("/$kind/$tid/images", listOf("include_image_language=$lang,en,null"))?.optJSONArray("logos").objs() ?: return none
        fun all(code: String?) = logos.filter { (if (code == null) it.isNull("iso_639_1") || !it.has("iso_639_1") else it.optString("iso_639_1") == code) && it.str("file_path") != null }.sortedByDescending { it.optDouble("vote_average") }.map { (IMG + "w500" + it.str("file_path")) to code }
        return LogoSet(all(lang) + all("en") + all(null), names)
    }
    suspend fun logos(imdb: String, series: Boolean, lang: String): List<String> = logoSet(imdb, series, lang).logos.map { it.first }
}
