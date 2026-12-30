package app.orbo.android

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.view.View
import android.widget.RemoteViews
import androidx.compose.runtime.*
import androidx.core.app.NotificationCompat
import androidx.core.graphics.drawable.toBitmap
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject

// APP_SPEC 17 (Android side): deep links for widgets / app shortcuts, Home-screen widgets, download notification
// (the Android form of the iOS Live Activity) and smart downloads.

// ---------------- deep links: orbo://open/search|continue|downloads, orbo://title/<type>/<id>, orbo://resume/<videoID>
object AppLinks {
    var pending by mutableStateOf<Uri?>(null)
    var openDownloads by mutableStateOf(false)
    fun accept(u: Uri): Boolean {
        if (u.scheme != "orbo" || u.host !in setOf("open", "title", "resume")) return false
        pending = u; return true
    }
    fun intent(ctx: Context, link: String): Intent = Intent(Intent.ACTION_VIEW, Uri.parse(link), ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
}

/** Runs a pending deep link once a profile is open (MainShell calls this). */
@Composable
fun HandleAppLinks(setTab: (Int) -> Unit) {
    val u = AppLinks.pending
    LaunchedEffect(u, App.currentID) {
        val link = u ?: return@LaunchedEffect
        val p = App.current ?: return@LaunchedEffect
        AppLinks.pending = null
        val parts = link.pathSegments
        fun resume(vid: String) {
            val h = p.history.firstOrNull { it.videoID == vid }
            if (h == null) { Nav.open(WidgetFeed.meta(if (vid.contains(":")) "series" else "movie", vid.substringBefore(":"))); return }
            App.scope.launch { launchContinue(h, Meta(h.imdb, h.type, h.name, h.poster), detailFirst = true) }
        }
        when (link.host) {
            "open" -> when (parts.firstOrNull()) {
                "search" -> setTab(2)
                "downloads" -> { setTab(0); AppLinks.openDownloads = true }
                "continue" -> { setTab(0); WidgetFeed.continueItems().firstOrNull()?.optString("videoID")?.takeIf { it.isNotEmpty() }?.let { resume(it) } }
                else -> setTab(0)
            }
            "title" -> if (parts.size >= 2) { setTab(0); Nav.open(WidgetFeed.meta(parts[0], parts[1])) }
            "resume" -> parts.firstOrNull()?.let { setTab(0); resume(it) }
        }
    }
}

// ---------------- widget data (same content as iOS SharedStore.Payload)
object WidgetFeed {
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-widget", 0)
    private var job: Job? = null

    fun continueItems(): List<JSONObject> {
        val p = App.current ?: return emptyList()
        val seen = mutableSetOf<String>(); val hid = App.hiddenIds()
        return p.history.filter { !it.completed && it.position > 30 && it.progress < 0.95 && it.imdb !in hid && seen.add(it.imdb) }.take(8).map { h ->
            val c = h.videoID.split(":")
            val mins = ((h.duration - h.position) / 60).toInt()
            val left = if (mins > 0) tr("còn $mins phút", "$mins min left") else null
            val label = if (h.type == "series" && c.size >= 3) listOfNotNull("S${c[1]} E${c[2]}", left).joinToString(" · ") else left
            JSONObject().put("id", h.imdb).put("type", h.type).put("name", h.name).put("poster", h.poster).put("videoID", h.videoID).put("progress", h.progress).put("label", label)
        }
    }

    /** Profile switch, language switch, app to the background. */
    fun update() {
        val signed = App.current != null
        val e = prefs.edit().putBoolean("signedIn", signed)
            .putString("continueTitle", t("history")).putString("topMoviesTitle", t("top10MoviesToday")).putString("topSeriesTitle", t("top10SeriesToday"))
            .putString("continue", JSONArray(if (signed) continueItems() else emptyList<JSONObject>()).toString())
        if (!signed) e.remove("topMovies").remove("topSeries")
        e.apply()
        refresh()
    }

    /** The two shared Top 10 rows report what they finally show. */
    fun top(series: Boolean, metas: List<Meta>) {
        val a = JSONArray(metas.take(10).map { JSONObject().put("id", it.id).put("type", it.type).put("name", it.name).put("poster", it.poster) }).toString()
        val k = if (series) "topSeries" else "topMovies"
        if (prefs.getString(k, null) == a) return
        prefs.edit().putString(k, a).apply(); refresh()
    }

    fun list(ctx: Context, k: String): List<JSONObject> = runCatching { JSONArray(ctx.getSharedPreferences("orbo-widget", 0).getString(k, "[]")).let { a -> (0 until a.length()).map { a.getJSONObject(it) } } }.getOrDefault(emptyList())
    fun title(ctx: Context, k: String, def: String) = ctx.getSharedPreferences("orbo-widget", 0).getString(k, def) ?: def

    fun meta(type: String, id: String): Meta {
        val o = (list(Net.ctx, "continue") + list(Net.ctx, "topMovies") + list(Net.ctx, "topSeries")).firstOrNull { it.optString("id") == id }
        return Meta(id, type, o?.optString("name") ?: "", o?.optString("poster")?.takeIf { it.isNotEmpty() && it != "null" })
    }

    /** Several changes in a row: one redraw. */
    private fun refresh() {
        job?.cancel()
        job = App.scope.launch { delay(1500); OrboWidgets.updateAll(Net.ctx) }
    }
}

// ---------------- Home-screen widgets (RemoteViews)
object OrboWidgets {
    private val contSlots = listOf(R.id.w_slot0, R.id.w_slot1, R.id.w_slot2, R.id.w_slot3)
    private val contImgs = listOf(R.id.w_img0, R.id.w_img1, R.id.w_img2, R.id.w_img3)
    private val contBars = listOf(R.id.w_bar0, R.id.w_bar1, R.id.w_bar2, R.id.w_bar3)
    private val topSlots = listOf(R.id.t_slot0, R.id.t_slot1, R.id.t_slot2, R.id.t_slot3, R.id.t_slot4)
    private val topImgs = listOf(R.id.t_img0, R.id.t_img1, R.id.t_img2, R.id.t_img3, R.id.t_img4)

    fun updateAll(ctx: Context) {
        val m: AppWidgetManager = AppWidgetManager.getInstance(ctx) ?: return   // null on systems without widgets (headsets, some TVs and cars)
        val c = m.getAppWidgetIds(ComponentName(ctx, ContinueWidget::class.java))
        val t = m.getAppWidgetIds(ComponentName(ctx, Top10Widget::class.java))
        if (c.isEmpty() && t.isEmpty()) return
        CoroutineScope(Dispatchers.IO).launch { if (c.isNotEmpty()) drawContinue(ctx, m, c); if (t.isNotEmpty()) drawTop(ctx, m, t) }
    }

    private suspend fun bitmap(ctx: Context, url: String?): Bitmap? {
        if (url.isNullOrEmpty() || url == "null") return null
        val small = url.replace("/t/p/w342", "/t/p/w185").replace("/t/p/w500", "/t/p/w185")
        val r = ctx.imageLoader.execute(ImageRequest.Builder(ctx).data(small).size(200, 300).allowHardware(false).build())
        return (r as? SuccessResult)?.drawable?.toBitmap(200, 300)
    }

    private fun pi(ctx: Context, code: Int, link: String) =
        PendingIntent.getActivity(ctx, code, AppLinks.intent(ctx, link), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    suspend fun drawContinue(ctx: Context, m: AppWidgetManager, ids: IntArray) {
        val items = WidgetFeed.list(ctx, "continue").take(4)
        val v = RemoteViews(ctx.packageName, R.layout.widget_continue)
        v.setTextViewText(R.id.w_title, WidgetFeed.title(ctx, "continueTitle", "Continue watching"))
        val signed = ctx.getSharedPreferences("orbo-widget", 0).getBoolean("signedIn", false)
        v.setViewVisibility(R.id.w_empty, if (items.isEmpty()) View.VISIBLE else View.GONE)
        v.setTextViewText(R.id.w_empty, if (signed) tr("Chưa có gì để xem tiếp", "Nothing to continue yet") else tr("Mở Orbo để cập nhật", "Open Orbo to update"))
        v.setOnClickPendingIntent(R.id.w_root, pi(ctx, 900, "orbo://open/home"))
        for (i in 0 until 4) {
            val it = items.getOrNull(i)
            v.setViewVisibility(contSlots[i], if (it == null) View.INVISIBLE else View.VISIBLE)
            if (it == null) continue
            bitmap(ctx, it.optString("poster"))?.let { b -> v.setImageViewBitmap(contImgs[i], b) } ?: v.setImageViewResource(contImgs[i], R.drawable.widget_poster_bg)
            v.setProgressBar(contBars[i], 100, (it.optDouble("progress", 0.0) * 100).toInt(), false)
            val vid = it.optString("videoID")
            v.setOnClickPendingIntent(contSlots[i], pi(ctx, 910 + i, if (vid.isNotEmpty()) "orbo://resume/" + Uri.encode(vid) else "orbo://title/${it.optString("type")}/${it.optString("id")}"))
        }
        m.updateAppWidget(ids, v)
    }

    suspend fun drawTop(ctx: Context, m: AppWidgetManager, ids: IntArray) {
        val movies = WidgetFeed.list(ctx, "topMovies"); val series = WidgetFeed.list(ctx, "topSeries")
        val useMovies = movies.isNotEmpty()
        val items = (if (useMovies) movies else series).take(5)
        val v = RemoteViews(ctx.packageName, R.layout.widget_top10)
        v.setTextViewText(R.id.t_title, if (useMovies) WidgetFeed.title(ctx, "topMoviesTitle", "Top 10") else WidgetFeed.title(ctx, "topSeriesTitle", "Top 10"))
        v.setViewVisibility(R.id.t_empty, if (items.isEmpty()) View.VISIBLE else View.GONE)
        v.setTextViewText(R.id.t_empty, tr("Mở Orbo để cập nhật", "Open Orbo to update"))
        v.setOnClickPendingIntent(R.id.t_root, pi(ctx, 950, "orbo://open/home"))
        for (i in 0 until 5) {
            val it = items.getOrNull(i)
            v.setViewVisibility(topSlots[i], if (it == null) View.INVISIBLE else View.VISIBLE)
            if (it == null) continue
            bitmap(ctx, it.optString("poster"))?.let { b -> v.setImageViewBitmap(topImgs[i], b) } ?: v.setImageViewResource(topImgs[i], R.drawable.widget_poster_bg)
            v.setOnClickPendingIntent(topSlots[i], pi(ctx, 960 + i, "orbo://title/${it.optString("type")}/${it.optString("id")}"))
        }
        m.updateAppWidget(ids, v)
    }
}

class ContinueWidget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, m: AppWidgetManager, ids: IntArray) {
        val r = goAsync()
        CoroutineScope(Dispatchers.IO).launch { try { OrboWidgets.drawContinue(ctx, m, ids) } finally { r.finish() } }
    }
}

class Top10Widget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, m: AppWidgetManager, ids: IntArray) {
        val r = goAsync()
        CoroutineScope(Dispatchers.IO).launch { try { OrboWidgets.drawTop(ctx, m, ids) } finally { r.finish() } }
    }
}

// ---------------- download notification (foreground service keeps downloads alive in the background)
object DownloadNotif {
    private const val CH = "downloads"
    const val ID = 4201
    private const val DONE_ID = 4202
    private var lastAt = 0L
    private var running = false
    private var sawActive = false

    private fun channel(ctx: Context) {
        if (Build.VERSION.SDK_INT >= 26) ctx.getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CH, tr("Tải xuống", "Downloads"), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
    }

    fun build(ctx: Context): android.app.Notification {
        channel(ctx)
        val active = Downloads.items.filter { !it.done && !it.failed }
        val front = active.firstOrNull()
        val pct = ((front?.progress ?: 0f) * 100).toInt()
        val text = if (active.size > 1) tr("Đang tải ${active.size} mục", "Downloading ${active.size} items") else tr("Đang tải", "Downloading")
        return NotificationCompat.Builder(ctx, CH).setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(front?.title ?: "Orbo").setContentText("$text · $pct%").setProgress(100, pct, front == null)
            .setOngoing(true).setOnlyAlertOnce(true).setSilent(true).setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setContentIntent(PendingIntent.getActivity(ctx, 4201, AppLinks.intent(ctx, "orbo://open/downloads"), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            .build()
    }

    /** Called on every download state change (progress at most once a second). */
    fun refresh(force: Boolean = false) {
        val ctx = Net.ctx
        val active = Downloads.items.any { !it.done && !it.failed }
        val now = System.currentTimeMillis()
        if (active) {
            sawActive = true
            if (!running) { running = true; runCatching { androidx.core.content.ContextCompat.startForegroundService(ctx, Intent(ctx, DownloadService::class.java)) } }
            else if (force || now - lastAt > 1000) { lastAt = now; runCatching { androidx.core.app.NotificationManagerCompat.from(ctx).notify(ID, build(ctx)) } }
        } else if (running) {
            running = false
            ctx.stopService(Intent(ctx, DownloadService::class.java))
            if (sawActive && Downloads.items.any { it.done }) runCatching {
                channel(ctx)
                androidx.core.app.NotificationManagerCompat.from(ctx).notify(DONE_ID, NotificationCompat.Builder(ctx, CH).setSmallIcon(android.R.drawable.stat_sys_download_done)
                    .setContentTitle(tr("Đã tải xong", "Download complete")).setContentText(Downloads.items.firstOrNull { it.done }?.title ?: "").setAutoCancel(true)
                    .setContentIntent(PendingIntent.getActivity(ctx, 4202, AppLinks.intent(ctx, "orbo://open/downloads"), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)).build())
            }
            sawActive = false
        }
    }
}

class DownloadService : Service() {
    override fun onBind(i: Intent?): IBinder? = null
    override fun onStartCommand(i: Intent?, flags: Int, startId: Int): Int {
        val n = DownloadNotif.build(this)
        if (Build.VERSION.SDK_INT >= 29) startForeground(DownloadNotif.ID, n, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) else startForeground(DownloadNotif.ID, n)
        if (Downloads.items.none { !it.done && !it.failed }) stopSelf()
        return START_NOT_STICKY
    }
}

// ---------------- smart downloads (APP_SPEC 17.4)
object SmartDownloads {
    const val KEY = "smartDownloads"
    val enabled get() = App.prefs.getBoolean(KEY, false)
    private val handled = mutableSetOf<String>()
    private val toDelete = mutableSetOf<String>()
    private val queue = ArrayDeque<Pair<Meta, Video>>()
    private var running = false
    private var watching = false

    private fun onWifi(): Boolean {
        val cm = Net.ctx.getSystemService(ConnectivityManager::class.java) ?: return false
        val c = cm.getNetworkCapabilities(cm.activeNetwork ?: return false) ?: return false
        return (c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) && c.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    private fun watchNetwork() {
        if (watching) return; watching = true
        val cm = Net.ctx.getSystemService(ConnectivityManager::class.java) ?: return
        cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) { if (c.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)) App.scope.launch { drain() } }
        })
    }

    /** App.record calls this once an episode counts as watched. */
    fun watched(meta: Meta, videoID: String) {
        if (!enabled || meta.type != "series" || !handled.add(videoID)) return
        Downloads.load()
        val ids = setOf(meta.id, meta.imdbID)
        if (Downloads.items.none { it.meta.id in ids || it.meta.imdbID in ids }) return   // only series downloaded on this device
        if (Downloads.items.any { it.videoID == videoID && it.done }) toDelete.add(videoID)
        watchNetwork()
        App.scope.launch {
            var m = meta
            if (m.videos.isNullOrEmpty()) withContext(Dispatchers.IO) { AddonClient.meta(App.addons, "series", meta.imdbID) }?.let { m = m.merged(it) }
            val eps = (m.videos ?: emptyList()).filter { it.season > 0 }.sortedWith(compareBy({ it.season }, { it.episode }))
            val i = eps.indexOfFirst { it.id == videoID }; if (i < 0 || i + 1 >= eps.size) return@launch
            val next = eps[i + 1]
            val today = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date())
            val rel = next.released?.take(10); if (rel != null && rel.length == 10 && rel > today) return@launch
            if (Downloads.items.any { it.videoID == next.id } || queue.any { it.second.id == next.id }) return@launch
            queue.addLast(m to next); drain()
        }
    }

    /** Player closed: delete what was watched. */
    fun playerClosed() { for (v in toDelete) Downloads.removeWatched(v); toDelete.clear() }

    private suspend fun drain() {
        if (running || queue.isEmpty() || !onWifi()) return
        running = true
        try {
            while (queue.isNotEmpty() && onWifi()) {
                val (m, v) = queue.removeFirst()
                val p = App.current ?: break; val prefs = p.stream
                val list = App.addons.filter { prefs.allowedAddons.isEmpty() || it.id in prefs.allowedAddons }
                val all = withContext(Dispatchers.IO) { collectStreams(list, "series", v.id, maxOf(prefs.timeout, 6.0)) }
                val s = StreamPicker.order(all, prefs, App.seriesPick(m)).firstOrNull { it.url != null } ?: continue
                Downloads.begin(m, v.id, "${m.name} S${v.season}E${v.episode}", s, quiet = true)
            }
        } finally { running = false }
    }
}

// ---------------- long-press on the app icon: Search, Continue watching, Downloads (titles in the profile language)
object AppShortcuts {
    fun install() {
        if (Flavor.tv) return
        val ctx = Net.ctx
        if (App.current == null) { runCatching { androidx.core.content.pm.ShortcutManagerCompat.removeAllDynamicShortcuts(ctx) }; return }
        fun sc(id: String, label: String, icon: Int, link: String) = androidx.core.content.pm.ShortcutInfoCompat.Builder(ctx, id).setShortLabel(label)
            .setIcon(androidx.core.graphics.drawable.IconCompat.createWithResource(ctx, icon)).setIntent(AppLinks.intent(ctx, link)).build()
        runCatching {
            androidx.core.content.pm.ShortcutManagerCompat.setDynamicShortcuts(ctx, listOf(
                sc("search", t("search"), R.drawable.ic_sc_search, "orbo://open/search"),
                sc("continue", t("history"), R.drawable.ic_sc_play, "orbo://open/continue"),
                sc("downloads", t("downloads"), R.drawable.ic_sc_download, "orbo://open/downloads"),
            ))
        }
    }
}
