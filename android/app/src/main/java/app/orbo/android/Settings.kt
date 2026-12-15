package app.orbo.android

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*

@Composable
fun Page(title: String, back: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.ArrowBack, null, tint = Color.White, modifier = Modifier.size(28.dp).tap { back() })
            Text(title, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 14.dp))
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 90.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

@Composable
private fun Row2(label: String, sub: String? = null, trailing: (@Composable () -> Unit)? = null, onClick: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color.White.copy(alpha = 0.07f)).let { if (onClick != null) it.tap(onClick = onClick) else it }.padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Text(label, color = Color.White, fontSize = 16.sp); if (sub != null) Text(sub, color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp, modifier = Modifier.padding(top = 2.dp)) }
        trailing?.invoke() ?: if (onClick != null) Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.4f)) else Unit
    }
}

@Composable
private fun Toggle(label: String, sub: String? = null, value: Boolean, onChange: (Boolean) -> Unit) =
    Row2(label, sub, { Switch(value, { Haptic.select(); onChange(it) }, colors = IosSwitch) })

@Composable
private fun Choice(label: String, current: String, options: List<Pair<String, String>>, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box { Row2(label, null, { Text(options.firstOrNull { it.first == current }?.second ?: current, color = Theme.light, fontSize = 14.sp) }) { open = true }
        if (open) HoldMenu(options.map { o -> MenuItem(o.second) { onPick(o.first) } }, { open = false }) }
}

@Composable
private fun Header(s: String) = Text(s.uppercase(), color = Theme.text.copy(alpha = 0.5f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 10.dp, start = 4.dp))

@Composable
private fun Group(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color(0xFF1C1C1E)), content = content)
}

@Composable
private fun HubRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, sub: String? = null, red: Boolean = false, chevron: Boolean = true, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 62.dp).tap(onClick = onClick).padding(horizontal = 16.dp, vertical = 11.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.size(34.dp).clip(CircleShape).background(Theme.surface.copy(alpha = 0.7f)), Alignment.Center) { Icon(icon, null, tint = Theme.light, modifier = Modifier.size(18.dp)) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = if (red) Color(0xFFFF453A) else Theme.text, fontSize = 17.sp)
            if (sub != null) Text(sub, color = Theme.text.copy(alpha = 0.55f), fontSize = 11.sp)
        }
        if (chevron) Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp))
    }
}

@Composable
fun ProfileTab() {
    val p = App.current ?: return
    var confirmOut by remember { mutableStateOf(false) }
    val linked = p.linkedServices.size
    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding().padding(bottom = 0.dp)) {
        Text(t("profile"), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.align(Alignment.CenterHorizontally).padding(top = 14.dp, bottom = 12.dp))
        HorizontalDivider(color = Color.White.copy(alpha = 0.12f))
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(top = 20.dp, bottom = 110.dp), verticalArrangement = Arrangement.spacedBy(30.dp)) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            MascotView(p.avatar, 100.dp)
            Text(p.name, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 6.dp))
            Text(t("switchProfile"), color = Theme.light, fontSize = 17.sp, textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline, modifier = Modifier.padding(top = 4.dp).tap { App.currentID = null })
        }
        Group {
            HubRow(Icons.Filled.Person, t("account"), App.email ?: t("accountSub")) { Nav.page("acct") { b -> AccountPage(b) { confirmOut = true } } }
            HorizontalDivider(Modifier.padding(start = 64.dp), color = Color.White.copy(alpha = 0.08f))
            HubRow(Icons.Filled.AccountBox, t("profile"), t("profileSub")) { Nav.page("prof") { b -> ProfilePage(p.id, b) } }
        }
        Group {
            HubRow(Icons.Filled.Explore, t("contentDiscovery"), tr("Addon, nguồn ngoài, danh mục, tìm kiếm, bộ lọc", "Addons, external sources, catalogs, search, filters")) { Nav.page("content") { b -> ContentPage(b) } }
            HorizontalDivider(Modifier.padding(start = 64.dp), color = Color.White.copy(alpha = 0.08f))
            HubRow(Icons.Filled.Palette, tr("Giao diện", "Appearance"), tr("Cỡ poster, kiểu thẻ, điểm đánh giá", "Poster size, card style, ratings")) { Nav.page("appear") { b -> AppearancePage(b) } }
            HorizontalDivider(Modifier.padding(start = 64.dp), color = Color.White.copy(alpha = 0.08f))
            HubRow(Icons.Outlined.PlayArrow, t("playback"), t("playbackSub")) { Nav.page("play") { b -> PlaybackPage(b) } }
        }
        Group {
            HubRow(Icons.Filled.Sync, tr("Theo dõi và đồng bộ", "Tracking and sync"), t("trackingSub")) { Nav.page("track") { b -> TrackingPage(b) } }
        }
        Group {
            HubRow(Icons.Outlined.ArrowCircleDown, tr("Tải xuống và bộ nhớ", "Downloads and storage"), tr("Tải xuống, xoá bộ nhớ đệm, đặt lại trang chủ", "Downloads, clear cache, reset home")) { Nav.page("adv") { b -> AdvancedPage(b) } }
            HorizontalDivider(Modifier.padding(start = 64.dp), color = Color.White.copy(alpha = 0.08f))
            HubRow(Icons.Outlined.Info, t("about")) { Nav.page("about") { b -> Page(t("about"), b) { Row2("Orbo", "${BuildConfig.VERSION_NAME} · build ${BuildConfig.BUILD_NUMBER}") } } }
        }
        }
    }
    if (confirmOut) AlertDialog({ confirmOut = false }, confirmButton = { TextButton({ confirmOut = false; App.scope.launch { App.signOut() } }) { Text(t("signOut"), color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton({ confirmOut = false }) { Text(t("cancel")) } }, title = { Text(t("signOut")) })
}

@Composable
private fun AccountPage(back: () -> Unit, onSignOut: () -> Unit) {
    Page(t("account"), back) {
        Row2(App.email ?: "", null)
        Row2(t("signOut")) { onSignOut() }
    }
}

@Composable
private fun ContentPage(back: () -> Unit) {
    val p = App.current ?: return
    Page(t("contentDiscovery"), back) {
        Group {
            HubRow(Icons.Filled.GridView, t("addons"), "${p.addons.size} addon") { Nav.page("addons") { b -> AddonsPage(b) } }
            HorizontalDivider(Modifier.padding(start = 64.dp), color = Color.White.copy(alpha = 0.08f))
            HubRow(Icons.Filled.ViewList, t("catalogs"), t("catalogsSub")) { Nav.page("cats") { b -> CatalogsPage(b) } }
            HorizontalDivider(Modifier.padding(start = 64.dp), color = Color.White.copy(alpha = 0.08f))
            HubRow(Icons.Filled.VisibilityOff, t("hiddenTitles"), "${p.hidden.size}") { Nav.page("hidden") { b -> HiddenPage(b) } }
            HorizontalDivider(Modifier.padding(start = 64.dp), color = Color.White.copy(alpha = 0.08f))
            HubRow(Icons.Filled.History, tr("Lịch sử xem", "Watch history"), tr("${p.history.size} mục", "${p.history.size} items")) { Nav.page("hist") { b -> HistoryPage(b) } }
        }
    }
}

@Composable
private fun AppearancePage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(tr("Giao diện", "Appearance"), back) {
        Choice(t("posterSize"), p.posterScale.toString(), listOf(1.05, 1.2, 1.4).map { it.toString() to "×$it" }) { v -> App.edit(p.id) { it.posterScale = v.toDouble() } }
        Choice(t("continueStyle"), if (p.continuePortrait) "p" else "l", listOf("p" to t("portraitCard"), "l" to t("landscapeCard"))) { v -> App.edit(p.id) { it.continuePortrait = v == "p" } }
        Toggle(t("showTitles"), null, App.prefs.getBoolean("showTitles", false)) { v -> App.prefs.edit().putBoolean("showTitles", v).apply(); App.bump() }
    }
}

@Composable
private fun HistoryPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(tr("Lịch sử xem", "Watch history"), back) {
        if (p.history.isEmpty()) Text(t("empty"), color = Theme.text.copy(alpha = 0.6f))
        p.history.forEach { h -> Row2(h.name, if (h.completed) "✓" else "${(h.progress * 100).toInt()}%") { Nav.open(Meta(h.imdb, h.type, h.name, h.poster)) } }
    }
}

@Composable
fun ProfileEditStandalone(id: String, onDone: () -> Unit) { Box(Modifier.fillMaxSize().background(Theme.bg)) { ProfilePage(id, onDone) } }

@Composable
fun ProfilePage(id: String, back: () -> Unit) {
    val p = App.profiles.firstOrNull { it.id == id }.also { App.rev } ?: return
    var name by remember { mutableStateOf(p.name) }; var pinSheet by remember { mutableStateOf(false) }; var confirmDel by remember { mutableStateOf(false) }; var avatar by remember { mutableStateOf(false) }
    Page(t("profile"), { App.edit(id) { it.name = name.ifBlank { it.name } }; back() }) {
        Row(Modifier.fillMaxWidth().tap { avatar = true }, horizontalArrangement = Arrangement.Center) { MascotTile(p.avatar, 96.dp) }
        Row2(t("name"), null, { BasicTextField(name, { name = it }, textStyle = TextStyle(color = Color.White, fontSize = 16.sp), cursorBrush = SolidColor(Color.White), singleLine = true, modifier = Modifier.widthIn(min = 80.dp, max = 180.dp)) })
        Choice(t("language"), p.language, Langs.all.map { it.code to it.name }) { App.changeLanguage(id, it) }
        Toggle(t("kidProfile"), null, p.kid) { v -> App.edit(id) { it.kid = v }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveMaxAge(tk, if (v) p.kidMaxAge else null) } } }
        if (p.kid) Choice(t("kidAge"), p.kidMaxAge.toString(), listOf("7" to t("age7"), "12" to t("age12"), "16" to t("age16"))) { v -> App.edit(id) { it.kidMaxAge = v.toInt() }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveMaxAge(tk, v.toInt()) } } }
        Row2(if (p.pin != null) t("changePin") else t("setPin"), if (p.pin != null) t("pinSet") else null) { pinSheet = true }
        if (p.pin != null) Row2(t("removePin")) { App.edit(id) { it.pin = null } }
        Header(t("subtitles"))
        SubLangs(p)
        if (App.profiles.size > 1) Row2(t("deleteProfile"), t("deleteProfileNote")) { confirmDel = true }
    }
    if (pinSheet) PinFlowSheet(p.pin, { pinSheet = false }) { v -> App.edit(id) { it.pin = v }; pinSheet = false }
    if (avatar) AvatarPicker(p.avatar, { avatar = false }) { v -> App.edit(id) { it.avatar = v }; avatar = false }
    if (confirmDel) AlertDialog({ confirmDel = false }, confirmButton = { TextButton({ confirmDel = false; App.deleteProfile(id); back() }) { Text(t("delete"), color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton({ confirmDel = false }) { Text(t("cancel")) } }, title = { Text(t("deleteProfile")) }, text = { Text(t("deleteProfileNote")) })
}

@Composable
private fun SubLangs(p: Prof) {
    val list = p.subPriority
    var add by remember { mutableStateOf(false) }
    list.forEachIndexed { i, c -> Row2("${i + 1}. " + Langs.name(c), null, { Icon(Icons.Filled.Close, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.tap { App.edit(p.id) { x -> x.preferredSubs = list.filter { it != c } } }) }) }
    Box { Row2(t("addLanguage"), null, { Icon(Icons.Filled.Add, null, tint = Theme.light) }) { add = true }
        if (add) HoldMenu(Langs.all.filter { it.code !in list }.take(14).map { l -> MenuItem(l.name) { App.edit(p.id) { x -> x.preferredSubs = list + l.code } } }, { add = false }) }
}

@Composable
fun CatalogsPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(t("catalogs"), back) {
        Header(t("homeRows"))
        p.homeRows.forEachIndexed { i, r ->
            val label = when { r.key == "continue" -> t("history"); r.key == "topMovies" -> t("top10MoviesToday"); r.key == "topSeries" -> t("top10SeriesToday"); r.key.startsWith("prov:") -> "Top 10 · " + r.key.removePrefix("prov:"); r.key.startsWith("cat:") -> r.key.removePrefix("cat:").substringBefore("|").let { _ -> r.key.substringAfter("|").replace("|", " · ") }; else -> r.key }
            Toggle(label, null, r.on) { v -> App.edit(p.id) { x -> x.homeRows = x.homeRows.map { if (it.key == r.key) it.copy(on = v) else it } }; App.reloadTick++ }
        }
        Header(t("contentFilters"))
        Toggle(t("onlyReleased"), t("onlyReleasedDesc"), p.onlyReleased) { v -> App.edit(p.id) { it.onlyReleased = v }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveFlags(tk, v) } }; App.reloadTick++ }
        Toggle(t("showType"), null, p.showTypeSuffix) { v -> App.edit(p.id) { it.showTypeSuffix = v }; App.reloadTick++ }
        Toggle(t("showTitles"), null, App.prefs.getBoolean("showTitles", false)) { v -> App.prefs.edit().putBoolean("showTitles", v).apply(); App.bump() }
        Choice(t("continueStyle"), if (p.continuePortrait) "p" else "l", listOf("p" to t("portraitCard"), "l" to t("landscapeCard"))) { v -> App.edit(p.id) { it.continuePortrait = v == "p" } }
        Choice(t("posterSize"), p.posterScale.toString(), listOf(1.05, 1.2, 1.4).map { it.toString() to "×$it" }) { v -> App.edit(p.id) { it.posterScale = v.toDouble() } }
        Row2(t("resetHomeRows")) { App.edit(p.id) { it.homeRows = HomeRow.defaults }; App.reloadTick++ }
    }
}

@Composable
fun AddonsPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    var url by remember { mutableStateOf("") }; var busy by remember { mutableStateOf(false) }; var err by remember { mutableStateOf(false) }
    Page(t("addons"), back) {
        p.addons.forEach { a ->
            Row2(a.name, if (a.isCinesense) tr("Cinesense — mặc định", "Cinesense — default") else a.base, {
                if (!a.builtin || a.isCinesense.not() && a.id != "org.stremio.opensubtitlesv3") Icon(Icons.Filled.Delete, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.tap { App.mutate { x -> x.addons = x.addons.filter { it.base != a.base } } })
                Spacer(Modifier.width(10.dp)); Switch(!a.disabled, { v -> App.mutate { x -> x.addons = x.addons.map { if (it.base == a.base) it.copy(disabled = !v) else it } } }, colors = IosSwitch)
            })
        }
        Header(t("addAddon"))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.weight(1f)) { FieldBox("https://…/manifest.json", url, { url = it; err = false }) }
            Capsule(if (busy) "…" else t("add")) { if (!busy && url.isNotBlank()) { busy = true; App.scope.launch { err = !App.addAddon(url.trim()); busy = false; if (!err) url = "" } } }
        }
        if (err) Text(t("errGeneric"), color = Color(0xFFFF6B6B), fontSize = 13.sp)
    }
}

@Composable
fun PlaybackPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    val s = p.stream
    fun set(f: (StreamPrefs) -> StreamPrefs) = App.edit(p.id) { it.stream = f(it.stream) }
    Page(t("playback"), back) {
        Header(t("streamSelection"))
        Choice(t("autoSelect"), s.mode, listOf("manual" to t("modeManual"), "first" to t("modeFirst"), "highest" to t("modeHighest"), "regex" to t("modeRegex"))) { v -> set { it.copy(mode = v) } }
        if (s.mode == "regex") Row2(t("regexPattern"), null, { BasicTextField(s.regex, { v -> set { it.copy(regex = v) } }, textStyle = TextStyle(color = Color.White, fontSize = 15.sp), cursorBrush = SolidColor(Color.White), singleLine = true, modifier = Modifier.widthIn(min = 80.dp, max = 180.dp)) })
        Toggle(t("fallbackOpt"), null, s.fallback) { v -> set { it.copy(fallback = v) } }
        Choice(t("selTimeout"), s.timeout.toInt().toString(), listOf("2", "3", "5", "8", "12").map { it to "$it s" }) { v -> set { it.copy(timeout = v.toDouble()) } }
        Choice(t("scopeOpt"), s.scope, listOf("all" to t("scopeAll"), "movies" to t("scopeMovies"), "series" to t("scopeSeries"))) { v -> set { it.copy(scope = v) } }
        Toggle(t("reuseLast"), t("reuseLastDesc"), s.reuseLast) { v -> set { it.copy(reuseLast = v) } }
        Toggle(t("p2p"), t("p2pDesc"), s.allowP2P) { v -> set { it.copy(allowP2P = v) } }
        Header(t("player"))
        Choice(t("player"), App.prefs.getString("player", "internal") ?: "internal", listOf("internal" to "Orbo", "vlc" to "VLC", "mx" to "MX Player", "mxpro" to "MX Player Pro")) { v -> App.prefs.edit().putString("player", v).apply(); App.bump() }
        Header(t("subtitles"))
        Toggle(t("autoSubs"), t("autoSubsDesc"), p.autoSubs) { v -> App.edit(p.id) { it.autoSubs = v } }
        Toggle(t("onlyPreferredSubs"), t("onlyPreferredSubsDesc"), p.onlyPreferredSubs) { v -> App.edit(p.id) { it.onlyPreferredSubs = v } }
        Toggle(t("preferLoose"), t("preferLooseDesc"), p.preferLooseSubs) { v -> App.edit(p.id) { it.preferLooseSubs = v } }
        Text(t("subPriority"), color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp)
        SubLangs(p)
    }
}

@Composable
fun TrackingPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(t("tracking"), back) {
        Text(t("trackingNote"), color = Theme.text.copy(alpha = 0.6f), fontSize = 13.sp)
        listOf("trakt" to t("traktDesc"), "simkl" to t("simklDesc")).forEach { (k, d) ->
            Row2(k.replaceFirstChar { it.uppercase() }, if (k in p.linkedServices) t("connected") else d, { Text(t("comingSoon"), color = Theme.light, fontSize = 12.sp) })
        }
    }
}

@Composable
fun HiddenPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(t("hiddenTitles"), back) {
        if (p.hidden.isEmpty()) Text(t("noHidden"), color = Theme.text.copy(alpha = 0.6f))
        p.hidden.forEach { h -> Row2(h.name, null, { Text(t("unhide"), color = Theme.light, modifier = Modifier.tap { App.unhide(h.id) }) }) }
    }
}

@Composable
fun AdvancedPage(back: () -> Unit) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    Page(t("advanced"), back) {
        Row2(t("clearCache")) { App.scope.launch(Dispatchers.IO) { Net.clearAll(); withContext(Dispatchers.Main) { App.reloadTick++; App.showToast(t("scanDone")) } } }
        Row2(t("about"), "Orbo ${BuildConfig.VERSION_NAME} · build ${BuildConfig.BUILD_NUMBER}")
    }
}


val IosSwitch @Composable get() = androidx.compose.material3.SwitchDefaults.colors(checkedTrackColor = androidx.compose.ui.graphics.Color(0xFF34C759), checkedThumbColor = androidx.compose.ui.graphics.Color.White, checkedBorderColor = androidx.compose.ui.graphics.Color(0xFF34C759))
