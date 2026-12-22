package app.orbo.android

import androidx.compose.foundation.focusGroup
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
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
    val sections = listOf(tr("Tài khoản", "Account"), tr("Hồ sơ & ngôn ngữ", "Profile & language"), t("playback"), tr("Phụ đề", "Subtitles"), t("tracking"), t("addons"), "Debrid", t("about"))
    Row(Modifier.fillMaxSize().padding(top = 8.dp)) {
        val secFr = remember { List(sections.size) { androidx.compose.ui.focus.FocusRequester() } }
        // coming back from the right side (◀) always lands on the open section, never the item at the same height (Cane 18/12)
        Column(Modifier.width(260.dp).padding(start = 40.dp).focusProperties { enter = { secFr[sec] } }.focusGroup(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            TvTitle(t("settings"), Modifier.padding(bottom = 14.dp))
            sections.forEachIndexed { i, s ->
                var f by remember { mutableStateOf(false) }
                Text(s, color = if (f) Color.Black else if (sec == i) Color.White else Color.White.copy(alpha = 0.6f), fontSize = 18.sp, fontWeight = if (sec == i) FontWeight.Bold else FontWeight.Medium,
                    modifier = Modifier.fillMaxWidth().then(if (i == 0) Modifier.tvPageTop() else Modifier).focusRequester(secFr[i]).onFocusChanged { f = it.isFocused; if (it.isFocused) sec = i }.tvClick(RoundedCornerShape(8.dp), 1.02f, ring = false) { sec = i }
                        .background(if (f) Color.White else Color.Transparent).padding(horizontal = 14.dp, vertical = 10.dp))
            }
        }
        Box(Modifier.weight(1f).fillMaxHeight().padding(start = 30.dp, end = 50.dp)) {
            CompositionLocalProvider(LocalSecFocus provides { runCatching { secFr[sec].requestFocus() } }) {
                when (sec) {
                    0 -> AccountSec(); 1 -> ProfileSec(); 2 -> PlaybackSec(); 3 -> SubtitleSec(); 4 -> TrackingSec(); 5 -> AddonsSec(); 6 -> DebridSec(); else -> AboutSec()
                }
            }
        }
    }
}

/** Focus the open section in the left column: used by screens with nothing to focus (QR pages), so focus never falls to the top bar. */
private val LocalSecFocus = staticCompositionLocalOf<() -> Unit> { {} }

/** Park focus on the open section while a screen with nothing focusable (QR page) is shown. */
@Composable
private fun ParkFocus() { val park = LocalSecFocus.current; LaunchedEffect(Unit) { delay(60); if (!TvBarPreview.menu && !TvBarPreview.active) park() } }

/**
 * A settings list. [grab] != null: the list takes focus on its FIRST row when it appears (a sub-list was opened, or the user came back
 * from one), so focus never drops to the avatar / bar (Cane 18/12). Without it (switching sections in the left column) focus stays put.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun SecList(grab: Any? = null, content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) {
    val fr = remember { androidx.compose.ui.focus.FocusRequester() }
    val scope = rememberCoroutineScope()
    var has by remember { mutableStateOf(false) }
    if (grab != null) LaunchedEffect(grab) { repeat(4) { delay(70L * (it + 1)); if (has) return@LaunchedEffect; tvAutoFocus(fr) } }
    // ▶ from the section column lands on the list's FIRST row, never the row at the same height (Cane 19/12: fixed entry points)
    LazyColumn(Modifier.fillMaxSize().onFocusChanged { has = it.hasFocus }.focusRequester(fr)
        .focusProperties { enter = { d -> if (d == androidx.compose.ui.focus.FocusDirection.Enter) androidx.compose.ui.focus.FocusRequester.Default
            else { scope.launch { runCatching { fr.requestFocus() } }; androidx.compose.ui.focus.FocusRequester.Cancel } } }.focusGroup(), contentPadding = PaddingValues(top = 52.dp, bottom = 60.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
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
        item { val ctx = androidx.compose.ui.platform.LocalContext.current
            TvRow(tr("Bảo vệ màn hình Orbo", "Orbo screen saver"), null, tr("Ảnh nền + logo phim từ Top 10 và Danh sách. OK để mở cài đặt Android TV và chọn \"Orbo\".", "Backdrops + title logos from Top 10 and My List. OK opens Android TV settings: pick \"Orbo\".")) {
                runCatching { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_DREAM_SETTINGS).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) }
                    .onFailure { runCatching { ctx.startActivity(android.content.Intent(android.provider.Settings.ACTION_SETTINGS).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) } } } }
        item { Note(tr("Hồ sơ, danh sách, lịch sử, add-on và key được đồng bộ với điện thoại qua tài khoản Orbo.", "Profiles, lists, history, add-ons and keys sync with your phone through the Orbo account.")) }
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
        item { TvRow(tr("Sửa hồ sơ", "Edit profile"), p.name + if (p.kid) "  ·  " + t("kidProfile") else "", tr("Tên, ảnh đại diện, ngôn ngữ, mã PIN, trẻ em, xoá", "Name, avatar, language, PIN, kids, delete")) { val pid = p.id; TvNav.push { TvProfileEditor(pid, null) { TvNav.pop() } } } }
        item { TvRow(t("language"), name(p.language)) { langPick = "ui" } }
        item { TvRow(tr("Giao diện ứng dụng", "App layout"), TvUi.label(), tr("OK để đổi: Orbo Spotlight ↔ Orbo Cinema", "OK switches: Orbo Spotlight ↔ Orbo Cinema")) {
            TvUi.set(if (TvUi.mode == "cine") "full" else "cine") } }
        item { TvRow(t("hiddenTitles"), "${p.hidden.size}") { sub = "hidden" } }
        item { TvRow(tr("Lịch sử xem", "Watch history"), "${p.history.size}") { sub = "history" } }
        item { TvToggleRow(tr("Chỉ hiện phim đã ra", "Released titles only"), p.onlyReleased) { on -> App.mutate { it.onlyReleased = on }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveFlags(tk, on) } }; App.reloadTick++ } }
        item { Note(tr("Hàng trang chủ và nguồn tìm kiếm: chỉnh trên điện thoại.", "Home rows and search sources: edit them on your phone.")) }
    }
}

@Composable
private fun PlaybackSec() {
    val p = App.current ?: return; App.rev
    val pr = App.prefs
    var autoNext by remember { mutableStateOf(pr.getBoolean("autoNext", false)) }
    var autoSkip by remember { mutableStateOf(pr.getBoolean("autoSkipIntro", false)) }
    val sp = p.stream
    SecList {
        // Cane 18/12: on (default) = Play starts the best source by itself; off = Play opens the source list (no separate Streams button)
        item { TvToggleRow(tr("Tự chọn nguồn chất lượng cao nhất", "Pick the best quality source"), sp.mode != "manual",
            tr("Tắt: bấm Phát sẽ mở danh sách nguồn để chọn", "Off: Play opens the source list")) { on -> App.mutate { it.stream = it.stream.copy(mode = if (on) "highest" else "manual") } } }
        item { TvToggleRow(tr("Chỉ link debrid", "Only debrid links"), sp.onlyDebrid) { on -> App.mutate { it.stream = it.stream.copy(onlyDebrid = on) }; StreamMemo.clear() } }
        item { TvToggleRow(tr("Dùng lại link lần trước", "Reuse last link"), sp.reuseLast) { on -> App.mutate { it.stream = it.stream.copy(reuseLast = on) } } }
        // one switch (Cane 20/12): off = no trailers anywhere and the focused poster stays a poster (the old Lite feel) in both layouts
        item { var tr0 by remember { mutableStateOf(TvFeature.trailersOn) }
            TvToggleRow(tr("Phát trailer khi chọn poster", "Play trailers on focus"), tr0, tr("Tắt: poster đang chọn không mở rộng, không phát trailer (giao diện vẫn giữ nguyên)", "Off: the focused poster doesn't open wide and no trailer plays (the layout stays)")) {
                tr0 = it; App.prefs.edit().putBoolean("tvTrailers", it).putBoolean("tvExpand", it).apply(); TvFeature.expandOn = it; if (!it) TvFeature.stop() } }
        // Player: Auto = ExoPlayer, libVLC when no picture shows (Cane 21/12)
        item { var pm by remember { mutableStateOf(TvVlc.mode()) }
            TvRow(tr("Trình phát", "Player"), when (pm) { "exo" -> "Exo"; "vlc" -> "VLC"; else -> tr("Tự động", "Auto") }, tr("OK để đổi: Tự động (Exo, không có hình thì VLC) → Exo → VLC", "OK cycles: Auto (Exo, VLC if no picture) → Exo → VLC")) {
                pm = when (pm) { "auto" -> "exo"; "exo" -> "vlc"; else -> "auto" }; pr.edit().putString("tvPlayer", pm).apply() } }
        // black picture on some boxes (Xiaomi TV Box 3S): the player draws on a TextureView and decodes in the safe mode (set automatically when no frame shows)
        item { var cp by remember { mutableStateOf(pr.getBoolean("tvCompat", false)) }
            TvToggleRow(tr("Chế độ tương thích video", "Video compatibility mode"), cp, tr("Bật nếu có tiếng mà màn hình đen. Có thể tự bật khi phát hiện không có hình.", "Turn on if you hear sound but the screen is black. May switch on by itself when no picture shows.")) { cp = it; pr.edit().putBoolean("tvCompat", it).apply() } }
        item { var dbg by remember { mutableStateOf(pr.getBoolean("tvDebug", false)) }
            TvToggleRow(tr("Hiện thông tin kỹ thuật khi phát", "Show playback info"), dbg, tr("Một dòng nhỏ ở góc: engine, codec, độ phân giải. Để báo lỗi hình / đơ.", "A small line in the corner: engine, codec, resolution. For reporting picture / freeze problems.")) { dbg = it; pr.edit().putBoolean("tvDebug", it).apply() } }
        item { var au by remember { mutableStateOf(pr.getString("tvAudio", "auto") ?: "auto") }
            TvRow(tr("Âm thanh ra HDMI", "Audio output"), when (au) { "pass" -> tr("Passthrough (bitstream)", "Passthrough (bitstream)"); "pcm" -> tr("Giải mã PCM", "Decode to PCM"); else -> tr("Tự động", "Auto") },
                tr("Passthrough gửi nguyên Dolby Digital / Digital+ / Atmos / DTS / DTS-HD / TrueHD ra TV hoặc ampli. Tự động chỉ gửi khi TV báo hỗ trợ; Passthrough ép gửi. Áp dụng cho Exo, từ lần phát sau.", "Passthrough sends Dolby Digital / Digital+ / Atmos / DTS / DTS-HD / TrueHD untouched to the TV or receiver. Auto only does it when the TV reports support; Passthrough forces it. Exo only, from the next playback.")) {
                au = when (au) { "auto" -> "pass"; "pass" -> "pcm"; else -> "auto" }; pr.edit().putString("tvAudio", au).apply() } }
        item { var tn by remember { mutableStateOf(pr.getBoolean("tvTunnel", false)) }
            TvToggleRow(tr("Phát đường hầm (tunneled)", "Tunnelled playback"), tn, tr("Hình đi thẳng từ bộ giải mã ra màn hình, thường giữ được HDR / Dolby Vision trên box. Thử khi không có HDR hoặc đen hình. Chỉ áp dụng cho Exo.", "Video goes straight from the decoder to the display, which often keeps HDR / Dolby Vision on boxes. Try when HDR is missing or the picture is black. Exo only.")) { tn = it; pr.edit().putBoolean("tvTunnel", it).apply() } }
        item { var nd by remember { mutableStateOf(pr.getBoolean("tvNoDV", false)) }
            TvToggleRow(tr("Dolby Vision dùng lõi HDR10", "Dolby Vision as HDR10"), nd, tr("Bỏ bộ giải mã Dolby Vision của máy, dùng lõi HDR10 của file. Thử khi Exo đen hình với file Dolby Vision.", "Skips the device's Dolby Vision decoder and plays the file's HDR10 base layer. Try when Exo goes black on Dolby Vision files.")) { nd = it; pr.edit().putBoolean("tvNoDV", it).apply() } }
        item { var sw by remember { mutableStateOf(pr.getBoolean("tvVlcSoft", false)) }
            TvToggleRow(tr("VLC giải mã bằng phần mềm", "VLC software decoding"), sw, tr("Thử khi VLC chỉ có tiếng. Chậm hơn, phù hợp video 1080p.", "Try when VLC has sound only. Slower, fine for 1080p.")) { sw = it; pr.edit().putBoolean("tvVlcSoft", it).apply() } }
        item { TvToggleRow(t("autoNext"), autoNext) { autoNext = it; pr.edit().putBoolean("autoNext", it).apply() } }
        item { TvToggleRow(t("autoSkipIntro"), autoSkip) { autoSkip = it; pr.edit().putBoolean("autoSkipIntro", it).apply() } }
        item { Note(tr("Trong lúc xem: OK = dừng/tiếp, ◀ ▶ = lùi/tới 10 giây (giữ = tua nhanh), ▲ ▼ = hiện nút. Trên thanh tiến độ: ◀ ▶ = 10 giây, giữ = tua nhanh.", "While playing: OK = pause/play, ◀ ▶ = 10 s back/forward (hold = fast seek), ▲ ▼ = controls. On the progress bar: ◀ ▶ = 10 s, hold = fast seek.")) }
    }
}

// ---------------- Subtitles (Cane 18/12): the profile's subtitle settings, the same fields as the phone (synced with the profile)

@Composable
private fun SubtitleSec() {
    val p = App.current ?: return; App.rev
    val pr = App.prefs
    var bilingual by remember { mutableStateOf(pr.getBoolean("bilingual", false)) }
    var subSize by remember { mutableFloatStateOf(pr.getFloat("subSize", 20f)) }
    var autoSync by remember { mutableStateOf(pr.getBoolean("sub_autoSync", true)) }
    var sdh by remember { mutableStateOf(pr.getBoolean("sub_stripSDH", false)) }
    var forced by remember { mutableStateOf(pr.getBoolean("sub_forced", false)) }
    var adding by remember { mutableStateOf(false) }
    var act by remember { mutableStateOf<String?>(null) }   // language code whose actions (move up / remove) are open
    var back by remember { mutableIntStateOf(0) }
    val list = p.subPriority
    // same rule as the phone: keep the legacy main/second fields in step, an empty list = every language (APP_SPEC 3.8)
    fun save(l: List<String>) = App.mutate { x -> x.preferredSubs = l; x.primarySub = l.firstOrNull() ?: ""; x.secondarySub = l.getOrNull(1) }
    if (adding) {
        BackHandler { adding = false; back++ }
        SecList(grab = "add") {
            items(Langs.all.filter { it.code !in list }) { l -> TvRow(l.name) { save(list + l.code); adding = false; back++ } }
        }
        return
    }
    act?.let { c ->
        BackHandler { act = null; back++ }
        val i = list.indexOf(c)
        SecList(grab = "act") {
            item { TvTitle(Langs.name(c), Modifier.padding(bottom = 6.dp)) }
            if (i > 0) item { TvRow(tr("Đưa lên đầu", "Move to the top")) { save(listOf(c) + list.filter { it != c }); act = null; back++ } }
            if (i > 0) item { TvRow(tr("Lên một bậc", "Move up one")) { save(list.toMutableList().also { l -> l.add(i - 1, l.removeAt(i)) }); act = null; back++ } }
            if (i in 0 until list.size - 1) item { TvRow(tr("Xuống một bậc", "Move down one")) { save(list.toMutableList().also { l -> l.add(i + 1, l.removeAt(i)) }); act = null; back++ } }
            item { TvRow(tr("Xoá khỏi danh sách", "Remove from the list")) { save(list.filter { it != c }); act = null; back++ } }
        }
        return
    }
    SecList(grab = back.takeIf { it > 0 }) {
        item { TvDim(tr("Ngôn ngữ phụ đề ưu tiên (trên cùng = cao nhất)", "Preferred subtitle languages (top = highest)"), Modifier.padding(start = 6.dp, top = 2.dp), 15) }
        if (list.isEmpty()) item { Note(tr("Chưa chọn ngôn ngữ nào: trình phát hiện mọi ngôn ngữ.", "No language picked: the player lists every language.")) }
        itemsIndexed(list) { i, c -> TvRow("${i + 1}.  " + if (c == "unknown") t("unknown") else Langs.name(c), tr("OK: sắp xếp / xoá", "OK: reorder / remove")) { act = c } }
        item { TvRow("+  " + t("addLanguage")) { adding = true } }
        item { TvToggleRow(t("onlyPreferredSubs"), p.onlyPreferredSubs, tr("Danh sách phụ đề trong trình phát chỉ có các ngôn ngữ ưu tiên (và phụ đề kèm theo nguồn).", "The player's subtitle list shows only your preferred languages (and subtitles that come with the stream).")) { on -> App.mutate { it.onlyPreferredSubs = on } } }
        item { TvToggleRow(t("autoSubs"), p.autoSubs, tr("Chọn ngôn ngữ ưu tiên cao nhất có phụ đề.", "Picks the top-priority language that has subtitles.")) { on -> App.mutate { it.autoSubs = on } } }
        item { TvToggleRow(t("preferLoose"), p.preferLooseSubs, tr("Tự chọn phụ đề do addon của luồng cung cấp.", "Use subtitles supplied by the stream's addon.")) { on -> App.mutate { it.preferLooseSubs = on } } }
        item { TvToggleRow(t("bilingual"), bilingual, tr("Trong bảng phụ đề: chọn phụ đề 1 rồi phụ đề 2.", "In the subtitle panel: pick subtitle 1, then subtitle 2.")) { bilingual = it; pr.edit().putBoolean("bilingual", it).apply() } }
        item { TvRow(t("subSize"), "${subSize.toInt()}", tr("OK để đổi: 16 → 20 → 24 → 28 → 32", "OK cycles 16 → 20 → 24 → 28 → 32")) {
            subSize = if (subSize >= 32f) 16f else subSize + 4f; pr.edit().putFloat("subSize", subSize).apply(); App.bump() } }
        item { TvToggleRow(tr("Tự đồng bộ", "Auto sync"), autoSync, tr("Khớp thời gian phụ đề rời với phụ đề trong file.", "Match addon subtitle timing to the file's own track.")) { autoSync = it; pr.edit().putBoolean("sub_autoSync", it).apply() } }
        item { TvToggleRow(tr("Ẩn mô tả âm thanh (SDH)", "Hide sound descriptions (SDH)"), sdh, tr("Bỏ [tiếng động], (thở dài) và nhãn người nói.", "Removes [noises], (sighs) and speaker labels.")) { sdh = it; pr.edit().putBoolean("sub_stripSDH", it).apply() } }
        item { TvToggleRow(tr("Phụ đề forced", "Forced subtitles"), forced, tr("Khi tiếng trùng ngôn ngữ phụ đề: chỉ dùng track forced, không có thì tắt.", "When audio matches the subtitle language: forced track only, else off.")) { forced = it; pr.edit().putBoolean("sub_forced", it).apply() } }
        item { Note(tr("Ngôn ngữ ưu tiên và các lựa chọn trên thuộc hồ sơ này, đồng bộ với điện thoại. Kiểu chữ phụ đề: chỉnh trên điện thoại.", "Preferred languages and these choices belong to this profile and sync with your phone. Subtitle font style: edit it on your phone.")) }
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
        item { Note(tr("Kết nối bằng mã QR: quét bằng điện thoại, đăng nhập dịch vụ ở đó. Kết nối trên điện thoại cũng tự có trên TV (cùng hồ sơ).", "Connect with a QR code: scan with your phone and sign in there. Services linked on the phone show up here too (same profile).")) }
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
    var err by remember { mutableStateOf<String?>(null) }   // the code request failed: say so (never an endless spinner) and let OK retry
    LaunchedEffect(round) {
        pin = null; err = null
        val pn = runCatching { withTimeout(25_000) { withContext(Dispatchers.IO) { if (svc == "wetrakr") Trackers.wetrakrStart(p) else Trackers.simklStart(p) } } }
            .getOrElse { err = (it as? TrackerError)?.message ?: tr("Không lấy được mã (mạng chậm?)", "Couldn't get a code (slow network?)"); return@LaunchedEffect }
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
    val e = err
    if (pn == null && e != null) { val fr = remember { androidx.compose.ui.focus.FocusRequester() }
        LaunchedEffect(Unit) { delay(60); runCatching { fr.requestFocus() } }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { TvDim(e); TvRow(tr("Thử lại", "Try again"), null, null, Modifier.focusRequester(fr)) { round++ } } }
    else if (pn == null) TvSpinner() else Row(horizontalArrangement = Arrangement.spacedBy(40.dp), verticalAlignment = Alignment.CenterVertically) {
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
            TvRow(a.name, if (a.disabled) tr("Tắt", "Off") else tr("Bật", "On"), if (a.isCinesense) tr("Add-on cá nhân của hồ sơ", "This profile's personal add-on") else a.base.removePrefix("https://").take(60)) {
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
        item { Note(tr("Key theo từng hồ sơ và đồng bộ với điện thoại.", "Keys belong to the profile and sync with your phone.")) }
    }
}

@Composable
private fun AboutSec() = SecList {
    item { TvRow("Orbo", "${BuildConfig.VERSION_NAME} (${BuildConfig.BUILD_NUMBER})") {} }
    item { val ctx = androidx.compose.ui.platform.LocalContext.current; val last = ctx.getSharedPreferences("orbo-crash", 0).getString("last", null)
        if (last != null) TvRow(tr("Lỗi gần nhất (chụp màn hình gửi mình)", "Last crash (send a screenshot)"), null, last.lines().take(7).joinToString("\n").take(420)) { ctx.getSharedPreferences("orbo-crash", 0).edit().remove("last").apply() } }
    item { Note(tr("Bản cập nhật: github.com/tqanh12/orbo/releases (tag latest-androidtv).", "Updates: github.com/tqanh12/orbo/releases (tag latest-androidtv).")) }
}
