package app.orbo.android

import kotlinx.coroutines.*
import org.json.JSONObject

suspend fun <T, R> List<T>.pmap(f: suspend (T) -> R): List<R> = coroutineScope { map { async { f(it) } }.awaitAll() }

object AddonClient {
    var cineLang = "en"

    fun normalize(url: String): String {
        val url = cineHost(url)
        var s = url.trim()
        if (s.startsWith("stremio://")) s = "https://" + s.removePrefix("stremio://")
        if (s.endsWith("/manifest.json")) s = s.removeSuffix("/manifest.json")
        while (s.endsWith("/")) s = s.dropLast(1)
        return s
    }

    private fun withLang(u: String) = if (u.startsWith(CINESENSE)) u + (if ("?" in u) "&" else "?") + "lang=" + cineLang else u

    suspend fun loadAddon(url: String, builtin: Boolean = false): Addon? {
        val base = normalize(url)
        val u = base + "/manifest.json" + if (base.startsWith(CINESENSE)) "?lang=$cineLang&t=${System.currentTimeMillis() / 3600000}" else ""
        val m = Net.getJson(u) ?: return null
        val id = m.str("id") ?: return null
        val cats = m.optJSONArray("catalogs").objs().mapNotNull { c ->
            val type = c.str("type") ?: return@mapNotNull null; val cid = c.str("id") ?: return@mapNotNull null
            val extras = c.optJSONArray("extra").objs()
            val req = c.optJSONArray("extraRequired").strings()
            val search = extras.firstOrNull { it.optString("name") == "search" }
            val reqOther = extras.any { it.optBoolean("isRequired") && it.optString("name") != "search" } || req.any { it != "search" }
            CatalogDef(type, cid, c.str("name"), search != null, search?.optBoolean("isRequired") == true || "search" in req, reqOther)
        }
        val res = (0 until (m.optJSONArray("resources")?.length() ?: 0)).mapNotNull { i ->
            val r = m.optJSONArray("resources")!!.opt(i); if (r is String) r else (r as? JSONObject)?.str("name")
        }
        return Addon(id, m.str("name") ?: id, base, cats, res, builtin, false, m.str("description"), m.str("logo"))
    }

    private fun metas(o: JSONObject?, cine: Boolean = false): List<Meta> = o?.optJSONArray("metas").objs().mapNotNull { Meta.parse(it, cine) } ?: emptyList()

    suspend fun catalog(a: Addon, c: CatalogDef, search: String? = null, skip: Int = 0, genre: String? = null, langOverride: String? = null): List<Meta> {
        val extra = mutableListOf<String>()
        genre?.let { extra += "genre=" + enc(it) }
        search?.let { extra += "search=" + enc(it) }
        if (skip > 0) extra += "skip=$skip"
        val path = "${a.base}/catalog/${c.type}/${enc(c.id)}" + (if (extra.isEmpty()) "" else "/" + extra.joinToString("&")) + ".json"
        if (search != null) {
            val u = if (a.isCinesense) "$path?lang=${langOverride ?: cineLang}" else path
            return metas(Net.getRaw(u)?.let { runCatching { JSONObject(it) }.getOrNull() }, a.isCinesense)
        }
        return metas(Net.getJson(withLang(path)), a.isCinesense)
    }

    fun cachedCatalog(a: Addon, c: CatalogDef): List<Meta> {
        val raw = "${a.base}/catalog/${c.type}/${enc(c.id)}.json"
        val body = Net.peek(withLang(raw)) ?: return emptyList()
        return metas(runCatching { JSONObject(body) }.getOrNull(), a.isCinesense)
    }

    suspend fun meta(addons: List<Addon>, type: String, id: String): Meta? {
        val list = addons.filter { it.has("meta") }
        val results = list.pmap { a -> Net.getJson(withLang("${a.base}/meta/$type/${enc(id)}.json"))?.optJSONObject("meta")?.let { Meta.parse(it, a.isCinesense) } }
        val found = results.filterNotNull().toMutableList()
        if (type == "series" && id.startsWith("tt") && list.none { it.base == CINEMETA }) {
            Net.getJson("$CINEMETA/meta/series/${enc(id)}.json")?.optJSONObject("meta")?.let { Meta.parse(it) }?.let { found += it }
        }
        var m = found.firstOrNull() ?: return null
        for (o in found.drop(1)) m = m.merged(o)
        return m
    }

    private val vidExt = setOf("mkv", "mp4", "m4v", "avi", "mov", "ts", "webm", "m3u8")
    private val subExt = setOf("srt", "ass", "ssa", "vtt", "sub")
    private fun ext(s: String) = s.lowercase().substringAfterLast('.', "")
    private fun urlName(u: String?): String = runCatching { java.net.URLDecoder.decode((u ?: "").substringBefore("?").substringAfterLast('/'), "UTF-8") }.getOrDefault("")
    private fun lines(o: JSONObject) = listOf("name", "title", "description").mapNotNull { o.str(it) }.flatMap { it.split("\n") }.map { it.trim() }
    private fun isSubStream(o: JSONObject): Boolean {
        val url = o.str("url"); val fn = o.optJSONObject("behaviorHints")?.str("filename") ?: ""
        if (ext(urlName(url)) in subExt || ext(fn) in subExt) return true
        val t = listOf("name", "title", "description").mapNotNull { o.str(it) }.joinToString(" ").lowercase()
        return "[subtitle" in t || "[sub]" in t
    }
    private fun streamFile(o: JSONObject): String {
        o.optJSONObject("behaviorHints")?.str("filename")?.let { return it }
        lines(o).firstOrNull { ext(it.replace("...", "")) in vidExt }?.let { return it }
        val u = urlName(o.str("url")); return if (ext(u) in vidExt) u else ""
    }
    private fun subFile(o: JSONObject): String {
        o.optJSONObject("behaviorHints")?.str("filename")?.let { return it }
        lines(o).firstOrNull { ext(it) in subExt }?.let { return it }
        val u = urlName(o.str("url")); if (ext(u) in subExt) return u
        return lines(o).map { it.replace("[Subtitle]", "", true).trim() }.firstOrNull { it.isNotEmpty() } ?: u
    }
    private fun fileKey(f: String): String {
        var n = f.replace("[Subtitle]", "", true).replace("...", "")
        val e = ext(n); if (e in vidExt || e in subExt) n = n.substringBeforeLast('.')
        return n.lowercase().filter { it.isLetterOrDigit() }
    }

    var hideSubStreams = true

    suspend fun streams(addons: List<Addon>, type: String, id: String): List<StreamItem> {
        val list = addons.filter { it.has("stream") }
        return list.pmap { a ->
            val body = Net.getRaw("${a.base}/stream/$type/${enc(id)}.json", timeout = 25) ?: return@pmap emptyList<StreamItem>()
            val rawAll = runCatching { JSONObject(body) }.getOrNull()?.optJSONArray("streams").objs()
            val rawSubs = rawAll.filter { isSubStream(it) }
            rawAll.filter { !hideSubStreams || !isSubStream(it) }.map { s ->
                val bh = s.optJSONObject("behaviorHints")
                val hdr = bh?.optJSONObject("proxyHeaders")?.optJSONObject("request")?.let { o -> o.keys().asSequence().associateWith { o.optString(it) } }
                var subs = s.optJSONArray("subtitles").objs().mapNotNull { x ->
                    val u = x.str("url") ?: return@mapNotNull null; val l = x.str("lang") ?: return@mapNotNull null
                    SubItem(x.str("id") ?: u, u, l, a.name, headers = hdr)
                }
                val vkey = fileKey(streamFile(s))
                val extra = rawSubs.mapNotNull { x ->
                    val u = x.str("url") ?: return@mapNotNull null
                    val f = subFile(x); val k = fileKey(f)
                    SubItem(f.ifEmpty { u }, u, "und", a.name, matched = vkey.isNotEmpty() && k.isNotEmpty() && (k == vkey || k.startsWith(vkey) || vkey.startsWith(k)), headers = hdr, stream = true)
                }.sortedByDescending { it.matched }
                if (extra.isNotEmpty()) subs = subs.filter { it.lang.length <= 8 && it.lang.none { c -> !c.isLetter() && c != '-' && c != '_' } }
                StreamItem(a.name, (s.str("name") ?: a.name).replace("\n", " "), s.str("title") ?: s.str("description") ?: "", s.str("url"), s.str("infoHash"), subs + extra,
                    bh?.str("filename"), bh?.str("videoSize")?.toLongOrNull(), bh?.str("videoHash"), hdr, s.str("nzbUrl"))
            }
        }.flatten()
    }

    suspend fun subtitles(addons: List<Addon>, type: String, id: String, extra: Map<String, String> = emptyMap()): List<SubItem> {
        val extraPath = if (extra.isEmpty()) "" else "/" + extra.entries.sortedBy { it.key }.joinToString("&") { "${it.key}=${enc(it.value)}" }
        return addons.filter { it.has("subtitles") }.pmap { a ->
            val body = Net.getRaw("${a.base}/subtitles/$type/${enc(id)}$extraPath.json", timeout = 20) ?: return@pmap emptyList<SubItem>()
            runCatching { JSONObject(body) }.getOrNull()?.optJSONArray("subtitles").objs().mapNotNull { s ->
                val u = s.str("url") ?: return@mapNotNull null; val l = s.str("lang") ?: return@mapNotNull null
                SubItem(s.str("id") ?: u, u, l, a.name)
            }
        }.flatten()
    }
}
