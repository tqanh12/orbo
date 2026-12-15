package app.orbo.android

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder

/** Port of Debrid.swift (APP_SPEC 5.6b): TorBox + Real-Debrid with the user's own key. Torrent streams (infoHash, no url) become playable. */
object Debrid {
    var rev by mutableIntStateOf(0)
    private const val TB = "https://api.torbox.app/v1/api"
    private const val RD = "https://api.real-debrid.com/rest/1.0"
    private val resolved = java.util.concurrent.ConcurrentHashMap<String, Pair<Long, String>>()

    fun key(svc: String): String? = Backend.secureGet("debrid.$svc")?.takeIf { it.isNotBlank() }
    fun setKey(svc: String, k: String) { Backend.securePut("debrid.$svc", k.trim().ifEmpty { null }); StreamMemo.clear(); resolved.clear(); rev++; Sync.pushDebrid(svc, k.trim()) }
    val hasKeys get() = key("torbox") != null || key("rd") != null
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    private fun auth(k: String) = mapOf("Authorization" to "Bearer $k")
    private const val FORM = "application/x-www-form-urlencoded"

    /** Returns a short account description when the key works, else null. */
    suspend fun verify(svc: String, k: String): String? {
        val (c, b) = if (svc == "torbox") Net.send("GET", "$TB/user/me", null, auth(k), 20) else Net.send("GET", "$RD/user", null, auth(k), 20)
        if (c !in 200..299) return null
        val o = runCatching { JSONObject(b) }.getOrNull() ?: return null
        return if (svc == "torbox") o.optJSONObject("data")?.optString("email")?.ifEmpty { null } else (o.optString("username").ifEmpty { null }?.let { it + if (o.optString("type") == "premium") " · premium" else "" })
    }

    /** Adds debrid entries for torrent-only streams (max 16 hashes); the originals stay hidden. */
    suspend fun expand(streams: List<StreamItem>): List<StreamItem> {
        val tb = key("torbox"); val rd = key("rd")
        if (tb == null && rd == null) return streams
        val nzb = if (tb == null) emptyList() else streams.filter { it.nzbUrl != null && it.url == null }.distinctBy { it.nzbUrl }.take(8).map { s ->
            s.copy(url = "orbo-debrid://usenet/" + android.util.Base64.encodeToString(s.nzbUrl!!.toByteArray(), android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP or android.util.Base64.NO_PADDING), name = "📰 TorBox Usenet · ${s.name}") }
        val tor = streams.filter { it.infoHash != null && it.url == null }.distinctBy { it.infoHash!!.lowercase() }.take(16)
        if (tor.isEmpty()) return streams + nzb
        val out = ArrayList<StreamItem>(); out += nzb
        if (tb != null) {
            val hashes = tor.map { it.infoHash!!.lowercase() }
            val (c, b) = Net.send("GET", "$TB/torrents/checkcached?format=list&hash=${hashes.joinToString(",")}", null, auth(tb), 25)
            val cached = HashSet<String>()
            if (c in 200..299) runCatching {
                val d = JSONObject(b).opt("data")
                when (d) {
                    is JSONArray -> for (i in 0 until d.length()) { val x = d.opt(i); if (x is String) cached += x.lowercase() else if (x is JSONObject) x.optString("hash").takeIf { it.isNotEmpty() }?.let { cached += it.lowercase() } }
                    is JSONObject -> for (k in d.keys()) { val v = d.opt(k); if (v != null && v != JSONObject.NULL && v != false) cached += k.lowercase() }
                }
            }
            tor.filter { it.infoHash!!.lowercase() in cached }.forEach { s -> out += s.copy(url = "orbo-debrid://torbox/${s.infoHash!!.lowercase()}", name = "⚡ TorBox · ${s.name}") }
        }
        if (rd != null) tor.take(if (tb != null) 3 else 5).forEach { s -> out += s.copy(url = "orbo-debrid://rd/${s.infoHash!!.lowercase()}", name = "RD · ${s.name}") }
        return streams + out
    }

    private val videoExt = listOf("mkv", "mp4", "avi", "m4v", "mov", "ts", "webm", "wmv", "mpg", "mpeg")
    private fun pick(files: List<Triple<String, String, Long>>, videoID: String): String? {   // (id, name, size)
        val vids = files.filter { f -> videoExt.any { f.second.lowercase().endsWith(".$it") } }.ifEmpty { files }
        val p = videoID.split(":")
        if (p.size >= 3) {
            val s = p[p.size - 2].toIntOrNull(); val e = p.last().toIntOrNull()
            if (s != null && e != null) {
                val r1 = Regex("s0*$s[ ._-]*e0*$e(?!\\d)", RegexOption.IGNORE_CASE); val r2 = Regex("(?<!\\d)${s}x0*$e(?!\\d)", RegexOption.IGNORE_CASE)
                val m = vids.filter { r1.containsMatchIn(it.second) || r2.containsMatchIn(it.second) }
                if (m.isNotEmpty()) return m.maxByOrNull { it.third }!!.first
                return if (vids.size == 1) vids[0].first else null
            }
        }
        return vids.maxByOrNull { it.third }?.first
    }

    /** Real https link for an orbo-debrid:// placeholder (cached 3 h), or null when not available. */
    suspend fun resolve(url: String, videoID: String): String? {
        val m = Regex("orbo-debrid://(torbox|rd|usenet)/(.+)").matchEntire(url) ?: return null
        val svc = m.groupValues[1]; val hash = m.groupValues[2]; val ck = "$svc|$hash|$videoID"
        resolved[ck]?.takeIf { System.currentTimeMillis() - it.first < 3 * 3600_000L }?.let { return it.second }
        val link = runCatching { when (svc) { "torbox" -> torbox(hash, videoID); "usenet" -> usenet(String(android.util.Base64.decode(hash, android.util.Base64.URL_SAFE), Charsets.UTF_8), videoID); else -> realDebrid(hash, videoID) } }.getOrNull() ?: return null
        resolved[ck] = System.currentTimeMillis() to link; return link
    }

    private suspend fun torbox(hash: String, videoID: String): String? {
        val k = key("torbox") ?: return null
        val (c, b) = Net.send("POST", "$TB/torrents/createtorrent", "magnet=${enc("magnet:?xt=urn:btih:$hash")}&seed=3", auth(k), 30, FORM)
        if (c !in 200..299) return null
        val id = JSONObject(b).optJSONObject("data")?.opt("torrent_id")?.toString()?.takeIf { it != "null" && it.isNotEmpty() } ?: return null
        val (c2, b2) = Net.send("GET", "$TB/torrents/mylist?bypass_cache=true&id=$id", null, auth(k), 30)
        if (c2 !in 200..299) return null
        val files = JSONObject(b2).optJSONObject("data")?.optJSONArray("files") ?: return null
        val list = (0 until files.length()).mapNotNull { files.optJSONObject(it) }.map { Triple(it.opt("id").toString(), it.optString("name"), it.optLong("size")) }
        val fid = pick(list, videoID) ?: return null
        val (c3, b3) = Net.send("GET", "$TB/torrents/requestdl?token=${enc(k)}&torrent_id=$id&file_id=$fid&zip_link=false&redirect=false", null, auth(k), 30)
        if (c3 !in 200..299) return null
        return JSONObject(b3).optString("data").takeIf { it.startsWith("http") }
    }

    private suspend fun usenet(nzb: String, videoID: String): String? {
        val k = key("torbox") ?: return null
        val (c, b) = Net.send("POST", "$TB/usenet/createusenetdownload", "link=${enc(nzb)}", auth(k), 40, FORM)
        if (c !in 200..299) return null
        val id = JSONObject(b).optJSONObject("data")?.opt("usenetdownload_id")?.toString()?.takeIf { it != "null" && it.isNotEmpty() } ?: return null
        val (c2, b2) = Net.send("GET", "$TB/usenet/mylist?bypass_cache=true&id=$id", null, auth(k), 30)
        if (c2 !in 200..299) return null
        val files = JSONObject(b2).optJSONObject("data")?.optJSONArray("files") ?: return null
        val list = (0 until files.length()).mapNotNull { files.optJSONObject(it) }.map { Triple(it.opt("id").toString(), it.optString("name"), it.optLong("size")) }
        val fid = pick(list, videoID) ?: return null
        val (c3, b3) = Net.send("GET", "$TB/usenet/requestdl?token=${enc(k)}&usenet_id=$id&file_id=$fid&zip_link=false&redirect=false", null, auth(k), 30)
        if (c3 !in 200..299) return null
        return JSONObject(b3).optString("data").takeIf { it.startsWith("http") }
    }

    private suspend fun realDebrid(hash: String, videoID: String): String? {
        val k = key("rd") ?: return null
        val (c, b) = Net.send("POST", "$RD/torrents/addMagnet", "magnet=${enc("magnet:?xt=urn:btih:$hash")}", auth(k), 30, FORM)
        if (c !in 200..299) return null
        val id = JSONObject(b).optString("id").ifEmpty { return null }
        suspend fun del() { Net.send("DELETE", "$RD/torrents/delete/$id", null, auth(k), 15) }
        val (c1, b1) = Net.send("GET", "$RD/torrents/info/$id", null, auth(k), 30)
        if (c1 !in 200..299) { del(); return null }
        val files = JSONObject(b1).optJSONArray("files") ?: run { del(); return null }
        val list = (0 until files.length()).mapNotNull { files.optJSONObject(it) }.map { Triple(it.opt("id").toString(), it.optString("path"), it.optLong("bytes")) }
        val fid = pick(list, videoID) ?: run { del(); return null }
        val (c2, _) = Net.send("POST", "$RD/torrents/selectFiles/$id", "files=$fid", auth(k), 30, FORM)
        if (c2 !in 200..299) { del(); return null }
        repeat(10) {
            delay(1200)
            val (c3, b3) = Net.send("GET", "$RD/torrents/info/$id", null, auth(k), 30)
            if (c3 in 200..299) {
                val o = JSONObject(b3); val st = o.optString("status")
                if (st == "downloaded") {
                    val link = o.optJSONArray("links")?.optString(0)?.ifEmpty { null } ?: run { del(); return null }
                    val (c4, b4) = Net.send("POST", "$RD/unrestrict/link", "link=${enc(link)}", auth(k), 30, FORM)
                    return if (c4 in 200..299) JSONObject(b4).optString("download").takeIf { it.startsWith("http") } else { del(); null }
                }
                if (st in listOf("magnet_error", "error", "virus", "dead")) { del(); return null }
            }
        }
        del(); return null
    }
}
