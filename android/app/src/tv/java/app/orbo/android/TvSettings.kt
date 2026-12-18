package app.orbo.android

import androidx.compose.foundation.focusGroup
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*

/**
 * TV settings (APP_SPEC 16.5): only what makes sense with a remote. Everything else (home rows, catalogs, search sources,
 * subtitle styling, avatars, PIN, kid limits, notifications, downloads) is edited on the phone and arrives through the account sync.
 * Values typed badly with a remote (tracker logins, MDBList / debrid keys, add-on URLs) come in through a QR code from the phone.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun TvSettings() {
    var sec by remember { mutableIntStateOf(0) }
    val sections = listOf(tr("Tài khoản", "Account"), tr("Profile & ngôn ngữ", "Profile & language"), t("playback"), t("tracking"), t("addons"), "Debrid", t("about"))
    Row(Modifier.fillMaxSize().padding(top = 8.dp)) {
        val secFr = remember { List(sections.size) { androidx.compose.ui.focus.FocusRequester() } }
        // coming back from the right side (◀) always lands on the open section, never the item at the same height (Cane 18/12)
        Column(Modifier.width(260.dp).padding(start = 40.dp).focusProperties { enter = { secFr[sec] } }.focusGroup(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            TvTitle(t("settings"), Modifier.padding(bottom = 14.dp))
            sections.forEachIndexed { i, s ->
                var f by remember { mutableStateOf(false) }
                Text(s, color = if (f) Color.Black else if (sec == i) Color.White else Color.White.copy(alpha = 0.6f), fontSize = 18.sp, fontWeight = if (sec == i) FontWeight.Bold else FontWeight.Medium,
                    modifier = Modifier.fillMaxWidth().focusRequester(secFr[i]).onFocusChanged { f = it.isFocused; if (it.isFocused) sec = i }.tvClick(RoundedCornerShape(8.dp), 1.02f, ring = false) { sec = i }
                        .background(if (f) Color.White else Color.Transparent).padding(horizontal = 14.dp, vertical = 10.dp))
            }
        }
        Box(Modifier.weight(1f).fillMaxHeight().padding(start = 30.dp, end = 50.dp)) {
            CompositionLocalProvider(LocalSecFocus provides { runCatching { secFr[sec].requestFocus() } }) {
                when (sec) {
                    0 -> AccountSec(); 1 -> ProfileSec(); 2 -> PlaybackSec(); 3 -> TrackingSec(); 4 -> AddonsSec(); 5 -> DebridSec(); else -> AboutSec()
                }
            }
        }
    }
}

/** Focus the open section in the left column: used by screens with nothing to focus (QR pages), so focus never falls to the top bar. */
private val LocalSecFocus = staticCompositionLocalOf<() -> Unit> { {} }

/** Park focus on the open section while a screen with nothing focusable (QR page) is shown. */
@Composable
private fun ParkFocus() { val park = LocalSecFocus.current; LaunchedEffect(Unit) { delay(60); park() } }

/**
 * A settings list. [grab] != null: the list takes focus on its FIRST row when it appears (a sub-list was opened, or the user came back
 * from one), so focus never drops to the avatar / bar (Cane 18/12). Without it (switching sections in the left column) focus stays put.
 */
@Composable
private fun SecList(grab: Any? = null, content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) {
    val fr = remember { androidx.compose.ui.focus.FocusRequester() }
    var has by remember { mutableStateOf(false) }
    if (grab != null) LaunchedEffect(grab) { repeat(4) { delay(70L * (it + 1)); if (has) return@LaunchedEffect; runCatching { fr.requestFocus() } } }
    LazyColumn(Modifier.fillMaxSize().onFocusChanged { has = it.hasFocus }.focusRequester(fr).focusGroup(), contentPadding = PaddingValues(top = 52.dp, bottom = 60.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
}

@Composable
private fun Note(s: String) = TvDim(s, Modifier.padding(horizontal = 6.dp, vertical = 4.dp), 14)

@Composable
private fun AccountSec() {
    val scope = rememberCoroutineScope()
    SecList {
        item { TvRow(tr("Email", "Email"), App.email ?: "") {} }
        item { TvRow(t("switchProfile"), App.current?.name) { App.currentID = null } }
        item { TvRow(tr("Đồng bộ lại từ tài khoản", "Sync from account now")) { scope.launch { App.refreshFromAccount(); App.pullTrackers(force = true); App.showToast("✓") } } }
        item { TvRow(t("signOut")) { scope.launch { App.signOut() } } }
        item { TvRow(tr("Giao diện", "Layout"), if (TvUi.mode == "lite") "Orbo Lite" else "Orbo", tr("OK để đổi giữa Orbo và Orbo Lite (tối giản, không trailer)", "OK switches between Orbo and Orbo Lite (minimal, no trailers)")) {
            TvUi.set(if (TvUi.mode == "lite") "full" else "lite") } }
        item { var on by remember { mutableStateOf(App.prefs.getBoolean("tvAutoProfile", true)) }
            TvToggleRow(tr("Mở thẳng profile lần trước", "Open the last profile"), on, tr("TV này nhớ profile riêng (profile có PIN vẫn hỏi)", "This TV remembers its own profile (PIN profiles still ask)")) { on = it; App.prefs.edit().putBoolean("tvAutoProfile", it).apply() } }
        item { val ctx = androidx.compose.ui.platform.LocalContext.current
            TvRow(tr("Bảo vệ màn hình Orbo", "Orbo screen saver"), null, tr("Ảnh nền + logo phim từ Top 10 và Danh sách. OK để mở cài đặt Android TV và chọn \"Orbo\".", "Backdrops + title logos from Top 10 and My List. OK opens Android TV settings: pick \"Orbo\".")) {
                runCatching { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_DREAM_SETTINGS).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) }
                    .onFailure { runCatching { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_SETTINGS).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) } } } }
        item { Note(tr("Profile, danh sách, lịch sử, add-on và key được đồng bộ với điện thoại qua tài khoản Orbo.", "Profiles, lists, history, add-ons and keys sync with your phone through the Orbo account.")) }
    }
}

@Composable
private fun ProfileSec() {
    val p = App.current ?: return; App.rev
    var langPick by remember { mutableStateOf<String?>(null) }   // "ui" | "sub1" | "sub2"
    fun name(c: String?) = if (c.isNullOrBlank()) t("none") else Langs.all.firstOrNull { it.code == c }?.name ?: c
    var sub by remember { mutableStateOf<String?>(null) }   // "hidden" | "history" (Cane 18/12; subtitle languages are set on the phone / in the player)
    var back by remember { mutableIntStateOf(0) }   // came back from a sub-list: the main list takes focus again
    if (sub == "hidden") {
        BackHandler { sub = null; back++ }
        SecList(grab = "sub") {
            if (p.hidden.isEmpty()) item { Note(t("noHidden")) }
            items(p.hidden) { h -> TvRow(h.name, t("unhide")) { App.unhide(h.id) } }
        }
        return
    }
    if (sub == "history") {
        BackHandler { sub = null; back++ }
        SecList(grab = "sub") {
            if (p.history.isEmpty()) item { Note(t("empty")) }
            items(p.history.take(200)) { h ->
                val ep = if (h.type == "series") h.videoID.split(":").takeIf { it.size >= 3 }?.let { " · S${it[1]} E${it[2]}" } ?: "" else ""
                TvRow(h.name + ep, if (h.completed) "✓" else "${(h.progress * 100).toInt()}%") { TvNav.open(Meta(h.imdb, h.type, h.name, h.poster)) }
            }
        }
        return
    }
    if (langPick != null) {
        BackHandler { langPick = null; back++ }
        SecList(grab = "lang") {
            // "None" = no preferred subtitle language: the player lists every language (APP_SPEC 3.8)
            if (langPick == "sub1") item { TvRow(t("none")) { App.mutate { it.primarySub = ""; it.secondarySub = null; it.preferredSubs = emptyList() }; langPick = null; back++ } }
            if (langPick == "sub2") item { TvRow(t("none")) { App.mutate { it.secondarySub = null; it.preferredSubs = listOf(it.primarySub).filter { c -> c.isNotBlank() } }; langPick = null; back++ } }
            items(Langs.all) { l ->
                TvRow(l.name, if ((langPick == "ui" && p.language == l.code) || (langPick == "sub1" && p.primarySub == l.code) || (langPick == "sub2" && p.secondarySub == l.code)) "✓" else null) {
                    when (langPick) {
                        "ui" -> App.changeLanguage(p.id, l.code)
                        "sub1" -> App.mutate { it.primarySub = l.code; it.preferredSubs = listOfNotNull(l.code, it.secondarySub).distinct() }
                        else -> App.mutate { it.secondarySub = l.code; it.preferredSubs = listOfNotNull(it.primarySub, l.code).filter { c -> c.isNotBlank() }.distinct() }
                    }
                    langPick = null; back++
                }
            }
        }
        return
    }
    SecList(grab = back.takeIf { it > 0 }) {
        item { TvRow(tr("Sửa profile", "Edit profile"), p.name + if (p.kid) "  ·  " + t("kidProfile") else "", tr("Tên, avatar, ngôn ngữ, PIN, trẻ em, xoá", "Name, avatar, language, PIN, kids, delete")) { val pid = p.id; TvNav.push { TvProfileEditor(pid, null) { TvNav.pop() } } } }
        item { TvRow(t("language"), name(p.language)) { langPick = "ui" } }
        item { TvRow(t("hiddenTitles"), "${p.hidden.size}") { sub = "hidden" } }
        item { TvRow(tr("Lịch sử xem", "Watch history"), "${p.history.size}") { sub = "history" } }
        item { TvToggleRow(tr("Chỉ hiện phim đã ra", "Released titles only"), p.onlyReleased) { on -> App.mutate { it.onlyReleased = on }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveFlags(tk, on) } }; App.reloadTick++ } }
        item { Note(tr("Phụ đề, hàng Home và nguồn tìm kiếm: chỉnh trên điện thoại.", "Subtitles, home rows and search sources: edit them on your phone.")) }
    }
}

@Composable
private fun PlaybackSec() {
    val p = App.current ?: return; App.rev
    val pr = App.prefs
    var autoNext by remember { mutableStateOf(pr.getBoolean("autoNext", false)) }
    var autoSkip by remember { mutableStateOf(pr.getBoolean("autoSkipIntro", false)) }
    var bilingual by remember { mutableStateOf(pr.getBoolean("bilingual", false)) }
    var subSize by remember { mutableFloatStateOf(pr.getFloat("subSize", 20f)) }
    val sp = p.stream
    SecList {
        item { TvRow(tr("Chọn nguồn", "Source choice"), if (sp.mode == "manual") tr("Tự chọn", "Manual") else tr("Tự động (tốt nhất)", "Automatic (best)")) {
            App.mutate { it.stream = it.stream.copy(mode = if (sp.mode == "manual") "highest" else "manual") } } }
        item { TvToggleRow(tr("Chỉ link debrid", "Only debrid links"), sp.onlyDebrid) { on -> App.mutate { it.stream = it.stream.copy(onlyDebrid = on) }; StreamMemo.clear() } }
        item { TvToggleRow(tr("Dùng lại link lần trước", "Reuse last link"), sp.reuseLast) { on -> App.mutate { it.stream = it.stream.copy(reuseLast = on) } } }
        item { var tr0 by remember { mutableStateOf(TvFeature.trailersOn) }
            TvToggleRow(tr("Tự phát trailer", "Autoplay trailers"), tr0, tr("Dừng ở một phim khoảng 3 giây thì trailer phát trong thẻ đang chọn và ở ảnh lớn đầu trang", "Rest on a title ~3 s and its trailer plays inside the card and in the big Home banner")) { tr0 = it; App.prefs.edit().putBoolean("tvTrailers", it).apply(); if (!it) TvFeature.stop() } }
        item { var ex by remember { mutableStateOf(TvFeature.expandOn) }
            TvToggleRow(tr("Mở thẻ ngang khi chọn", "Open the card wide on focus"), ex, tr("Poster đang chọn nở thành thẻ ngang (ảnh nền + logo)", "The focused poster opens into a wide card (backdrop + logo)")) { ex = it; App.prefs.edit().putBoolean("tvExpand", it).apply(); if (!it) TvFeature.stop() } }
        item { TvToggleRow(t("autoNext"), autoNext) { autoNext = it; pr.edit().putBoolean("autoNext", it).apply() } }
        item { TvToggleRow(t("autoSkipIntro"), autoSkip) { autoSkip = it; pr.edit().putBoolean("autoSkipIntro", it).apply() } }
        item { TvToggleRow(t("bilingual"), bilingual) { bilingual = it; pr.edit().putBoolean("bilingual", it).apply() } }
        item { TvRow(t("subSize"), "${subSize.toInt()}", tr("OK để đổi: 16 → 20 → 24 → 28 → 32", "OK cycles 16 → 20 → 24 → 28 → 32")) {
            subSize = if (subSize >= 32f) 16f else subSize + 4f; pr.edit().putFloat("subSize", subSize).apply(); App.bump() } }
        item { Note(tr("Trong lúc xem: OK = dừng/tiếp, ◀ ▶ = lùi/tới 10 giây, ▲ ▼ = hiện nút (phụ đề, âm thanh, nguồn, tập).", "While playing: OK = pause/play, ◀ ▶ = 10 s back/forward, ▲ ▼ = controls (subtitles, audio, sources, episodes).")) }
    }
}

// ---------------- Tracking (QR / device code)

@Composable
private fun TrackingSec() {
    val p = App.current ?: return; App.rev; Trackers.rev
    var linking by remember { mutableStateOf<String?>(null) }
    val names = mapOf("trakt" to "Trakt", "simkl" to "Simkl", "mdblist" to "MDBList", "wetrakr" to "WeTrakr")
    var back by remember { mutableIntStateOf(0) }
    linking?.let { svc -> TrackerLink(svc, names[svc] ?: svc) { linking = null; back++ }; return }
    SecList(grab = back.takeIf { it > 0 }) {
        items(Trackers.services) { svc ->
            val linked = Trackers.isLinked(svc, p.id)
            val user = Trackers.username(svc, p.id)
            TvRow(names[svc] ?: svc, if (linked) (user ?: "✓") else tr("Kết nối", "Connect"), if (linked && Trackers.needsReauth(svc, p.id)) tr("Cần đăng nhập lại", "Sign in again") else if (linked) tr("OK để ngắt kết nối", "OK to disconnect") else null) {
                if (linked) Trackers.disconnect(svc, p.id) else linking = svc
            }
        }
        item { Note(tr("Kết nối bằng mã QR: quét bằng điện thoại, đăng nhập dịch vụ ở đó. Kết nối trên điện thoại cũng tự có trên TV (cùng profile).", "Connect with a QR code: scan with your phone and sign in there. Services linked on the phone show up here too (same profile).")) }
    }
}

@Composable
private fun TrackerLink(svc: String, name: String, onDone: () -> Unit) {
    val p = App.current ?: return
    BackHandler { onDone() }
    ParkFocus()
    var status by remember { mutableStateOf<String?>(null) }
    suspend fun finish() {
        status = tr("Đã kết nối, đang nhập lịch sử…", "Linked, importing history…")
        runCatching { Trackers.importOnce(svc, p) }
        if (p.id == App.current?.id) runCatching { App.pullTrackers(force = true) }
        App.showToast("$name ✓"); onDone()
    }
    Column(Modifier.fillMaxSize().padding(top = 62.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Text(tr("Kết nối $name", "Connect $name"), color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
        when (svc) {
            "simkl", "wetrakr" -> DeviceCode(svc, name, { status = it }) { finish() }
            "trakt" -> {
                var cid by remember { mutableStateOf<String?>(null) }
                LaunchedEffect(Unit) { cid = withContext(Dispatchers.IO) { Trackers.clientID("trakt", p) }; if (cid == null) status = "Trakt client ID?" }
                TvDim(tr("Quét mã, đăng nhập Trakt trên điện thoại. TV tự nhận kết nối.", "Scan, sign in to Trakt on your phone. The TV picks it up by itself."))
                cid?.let { c -> PairQr("trakt", mapOf("service" to c, "profile" to p.name)) { r ->
                    Trackers.install("trakt", p.id, r.getString("access"), r.optString("refresh").ifEmpty { null }.takeIf { it != "null" }, r.optString("user").ifEmpty { null }.takeIf { it != "null" }); finish() } }
            }
            else -> {   // MDBList: API key typed on the phone
                TvDim(tr("Quét mã, dán API key MDBList trên điện thoại.", "Scan and paste your MDBList API key on the phone."))
                PairQr("mdblist", mapOf("profile" to p.name)) { r -> Trackers.connectMDB(p, r.getString("key")); finish() }
            }
        }
        status?.let { Text(it, color = Color.White.copy(alpha = 0.8f), fontSize = 16.sp) }
    }
}

/** Simkl / WeTrakr device login: QR to the service's activation page + the code to enter there. */
@Composable
private fun DeviceCode(svc: String, name: String, onStatus: (String) -> Unit, onLinked: suspend () -> Unit) {
    val p = App.current ?: return
    var pin by remember { mutableStateOf<Trackers.SimklPin?>(null) }
    var round by remember { mutableIntStateOf(0) }
    LaunchedEffect(round) {
        pin = null
        val pn = runCatching { withContext(Dispatchers.IO) { if (svc == "wetrakr") Trackers.wetrakrStart(p) else Trackers.simklStart(p) } }.getOrElse { onStatus(it.message ?: "Error"); return@LaunchedEffect }
        pin = pn
        val until = System.currentTimeMillis() + 10 * 60_000
        while (System.currentTimeMillis() < until) {
            delay(maxOf(5, pn.interval) * 1000L)
            val ok = runCatching { withContext(Dispatchers.IO) { if (svc == "wetrakr") Trackers.wetrakrCheck(p, pn) else Trackers.simklCheck(p, pn) } }
            if (ok.isFailure) { onStatus(ok.exceptionOrNull()?.message ?: "Error"); break }
            if (ok.getOrDefault(false)) { onLinked(); return@LaunchedEffect }
        }
        round++
    }
    val pn = pin
    if (pn == null) TvSpinner() else Row(horizontalArrangement = Arrangement.spacedBy(40.dp), verticalAlignment = Alignment.CenterVertically) {
        QrImage(pn.url, 240.dp)
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            TvDim(tr("1. Quét mã hoặc mở", "1. Scan or open"))
            Text(pn.url.removePrefix("https://"), color = Color.White, fontSize = 20.sp)
            TvDim(tr("2. Nhập mã", "2. Enter the code"))
            Text(pn.userCode, color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, letterSpacing = 4.sp)
            TvDim(tr("TV tự nhận khi $name xác nhận.", "The TV continues once $name confirms."), size = 14)
        }
    }
}

// ---------------- Add-ons

@Composable
private fun AddonsSec() {
    val p = App.current ?: return; App.rev
    var adding by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf<String?>(null) }
    var back by remember { mutableIntStateOf(0) }
    if (adding) {
        BackHandler { adding = false; back++ }
        ParkFocus()
        Column(Modifier.fillMaxSize().padding(top = 62.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(tr("Thêm add-on", "Add an add-on"), color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            TvDim(tr("Quét mã, dán link manifest trên điện thoại.", "Scan and paste the manifest link on your phone."))
            PairQr("addon", mapOf("profile" to p.name)) { r ->
                val ok = App.addAddon(r.getString("url"))
                status = if (ok) "✓" else tr("Không đọc được add-on này", "Couldn't load this add-on"); if (ok) { App.syncCatalogRows(); adding = false; back++ }
            }
            status?.let { TvDim(it) }
        }
        return
    }
    SecList(grab = back.takeIf { it > 0 }) {
        item { TvRow("+ " + tr("Thêm add-on (QR)", "Add add-on (QR)")) { status = null; adding = true } }
        items(p.addons, key = { it.base }) { a ->
            TvRow(a.name, if (a.disabled) tr("Tắt", "Off") else tr("Bật", "On"), if (a.isCinesense) tr("Add-on cá nhân của profile", "This profile's personal add-on") else a.base.removePrefix("https://").take(60)) {
                App.mutate { pr -> pr.addons = pr.addons.map { if (it.base == a.base) it.copy(disabled = !it.disabled) else it } }
                App.scope.launch(Dispatchers.IO) { App.syncCatalogRows() }
            }
        }
        item { Note(tr("Xoá và sắp xếp add-on: làm trên điện thoại.", "Remove and reorder add-ons on your phone.")) }
    }
}

// ---------------- Debrid

@Composable
private fun DebridSec() {
    val p = App.current ?: return; App.rev; Debrid.rev
    var adding by remember { mutableStateOf<String?>(null) }
    var status by remember { mutableStateOf<String?>(null) }
    var back by remember { mutableIntStateOf(0) }
    adding?.let { svc ->
        BackHandler { adding = null; back++ }
        ParkFocus()
        Column(Modifier.fillMaxSize().padding(top = 62.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(Debrid.services.firstOrNull { it.first == svc }?.second ?: svc, color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
            TvDim(tr("Quét mã, dán API key trên điện thoại.", "Scan and paste the API key on your phone."))
            PairQr("debrid", mapOf("service" to svc, "profile" to p.name)) { r ->
                val s = r.optString("service", svc); val k = r.getString("key").trim()
                val who = withContext(Dispatchers.IO) { Debrid.verify(s, k) }
                if (who != null) { Debrid.setKey(s, k); App.showToast("✓ $who"); adding = null; back++ } else status = tr("Key không hợp lệ, thử lại", "Invalid key, try again")
            }
            status?.let { TvDim(it) }
        }
        return
    }
    SecList(grab = back.takeIf { it > 0 }) {
        items(Debrid.services) { (id, name) ->
            val k = Debrid.key(id)
            TvRow(name, if (k != null) "✓" else tr("Thêm key", "Add key"), if (k != null) tr("OK để xoá key", "OK to remove the key") else null) {
                if (k != null) Debrid.setKey(id, "") else { status = null; adding = id }
            }
        }
        item { Note(tr("Key theo từng profile và đồng bộ với điện thoại.", "Keys belong to the profile and sync with your phone.")) }
    }
}

@Composable
private fun AboutSec() = SecList {
    item { TvRow("Orbo TV", "${BuildConfig.VERSION_NAME} (${BuildConfig.BUILD_NUMBER})") {} }
    item { Note(tr("Bản cập nhật: github.com/tqanh12/orbo/releases (tag latest-androidtv).", "Updates: github.com/tqanh12/orbo/releases (tag latest-androidtv).")) }
}
