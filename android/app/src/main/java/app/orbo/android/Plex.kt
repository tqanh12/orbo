package app.orbo.android

import android.content.Intent
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.TimeUnit

// Plex Media Server as an external source (mirrors iOS Plex.swift).
// Sign-in uses the plex.tv PIN flow (no password typed into Orbo); every server on the account is added.
// Plays the original file (no transcoding), like Jellyfin / Emby.

object PX {
    const val product = "Orbo"
    /** Connection that answered last, per server id (the saved url is the first pick; alts are retried when it fails). */
    val live = java.util.concurrent.ConcurrentHashMap<String, String>()

    private fun headers(rb: Request.Builder, token: String?) {
        rb.header("X-Plex-Client-Identifier", JF.deviceID).header("X-Plex-Product", product).header("X-Plex-Version", "1.0")
            .header("X-Plex-Platform", "Android").header("X-Plex-Device", "Android").header("X-Plex-Device-Name", "Orbo").header("Accept", "application/json")
        if (!token.isNullOrEmpty()) rb.header("X-Plex-Token", token)
    }

    class AuthError : java.io.IOException("unauthorized")

    suspend fun call(url: String, token: String?, post: Boolean = false, timeoutSec: Long = 20): String = withContext(Dispatchers.IO) {
        val u = url.toHttpUrlOrNull() ?: throw java.io.IOException("bad url")
        val rb = Request.Builder().url(u); headers(rb, token)
        if (post) rb.post(ByteArray(0).toRequestBody(null))
        Net.client.newBuilder().callTimeout(timeoutSec, TimeUnit.SECONDS).build().newCall(rb.build()).execute().use { r ->
            if (r.code == 401 || r.code == 403) throw AuthError()
            if (r.code >= 400) throw java.io.IOException("http ${r.code}")
            r.body?.string() ?: ""
        }
    }

    // sign-in (PIN)
    data class Pin(val id: Long, val code: String)

    suspend fun newPin(): Pin {
        val j = JSONObject(call("https://plex.tv/api/v2/pins?strong=true", null, post = true))
        return Pin(j.getLong("id"), j.getString("code"))
    }

    fun authUrl(p: Pin): String = "https://app.plex.tv/auth#?clientID=${Uri.encode(JF.deviceID)}&code=${Uri.encode(p.code)}&" +
        Uri.encode("context[device][product]") + "=" + product

    /** Polls every 2 s for up to 5 minutes; returns the account token once the user approved on plex.tv. */
    suspend fun waitToken(p: Pin): String {
        repeat(150) {
            runCatching { JSONObject(call("https://plex.tv/api/v2/pins/${p.id}", null)).optString("authToken") }.getOrNull()
                ?.takeIf { it.isNotEmpty() && it != "null" }?.let { return it }
            delay(2000)
        }
        throw java.io.IOException("timeout")
    }

    private fun rank(c: JSONObject) = if (c.optBoolean("relay")) 2 else if (c.optBoolean("local")) 0 else 1

    /** Every server of the account (owned and shared) that answers from this device. */
    suspend fun servers(account: String): List<ExtServer> {
        val arr = JSONArray(call("https://plex.tv/api/v2/resources?includeHttps=1&includeRelay=1", account))
        val out = mutableListOf<ExtServer>()
        for (i in 0 until arr.length()) {
            val res = arr.getJSONObject(i)
            if (!res.optString("provides").contains("server")) continue
            val tok = res.optString("accessToken").ifEmpty { account }
            val cs = res.optJSONArray("connections") ?: JSONArray()
            // local first, then remote, relay last
            val ranked = (0 until cs.length()).map { cs.getJSONObject(it) }.sortedBy { rank(it) }.map { it.optString("uri") }.filter { it.isNotEmpty() }
            val best = probe(ranked, tok) ?: continue
            val s = ExtServer(UUID.randomUUID().toString(), "plex", res.optString("name", "Plex"), best, res.optString("clientIdentifier"), ranked)
            Backend.securePut("ext_${s.id}", tok)
            out.add(s)
        }
        return out
    }

    /** Tries all connections at once; the best-ranked one that answers /identity within 5 s wins. */
    suspend fun probe(uris: List<String>, token: String): String? = coroutineScope {
        uris.map { u -> async { runCatching { call("$u/identity", token, timeoutSec = 5) }.isSuccess } }.awaitAll()
            .indexOfFirst { it }.takeIf { it >= 0 }?.let { uris[it] }
    }

    fun item(j: JSONObject): JFItem {
        val type = when (j.optString("type")) { "movie" -> "Movie"; "episode" -> "Episode"; "show" -> "Series"; "season" -> "Season"; "clip" -> "Video"; else -> "Folder" }
        val thumb = j.optString("thumb").ifEmpty { j.optString("grandparentThumb") }.ifEmpty { null }
        var partKey: String? = null; var container = "mkv"; val subs = mutableListOf<JFSub>()
        j.optJSONArray("Media")?.optJSONObject(0)?.let { m ->
            m.optJSONArray("Part")?.optJSONObject(0)?.let { p ->
                partKey = p.optString("key").ifEmpty { null }
                container = p.optString("container").ifEmpty { m.optString("container").ifEmpty { "mkv" } }
                val st = p.optJSONArray("Stream")
                // sidecar subtitle files only (embedded ones are read by the player itself)
                for (i in 0 until (st?.length() ?: 0)) { val s = st!!.getJSONObject(i)
                    if (s.optInt("streamType") == 3 && s.has("key") && s.optString("codec").lowercase() in listOf("srt", "vtt"))
                        subs.add(JFSub(s.optInt("id", i), s.optString("languageCode", "und"), s.optString("key"))) }
            }
        }
        return JFItem(j.optString("ratingKey").ifEmpty { j.optString("key") }, j.optString("title"), type, j.optString("summary"),
            if (j.has("year")) j.optInt("year") else null, if (j.has("duration")) (j.optLong("duration") / 60_000L).toInt() else null,
            if (j.has("index")) j.optInt("index") else null, if (j.has("parentIndex")) j.optInt("parentIndex") else null,
            j.optInt("viewCount") > 0, thumb != null, container, "", subs, thumb, partKey)
    }
}

/** GET on the Plex server; when the saved connection fails, the other connections are probed once and the winner remembered. */
suspend fun ExtServer.plex(path: String): JSONObject {
    val body = try { PX.call(base + path, token) } catch (e: PX.AuthError) { throw e } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) {
        val alt = PX.probe(alts.ifEmpty { listOf(url) }, token)
        if (alt == null || alt == base) throw e
        PX.live[id] = alt
        PX.call(alt + path, token)
    }
    return JSONObject(body).optJSONObject("MediaContainer") ?: JSONObject()
}

suspend fun ExtServer.plexItems(path: String): List<JFItem> {
    val a = plex(path).optJSONArray("Metadata") ?: return emptyList()
    return (0 until a.length()).map { PX.item(a.getJSONObject(it)) }
}

suspend fun ExtServer.plexViews(): List<JFItem> {
    val a = plex("/library/sections").optJSONArray("Directory") ?: return emptyList()
    return (0 until a.length()).map { a.getJSONObject(it) }.filter { it.optString("type") in listOf("movie", "show") }.map { d ->
        JFItem("section:" + d.optString("key"), d.optString("title"), "Folder", "", null, null, null, null, false, false, "", "", emptyList())
    }
}

suspend fun ExtServer.plexChildren(it: JFItem): List<JFItem> = when {
    it.id.startsWith("section:") -> plexItems("/library/sections/${it.id.removePrefix("section:")}/all?sort=titleSort")
    it.type == "Series" -> plexItems("/library/metadata/${it.id}/allLeaves")
    else -> plexItems("/library/metadata/${it.id}/children")
}

fun ExtServer.plexImage(thumb: String) = "$base/photo/:/transcode?width=240&height=360&minSize=1&upscale=1&url=${Uri.encode(thumb)}&X-Plex-Token=$token"

/** Lists carry no subtitle streams: the item is read again (one request) to get its sidecar subtitles. */
suspend fun ExtServer.plexRequest(it: JFItem, title: String): PlayRequest? {
    val full = runCatching { plex("/library/metadata/${it.id}").optJSONArray("Metadata")?.optJSONObject(0)?.let { m -> PX.item(m) } }.getOrNull() ?: it
    val key = full.partKey ?: it.partKey ?: return null
    val mid = "ext:plex:$id:${it.id}"
    val poster = full.thumb?.let { t -> plexImage(t) }
    val subs = full.subs.map { s -> SubItem("${it.id}-${s.index}", "$base${s.key}?X-Plex-Token=$token", s.lang, name, stream = false) }
    return PlayRequest(Meta(mid, "movie", title, poster, poster), mid, title, "$base$key?X-Plex-Token=$token", 0.0, extraSubs = subs, offline = true)
}

/** plex.tv sign-in: opens the Plex page in the browser, waits for approval, returns the servers found. */
suspend fun plexLogin(): List<ExtServer> {
    val pin = PX.newPin()
    runCatching { Net.ctx.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(PX.authUrl(pin))).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    val token = PX.waitToken(pin)
    return PX.servers(token)
}
