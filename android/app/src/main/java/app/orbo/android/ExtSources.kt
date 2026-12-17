package app.orbo.android

import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

// Sources outside Stremio addons: Jellyfin / Emby / Plex servers (Plex: Plex.kt) and local files (mirrors iOS MediaSources.swift).

/** kind: "jellyfin" | "emby" | "plex". Plex: userID = server machine id, alts = every connection of the server, best first. */
data class ExtServer(val id: String, val kind: String, val name: String, val url: String, val userID: String, val alts: List<String> = emptyList()) {
    val token get() = Backend.secureGet("ext_$id") ?: ""
    val base get() = if (kind == "plex") PX.live[id] ?: url else url + if (kind == "emby") "/emby" else ""
    val kindName get() = when (kind) { "emby" -> "Emby"; "plex" -> "Plex"; else -> "Jellyfin" }
    fun json() = JSONObject().put("id", id).put("kind", kind).put("name", name).put("url", url).put("userID", userID).put("alts", JSONArray(alts))
}
data class ExtFolder(val id: String, val name: String, val uri: String)

object ExtStore {
    fun servers(): List<ExtServer> = runCatching {
        val a = JSONArray(App.prefs.getString("extServers", "[]")); (0 until a.length()).map { a.getJSONObject(it) }
            .map { ExtServer(it.getString("id"), it.getString("kind"), it.getString("name"), it.getString("url"), it.getString("userID"),
                it.optJSONArray("alts")?.let { a -> (0 until a.length()).map { i -> a.getString(i) } } ?: emptyList()) }
    }.getOrDefault(emptyList())
    fun folders(): List<ExtFolder> = runCatching {
        val a = JSONArray(App.prefs.getString("extFolders", "[]")); (0 until a.length()).map { a.getJSONObject(it) }
            .map { ExtFolder(it.getString("id"), it.getString("name"), it.getString("uri")) }
    }.getOrDefault(emptyList())
    private fun saveS(l: List<ExtServer>) { App.prefs.edit().putString("extServers", JSONArray(l.map { it.json() }).toString()).apply() }
    private fun saveF(l: List<ExtFolder>) { App.prefs.edit().putString("extFolders", JSONArray(l.map { JSONObject().put("id", it.id).put("name", it.name).put("uri", it.uri) }).toString()).apply() }
    fun add(s: ExtServer) = saveS(servers() + s)
    /** Plex sign-in returns every server of the account: a server already saved is replaced (new token / connections). */
    fun addPlex(list: List<ExtServer>) {
        var cur = servers()
        for (s in list) {
            cur.filter { it.kind == "plex" && s.userID.isNotEmpty() && it.userID == s.userID }.forEach { Backend.securePut("ext_${it.id}", null) }
            cur = cur.filter { !(it.kind == "plex" && s.userID.isNotEmpty() && it.userID == s.userID) } + s
        }
        saveS(cur)
    }
    fun remove(s: ExtServer) { Backend.securePut("ext_${s.id}", null); saveS(servers().filter { it.id != s.id }) }
    fun add(f: ExtFolder) = saveF(folders() + f)
    fun remove(f: ExtFolder) = saveF(folders().filter { it.id != f.id })
}

data class JFSub(val index: Int, val lang: String, val key: String? = null)   // key: Plex sidecar path
data class JFItem(val id: String, val name: String, val type: String, val overview: String, val year: Int?, val minutes: Int?, val index: Int?, val parentIndex: Int?,
                  val played: Boolean, val hasImage: Boolean, val container: String, val mediaSourceID: String, val subs: List<JFSub>,
                  val thumb: String? = null, val partKey: String? = null) {   // thumb / partKey: Plex image / file paths
    val playable get() = type in listOf("Movie", "Episode", "Video", "MusicVideo")
    companion object {
        fun parse(j: JSONObject): JFItem {
            val id = j.optString("Id")
            var container = "mkv"; var msid = id; val subs = mutableListOf<JFSub>()
            j.optJSONArray("MediaSources")?.optJSONObject(0)?.let { ms ->
                ms.optString("Container").split(",").firstOrNull()?.takeIf { it.isNotEmpty() }?.let { container = it }
                msid = ms.optString("Id", id)
                val st = ms.optJSONArray("MediaStreams")
                for (i in 0 until (st?.length() ?: 0)) { val s = st!!.getJSONObject(i)
                    if (s.optString("Type") == "Subtitle" && s.optBoolean("IsExternal")) subs.add(JFSub(s.optInt("Index"), s.optString("Language", "und"))) }
            }
            return JFItem(id, j.optString("Name"), j.optString("Type"), j.optString("Overview"), if (j.has("ProductionYear")) j.optInt("ProductionYear") else null,
                if (j.has("RunTimeTicks")) (j.optLong("RunTimeTicks") / 600_000_000L).toInt() else null,
                if (j.has("IndexNumber")) j.optInt("IndexNumber") else null, if (j.has("ParentIndexNumber")) j.optInt("ParentIndexNumber") else null,
                j.optJSONObject("UserData")?.optBoolean("Played") ?: false, j.optJSONObject("ImageTags")?.has("Primary") == true, container, msid, subs)
        }
    }
}

object JF {
    val deviceID: String get() = App.prefs.getString("extDeviceID", null) ?: UUID.randomUUID().toString().also { App.prefs.edit().putString("extDeviceID", it).apply() }
    fun normalize(raw: String): String {
        var s = raw.trim(); while (s.endsWith("/")) s = s.dropLast(1)
        if (!s.contains("://")) {
            val host = s.split("/").firstOrNull() ?: s
            val local = Regex("^[0-9.]+(:[0-9]+)?$").matches(host) || host.endsWith(".local") || host.contains(":")
            s = (if (local) "http://" else "https://") + s
        }
        return s
    }
    private fun header(token: String?) = "MediaBrowser Client=\"Orbo\", Device=\"Android\", DeviceId=\"$deviceID\", Version=\"1.0\"" + (if (!token.isNullOrEmpty()) ", Token=\"$token\"" else "")

    suspend fun call(base: String, path: String, token: String?, query: Map<String, String> = emptyMap(), body: JSONObject? = null): String = withContext(Dispatchers.IO) {
        val ub = (base + path).toHttpUrlOrNull()?.newBuilder() ?: throw java.io.IOException("bad url")
        query.forEach { (k, v) -> ub.addQueryParameter(k, v) }
        val rb = Request.Builder().url(ub.build()).header(if (base.endsWith("/emby")) "X-Emby-Authorization" else "Authorization", header(token)).header("Accept", "application/json")
        if (body != null) rb.post(body.toString().toRequestBody("application/json".toMediaType()))
        Net.client.newBuilder().callTimeout(20, java.util.concurrent.TimeUnit.SECONDS).build().newCall(rb.build()).execute().use { r ->
            if (r.code >= 400) throw java.io.IOException("http ${r.code}"); r.body?.string() ?: "" }
    }

    suspend fun login(kind: String, url: String, user: String, pass: String): ExtServer {
        val root = normalize(url); val base = root + if (kind == "emby") "/emby" else ""
        val j = JSONObject(call(base, "/Users/AuthenticateByName", null, body = JSONObject().put("Username", user).put("Pw", pass)))
        val tok = j.getString("AccessToken"); val uid = j.getJSONObject("User").getString("Id")
        var name = root.removePrefix("https://").removePrefix("http://")
        runCatching { JSONObject(call(base, "/System/Info/Public", null)).optString("ServerName") }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { name = it }
        val s = ExtServer(UUID.randomUUID().toString(), kind, name, root, uid)
        Backend.securePut("ext_${s.id}", tok)
        return s
    }
}



suspend fun ExtServer.items(path: String, q: Map<String, String> = emptyMap()): List<JFItem> {
    val a = JSONObject(JF.call(base, path, token, q)).optJSONArray("Items") ?: return emptyList()
    return (0 until a.length()).map { JFItem.parse(a.getJSONObject(it)) }
}
suspend fun ExtServer.views() = items("/Users/$userID/Views")
suspend fun ExtServer.children(parent: String) = items("/Users/$userID/Items", mapOf("ParentId" to parent, "SortBy" to "SortName", "SortOrder" to "Ascending", "Limit" to "1000", "Fields" to "Overview,MediaSources,ProductionYear,RunTimeTicks"))
suspend fun ExtServer.episodes(series: String) = items("/Shows/$series/Episodes", mapOf("UserId" to userID, "Fields" to "Overview,MediaSources,RunTimeTicks"))
fun ExtServer.image(id: String) = "$base/Items/$id/Images/Primary?maxHeight=360"
fun ExtServer.image(it: JFItem): String? = if (kind == "plex") it.thumb?.let { t -> plexImage(t) } else image(it.id)

// One entry point per action for every server kind (Jellyfin / Emby / Plex).
suspend fun ExtServer.list(parent: JFItem?): List<JFItem> = when {
    kind == "plex" -> if (parent == null) plexViews() else plexChildren(parent)
    parent == null -> views()
    parent.type == "Series" -> episodes(parent.id)
    else -> children(parent.id)
}
suspend fun ExtServer.play(it: JFItem, title: String): PlayRequest? = if (kind == "plex") plexRequest(it, title) else request(it, title)

fun ExtServer.request(it: JFItem, title: String): PlayRequest {
    val url = "$base/Videos/${it.id}/stream.${it.container.lowercase()}?static=true&MediaSourceId=${it.mediaSourceID}&api_key=$token&DeviceId=${JF.deviceID}"
    val mid = "ext:jf:$id:${it.id}"
    val poster = image(it.id)
    val subs = it.subs.map { s -> SubItem("${it.id}-${s.index}", "$base/Videos/${it.id}/${it.mediaSourceID}/Subtitles/${s.index}/0/Stream.srt?api_key=$token", s.lang, name, stream = false) }
    return PlayRequest(Meta(mid, "movie", title, poster, poster), mid, title, url, 0.0, extraSubs = subs, offline = true)
}

object LocalMedia {
    val exts = setOf("mkv", "mp4", "m4v", "mov", "avi", "wmv", "flv", "webm", "ts", "m2ts", "ogm", "mpg", "mpeg", "m3u8", "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus")
    fun isVideo(name: String) = name.substringAfterLast('.', "").lowercase() in exts
    fun hash(s: String): Long { var h = 5381L; for (b in s.toByteArray()) h = h * 33 + (b.toLong() and 0xFF); return h and 0x7FFFFFFFFFFFL }
    fun request(uri: String, name: String, subs: List<Pair<String, String>> = emptyList()): PlayRequest {
        val title = name.substringBeforeLast('.')
        val mid = "ext:file:" + hash(uri)
        return PlayRequest(Meta(mid, "movie", title), mid, title, uri, 0.0,
            extraSubs = subs.map { (n, u) -> SubItem(n, u, "und", "Files", stream = true) }, offline = true)
    }
}

private data class DocEntry(val id: String, val name: String, val dir: Boolean, val uri: Uri)

private fun listDir(tree: Uri, docId: String): List<DocEntry> {
    val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
    val out = mutableListOf<DocEntry>()
    runCatching {
        Net.ctx.contentResolver.query(children, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE), null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0); val n = c.getString(1) ?: continue; val dir = c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR
                out.add(DocEntry(id, n, dir, DocumentsContract.buildDocumentUriUsingTree(tree, id)))
            }
        }
    }
    return out.filter { it.dir || LocalMedia.isVideo(it.name) || it.name.substringAfterLast('.', "").lowercase() in listOf("srt", "vtt") }
        .sortedWith(compareBy({ !it.dir }, { it.name.lowercase() }))
}

private sealed class Node {
    data class Server(val s: ExtServer, val item: JFItem?) : Node()
    data class Folder(val tree: Uri, val docId: String, val title: String) : Node()
}

@Composable
fun SourcesPage(back: () -> Unit) {
    App.rev
    val scope = rememberCoroutineScope()
    val stack = remember { mutableStateListOf<Node>() }
    var servers by remember { mutableStateOf(ExtStore.servers()) }
    var folders by remember { mutableStateOf(ExtStore.folders()) }
    var addKind by remember { mutableStateOf<String?>(null) }
    var err by remember { mutableStateOf<String?>(null) }
    var plexJob by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    androidx.activity.compose.BackHandler(stack.isNotEmpty()) { stack.removeAt(stack.lastIndex) }
    val ctx = Net.ctx

    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { u ->
        if (u != null) {
            val name = ctx.contentResolver.query(u, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "video"
            if (!LocalMedia.isVideo(name)) { err = tr("Định dạng này chưa hỗ trợ (chỉ video và nhạc).", "Unsupported file type (video and audio only)."); return@rememberLauncherForActivityResult }
            err = null
            runCatching { ctx.contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            startPlay(LocalMedia.request(u.toString(), name))
        }
    }
    val pickTree = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { u ->
        if (u != null) {
            runCatching { ctx.contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            val name = DocumentsContract.getTreeDocumentId(u).substringAfterLast(':').substringAfterLast('/').ifEmpty { "Folder" }
            ExtStore.add(ExtFolder(UUID.randomUUID().toString(), name, u.toString())); folders = ExtStore.folders(); err = null
        }
    }

    val node = stack.lastOrNull()
    val title = when (node) { is Node.Server -> node.item?.name ?: node.s.name; is Node.Folder -> node.title; null -> tr("Nguồn ngoài", "External sources") }
    Page(title, { if (stack.isNotEmpty()) stack.removeAt(stack.lastIndex) else back() }) {
        when (node) {
            null -> {
                Sect("Jellyfin / Emby / Plex", tr("Phát trực tiếp từ máy chủ của bạn (file gốc, không chuyển mã).", "Plays straight from your own server (original file, no transcoding).")) {
                    servers.forEach { s -> row { Row2(s.name, s.kindName + " · " + s.url, {
                        Icon(Icons.Filled.Delete, null, tint = Color.White.copy(alpha = 0.55f), modifier = Modifier.size(20.dp).tap { ExtStore.remove(s); servers = ExtStore.servers() })
                        Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp)) }) { stack.add(Node.Server(s, null)) } } }
                    row { Row2(tr("Thêm máy chủ Jellyfin", "Add Jellyfin server"), trailing = { Icon(Icons.Filled.Add, null, tint = Theme.light) }) { addKind = "jellyfin" } }
                    row { Row2(tr("Thêm máy chủ Emby", "Add Emby server"), trailing = { Icon(Icons.Filled.Add, null, tint = Theme.light) }) { addKind = "emby" } }
                    val pj = plexJob
                    if (pj != null) row { Row2(tr("Đăng nhập trên trang Plex vừa mở…", "Sign in on the Plex page that opened…"), trailing = {
                        CircularProgressIndicator(color = Theme.light, strokeWidth = 2.dp, modifier = Modifier.size(18.dp))
                        Icon(Icons.Filled.Close, null, tint = Color.White.copy(alpha = 0.55f), modifier = Modifier.size(20.dp).tap { pj.cancel(); plexJob = null }) }) }
                    else row { Row2(tr("Thêm máy chủ Plex", "Add Plex server"), trailing = { Icon(Icons.Filled.Add, null, tint = Theme.light) }) {
                        err = null
                        plexJob = scope.launch {
                            try {
                                val list = plexLogin()
                                if (list.isEmpty()) err = tr("Không thấy máy chủ Plex nào truy cập được từ máy này.", "No Plex server is reachable from this device.")
                                else { ExtStore.addPlex(list); servers = ExtStore.servers() }
                            } catch (e: kotlinx.coroutines.CancellationException) { throw e
                            } catch (e: Exception) { err = tr("Không kết nối được Plex. Thử lại.", "Could not connect to Plex. Try again.") }
                            finally { plexJob = null }
                        }
                    } }
                }
                Sect(tr("File trên máy", "Local files"), tr("Chọn file hoặc thư mục từ bộ nhớ máy, thẻ nhớ hoặc USB. Phụ đề .srt cùng tên trong thư mục sẽ tự được nhận.", "Pick files or folders from device storage, SD card or USB. A .srt with the same name in a folder is picked up automatically.")) {
                    row { Row2(tr("Mở file…", "Open a file…"), trailing = { Icon(Icons.Filled.InsertDriveFile, null, tint = Theme.light) }) { pickFile.launch(arrayOf("video/*", "audio/*", "application/octet-stream", "*/*")) } }
                    row { Row2(tr("Thêm thư mục…", "Add a folder…"), trailing = { Icon(Icons.Filled.CreateNewFolder, null, tint = Theme.light) }) { pickTree.launch(null) } }
                    folders.forEach { f -> row { Row2(f.name, trailing = {
                        Icon(Icons.Filled.Delete, null, tint = Color.White.copy(alpha = 0.55f), modifier = Modifier.size(20.dp).tap { ExtStore.remove(f); folders = ExtStore.folders() })
                        Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp)) }) {
                        val t = Uri.parse(f.uri); stack.add(Node.Folder(t, DocumentsContract.getTreeDocumentId(t), f.name)) } } }
                }
                err?.let { Text(it, color = Color(0xFFFF453A), fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp)) }
            }
            is Node.Server -> JFList(node, onOpen = { stack.add(Node.Server(node.s, it)) })
            is Node.Folder -> LocalList(node, onOpen = { stack.add(it) })
        }
    }
    addKind?.let { k -> AddServerDialog(k, { addKind = null }) { s -> ExtStore.add(s); servers = ExtStore.servers() } }
}

@Composable
private fun JFList(n: Node.Server, onOpen: (JFItem) -> Unit) {
    var items by remember(n) { mutableStateOf<List<JFItem>?>(null) }
    var err by remember(n) { mutableStateOf(false) }
    LaunchedEffect(n) {
        runCatching { items = n.s.list(n.item) }.onFailure { err = true }
    }
    val l = items
    if (l == null && !err) Box(Modifier.fillMaxWidth().padding(40.dp), Alignment.Center) { CircularProgressIndicator(color = Theme.light, modifier = Modifier.size(28.dp)) }
    if (err) Text(tr("Không tải được. Kiểm tra kết nối tới máy chủ.", "Could not load. Check the connection to the server."), color = Theme.text.copy(alpha = 0.6f))
    if (l != null && l.isEmpty()) Text(t("empty"), color = Theme.text.copy(alpha = 0.6f))
    if (l != null) {
        val isSeries = n.item?.type == "Series"
        fun ttl(it: JFItem) = if (it.type == "Episode" && it.index != null) "${n.item?.name ?: ""} S${it.parentIndex ?: 1}E${it.index} · ${it.name}" else it.name
        val groups = if (isSeries) l.groupBy { it.parentIndex ?: 0 }.toSortedMap().map { (s, v) -> (if (s == 0) tr("Đặc biệt", "Specials") else "${tr("Mùa", "Season")} $s") to v } else listOf<Pair<String?, List<JFItem>>>(null to l)
        val scope = rememberCoroutineScope()
        groups.forEach { (h, v) -> Sect(h) { v.forEach { it -> row { JFRow(n.s, it) { if (it.playable) scope.launch { n.s.play(it, ttl(it))?.let { r -> startPlay(r) } } else onOpen(it) } } } } }
    }
}

@Composable
private fun JFRow(s: ExtServer, it: JFItem, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().tap(onClick = onClick).padding(horizontal = 16.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val wide = it.type == "Episode"
        Box(Modifier.size(if (wide) 100.dp else 56.dp, if (wide) 56.dp else 84.dp).clip(RoundedCornerShape(6.dp)).background(Color.White.copy(alpha = 0.1f)), Alignment.Center) {
            val img = s.image(it)
            if (img != null && (it.hasImage || it.type == "CollectionFolder" || it.type == "UserView")) OImage(img, Modifier.fillMaxSize(), scale = ContentScale.Crop)
            else Icon(if (it.playable) Icons.Filled.Movie else Icons.Filled.Folder, null, tint = Color.White.copy(alpha = 0.5f))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(if (it.type == "Episode") "${it.index ?: 0}. ${it.name}" else it.name, color = Color.White, fontSize = 16.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold, maxLines = 2)
            val meta = listOfNotNull(it.year?.toString(), it.minutes?.takeIf { m -> m > 0 }?.let { m -> "$m min" }).joinToString(" · ")
            if (meta.isNotEmpty()) Text(meta, color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp)
            if (it.overview.isNotEmpty()) Text(it.overview, color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp, maxLines = 2)
        }
        if (it.played) Icon(Icons.Filled.CheckCircle, null, tint = Color(0xFF34C759), modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun LocalList(n: Node.Folder, onOpen: (Node) -> Unit) {
    var files by remember(n) { mutableStateOf<List<DocEntry>?>(null) }
    LaunchedEffect(n) { files = withContext(Dispatchers.IO) { listDir(n.tree, n.docId) } }
    val l = files
    if (l == null) { Box(Modifier.fillMaxWidth().padding(40.dp), Alignment.Center) { CircularProgressIndicator(color = Theme.light, modifier = Modifier.size(28.dp)) }; return }
    val media = l.filter { it.dir || LocalMedia.isVideo(it.name) }
    if (media.isEmpty()) Text(t("empty"), color = Theme.text.copy(alpha = 0.6f))
    Sect {
        media.forEach { e -> row { Row2(if (e.dir) e.name else e.name.substringBeforeLast('.'), trailing = {
            Icon(if (e.dir) Icons.Filled.Folder else Icons.Filled.Movie, null, tint = Color.White.copy(alpha = 0.4f), modifier = Modifier.size(20.dp)) }) {
            if (e.dir) onOpen(Node.Folder(n.tree, e.id, e.name))
            else {
                val base = e.name.substringBeforeLast('.').lowercase()
                val subs = l.filter { !it.dir && it.name.substringAfterLast('.', "").lowercase() in listOf("srt", "vtt") && it.name.lowercase().startsWith(base) }.map { it.name to it.uri.toString() }
                startPlay(LocalMedia.request(e.uri.toString(), e.name, subs))
            }
        } }
        }
    }
}

@Composable
private fun AddServerDialog(kind: String, dismiss: () -> Unit, onDone: (ExtServer) -> Unit) {
    val scope = rememberCoroutineScope()
    var url by remember { mutableStateOf("") }; var user by remember { mutableStateOf("") }; var pass by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }; var err by remember { mutableStateOf<String?>(null) }
    AlertDialog(onDismissRequest = { if (!busy) dismiss() }, containerColor = Color(0xFF1C1C1E),
        title = { Text(if (kind == "emby") "Emby" else "Jellyfin", color = Color.White) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(tr("Ví dụ: https://jellyfin.example.com hoặc 192.168.1.10:8096", "Example: https://jellyfin.example.com or 192.168.1.10:8096"), color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp)
            OutlinedTextField(url, { url = it }, label = { Text(tr("Địa chỉ máy chủ", "Server address")) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
            OutlinedTextField(user, { user = it }, label = { Text(tr("Tên đăng nhập", "Username")) }, singleLine = true)
            OutlinedTextField(pass, { pass = it }, label = { Text(tr("Mật khẩu (có thể để trống)", "Password (may be empty)")) }, singleLine = true, visualTransformation = PasswordVisualTransformation())
            if (kind == "jellyfin") Text(tr("Dùng máy chủ demo của Jellyfin", "Use the public Jellyfin demo server"), color = Theme.light, fontSize = 13.sp, modifier = Modifier.tap { url = "https://demo.jellyfin.org/stable"; user = "demo"; pass = "" })
            err?.let { Text(it, color = Color(0xFFFF453A), fontSize = 13.sp) }
        } },
        confirmButton = { TextButton({
            busy = true; err = null
            scope.launch { runCatching { JF.login(kind, url, user, pass) }.onSuccess { onDone(it); dismiss() }
                .onFailure { err = tr("Không đăng nhập được. Kiểm tra địa chỉ, tên đăng nhập và mật khẩu.", "Could not sign in. Check the address, username and password.") }
                busy = false }
        }, enabled = !busy && url.isNotEmpty() && user.isNotEmpty()) { Text(if (busy) "…" else tr("Đăng nhập", "Sign in"), color = Theme.light) } },
        dismissButton = { TextButton({ dismiss() }, enabled = !busy) { Text(t("cancel"), color = Color.White.copy(alpha = 0.6f)) } })
}
