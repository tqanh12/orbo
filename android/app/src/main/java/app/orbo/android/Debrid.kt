package app.orbo.android

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder

/** Port of Debrid.swift (APP_SPEC 5.6b): TorBox, Real-Debrid, AllDebrid, Premiumize with the user's own key. Torrent streams (infoHash, no url) become playable. */
object Debrid {
    var rev by mutableIntStateOf(0)
    private const val TB = "https://api.torbox.app/v1/api"
    private const val RD = "https://api.real-debrid.com/rest/1.0"
    private const val AD = "https://api.alldebrid.com"
    private const val PM = "https://www.premiumize.me/api"
    /** (id, display name), same ids as iOS and profiles.data.debridKeys. */
    val services = listOf("torbox" to "TorBox", "rd" to "Real-Debrid", "ad" to "AllDebrid", "pm" to "Premiumize")
    private val resolved = java.util.concurrent.ConcurrentHashMap<String, Pair<Long, String>>()

    /** The most recently resolved debrid link that is still valid (sample file for the speed test, APP_SPEC 6.14), null if none. */
    fun latestResolved(): String? { val now = System.currentTimeMillis(); return resolved.values.filter { now - it.first < 3 * 3600_000L }.maxByOrNull { it.first }?.second }
    fun key(svc: String): String? = Backend.secureGet("debrid.$svc")?.takeIf { it.isNotBlank() }
    fun setKey(svc: String, k: String) { Backend.securePut("debrid.$svc", k.trim().ifEmpty { null }); StreamMemo.clear(); resolved.clear(); rev++; Sync.pushDebrid(svc, k.trim()) }
    val hasKeys get() = services.any { key(it.first) != null }
    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
    private fun auth(k: String) = mapOf("Authorization" to "Bearer $k")
    private const val FORM = "application/x-www-form-urlencoded"

    /** Returns a short account description when the key works, else null. */
    suspend fun verify(svc: String, k: String): String? {
        if (svc == "ad") {
            val (c, b) = Net.send("GET", "$AD/v4/user", null, auth(k), 20); if (c !in 200..299) return null
            val u = runCatching { JSONObject(b).optJSONObject("data")?.optJSONObject("user") }.getOrNull() ?: return null
            return u.optString("username", "AllDebrid") + if (u.optBoolean("isPremium")) " · premium" else " · free"
        }
        if (svc == "pm") {
            val (c, b) = Net.send("GET", "$PM/account/info?apikey=${enc(k)}", null, emptyMap(), 20); if (c !in 200..299) return null
            val o = runCatching { JSONObject(b) }.getOrNull() ?: return null
            if (o.optString("status") != "success") return null
            val until = o.optLong("premium_until", 0L)
            return "Premiumize" + if (until * 1000 > System.currentTimeMillis()) " · premium" else " · free"
        }
        val (c, b) = if (svc == "torbox") Net.send("GET", "$TB/user/me", null, auth(k), 20) else Net.send("GET", "$RD/user", null, auth(k), 20)
        if (c !in 200..299) return null
        val o = runCatching { JSONObject(b) }.getOrNull() ?: return null
        return if (svc == "torbox") o.optJSONObject("data")?.optString("email")?.ifEmpty { null } else (o.optString("username").ifEmpty { null }?.let { it + if (o.optString("type") == "premium") " · premium" else "" })
    }

    /** Adds debrid entries for torrent-only streams (max 16 hashes); the originals stay hidden. TorBox + Premiumize are cache-checked (⚡, in parallel);
     *  Real-Debrid / AllDebrid have no cache check: their top candidates are offered and tried when played. */
    suspend fun expand(streams: List<StreamItem>): List<StreamItem> = coroutineScope {
        val tb = key("torbox"); val rd = key("rd"); val ad = key("ad"); val pm = key("pm")
        if (tb == null && rd == null && ad == null && pm == null) return@coroutineScope streams
        val nzb = if (tb == null) emptyList() else streams.filter { it.nzbUrl != null && it.url == null }.distinctBy { it.nzbUrl }.take(8).map { s ->
            s.copy(url = "orbo-debrid://usenet/" + android.util.Base64.encodeToString(s.nzbUrl!!.toByteArray(), android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP or android.util.Base64.NO_PADDING), name = "📰 TorBox Usenet · ${s.name}") }
        val tor = streams.filter { it.infoHash != null && it.url == null }.distinctBy { it.infoHash!!.lowercase() }.take(16)
        if (tor.isEmpty()) return@coroutineScope streams + nzb
        val hashes = tor.map { it.infoHash!!.lowercase() }
        val tbJob = async { if (tb == null) emptySet() else torboxCached(tb, hashes) }
        val pmJob = async { if (pm == null) emptySet() else premiumizeCached(pm, hashes) }
        val tbC = tbJob.await(); val pmC = pmJob.await()
        val checked = tb != null || pm != null
        val left = HashMap<String, Int>()
        if (rd != null) left["rd"] = if (checked) 3 else 5
        if (ad != null) left["ad"] = if (checked || rd != null) 3 else 5
        val out = ArrayList<StreamItem>(); out += nzb
        for (s in tor) {
            val h = s.infoHash!!.lowercase()
            val svcs = ArrayList<String>()
            if (h in tbC) svcs += "torbox"
            if (h in pmC) svcs += "pm"
            if (svcs.isEmpty()) for (x in listOf("rd", "ad")) { val n = left[x] ?: 0; if (n > 0) { svcs += x; left[x] = n - 1 } }
            for (x in svcs) out += s.copy(url = "orbo-debrid://$x/$h", name = "${label(x)} · ${s.name}")
        }
        streams + out
    }

    fun label(s: String) = when (s) { "torbox" -> "⚡ TorBox"; "pm" -> "⚡ Premiumize"; "ad" -> "AD"; else -> "RD" }

    private suspend fun torboxCached(tb: String, hashes: List<String>): Set<String> {
        val (c, b) = Net.send("GET", "$TB/torrents/checkcached?format=list&hash=${hashes.joinToString(",")}", null, auth(tb), 25)
        val cached = HashSet<String>()
        if (c in 200..299) runCatching {
            when (val d = JSONObject(b).opt("data")) {
                is JSONArray -> for (i in 0 until d.length()) { val x = d.opt(i); if (x is String) cached += x.lowercase() else if (x is JSONObject) x.optString("hash").takeIf { it.isNotEmpty() }?.let { cached += it.lowercase() } }
                is JSONObject -> for (k in d.keys()) { val v = d.opt(k); if (v != null && v != JSONObject.NULL && v != false) cached += k.lowercase() }
            }
        }
        return cached
    }

    private suspend fun premiumizeCached(pm: String, hashes: List<String>): Set<String> {
        val (c, b) = Net.send("GET", "$PM/cache/check?apikey=${enc(pm)}&" + hashes.joinToString("&") { "items[]=$it" }, null, emptyMap(), 25)
        if (c !in 200..299) return emptySet()
        val r = runCatching { JSONObject(b).optJSONArray("response") }.getOrNull() ?: return emptySet()
        return hashes.filterIndexed { i, _ -> r.optBoolean(i) }.toSet()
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
        val m = Regex("orbo-debrid://(torbox|rd|ad|pm|usenet)/(.+)").matchEntire(url) ?: return null
        val svc = m.groupValues[1]; val hash = m.groupValues[2]; val ck = "$svc|$hash|$videoID"
        resolved[ck]?.takeIf { System.currentTimeMillis() - it.first < 3 * 3600_000L }?.let { return it.second }
        val link = runCatching { when (svc) { "torbox" -> torbox(hash, videoID); "usenet" -> usenet(String(android.util.Base64.decode(hash, android.util.Base64.URL_SAFE), Charsets.UTF_8), videoID)
            "ad" -> allDebrid(hash, videoID); "pm" -> premiumize(hash, videoID); else -> realDebrid(hash, videoID) } }.getOrNull() ?: return null
        val now = System.currentTimeMillis(); resolved.entries.removeIf { now - it.value.first > 3 * 3600_000L }   // long sessions: drop expired links
        resolved[ck] = now to link; return link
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

    /** AllDebrid: upload the magnet; ready at once (or within ~12 s) = cached -> files tree -> pick -> unlock. Otherwise removed again. */
    private suspend fun allDebrid(hash: String, videoID: String): String? {
        val k = key("ad") ?: return null
        val (c, b) = Net.send("POST", "$AD/v4/magnet/upload", "magnets[]=${enc(hash)}", auth(k), 30, FORM)
        if (c !in 200..299) return null
        val mg = JSONObject(b).optJSONObject("data")?.optJSONArray("magnets")?.optJSONObject(0) ?: return null
        val id = mg.opt("id")?.toString()?.takeIf { it != "null" && it.isNotEmpty() } ?: return null
        suspend fun del() { Net.send("POST", "$AD/v4/magnet/delete", "id=$id", auth(k), 15, FORM) }
        var ready = mg.optBoolean("ready")
        var tries = 0
        while (!ready && tries++ < 10) {
            delay(1200)
            val (c2, b2) = Net.send("POST", "$AD/v4.1/magnet/status", "id=$id", auth(k), 20, FORM)
            if (c2 !in 200..299) continue
            val d = JSONObject(b2).optJSONObject("data") ?: continue
            val mm = d.optJSONObject("magnets") ?: d.optJSONArray("magnets")?.optJSONObject(0)
            val code = mm?.optInt("statusCode", -1) ?: -1
            if (code == 4) ready = true else if (code >= 5) break
        }
        if (!ready) { del(); return null }
        val (c3, b3) = Net.send("POST", "$AD/v4/magnet/files", "id[]=$id", auth(k), 20, FORM)
        if (c3 !in 200..299) return null
        val tree = JSONObject(b3).optJSONObject("data")?.optJSONArray("magnets")?.optJSONObject(0)?.optJSONArray("files") ?: return null
        val flat = ArrayList<Triple<String, Long, String>>()   // name, size, link
        fun walk(a: JSONArray, prefix: String) { for (i in 0 until a.length()) { val n = a.optJSONObject(i) ?: continue; val name = prefix + n.optString("n")
            val kids = n.optJSONArray("e"); if (kids != null) walk(kids, "$name/") else n.optString("l").takeIf { it.isNotEmpty() }?.let { flat += Triple(name, n.optLong("s"), it) } } }
        walk(tree, "")
        val idx = pick(flat.mapIndexed { i, f -> Triple(i.toString(), f.first, f.second) }, videoID)?.toIntOrNull() ?: return null
        val (c4, b4) = Net.send("POST", "$AD/v4/link/unlock", "link=${enc(flat[idx].third)}", auth(k), 20, FORM)
        if (c4 !in 200..299) return null
        return JSONObject(b4).optJSONObject("data")?.optString("link")?.takeIf { it.startsWith("http") }
    }

    /** Premiumize: transfer/directdl lists every file of a cached torrent with its direct link. */
    private suspend fun premiumize(hash: String, videoID: String): String? {
        val k = key("pm") ?: return null
        val (c, b) = Net.send("POST", "$PM/transfer/directdl?apikey=${enc(k)}", "src=${enc("magnet:?xt=urn:btih:$hash")}", emptyMap(), 30, FORM)
        if (c !in 200..299) return null
        val o = JSONObject(b); if (o.optString("status") != "success") return null
        val content = o.optJSONArray("content") ?: return null
        val list = (0 until content.length()).mapNotNull { content.optJSONObject(it) }
        val idx = pick(list.mapIndexed { i, f -> Triple(i.toString(), f.optString("path"), f.optLong("size")) }, videoID)?.toIntOrNull() ?: return null
        return list[idx].optString("link").takeIf { it.startsWith("http") }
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
