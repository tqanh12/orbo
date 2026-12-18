package app.orbo.android

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

object Tmdb {
    val key: String get() = BuildConfig.TMDB_KEY
    val providers = listOf(337 to "Disney+", 9 to "Prime Video", 1899 to "Max", 350 to "Apple TV+")
    private val region get() = Locale.getDefault().country.ifEmpty { "US" }

    suspend fun getObj(path: String, query: List<String> = emptyList(), fresh: Boolean = false): JSONObject? {
        if (key.isEmpty()) return null
        val q = query.toMutableList(); val headers = mutableMapOf<String, String>()
        if (key.startsWith("eyJ")) headers["Authorization"] = "Bearer $key" else q += "api_key=$key"
        return Net.getJson("https://api.themoviedb.org/3$path?" + q.joinToString("&"), headers, fresh)
    }

    data class Item(val id: Int, val mediaType: String?, val title: String, val poster: String?, val popularity: Double, val date: String?, val raw: JSONObject)
    private fun items(o: JSONObject?, dt: String? = null): List<Item> = o?.optJSONArray("results").objs().map {
        Item(it.optInt("id"), it.str("media_type") ?: dt, it.str("title") ?: it.str("name") ?: "", it.str("poster_path"), it.optDouble("popularity"), it.str("release_date") ?: it.str("first_air_date"), it)
    }

    suspend fun resolve(items: List<Item>, defaultType: String?, limit: Int = 10): List<Meta> {
        val top = items.filter { it.poster != null && (it.mediaType ?: defaultType) != "person" }.take(limit + 4)
        val found = top.pmap { it ->
            val kind = it.mediaType ?: defaultType ?: "movie"
            val imdb = getObj("/$kind/${it.id}/external_ids")?.str("imdb_id") ?: return@pmap null
            // the IMDb id must lead back to this same TMDB title (APP_SPEC 5.6): a wrong or shared id would open another title
            val back = getObj("/find/$imdb", listOf("external_source=imdb_id"))?.optJSONArray(if (kind == "tv") "tv_results" else "movie_results").objs().firstOrNull()?.optInt("id")
            if (back != it.id) return@pmap null
            // TMDB's own backdrop: brand-new titles have no metahub background yet, so the landscape thumb would stay empty
            Meta(imdb, if (kind == "tv") "series" else "movie", it.title, "https://image.tmdb.org/t/p/w342" + it.poster,
                background = it.raw.str("backdrop_path")?.let { b -> "https://image.tmdb.org/t/p/w780$b" }, year = it.date?.take(4)?.ifEmpty { null })
        }.filterNotNull()
        return found.take(limit)
    }

    suspend fun trendingKind(kind: String, lang: String): List<Meta> {
        val all = mutableListOf<Item>()
        for (p in 1..2) all += items(getObj("/trending/$kind/day", listOf("language=$lang", "page=$p")), kind)
        return resolve(all, kind, 20)
    }

    suspend fun kidsTop(kind: String, maxAge: Int, lang: String): List<Meta> {
        val q = mutableListOf("language=$lang", "sort_by=popularity.desc", "include_adult=false", "vote_count.gte=50")
        if (kind == "movie") { val cert = if (maxAge <= 7) "G" else if (maxAge <= 12) "PG" else "PG-13"; q += listOf("with_genres=16%7C10751", "certification_country=US", "certification.lte=$cert") }
        else q += "with_genres=16%7C10751%7C10762"
        return resolve(items(getObj("/discover/$kind", q), kind), kind, 20)
    }

    suspend fun trending(lang: String): List<Meta> = resolve(items(getObj("/trending/all/day", listOf("language=$lang"))), null)

    suspend fun trendingWeek(lang: String): List<Item> { val all = mutableListOf<Item>(); for (p in 1..2) all += items(getObj("/trending/all/week", listOf("language=$lang", "page=$p"))); return all }

    suspend fun topOn(provider: Int, lang: String): List<Meta> {
        val all = mutableListOf<Item>()
        for (kind in listOf("movie", "tv")) all += items(getObj("/discover/$kind", listOf("language=$lang", "sort_by=popularity.desc", "watch_region=$region", "with_watch_providers=$provider", "with_watch_monetization_types=flatrate")), kind).take(10)
        return resolve(all.sortedByDescending { it.popularity }, null)
    }

    data class Suggestion(val id: String, val title: String, val year: String, val kind: String, val poster: String?, val tmdbId: Int)

    suspend fun suggest(q: String, lang: String): List<Suggestion> {
        val seen = mutableSetOf<String>(); val out = mutableListOf<Suggestion>()
        for (it in items(getObj("/search/multi", listOf("query=${enc(q)}", "language=$lang", "include_adult=false")))) {
            if (it.mediaType != "movie" && it.mediaType != "tv") continue
            val t = it.title.trim(); if (t.isEmpty() || !seen.add(t.lowercase())) continue
            out += Suggestion("${it.mediaType}${it.id}", t, (it.date ?: "").take(4), it.mediaType!!, it.poster?.let { p -> "https://image.tmdb.org/t/p/w92$p" }, it.id)
            if (out.size >= 8) break
        }
        return out
    }

    suspend fun metaFor(sg: Suggestion): Meta? {
        val kind = if (sg.kind == "tv") "tv" else "movie"
        val imdb = getObj("/$kind/${sg.tmdbId}/external_ids")?.str("imdb_id") ?: return null
        return Meta(imdb, if (kind == "tv") "series" else "movie", sg.title, sg.poster?.replace("/w92/", "/w342/"))
    }

    suspend fun tmdbId(imdb: String): Pair<String, Int>? {
        val f = getObj("/find/$imdb", listOf("external_source=imdb_id")) ?: return null
        f.optJSONArray("movie_results").objs().firstOrNull()?.let { return "movie" to it.optInt("id") }
        f.optJSONArray("tv_results").objs().firstOrNull()?.let { return "tv" to it.optInt("id") }
        return null
    }
}

object Released {
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-released3", 0)
    /** yyyy-MM-dd or "" (unknown). Cached 30 days as "date|timestamp". Movies: US theatrical (type 3), else DE theatrical, else earliest of types 3-6. Series: first air date. */
    suspend fun date(imdb: String, movie: Boolean): String {
        val k = (if (movie) "m:" else "t:") + imdb
        prefs.getString(k, null)?.let { c -> val p = c.split("|"); if (p.size == 2 && System.currentTimeMillis() - (p[1].toLongOrNull() ?: 0L) < 30L * 86400_000L) return p[0] }
        if (prefs.all.size > 3000) prefs.edit().clear().apply()   // bounded (the whole file lives in RAM)
        val f = Tmdb.getObj("/find/$imdb", listOf("external_source=imdb_id")) ?: return ""
        var v = ""
        if (movie) {
            val id = f.optJSONArray("movie_results").objs().firstOrNull()?.optInt("id", 0) ?: 0
            if (id > 0) v = movieDate(id) ?: f.optJSONArray("movie_results").objs().firstOrNull()?.str("release_date") ?: ""
        } else v = f.optJSONArray("tv_results").objs().firstOrNull()?.str("first_air_date") ?: ""
        prefs.edit().putString(k, "$v|${System.currentTimeMillis()}").apply(); return v
    }
    private suspend fun movieDate(id: Int): String? {
        val r = Tmdb.getObj("/movie/$id/release_dates")?.optJSONArray("results").objs() ?: return null
        fun dates(cc: String, types: Set<Int>) = r.firstOrNull { it.optString("iso_3166_1") == cc }?.optJSONArray("release_dates").objs()
            .filter { it.optInt("type") in types }.mapNotNull { it.optString("release_date").take(10).takeIf { d -> d.length == 10 } }
        dates("US", setOf(3)).minOrNull()?.let { return it }
        return dates("DE", setOf(3)).minOrNull()
    }
    suspend fun filter(items: List<Meta>): List<Meta> {
        val now = java.util.Calendar.getInstance().get(java.util.Calendar.YEAR)
        val today = java.text.SimpleDateFormat("yyyy-MM-dd", Locale.US).format(java.util.Date())
        val keep = items.pmap { m ->
            val y = m.yearText?.take(4)?.toIntOrNull()
            when {
                y != null && y < now -> true
                y != null && y > now -> false
                Tmdb.key.isEmpty() || !m.id.startsWith("tt") -> true
                else -> { val d = date(m.imdbID, !m.isSeries); d.isEmpty() || d <= today }
            }
        }
        return items.filterIndexed { i, _ -> keep[i] }
    }
}

object Kids {
    private val cache = java.util.concurrent.ConcurrentHashMap<String, Int>()
    private fun movieAge(c: String): Int? = when (c.uppercase()) { "G", "0" -> 0; "PG" -> 8; "PG-13" -> 13; "R" -> 17; "NC-17", "18" -> 18; "6" -> 6; "12" -> 12; "16" -> 16; else -> null }
    private fun tvAge(c: String): Int? = when (c.uppercase()) { "TV-Y", "TV-G" -> 0; "TV-Y7", "TV-Y7-FV" -> 7; "TV-PG" -> 10; "TV-14" -> 14; "TV-MA" -> 17; else -> movieAge(c) }

    suspend fun minAge(imdb: String, type: String): Int? {
        cache[imdb]?.let { return it }
        if (Tmdb.key.isEmpty()) return null
        val fo = Tmdb.getObj("/find/$imdb", listOf("external_source=imdb_id")) ?: return null
        var age: Int? = null
        val tv = fo.optJSONArray("tv_results").objs().firstOrNull()
        val mv = fo.optJSONArray("movie_results").objs().firstOrNull()
        if (type == "series" && tv != null) {
            val us = Tmdb.getObj("/tv/${tv.optInt("id")}/content_ratings")?.optJSONArray("results").objs().firstOrNull { it.optString("iso_3166_1") == "US" }?.str("rating")
            age = us?.let { tvAge(it) }
        } else if (mv != null) {
            val rel = Tmdb.getObj("/movie/${mv.optInt("id")}/release_dates")?.optJSONArray("results").objs().firstOrNull { it.optString("iso_3166_1") == "US" }?.optJSONArray("release_dates").objs() ?: emptyList()
            age = rel.mapNotNull { it.str("certification") }.firstOrNull()?.let { movieAge(it) }
        }
        age?.let { cache[imdb] = it }
        return age
    }

    suspend fun filter(metas: List<Meta>, maxAge: Int): List<Meta> {
        val list = metas.take(40)
        return list.pmap { m -> val a = minAge(m.imdbID, m.type); if (a != null && a <= maxAge) m else null }.filterNotNull()
    }
}
