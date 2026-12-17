package app.orbo.android

import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** One title/episode seen on Trakt or Simkl. progress 0..1, runtime in seconds (0 = unknown), at in ms. */
data class TrackerRemote(val videoID: String, val imdb: String, val type: String, val name: String, val at: Double,
                         val progress: Double, val runtime: Double, val completed: Boolean)

/**
 * Port of TrackerPull.swift: Trakt / Simkl -> Orbo. What was watched or paused in OTHER apps linked to the same account shows up in
 * this profile's history and "Continue watching". One "last activities" call per service (at most every 15 min); playback / new
 * history are fetched only when that call says something changed. See docs/APP_SPEC.md 8.3.
 */
object TrackerPull {
    private const val EVERY_MS = 15 * 60 * 1000L
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-trkpull", 0)
    private fun pk(s: String, pid: String, f: String) = "trkPull.$s.$pid.$f"
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")

    fun ms(s: String?): Double? {
        if (s.isNullOrEmpty()) return null
        for (f in listOf("yyyy-MM-dd'T'HH:mm:ss.SSSX", "yyyy-MM-dd'T'HH:mm:ssX")) runCatching {
            SimpleDateFormat(f, Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.parse(s)?.time?.toDouble()
        }.getOrNull()?.let { return it }
        return null
    }
    private fun iso(ms: Long) = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(ms))
    private fun imdbOf(o: JSONObject?) = o?.optJSONObject("ids")?.optString("imdb")?.takeIf { it.startsWith("tt") }
    private fun arr(b: String) = runCatching { JSONArray(b) }.getOrDefault(JSONArray())
    private fun obj(b: String) = runCatching { JSONObject(b) }.getOrDefault(JSONObject())
    private fun JSONArray.objList() = (0 until length()).mapNotNull { optJSONObject(it) }

    /** null = not linked / throttled / failed. */
    suspend fun pull(svc: String, p: Prof, force: Boolean = false): List<TrackerRemote>? {
        if (!Trackers.isLinked(svc, p.id) || Trackers.needsReauth(svc, p.id)) return null
        val now = System.currentTimeMillis(); val atKey = pk(svc, p.id, "at")
        if (!force && now - prefs.getLong(atKey, 0) < EVERY_MS) return null
        prefs.edit().putLong(atKey, now).apply()
        return when (svc) { "trakt" -> pullTrakt(p); "simkl" -> pullSimkl(p); else -> null }
    }

    // ---- Trakt
    private suspend fun traktGet(path: String, p: Prof, cid: String): String? {
        var tok = Trackers.token("trakt", p.id) ?: return null
        for (attempt in 0..1) {
            val h = mapOf("Content-Type" to "application/json", "trakt-api-version" to "2", "trakt-api-key" to cid, "Authorization" to "Bearer $tok")
            val (st, b) = runCatching { Net.send("GET", "https://api.trakt.tv$path", null, h) }.getOrNull() ?: return null
            if (st == 401 || st == 403) {
                if (attempt == 0) { val n = Trackers.refreshTrakt(p.id, cid); if (n != null) { tok = n; continue } }
                Trackers.markReauth("trakt", p.id); return null
            }
            return if (st == 200) b else null
        }
        return null
    }

    private fun traktItem(x: JSONObject, at: Double, progress: Double, completed: Boolean): TrackerRemote? {
        if (x.optString("type") == "movie") {
            val m = x.optJSONObject("movie") ?: return null; val id = imdbOf(m) ?: return null
            return TrackerRemote(id, id, "movie", m.optString("title"), at, progress, m.optInt("runtime", 0) * 60.0, completed)
        }
        val e = x.optJSONObject("episode") ?: return null; val s = x.optJSONObject("show"); val id = imdbOf(s) ?: return null
        if (!e.has("season") || !e.has("number")) return null
        return TrackerRemote("$id:${e.optInt("season")}:${e.optInt("number")}", id, "series", s?.optString("title") ?: "", at, progress, e.optInt("runtime", 0) * 60.0, completed)
    }

    private suspend fun pullTrakt(p: Prof): List<TrackerRemote>? {
        val cid = Trackers.clientID("trakt", p) ?: return null
        val a = obj(traktGet("/sync/last_activities", p, cid) ?: return null)
        val mv = a.optJSONObject("movies") ?: JSONObject(); val ep = a.optJSONObject("episodes") ?: JSONObject()
        val paused = "${mv.optString("paused_at")}|${ep.optString("paused_at")}"
        val watched = "${mv.optString("watched_at")}|${ep.optString("watched_at")}"
        val out = ArrayList<TrackerRemote>()
        if (paused != prefs.getString(pk("trakt", p.id, "paused"), null)) {
            val list = arr(traktGet("/sync/playback?extended=full", p, cid) ?: return null)
            for (x in list.objList()) {
                val at = ms(x.optString("paused_at")) ?: continue
                traktItem(x, at, (x.optDouble("progress", 0.0) / 100).coerceIn(0.0, 1.0), false)?.let { out.add(it) }
            }
            prefs.edit().putString(pk("trakt", p.id, "paused"), paused).apply()
        }
        if (watched != prefs.getString(pk("trakt", p.id, "watched"), null)) {
            val since = prefs.getString(pk("trakt", p.id, "since"), null) ?: iso(System.currentTimeMillis() - 14L * 86_400_000)
            val list = arr(traktGet("/sync/history?start_at=${enc(since)}&limit=100", p, cid) ?: return out)
            var newest = since
            for (x in list.objList()) {
                val s = x.optString("watched_at"); val at = ms(s) ?: continue
                if ((ms(newest) ?: 0.0) < at) newest = s
                traktItem(x, at, 1.0, true)?.let { out.add(it) }
            }
            prefs.edit().putString(pk("trakt", p.id, "since"), newest).putString(pk("trakt", p.id, "watched"), watched).apply()
        }
        return out
    }

    // ---- Simkl
    private suspend fun simklCall(path: String, p: Prof, cid: String, method: String = "GET"): String? {
        val tok = Trackers.token("simkl", p.id) ?: return null
        val url = "https://api.simkl.com$path${if ("?" in path) "&" else "?"}client_id=${enc(cid)}&app-name=orbo&app-version=1.0"
        val h = mapOf("User-Agent" to "orbo/1.0", "Authorization" to "Bearer $tok", "simkl-api-key" to cid, "Content-Type" to "application/json")
        val (st, b) = runCatching { Net.send(method, url, null, h) }.getOrNull() ?: return null
        if (st == 401 || st == 403) { Trackers.markReauth("simkl", p.id); return null }
        return if (st == 200) b else null
    }

    private suspend fun pullSimkl(p: Prof): List<TrackerRemote>? {
        val cid = Trackers.clientID("simkl", p) ?: return null
        val a = obj(simklCall("/sync/activities", p, cid, "POST") ?: return null)
        val all = a.optString("all").ifEmpty { return null }
        val prevAll = prefs.getString(pk("simkl", p.id, "all"), null)
        if (prevAll == all) return emptyList()
        val buckets = listOf("movies", "tv_shows", "anime").map { a.optJSONObject(it) ?: JSONObject() }
        val playback = buckets.joinToString("|") { it.optString("playback") }
        val lists = buckets.joinToString("|") { it.optString("all") }
        val out = ArrayList<TrackerRemote>()
        if (playback != prefs.getString(pk("simkl", p.id, "playback"), null)) {
            val list = arr(simklCall("/sync/playback", p, cid) ?: return null)
            for (x in list.objList()) {
                val at = ms(x.optString("paused_at")) ?: continue
                val prog = (x.optDouble("progress", 0.0) / 100).coerceIn(0.0, 1.0)
                if (x.optString("type") == "movie") {
                    val m = x.optJSONObject("movie"); val id = imdbOf(m) ?: continue
                    out.add(TrackerRemote(id, id, "movie", m?.optString("title") ?: "", at, prog, 0.0, false))
                } else {
                    val e = x.optJSONObject("episode") ?: continue; val s = x.optJSONObject("show") ?: x.optJSONObject("anime"); val id = imdbOf(s) ?: continue
                    if (!e.has("season") || !e.has("number")) continue
                    out.add(TrackerRemote("$id:${e.optInt("season")}:${e.optInt("number")}", id, "series", s?.optString("title") ?: "", at, prog, 0.0, false))
                }
            }
            prefs.edit().putString(pk("simkl", p.id, "playback"), playback).apply()
        }
        if (lists != prefs.getString(pk("simkl", p.id, "lists"), null)) {
            val from = prevAll ?: iso(System.currentTimeMillis() - 14L * 86_400_000)
            val since = ms(from) ?: 0.0
            for (kind in listOf("movies", "shows", "anime")) {
                val extra = if (kind == "movies") "" else "&extended=full&episode_watched_at=yes"
                val items = obj(simklCall("/sync/all-items/$kind?date_from=${enc(from)}$extra", p, cid) ?: return out).optJSONArray(kind) ?: JSONArray()
                for (x in items.objList()) {
                    if (kind == "movies") {
                        val m = x.optJSONObject("movie"); val id = imdbOf(m) ?: continue
                        val at = ms(x.optString("last_watched_at")) ?: continue
                        if (x.optString("status") != "completed" || at <= since) continue
                        out.add(TrackerRemote(id, id, "movie", m?.optString("title") ?: "", at, 1.0, 0.0, true)); continue
                    }
                    val s = x.optJSONObject("show") ?: x.optJSONObject("anime"); val id = imdbOf(s) ?: continue
                    for (season in (x.optJSONArray("seasons") ?: JSONArray()).objList()) {
                        if (!season.has("number")) continue
                        for (e in (season.optJSONArray("episodes") ?: JSONArray()).objList()) {
                            val at = ms(e.optString("watched_at")) ?: continue
                            if (!e.has("number") || at <= since) continue
                            out.add(TrackerRemote("$id:${season.optInt("number")}:${e.optInt("number")}", id, "series", s?.optString("title") ?: "", at, 1.0, 0.0, true))
                        }
                    }
                }
            }
            prefs.edit().putString(pk("simkl", p.id, "lists"), lists).apply()
        }
        prefs.edit().putString(pk("simkl", p.id, "all"), all).apply()
        return out
    }

    /** "45 min", "1h 30min", "2h" -> seconds. */
    fun runtimeSeconds(s: String?): Double {
        val l = s?.lowercase() ?: return 0.0
        val nums = Regex("\\d+").findAll(l).map { it.value.toDouble() }.toList()
        val first = nums.firstOrNull() ?: return 0.0
        if ('h' in l && nums.size >= 2) return (first * 60 + nums[1]) * 60
        if ('h' in l && 'm' !in l) return first * 3600
        return first * 60
    }
}
