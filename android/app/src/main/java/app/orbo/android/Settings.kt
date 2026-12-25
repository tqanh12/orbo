package app.orbo.android

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.ui.draw.alpha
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.zIndex
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*


// ---------------------------------------------------------------- primitives (iOS "inset grouped" look)
private val CardBg = Color(0xFF1C1C1E)

/** Verify an MDBList API key against a known title (same check as iOS). */
suspend fun checkMdbKey(key: String): Boolean {
    val enc = android.net.Uri.encode(key)
    val j = Net.getJson("https://api.mdblist.com/imdb/movie/tt0111161?apikey=$enc", fresh = true) ?: return false
    return !j.has("error") && j.has("ratings")
}

@Composable
fun Page(title: String, back: () -> Unit, pinned: (@Composable () -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val sc = rememberScrollState()
    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding()) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).height(44.dp), Alignment.Center) {
            Box(Modifier.align(Alignment.CenterStart).size(36.dp).clip(CircleShape).background(Color(0xFF3A3A3C).copy(alpha = 0.75f)).tap { back() }, Alignment.Center) { Icon(Icons.Filled.ChevronLeft, null, tint = Color.White, modifier = Modifier.size(26.dp)) }
            Text(title, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 56.dp))
        }
        HorizontalDivider(color = Color.White.copy(alpha = if (sc.value > 4) 0.12f else 0f))
        if (pinned != null) Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) { pinned() }
        Column(Modifier.weight(1f).verticalScroll(sc).padding(horizontal = 16.dp).padding(top = 10.dp, bottom = 90.dp), verticalArrangement = Arrangement.spacedBy(22.dp), content = content)
    }
}

class SectScope { val items = mutableListOf<@Composable () -> Unit>(); fun row(c: @Composable () -> Unit) { items.add(c) } }

/** One inset-grouped card; optional grey header above and footnote below (outside the card, sentence case). */
@Composable
internal fun Sect(header: String? = null, footer: String? = null, card: Boolean = false, content: SectScope.() -> Unit) {
    App.rev   // re-run the rows when any setting changes (content lambdas are memoised)
    val sc = SectScope().also(content)
    if (sc.items.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        if (header != null) Text(header, color = Theme.text.copy(alpha = 0.55f), fontSize = 13.sp, modifier = Modifier.padding(start = 16.dp))
        val shape = if (sc.items.size == 1 && !card) CircleShape else GlassCardShape   // 1-row cards are pills, multi-row cards rounder (matches iOS)
        Column(Modifier.fillMaxWidth().clip(shape).background(CardBg)) {
            sc.items.forEachIndexed { i, r -> if (i > 0) HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = Color.White.copy(alpha = 0.09f)); r() }
        }
        if (footer != null) Text(footer, color = Theme.text.copy(alpha = 0.5f), fontSize = 12.sp, lineHeight = 15.sp, modifier = Modifier.padding(horizontal = 16.dp))
    }
}

@Composable
internal fun Row2(label: String, sub: String? = null, trailing: (@Composable () -> Unit)? = null, red: Boolean = false, onClick: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).let { if (onClick != null) it.tap(onClick = onClick) else it }.padding(horizontal = 16.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) { Text(label, color = if (red) Color(0xFFFF453A) else Color.White, fontSize = 16.sp); if (sub != null) Text(sub, color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp, lineHeight = 15.sp) }
        trailing?.invoke() ?: if (onClick != null && !red) Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp)) else Unit
    }
}

@Composable
private fun Toggle(label: String, sub: String? = null, value: Boolean, onChange: (Boolean) -> Unit) {
    var v by remember(value) { mutableStateOf(value) }   // switch shows the tap immediately, whatever recomposes the page
    Row2(label, sub, { Switch(v, { Haptic.select(); v = it; onChange(it) }, colors = AccentSwitch) })
}

@Composable
private fun Choice(label: String, current: String, options: List<Pair<String, String>>, sub: String? = null, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box { Row2(label, sub, { Text(options.firstOrNull { it.first == current }?.second ?: current, color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp); Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp)) }) { open = true }
        if (open) HoldMenu(options.map { o -> MenuItem(o.second) { onPick(o.first) } }, { open = false }) }
}

@Composable
private fun Segmented(options: List<Pair<String, String>>, currentIn: String, onPick: (String) -> Unit) {
    var current by remember(currentIn) { mutableStateOf(currentIn) }
    Row(Modifier.fillMaxWidth().padding(8.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.08f)).padding(2.dp)) {
        options.forEach { (k, l) -> Box(Modifier.weight(1f).clip(CircleShape).background(if (k == current) Color(0xFF636366) else Color.Transparent).tap { Haptic.select(); current = k; onPick(k) }.padding(vertical = 7.dp), Alignment.Center) { Text(l, color = Color.White, fontSize = 14.sp, fontWeight = if (k == current) FontWeight.SemiBold else FontWeight.Normal) } }
    }
}

@Composable
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
private fun SliderRow(label: String, valueText: String, value: Float, range: ClosedFloatingPointRange<Float>, steps: Int = 0, onChange: (Float) -> Unit) {
    var local by remember { mutableFloatStateOf(value) }; var dragging by remember { mutableStateOf(false) }
    LaunchedEffect(value) { if (!dragging) local = value }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Row { Text(label, color = Color.White, fontSize = 16.sp, modifier = Modifier.weight(1f)); Text(valueText, color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp) }
        androidx.compose.material3.Slider(local, modifier = Modifier.padding(horizontal = 4.dp), onValueChange = { dragging = true; local = it; onChange(it) }, onValueChangeFinished = { dragging = false }, valueRange = range, steps = steps,
            thumb = { Box(Modifier.size(width = 14.dp, height = 22.dp).clip(CircleShape).background(Color.White)) },
            track = { st -> val fr = ((st.value - range.start) / (range.endInclusive - range.start)).coerceIn(0f, 1f)
                Box(Modifier.fillMaxWidth().height(5.dp).clip(CircleShape).background(Color(0xFF39393D))) { Box(Modifier.fillMaxWidth(fr).fillMaxHeight().background(Theme.light)) } })
    }
}

@Composable
private fun HubRow(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, sub: String? = null, red: Boolean = false, chevron: Boolean = true, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 62.dp).tap(onClick = onClick).padding(horizontal = 16.dp, vertical = 11.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.size(34.dp).clip(CircleShape).background(Theme.surface.copy(alpha = 0.7f)), Alignment.Center) { Icon(icon, null, tint = Theme.light, modifier = Modifier.size(17.dp)) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = if (red) Color(0xFFFF453A) else Theme.text, fontSize = 17.sp)
            if (sub != null) Text(sub, color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp, lineHeight = 15.sp)
        }
        if (chevron) Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp))
    }
}

private fun SectScope.hub(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, sub: String? = null, red: Boolean = false, chevron: Boolean = true, onClick: () -> Unit) = row { HubRow(icon, title, sub, red = red, chevron = chevron, onClick = onClick) }

private fun pref(k: String, d: Boolean) = App.prefs.getBoolean(k, d)
private fun setPref(k: String, v: Boolean) { App.prefs.edit().putBoolean(k, v).apply(); App.bump() }

// ---------------------------------------------------------------- Profile tab (hub, mirrors iOS profileHome)
@Composable
fun ProfileTab() {
    val p = App.current ?: return; App.rev
    var confirmOut by remember { mutableStateOf(false) }
    val linked = Trackers.linkedCount(p.id)
    Column(Modifier.fillMaxSize().background(Theme.bg).statusBarsPadding()) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 110.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(22.dp)) {
            Text(t("profile"), color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.ExtraBold, modifier = Modifier.fillMaxWidth().padding(start = 4.dp))
            Row(Modifier.fillMaxWidth().clip(GlassCardShape).background(GlassC.card.copy(alpha = 0.92f)).glassRim(GlassCardShape, 0.08f).padding(horizontal = 16.dp, vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                MascotView(p.avatar, 64.dp)
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(p.name, color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                    App.email?.takeIf { it.isNotBlank() }?.let { Text(it, color = Theme.text.copy(alpha = 0.6f), fontSize = 13.sp) }
                    Text(t("switchProfile"), color = GlassC.blue, fontSize = 15.sp, modifier = Modifier.padding(top = 2.dp).tap { App.currentID = null })
                }
            }
            Sect {
                hub(Icons.Filled.Settings, t("settings"), tr("Hồ sơ, giao diện, phát video, theo dõi", "Profile, appearance, playback, tracking")) { Nav.page("sset") { b -> SettingsHubPage(b) } }
                hub(Icons.Outlined.GridView, t("addons"), tr("%d addon · nguồn phim, phụ đề, danh mục".format(p.addons.size), "${p.addons.size} addon · sources, subtitles, catalogs")) { Nav.page("addons") { b -> AddonsPage(b) } }
                hub(Icons.Filled.Sync, tr("Theo dõi và đồng bộ", "Tracking and sync"), tr("Đã kết nối %d/4 · Trakt, Simkl, MDBList, WeTrakr".format(linked), "Connected ${linked}/4 · Trakt, Simkl, MDBList, WeTrakr")) { Nav.page("track") { b -> TrackingPage(b) } }
            }
            Sect {
                hub(Icons.Outlined.Schedule, tr("Lịch sử xem", "Watch history"), tr("%d mục".format(p.history.size), "${p.history.size} items")) { Nav.page("hist") { b -> HistoryPage(b) } }
                hub(Icons.Outlined.VisibilityOff, t("hiddenTitles"), p.hidden.size.toString()) { Nav.page("hid2") { b -> HiddenPage(b) } }
            }
            Sect {
                hub(Icons.Filled.Logout, t("signOut"), App.email, red = true, chevron = false) { confirmOut = true }
            }
        }
    }
    if (confirmOut) AlertDialog({ confirmOut = false }, confirmButton = { TextButton({ confirmOut = false; App.scope.launch { App.signOut() } }) { Text(t("signOut"), color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton({ confirmOut = false }) { Text(t("cancel")) } }, title = { Text(t("signOut")) })
}

/** The full settings list behind the hub's "Settings" row (iOS settingsHub). */
@Composable
private fun SettingsHubPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    var confirmOut by remember { mutableStateOf(false) }
    Page(t("settings"), back) {
        Sect {
            hub(Icons.Filled.Person, t("account"), App.email ?: t("accountSub")) { Nav.page("acct") { b -> AccountPage(b) { confirmOut = true } } }
            hub(Icons.Outlined.AccountBox, t("profile"), t("profileSub")) { Nav.page("prof") { b -> ProfilePage(p.id, b) } }
        }
        Sect {
            hub(Icons.Outlined.Explore, t("contentDiscovery"), tr("Addon, nguồn ngoài, danh mục, tìm kiếm, bộ lọc", "Addons, external sources, catalogs, search, filters")) { Nav.page("content") { b -> ContentPage(b) } }
            hub(Icons.Outlined.Palette, tr("Giao diện", "Appearance"), tr("Cỡ poster, kiểu thẻ, điểm đánh giá", "Poster size, card style, ratings")) { Nav.page("appear") { b -> AppearancePage(b) } }
            hub(Icons.Outlined.PlayArrow, t("playback"), t("playbackSub")) { Nav.page("play") { b -> PlaybackPage(b) } }
        }
        Sect {
            hub(Icons.Filled.Sync, tr("Theo dõi và đồng bộ", "Tracking and sync"), tr("Trakt và Simkl", "Trakt and Simkl")) { Nav.page("track") { b -> TrackingPage(b) } }
            hub(Icons.Outlined.Notifications, t("notifications"), t("notificationsSub")) { Nav.page("notif") { b -> NotificationsPage(b) } }
        }
        Sect {
            hub(Icons.Outlined.ArrowCircleDown, tr("Tải xuống và bộ nhớ", "Downloads and storage"), tr("Tải xuống, xoá bộ nhớ đệm, đặt lại trang chủ", "Downloads, clear cache, reset home")) { Nav.page("adv") { b -> AdvancedPage(b) } }
            hub(Icons.Outlined.Info, t("about")) { Nav.page("about") { b -> AboutPage(b) } }
        }
    }
    if (confirmOut) AlertDialog({ confirmOut = false }, confirmButton = { TextButton({ confirmOut = false; App.scope.launch { App.signOut() } }) { Text(t("signOut"), color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton({ confirmOut = false }) { Text(t("cancel")) } }, title = { Text(t("signOut")) })
}

@Composable
private fun AccountPage(back: () -> Unit, onSignOut: () -> Unit) {
    Page(t("account"), back) {
        Sect {
            row { Row2(t("email"), null, { Text(App.email ?: "-", color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp) }) }
            row { Row2("Sync", null, { Text(if (Backend.access != null) "Supabase" else t("localOnly"), color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp) }) }
            row { Row2(t("profile"), null, { Text("${App.profiles.size}/5", color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp) }) }
        }
        if (Backend.configured && App.email != null) Sect {
            row { Row2(tr("Thiết bị đã đăng nhập", "Signed-in devices")) { Nav.page("devices") { b -> DevicesPage(b) } } }
            row { Row2(tr("Đổi mật khẩu", "Change password")) { Nav.page("password") { b -> PasswordPage(b) } } }
        }
        Sect { row { Row2(t("signOut"), red = true) { onSignOut() } } }
    }
}

/** Account → Signed-in devices (APP_SPEC 9.10). Loads when opened; no polling. */
@Composable
private fun DevicesPage(back: () -> Unit) {
    var items by remember { mutableStateOf<List<SignedInDevice>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var confirm by remember { mutableStateOf<SignedInDevice?>(null) }
    var confirmAll by remember { mutableStateOf(false) }
    var tick by remember { mutableIntStateOf(0) }
    LaunchedEffect(tick) {
        try { Devices.hello(); items = Devices.list(); error = null }
        catch (e: Throwable) { error = if ((e as? AuthException)?.kind == AuthFail.Unavailable) tr("Danh sách thiết bị chưa được bật trên máy chủ.", "The device list isn't enabled on the server yet.") else App.authMessage(e) }
    }
    Page(tr("Thiết bị đã đăng nhập", "Signed-in devices"), back) {
        val list = items
        when {
            error != null -> Sect { row { Row2(error!!) { tick++ } } }
            list == null -> Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) { CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(24.dp)) }
            else -> {
                Sect(footer = tr("Thiết bị bị đăng xuất sẽ thoát trong vòng 1 giờ.", "A signed-out device is logged out within an hour.")) {
                    list.forEach { d -> row {
                        Row(Modifier.fillMaxWidth().heightIn(min = 62.dp).padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            val icon = when (d.kind) { "tvos", "androidtv" -> Icons.Filled.Tv; "web" -> Icons.Filled.Language; "ipados" -> Icons.Filled.TabletMac; else -> Icons.Filled.PhoneAndroid }
                            Box(Modifier.size(34.dp).clip(CircleShape).background(Theme.surface.copy(alpha = 0.7f)), Alignment.Center) { Icon(icon, null, tint = Theme.light, modifier = Modifier.size(17.dp)) }
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                                Text(d.title, color = Theme.text, fontSize = 16.sp)
                                d.app?.let { Text(it, color = Theme.text.copy(alpha = 0.55f), fontSize = 12.sp) }
                                Text(if (d.current) tr("Thiết bị này", "This device") else tr("Hoạt động ", "Active ") + Devices.ago(d.lastActive), color = if (d.current) Theme.light else Theme.text.copy(alpha = 0.55f), fontSize = 12.sp)
                            }
                            if (!d.current) Text(tr("Đăng xuất", "Sign out"), color = Color(0xFFFF453A), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.clip(CircleShape).tap { confirm = d }.padding(8.dp))
                        }
                    } }
                }
                Sect { row { Row2(tr("Đăng xuất mọi thiết bị", "Sign out of all devices"), red = true) { confirmAll = true } } }
            }
        }
    }
    confirm?.let { d -> AlertDialog({ confirm = null },
        confirmButton = { TextButton({ confirm = null; App.scope.launch {
            try { Devices.logout(d.id); items = items?.filterNot { it.id == d.id }; Haptic.success() } catch (e: Throwable) { error = App.authMessage(e) } } }) { Text(tr("Đăng xuất", "Sign out"), color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton({ confirm = null }) { Text(t("cancel")) } }, title = { Text(tr("Đăng xuất ${d.title}?", "Sign out ${d.title}?")) }) }
    if (confirmAll) AlertDialog({ confirmAll = false },
        confirmButton = { TextButton({ confirmAll = false; App.scope.launch {
            try { Backend.signOutScope("global"); App.signOut() } catch (e: Throwable) { error = App.authMessage(e) } } }) { Text(tr("Đăng xuất mọi thiết bị", "Sign out of all devices"), color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton({ confirmAll = false }) { Text(t("cancel")) } }, title = { Text(tr("Đăng xuất mọi thiết bị, kể cả thiết bị này?", "Sign out of every device, this one included?")) })
}

/** Account → Change password (APP_SPEC 9.10). Google accounts can set one here to sign in with email too. */
@Composable
private fun PasswordPage(back: () -> Unit) {
    var pw by remember { mutableStateOf("") }; var pw2 by remember { mutableStateOf("") }
    var others by remember { mutableStateOf(true) }; var busy by remember { mutableStateOf(false) }; var error by remember { mutableStateOf<String?>(null) }
    val valid = pw.length >= 6 && pw == pw2
    Page(tr("Đổi mật khẩu", "Change password"), back) {
        Sect(footer = if (pw2.isNotEmpty() && pw != pw2) tr("Hai mật khẩu không khớp.", "The passwords don't match.") else tr("Ít nhất 6 ký tự.", "At least 6 characters.")) {
            listOf(tr("Mật khẩu mới", "New password") to 0, tr("Nhập lại mật khẩu mới", "Confirm new password") to 1).forEach { (hint, i) -> row {
                val v = if (i == 0) pw else pw2
                BasicTextField(v, { if (i == 0) pw = it else pw2 = it; error = null }, singleLine = true, textStyle = TextStyle(color = Color.White, fontSize = 16.sp), cursorBrush = SolidColor(Color.White), modifier = Modifier.fillMaxWidth().padding(16.dp, 14.dp),
                    visualTransformation = TightMask,
                    keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Password),
                    decorationBox = { f -> if (v.isEmpty()) Text(hint, color = Color.White.copy(alpha = 0.4f), fontSize = 16.sp); f() })
            } }
        }
        Sect(footer = tr("Các thiết bị khác phải đăng nhập lại bằng mật khẩu mới.", "Other devices have to sign in again with the new password.")) {
            row { Toggle(tr("Đăng xuất các thiết bị khác", "Sign out of other devices"), value = others) { others = it } }
        }
        error?.let { e -> Text(e, color = Color(0xFFFF453A), fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp)) }
        Sect { row { Row2(if (busy) tr("Đang lưu…", "Saving…") else tr("Lưu mật khẩu", "Save password"), trailing = { }) {
            if (busy || !valid) return@Row2
            busy = true
            App.scope.launch {
                try {
                    Backend.changePassword(pw)
                    if (others) runCatching { Backend.signOutScope("others") }
                    App.showToast(tr("Đã đổi mật khẩu", "Password changed")); back()
                } catch (e: Throwable) { error = App.authMessage(e) } finally { busy = false }
            }
        } } }
    }
}

@Composable
private fun NotificationsPage(back: () -> Unit) {
    Page(t("notifications"), back) {
        Sect(footer = t("notificationsSub")) {
            row { Toggle(tr("Tập mới", "New episodes"), null, pref("notifEpisodes", true)) { setPref("notifEpisodes", it) } }
            row { Toggle(tr("Phim hot", "Hot movies"), null, pref("notifHot", false)) { setPref("notifHot", it) } }
        }
        val c = LocalContext.current
        val launcher = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { ok -> if (ok) sendTestNotification(c) }
        Sect { row { Row2(tr("Gửi thông báo thử", "Send test notification"), null, { Icon(Icons.Outlined.Notifications, null, tint = Theme.light, modifier = Modifier.size(20.dp)) }) {
            if (android.os.Build.VERSION.SDK_INT >= 33 && androidx.core.content.ContextCompat.checkSelfPermission(c, android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) launcher.launch(android.Manifest.permission.POST_NOTIFICATIONS) else sendTestNotification(c) } } }
    }
}

@Composable
private fun AboutPage(back: () -> Unit) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    Page(t("about"), back) {
        Sect {
            row { Row2("Orbo", null, { Text("${BuildConfig.VERSION_NAME} (${BuildConfig.BUILD_NUMBER})", color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp) }) }
            row { Row2(t("player"), null, { Text("Media3 ExoPlayer", color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp) }) }
            row { Row2("GitHub", null, { Icon(Icons.Filled.OpenInNew, null, tint = Theme.light, modifier = Modifier.size(18.dp)) }) { runCatching { ctx.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("https://github.com/tqanh12/orbo")).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) } } }
        }
    }
}

@Composable
private fun ContentPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(t("contentDiscovery"), back) {
        Sect {
            row { HubRow(Icons.Outlined.Extension, t("addons")) { Nav.page("addons") { b -> AddonsPage(b) } } }
            row { HubRow(Icons.Outlined.Storage, tr("Nguồn ngoài (Jellyfin, Emby, Plex, file)", "External sources (Jellyfin, Emby, Plex, files)")) { Nav.page("sources") { b -> SourcesPage(b) } } }
            row { HubRow(Icons.Outlined.Bolt, "Debrid") { Nav.page("debrid") { b -> DebridPage(b) } } }
            row { HubRow(Icons.Outlined.GridView, t("catalogs")) { Nav.page("cats") { b -> CatalogsPage(b) } } }
            row { HubRow(Icons.Outlined.Search, t("searchSources")) { Nav.page("srows") { b -> SearchRowsPage(b) } } }
        }
        Sect(t("contentFilters")) {
            row { Toggle(t("onlyReleased"), t("onlyReleasedDesc"), p.onlyReleased) { v -> App.edit(p.id) { it.onlyReleased = v }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveFlags(tk, v) } }; App.reloadTick++ } }
        }
        Sect {
            row { Row2(t("hiddenTitles"), null, { Text("${p.hidden.size}", color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp); Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp)) }) { Nav.page("hidden") { b -> HiddenPage(b) } } }
            row { Row2(tr("Lịch sử xem", "Watch history"), null, { Text("${p.history.size}", color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp); Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp)) }) { Nav.page("hist") { b -> HistoryPage(b) } } }
        }
    }
}

@Composable
private fun AppearancePage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    val key = App.prefs.getString("mdblistKey", "") ?: ""
    var mdb by remember { mutableStateOf(key) }
    var mdbChecking by remember { mutableStateOf(false) }
    var mdbValid by remember { mutableStateOf(false) }
    LaunchedEffect(mdb) {
        val k = mdb.trim()
        if (k.isEmpty()) { mdbValid = false; mdbChecking = false; return@LaunchedEffect }
        mdbChecking = true; kotlinx.coroutines.delay(500)   // debounce
        mdbValid = checkMdbKey(k); mdbChecking = false
    }
    Page(tr("Giao diện", "Appearance"), back) {
        Sect(t("posterSize")) { row { Segmented(listOf("1.05" to "S", "1.2" to "M", "1.4" to "L"), p.posterScale.toString()) { v -> App.edit(p.id) { it.posterScale = v.toDouble() } } } }
        Sect {
            row { Toggle(t("showTitles"), null, pref("showTitles", false)) { setPref("showTitles", it) } }
            row { Toggle(t("showType"), null, p.showTypeSuffix) { v -> App.edit(p.id) { it.showTypeSuffix = v }; App.reloadTick++ } }
        }
        Sect(tr("Điểm đánh giá hiển thị", "Ratings shown"), tr("Dùng được không cần key.", "Works without any key.")) { row { Toggle("IMDb", null, pref("rate_imdb", true)) { setPref("rate_imdb", it) } } }
        Sect(tr("Khoá MDBList cho điểm thêm", "MDBList key for more ratings"), tr("Thêm điểm Rotten Tomatoes, Metacritic, Trakt, Letterboxd, TMDB cần API key MDBList miễn phí.", "More ratings need a free MDBList API key.")) {
            row { Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                BasicTextField(mdb, { mdb = it; App.prefs.edit().putString("mdblistKey", it.trim()).apply() }, singleLine = true, textStyle = TextStyle(color = Color.White, fontSize = 16.sp), cursorBrush = SolidColor(Color.White), modifier = Modifier.weight(1f), visualTransformation = TightMask,
                    decorationBox = { f -> if (mdb.isEmpty()) Text("MDBList API key", color = Color.White.copy(alpha = 0.4f), fontSize = 16.sp); f() }) } }
            val on = mdbValid   // only enable the toggles once the key is verified against MDBList
            if (mdb.trim().isNotEmpty()) {
                val status = when { mdbChecking -> "… " + tr("Đang kiểm tra key…", "Checking key…"); on -> "✓ " + tr("Key MDBList hợp lệ", "MDBList key valid"); else -> "✗ " + tr("Key MDBList không hợp lệ", "MDBList key not valid") }
                row { Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (mdbChecking) CircularProgressIndicator(Modifier.size(16.dp), Color.White.copy(alpha = 0.6f), strokeWidth = 2.dp)
                    Text(status, color = if (on) Color(0xFF34C759) else Color(0xFFFF6B6B), fontSize = 15.sp)
                } }
            }
            for ((k, n) in listOf("tomatoes" to "Rotten Tomatoes (critics)", "tomatoesaudience" to "Rotten Tomatoes (audience)", "metacritic" to "Metacritic", "trakt" to "Trakt", "letterboxd" to "Letterboxd", "tmdb" to "TMDB"))
                row { Box(Modifier.alpha(if (on) 1f else 0.4f)) { Toggle(n, null, pref("rate_$k", false)) { if (on) setPref("rate_$k", it) } } }
        }
    }
}

@Composable
private fun HistoryPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(tr("Lịch sử xem", "Watch history"), back) {
        if (p.history.isEmpty()) Text(t("empty"), color = Theme.text.copy(alpha = 0.6f), modifier = Modifier.padding(start = 4.dp))
        else Sect { p.history.forEach { h -> row { Row2(h.name, null, { Text(if (h.completed) "✓" else "${(h.progress * 100).toInt()}%", color = Theme.text.copy(alpha = 0.55f), fontSize = 15.sp) }) { Nav.open(Meta(h.imdb, h.type, h.name, h.poster)) } } } }
    }
}

@Composable
fun ProfileEditStandalone(id: String, onDone: () -> Unit) { Box(Modifier.fillMaxSize().background(Theme.bg)) { ProfilePage(id, onDone) } }

@Composable
fun ProfilePage(id: String, back: () -> Unit) {
    val p = App.profiles.firstOrNull { it.id == id }.also { App.rev } ?: return
    var name by remember { mutableStateOf(p.name) }; var pinSheet by remember { mutableStateOf(false) }; var confirmDel by remember { mutableStateOf(false) }; var avatar by remember { mutableStateOf(false) }
    Page(t("profile"), { App.edit(id) { it.name = name.ifBlank { it.name } }; back() }) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            MascotView(p.avatar, 86.dp)
            Row(Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.14f)).tap { avatar = true }.padding(horizontal = 16.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) { Icon(Icons.Filled.Edit, null, tint = Color.White, modifier = Modifier.size(14.dp)); Text(t("edit"), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
        }
        Sect(footer = t("pinNote")) {
            row { Row2(if (p.pin == null) t("setPin") else t("removePin"), null, { Icon(if (p.pin == null) Icons.Outlined.Lock else Icons.Outlined.LockOpen, null, tint = Theme.light, modifier = Modifier.size(20.dp)) }) { if (p.pin == null) pinSheet = true else App.edit(id) { it.pin = null } } }
            if (p.pin != null) row { Row2(t("changePin"), null, { Icon(Icons.Filled.Sync, null, tint = Theme.light, modifier = Modifier.size(20.dp)) }) { pinSheet = true } }
        }
        Sect {
            row { Row2(t("name"), null, { BasicTextField(name, { name = it }, textStyle = TextStyle(color = Theme.text.copy(alpha = 0.7f), fontSize = 16.sp, textAlign = androidx.compose.ui.text.style.TextAlign.End), cursorBrush = SolidColor(Color.White), singleLine = true, modifier = Modifier.widthIn(min = 80.dp, max = 220.dp)) }) }
            row { Choice(t("language"), p.language, Langs.all.map { it.code to it.name }) { App.changeLanguage(id, it) } }
        }
        Sect(t("kidProfile")) {
            row { Toggle(t("kidProfile"), null, p.kid) { v -> App.edit(id) { it.kid = v }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveMaxAge(tk, if (v) p.kidMaxAge else null) } } } }
            if (p.kid) row { Choice(t("kidAge"), p.kidMaxAge.toString(), listOf("7" to t("age7"), "12" to t("age12"), "16" to t("age16"))) { v -> App.edit(id) { it.kidMaxAge = v.toInt() }; p.cinesenseToken?.let { tk -> App.scope.launch(Dispatchers.IO) { Cine.saveMaxAge(tk, v.toInt()) } } } }
        }
        Sect(footer = t("deleteProfileNote")) { row { Row2(t("deleteProfile"), red = true) { confirmDel = true } } }
    }
    if (pinSheet) PinFlowSheet(p.pin, { pinSheet = false }) { v -> App.edit(id) { it.pin = v }; pinSheet = false }
    if (avatar) AvatarPicker(p.avatar, { avatar = false }) { v -> App.edit(id) { it.avatar = v }; avatar = false }
    if (confirmDel) AlertDialog({ confirmDel = false }, confirmButton = { TextButton({ confirmDel = false; App.deleteProfile(id); back() }) { Text(t("delete"), color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton({ confirmDel = false }) { Text(t("cancel")) } }, title = { Text(t("deleteProfile")) }, text = { Text(t("deleteProfileNote")) })
}

private fun SectScope.subLangs(p: Prof, add: Boolean, setAdd: (Boolean) -> Unit) {
    val list = p.subPriority
    // Keep the legacy main/second fields in step, so an emptied list stays empty (APP_SPEC 3.8: empty = every language)
    fun save(x: Prof, l: List<String>) { x.preferredSubs = l; x.primarySub = l.firstOrNull() ?: ""; x.secondarySub = l.getOrNull(1) }
    list.forEachIndexed { i, c -> row { Row2("${i + 1}   " + Langs.name(c), null, {
        if (i > 1) Icon(Icons.Filled.KeyboardArrowUp, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.size(24.dp).tap { App.edit(p.id) { x -> save(x, list.toMutableList().also { l -> l.add(i - 1, l.removeAt(i)) }) } })
        Icon(Icons.Filled.Close, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.size(20.dp).tap { App.edit(p.id) { x -> save(x, list.filter { it != c }) } }) }) } }
    row { Box { Row2(t("addLanguage"), null, { Icon(Icons.Filled.Add, null, tint = Theme.light) }) { setAdd(true) }
        if (add) HoldMenu(Langs.all.filter { it.code !in list }.map { l -> MenuItem(l.name) { App.edit(p.id) { x -> save(x, list + l.code) } } }, { setAdd(false) }) } }
}

@Composable
fun CatalogsPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(t("catalogs"), back) {
        Sect(t("homeRows")) {
            p.homeRows.forEachIndexed { i, r ->
                val label = when { r.key == "continue" -> t("history"); r.key == "topMovies" -> t("top10MoviesToday"); r.key == "topSeries" -> t("top10SeriesToday"); r.key.startsWith("cat:") -> App.catalogRows.firstOrNull { it.key == r.key }?.let { c -> App.catalogLabel(c.cat, p.showTypeSuffix) + "  ·  " + c.addon.name } ?: App.rowLabel(r.key); r.key == "netflixMovies" -> t("top10Movies") + " (Netflix)"; r.key == "netflixSeries" -> t("top10Series") + " (Netflix)"; else -> r.key.removePrefix("prov:").toIntOrNull()?.let { id -> Tmdb.providers.firstOrNull { it.first == id }?.let { pv -> tr("Top 10 · ", "Top 10 · ") + pv.second } } ?: r.key }
                val heroable = r.key.startsWith("cat:") || r.key in listOf("topMovies", "topSeries", "netflixMovies", "netflixSeries")
                // Home leaves a row out while it has (almost) nothing to show; say so here, else the two lists look different
                val empty = r.on && (if (r.key == "continue") p.history.none { !it.completed && it.progress > 0.02 && it.progress < 0.95 } else r.key.startsWith("cat:") && RowMemo.knownCount("${p.id}|${r.key.removePrefix("cat:")}|${App.lang}") in 0..4)
                row { Row2(label, if (empty) tr("Đang trống nên chưa hiện ở trang chủ", "Empty for now, so not on Home") else null, {
                    if (heroable) { val star = r.key in p.heroKeys || (p.heroKeys.isEmpty() && (r.key == "topMovies" || r.key == "topSeries"))
                        Icon(if (star) Icons.Filled.Star else Icons.Outlined.StarBorder, null, tint = if (star) Color(0xFFFFD60A) else Color.Gray, modifier = Modifier.size(22.dp).tap {
                            App.edit(p.id) { x -> val cur = x.heroKeys.ifEmpty { listOf("topMovies", "topSeries") }; x.heroKeys = if (r.key in cur) cur - r.key else cur + r.key }; App.reloadTick++ }) }
                    if (i > 0) Icon(Icons.Filled.KeyboardArrowUp, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.size(24.dp).tap { App.edit(p.id) { x -> x.homeRows = x.homeRows.toMutableList().also { l -> l.add(i - 1, l.removeAt(i)) }; x.rowsCustom = true }; App.reloadTick++ })
                    Switch(r.on, { v -> Haptic.select(); App.edit(p.id) { x -> x.homeRows = x.homeRows.map { if (it.key == r.key) it.copy(on = v) else it }; x.rowsCustom = true }; App.reloadTick++ }, colors = AccentSwitch) }) }
            }
        }
        Text(tr("★ = hàng này đưa vào banner lớn đầu trang chủ. Mặc định: Top 10 phim và Top 10 series (theo bộ lọc “chỉ phim đã ra”).", "★ = this row feeds the big banner on Home. Default: Top 10 movies and Top 10 series (respects the released-only filter)."), color = Color.Gray, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 32.dp, vertical = 6.dp))
    }
}

@Composable
private fun SearchRowsPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    val cats = App.searchCats
    fun save(keys: List<String>, toggle: String? = null, v: Boolean = true) = App.edit(p.id) { x -> x.searchRows = keys.map { k -> HomeRow(k, if (k == toggle) v else (x.searchRows.firstOrNull { it.key == k }?.on ?: true)) } }
    Page(t("searchSources"), back) {
        Sect(footer = t("searchSourcesNote")) {
            cats.forEachIndexed { i, c ->
                row { Row2(App.catalogLabel(c.cat, true), c.addon.name, {
                    if (i > 0) Icon(Icons.Filled.KeyboardArrowUp, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.size(24.dp).tap { save(cats.map { it.key }.toMutableList().also { l -> l.add(i - 1, l.removeAt(i)) }) })
                    Switch(App.searchEnabled(c.key), { v -> Haptic.select(); save(cats.map { it.key }, c.key, v) }, colors = AccentSwitch) }) }
            }
        }
    }
}

@Composable
fun AddonsPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    val ctx = androidx.compose.ui.platform.LocalContext.current
    var url by remember { mutableStateOf("") }; var busy by remember { mutableStateOf(false) }; var err by remember { mutableStateOf(false) }; var delAddon by remember { mutableStateOf<Addon?>(null) }
    Page(t("addons"), back) {
        Sect {
            row { Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                BasicTextField(url, { url = it; err = false }, singleLine = true, textStyle = TextStyle(color = Color.White, fontSize = 16.sp), cursorBrush = SolidColor(Color.White), modifier = Modifier.weight(1f),
                    decorationBox = { f -> if (url.isEmpty()) Text(t("addAddon"), color = Color.White.copy(alpha = 0.4f), fontSize = 16.sp); f() })
                Text(if (busy) "…" else t("add"), color = if (url.isBlank()) Theme.text.copy(alpha = 0.3f) else Theme.light, fontSize = 16.sp, modifier = Modifier.tap { if (!busy && url.isNotBlank()) { busy = true; App.scope.launch { err = !App.addAddon(url.trim()); busy = false; if (!err) url = "" } } })
            } }
            if (err) row { Text(t("errGeneric"), color = Color(0xFFFF6B6B), fontSize = 12.sp, modifier = Modifier.padding(16.dp, 6.dp)) }
        }
        var dragBase by remember { mutableStateOf<String?>(null) }; var dy by remember { mutableFloatStateOf(0f) }
        val heights = remember { mutableMapOf<String, Float>() }
        Sect(footer = t("addonOrderNote")) {
            p.addons.forEachIndexed { i, a ->
                val dragging = dragBase == a.base
                row { Row(Modifier.fillMaxWidth().zIndex(if (dragging) 2f else 0f).graphicsLayer { translationY = if (dragging) dy else 0f }.background(if (dragging) Theme.surface else Color.Transparent).onSizeChanged { heights[a.base] = it.height.toFloat() }.padding(horizontal = 16.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    var logoFailed by remember(a.base, a.logo) { mutableStateOf(false) }
                    Box(Modifier.size(40.dp).clip(RoundedCornerShape(9.dp)).background(Theme.surface), Alignment.Center) {
                        if (!a.logo.isNullOrEmpty() && !logoFailed) OImage(a.logo, Modifier.fillMaxSize().padding(3.dp), maxPx = 120, scale = androidx.compose.ui.layout.ContentScale.Fit, onFailed = { logoFailed = true })
                        else Text(a.name.take(1).uppercase(), color = Theme.light, fontSize = 18.sp, fontWeight = FontWeight.Bold) }
                    Column(Modifier.weight(1f).tapOrHold(onHold = { if (!(a.builtin || a.isCinesense || a.base == Addon.openSubtitles.base)) delAddon = a }, onClick = {}), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(a.name, color = Theme.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(a.about?.takeIf { it.isNotEmpty() } ?: a.provides.joinToString(", "), color = Theme.text.copy(alpha = 0.65f), fontSize = 12.sp, lineHeight = 15.sp, maxLines = 4, overflow = TextOverflow.Ellipsis)
                        Text(a.provides.joinToString(" · "), color = Theme.text.copy(alpha = 0.4f), fontSize = 10.sp)
                    }
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Switch(!a.disabled, { v -> Haptic.select(); App.mutate { x -> x.addons = x.addons.map { if (it.base == a.base) it.copy(disabled = !v) else it } } }, colors = AccentSwitch)
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            if (a.isCinesense) Spacer(Modifier.size(22.dp)) else Icon(Icons.Filled.Settings, null, tint = Theme.light, modifier = Modifier.size(22.dp).tap { runCatching { ctx.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(a.base + "/configure")).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) } })
                            // uninstall (Cane 18/12): visible trash button; built-ins (Cinesense, OpenSubtitles) can't be removed
                            if (!(a.builtin || a.isCinesense || a.base == Addon.openSubtitles.base)) Icon(Icons.Filled.Delete, null, tint = Color(0xFFFF6B6B).copy(alpha = 0.85f), modifier = Modifier.size(22.dp).tap { delAddon = a })
                            Icon(Icons.Filled.Menu, null, tint = Color.White.copy(alpha = 0.45f), modifier = Modifier.size(24.dp).pointerInput(a.base) {
                                detectDragGestures(onDragStart = { Haptic.select(); dragBase = a.base; dy = 0f }, onDragEnd = { dragBase = null; dy = 0f }, onDragCancel = { dragBase = null; dy = 0f }) { ch, d ->
                                    ch.consume(); dy += d.y
                                    val cur = App.current?.addons ?: return@detectDragGestures
                                    val idx = cur.indexOfFirst { it.base == a.base }
                                    val nb = if (dy > 0) cur.getOrNull(idx + 1) else cur.getOrNull(idx - 1)
                                    val h = nb?.let { heights[it.base] } ?: return@detectDragGestures
                                    if (kotlin.math.abs(dy) > h * 0.55f) {
                                        val to = if (dy > 0) idx + 1 else idx - 1
                                        App.mutate { x -> x.addons = x.addons.toMutableList().also { l -> l.add(to, l.removeAt(idx)) } }
                                        dy += if (to > idx) -h else h; Haptic.select()
                                    }
                                }
                            })
                            // if this row is disposed while it owns the drag (a reorder recomposed it), clear it so the highlight can't get stuck
                            DisposableEffect(a.base) { onDispose { if (dragBase == a.base) { dragBase = null; dy = 0f } } }
                            // hard safety: if the profile changed (logout/switch) mid-drag, drop the highlight
                            DisposableEffect(p.id) { onDispose { if (dragBase != null) { dragBase = null; dy = 0f } } }
                        }
                    }
                } }
            }
        }
        delAddon?.let { d -> AlertDialog({ delAddon = null }, confirmButton = { TextButton({ App.mutate { x -> x.addons = x.addons.filter { it.base != d.base } }; delAddon = null }) { Text(t("delete"), color = Color(0xFFFF6B6B)) } },
            dismissButton = { TextButton({ delAddon = null }) { Text(t("cancel")) } }, title = { Text(d.name) }, text = { Text(tr("Gỡ addon này khỏi profile?", "Remove this addon from the profile?")) }) }
    }
}

@Composable
fun PlaybackPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    val s = p.stream
    fun set(f: (StreamPrefs) -> StreamPrefs) = App.edit(p.id) { it.stream = f(it.stream) }
    var add by remember { mutableStateOf(false) }
    val audio = App.prefs.getString("audioLang", "original") ?: "original"
    Page(t("playback"), back) {
        Sect(footer = t("audioLangDesc")) {
            row { Toggle(t("autoNext"), null, pref("autoNext", false)) { setPref("autoNext", it) } }
            row { Toggle(t("autoSkipIntro"), null, pref("autoSkipIntro", false)) { setPref("autoSkipIntro", it) } }
            row { Toggle(t("downmixStereo"), null, pref("downmixStereo", false)) { setPref("downmixStereo", it) } }
            row { Choice(t("audioLang"), audio, listOf("original" to t("audioOriginal")) + Langs.all.map { it.code to it.name }) { v -> App.prefs.edit().putString("audioLang", v).apply(); App.bump() } }
        }
        Sect(t("subPriority")) { subLangs(p, add) { add = it } }
        Sect(t("subtitles")) {
            row { Toggle(t("autoSubs"), tr("Chọn ngôn ngữ ưu tiên cao nhất có phụ đề.", "Picks the top-priority language that has subtitles."), p.autoSubs) { v -> App.edit(p.id) { it.autoSubs = v } } }
            row { Toggle(t("preferLoose"), tr("Tự chọn phụ đề do addon của luồng cung cấp.", "Use subtitles supplied by the stream's addon."), p.preferLooseSubs) { v -> App.edit(p.id) { it.preferLooseSubs = v } } }
            row { Toggle(t("onlyPreferredSubs"), tr("Danh sách chỉ hiện ngôn ngữ ưu tiên.", "Only list your preferred languages."), p.onlyPreferredSubs) { v -> App.edit(p.id) { it.onlyPreferredSubs = v } } }
            row { Toggle(tr("Tự đồng bộ", "Auto sync"), tr("Khớp thời gian phụ đề rời với phụ đề trong file.", "Match addon subtitle timing to the file's own track."), pref("sub_autoSync", true)) { setPref("sub_autoSync", it) } }
            row { Toggle(tr("Ẩn mô tả âm thanh (SDH)", "Hide sound descriptions (SDH)"), tr("Bỏ [tiếng động], (thở dài) và nhãn người nói.", "Removes [noises], (sighs) and speaker labels."), pref("sub_stripSDH", false)) { setPref("sub_stripSDH", it) } }
            row { Toggle(tr("Phụ đề forced", "Forced subtitles"), tr("Khi tiếng trùng ngôn ngữ phụ đề: chỉ dùng track forced, không có thì tắt.", "When audio matches the subtitle language: forced track only, else off."), pref("sub_forced", false)) { setPref("sub_forced", it) } }
            row { Row2(tr("Nâng cao", "Advanced")) { Nav.page("subadv") { b -> Page(tr("Nâng cao", "Advanced"), b) { Sect(footer = tr("Giữ nguyên thời gian gốc nếu độ lệch không quá giá trị này.", "Keep the original timing if the shift is no more than this.")) {
                row { var tol by remember { mutableStateOf(App.prefs.getInt("sub_syncTol", 300).toFloat()) }; SliderRow(tr("Dung sai đồng bộ", "Sync tolerance"), "${tol.toInt()} ms", tol, 100f..1000f, 8) { tol = it; App.prefs.edit().putInt("sub_syncTol", it.toInt()).apply() } } } } } } }
            row {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).tap { Nav.page("substyle") { b -> SubtitleStylePage(b) } }.padding(horizontal = 16.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(Modifier.size(26.dp), verticalAlignment = Alignment.Bottom) { Text("a", color = Theme.light, fontSize = 13.sp); Text("A", color = Theme.light, fontSize = 18.sp) }
                    Text(tr("Giao diện phụ đề", "Subtitle appearance"), color = Color.White, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Icon(Icons.Filled.ChevronRight, null, tint = Color.White.copy(alpha = 0.3f), modifier = Modifier.size(20.dp))
                }
            }
        }
        Sect(t("streamSelection")) {
            row { Toggle(t("reuseLast"), t("reuseLastDesc"), s.reuseLast) { v -> set { it.copy(reuseLast = v) } } }
            row { Choice(t("autoSelect"), s.mode, listOf("manual" to t("modeManual"), "first" to t("modeFirst"), "highest" to t("modeHighest"), "regex" to t("modeRegex"))) { v -> set { it.copy(mode = v) } } }
            if (s.mode == "regex") row { Row2(t("regexPattern"), null, { BasicTextField(s.regex, { v -> set { it.copy(regex = v) } }, textStyle = TextStyle(color = Theme.text.copy(alpha = 0.7f), fontSize = 15.sp, textAlign = androidx.compose.ui.text.style.TextAlign.End), cursorBrush = SolidColor(Color.White), singleLine = true, modifier = Modifier.widthIn(min = 80.dp, max = 200.dp)) }) }
            row { Toggle(t("fallbackOpt"), null, s.fallback) { v -> set { it.copy(fallback = v) } } }
            row { SliderRow(t("selTimeout"), "${s.timeout.toInt()}s", s.timeout.toFloat().coerceIn(1f, 15f), 1f..15f, 13) { v -> set { it.copy(timeout = v.toDouble()) } } }
            row { Toggle(tr("Tự động ẩn file phụ đề trong danh sách luồng", "Hide subtitle files in the stream list"), tr("Một số addon trả cả file .srt như một luồng. Bật: ẩn chúng khỏi danh sách (vẫn dùng làm phụ đề).", "Some addons return .srt files as streams. On: hide them from the list (still used as subtitles)."), pref("hideSubStreams", true)) { v -> setPref("hideSubStreams", v); AddonClient.hideSubStreams = v } }
            row { Choice(tr("Trình phát", "Player"), App.prefs.getString("player", "internal") ?: "internal", listOf("internal" to "Orbo", "vlc" to "VLC", "mx" to "MX Player", "mxpro" to "MX Player Pro"), tr("Orbo là trình phát tích hợp. Chọn ứng dụng khác thì link http(s) mở bằng ứng dụng đó.", "Orbo is the built-in player. Pick another app and http(s) links open there.")) { v -> App.prefs.edit().putString("player", v).apply(); App.bump() } }
            row { Toggle(tr("Chỉ hiện link debrid", "Only debrid links"), tr("Bật: danh sách nguồn chỉ giữ link qua dịch vụ debrid (TorBox, Real-Debrid...). Tắt: hiện mọi nguồn.", "On: the stream list keeps only links that go through a debrid service (TorBox, Real-Debrid…). Off: show every source."), s.onlyDebrid) { v -> set { it.copy(onlyDebrid = v) } } }
            row { Choice(t("scopeOpt"), s.scope, listOf("all" to t("scopeAll"), "movies" to t("scopeMovies"), "series" to t("scopeSeries"))) { v -> set { it.copy(scope = v) } } }
            row { Row2(t("allowedAddons"), if (s.allowedAddons.isEmpty()) t("allAddons") else "${s.allowedAddons.size}") { Nav.page("allowed") { b -> AllowedAddonsPage(b) } } }
        }
    }
}

@Composable
private fun AllowedAddonsPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(t("allowedAddons"), back) {
        Sect { p.addons.filter { it.has("stream") }.forEach { a -> row { Row2(a.name, null, { if (p.stream.allowedAddons.isEmpty() || a.id in p.stream.allowedAddons) Icon(Icons.Filled.Check, null, tint = Theme.light) }) {
            App.edit(p.id) { x -> val cur = x.stream.allowedAddons; x.stream = x.stream.copy(allowedAddons = if (a.id in cur) cur - a.id else cur + a.id) } } } } }
    }
}

@Composable
private fun SubtitleStylePage(back: () -> Unit) {
    App.rev
    fun f(k: String, d: Float) = App.prefs.getFloat(k, d)
    fun s(k: String, d: String) = App.prefs.getString(k, d) ?: d
    var tick by remember { mutableIntStateOf(0) }; tick.let { }
    fun setF(k: String, v: Float) { App.prefs.edit().putFloat(k, v).apply(); tick++ }
    fun setS(k: String, v: String) { App.prefs.edit().putString(k, v).apply(); tick++ }
    fun setB(k: String, v: Boolean) { App.prefs.edit().putBoolean(k, v).apply(); tick++ }
    val swatches = listOf("FFFFFF", "FFD60A", "5AC8FA", "34C759", "FF9F0A", "FF453A")
    @Composable fun colorRow(label: String, key: String, def: String) {
        var dlg by remember { mutableStateOf(false) }
        val cur = s(key, def)
        Row2(label, null, { Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            swatches.forEach { c -> Box(Modifier.size(22.dp).clip(CircleShape).background(Color(android.graphics.Color.parseColor("#$c"))).let { if (cur == c) it.border(2.dp, Color.White, CircleShape) else it }.tap { setS(key, c) }) }
            Box(Modifier.size(22.dp).clip(CircleShape).background(if (cur in swatches) Brush.sweepGradient(listOf(Color.Red, Color.Yellow, Color.Green, Color.Cyan, Color.Blue, Color.Magenta, Color.Red)) else Brush.linearGradient(listOf(Color(android.graphics.Color.parseColor("#$cur")), Color(android.graphics.Color.parseColor("#$cur")))))
                .let { if (cur !in swatches) it.border(2.dp, Color.White, CircleShape) else it }.tap { dlg = true })
        } })
        if (dlg) FreeColorDialog(label, cur, { dlg = false }) { setS(key, it) }
    }
    val dual = pref("sub_showDual", false)
    Page(tr("Giao diện phụ đề", "Subtitle appearance"), back) {
        Sect(footer = tr("Áp dụng cho phụ đề chữ. Phụ đề dạng hình (PGS) giữ nguyên kiểu gốc.", "Applies to text subtitles. Picture subtitles (PGS) keep their original look."), card = true) {
            row { Box(Modifier.fillMaxWidth().height(170.dp).background(Brush.linearGradient(listOf(Color(0xFF595959), Color(0xFF1A2633)))).padding(vertical = 10.dp, horizontal = 8.dp)) {
                Column(Modifier.align(Alignment.BottomCenter), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    key(tick) { StyledCue("The name is Sherlock Holmes.", f("subSize", 20f), false)
                    if (dual && s("sub2_pos", "below") != "top") StyledCue("And the address is 221B Baker Street.", f("sub2_size", 18f), true) } }
                if (dual && s("sub2_pos", "below") == "top") Box(Modifier.align(Alignment.TopCenter)) { key(tick) { StyledCue("And the address is 221B Baker Street.", f("sub2_size", 18f), true) } }
            } }
        }
        Sect(tr("Phụ đề chính", "Main subtitle")) {
            row { Choice(tr("Phông chữ", "Font"), s("sub_font", "default"), listOf("default" to tr("Mặc định", "Default"), "rounded" to "Rounded", "serif" to "Serif", "mono" to "Mono")) { setS("sub_font", it) } }
            row { SliderRow(tr("Cỡ chữ", "Size"), "${f("subSize", 20f).toInt()}", f("subSize", 20f), 12f..40f, 27) { setF("subSize", it) } }
            row { Toggle(tr("In đậm", "Bold"), null, pref("sub_bold", false)) { setB("sub_bold", it) } }
            row { colorRow(tr("Màu chữ", "Text color"), "sub_color", "FFFFFF") }
            row { Toggle(tr("Viền chữ", "Outline"), null, pref("sub_outline", true)) { setB("sub_outline", it) } }
            row { SliderRow(tr("Độ đậm màu chữ", "Text opacity"), "${(f("sub_textOp", 1f) * 100).toInt()}%", f("sub_textOp", 1f), 0.2f..1f) { setF("sub_textOp", it) } }
            row { colorRow(tr("Màu nền", "Background color"), "sub_bg", "000000") }
            row { SliderRow(tr("Độ mờ nền", "Background opacity"), "${(f("sub_bgOp", 0f) * 100).toInt()}%", f("sub_bgOp", 0f), 0f..1f) { setF("sub_bgOp", it) } }
            row { Toggle(tr("Bóng đổ", "Shadow"), null, pref("sub_shadow", true)) { setB("sub_shadow", it) } }
            row { SliderRow(tr("Vị trí dọc (từ đáy)", "Vertical position (from bottom)"), "${(f("subPos", 0.05f) * 100).toInt()}%", f("subPos", 0.05f), 0f..1f) { setF("subPos", it) } }
        }
        Sect(tr("Phụ đề thứ hai (song ngữ)", "Second subtitle (dual)")) {
            row { Toggle(tr("Hiện phụ đề song ngữ", "Show dual subtitles"), null, dual) { setB("sub_showDual", it) } }
            if (dual) {
                row { Segmented(listOf("below" to tr("Dưới phụ đề chính", "Below main subtitle"), "top" to tr("Trên đầu video", "Top of the video")), s("sub2_pos", "below")) { setS("sub2_pos", it) } }
                row { colorRow(tr("Màu chữ", "Text color"), "sub2_color", "FFD60A") }
                row { Toggle(tr("In đậm", "Bold"), null, pref("sub2_bold", false)) { setB("sub2_bold", it) } }
                row { Toggle(tr("In nghiêng", "Italic"), null, pref("sub2_italic", true)) { setB("sub2_italic", it) } }
                row { SliderRow(tr("Cỡ chữ", "Size"), "${f("sub2_size", 18f).toInt()}", f("sub2_size", 18f), 10f..40f, 29) { setF("sub2_size", it) } }
            }
        }
        Sect { row { Row2(tr("Đặt lại về mặc định", "Reset to defaults"), red = true) { App.prefs.edit().apply { listOf("sub_font", "sub_bold", "sub_color", "sub_textOp", "sub_bg", "sub_bgOp", "sub_outline", "sub_shadow", "subSize", "subPos", "sub2_pos", "sub2_color", "sub2_italic", "sub2_bold", "sub2_size", "sub_showDual").forEach { remove(it) } }.apply(); tick++; App.showToast(tr("Đã đặt lại kiểu phụ đề", "Subtitle style reset")) } } }
    }
}

@Composable
fun TrackingPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev; Trackers.rev
    val ctx = androidx.compose.ui.platform.LocalContext.current
    var busy by remember { mutableStateOf<String?>(null) }; val msg = remember { mutableStateMapOf<String, String>() }
    var simkl by remember { mutableStateOf<String?>(null) }; var mdb by remember { mutableStateOf(false) }
    suspend fun finish(svc: String) {
        busy = svc; msg.remove(svc)
        try { val n = Trackers.importOnce(svc, p); if (p.cinesenseToken != null) msg[svc] = tr("Đã gửi $n mục cho Cinesense", "Sent $n titles to Cinesense") } catch (e: Exception) { msg[svc] = e.message ?: "Error" }
        busy = null
        if (p.id == App.current?.id) App.pullTrackers(force = true)   // paused/recent titles from other apps -> Continue watching
    }
    fun connect(svc: String) {
        when (svc) {
            "trakt" -> { busy = svc; msg.remove(svc); App.scope.launch { try { Trackers.connectTrakt(p); finish(svc) } catch (e: Exception) { msg[svc] = e.message ?: "Error"; busy = null } } }
            "simkl", "wetrakr" -> simkl = svc   // both device-code logins: same dialog
            else -> mdb = true
        }
    }
    Page(t("tracking"), back) {
        if (p.cinesenseToken == null) Text(tr("Chưa liên kết Cinesense.", "Cinesense is not linked."), color = Theme.text.copy(alpha = 0.6f))
        listOf(Triple("trakt", "Trakt", listOf(Color(0xFF8C2B99), Color(0xFFED1F33))), Triple("simkl", "Simkl", listOf(Color(0xFF1F1F1F), Color(0xFF2E2E2E))), Triple("wetrakr", "WeTrakr", listOf(Color(0xFF4533E6), Color(0xFF6666FF))), Triple("mdblist", "MDBList", listOf(Color(0xFF1A4D8C), Color(0xFF1F66B3)))).forEach { (svc, title, cols) ->
            val on = Trackers.isLinked(svc, p.id); val reauth = Trackers.needsReauth(svc, p.id)
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Brush.linearGradient(cols)).padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                // official logos (Cane 18/12): service mark + name, WeTrakr its own wordmark
                if (svc == "wetrakr") androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(R.drawable.tracker_wetrakr), title, Modifier.height(36.dp), contentScale = androidx.compose.ui.layout.ContentScale.Fit)
                else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(when (svc) { "trakt" -> R.drawable.tracker_trakt; "simkl" -> R.drawable.tracker_simkl; else -> R.drawable.tracker_mdblist }), null, Modifier.size(40.dp))
                    Text(title, color = Color.White, fontSize = 28.sp, fontWeight = FontWeight.Bold)
                }
                Text(if (on) (if (reauth) tr("Hết phiên đăng nhập – hãy liên kết lại", "Sign-in expired – link again") else (Trackers.username(svc, p.id)?.let { tr("Đã kết nối: ", "Connected as ") + it } ?: tr("Đã kết nối", "Connected"))) else tr("Chưa kết nối", "Not connected"), color = Color.White.copy(alpha = 0.9f), fontSize = 15.sp)
                Text(when (svc) { "trakt" -> tr("Phim xem trong Orbo được ghi vào Trakt: lịch sử, tiến độ và gợi ý.", "Track what you watch in Orbo on Trakt: history, progress and recommendations."); "simkl" -> tr("Phim xem trong Orbo được ghi vào Simkl: lịch sử, tiến độ và danh sách.", "Track what you watch in Orbo on Simkl: history, progress and lists."); "wetrakr" -> tr("Phim xem trong Orbo được ghi vào WeTrakr: lịch sử và điểm đánh giá.", "Track what you watch in Orbo on WeTrakr: history and ratings."); else -> tr("Dùng các danh sách MDBList của bạn.", "Use your MDBList lists.") }, color = Color.White.copy(alpha = 0.8f), fontSize = 13.sp)
                msg[svc]?.let { Text(it, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
                val label = when { busy == svc -> tr("Đang xử lý…", "Working…"); on && !reauth -> tr("Ngắt kết nối", "Disconnect"); on -> tr("Liên kết lại", "Link again"); else -> tr("Kết nối", "Connect") }
                Box(Modifier.fillMaxWidth().clip(CircleShape).background(Color.White).tap { if (busy != svc) { if (on && !reauth) { Trackers.disconnect(svc, p.id); msg.remove(svc) } else connect(svc) } }.padding(vertical = 13.dp), Alignment.Center) { Text(label, color = Color.Black, fontSize = 16.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
    }
    simkl?.let { svc -> SimklDialog(p, svc, onClose = { simkl = null }) { simkl = null; App.scope.launch { finish(svc) } } }
    if (mdb) MdbDialog(p, onClose = { mdb = false }) { mdb = false; App.scope.launch { finish("mdblist") } }
}

@Composable
private fun SimklDialog(p: Prof, svc: String, onClose: () -> Unit, onLinked: () -> Unit) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    val name = if (svc == "wetrakr") "WeTrakr" else "Simkl"
    var pin by remember { mutableStateOf<Trackers.SimklPin?>(null) }; var status by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        try {
            val pn = if (svc == "wetrakr") Trackers.wetrakrStart(p) else Trackers.simklStart(p); pin = pn; status = tr("Đang chờ…", "Waiting…")
            repeat(150) { delay(maxOf(3, pn.interval) * 1000L); if (if (svc == "wetrakr") Trackers.wetrakrCheck(p, pn) else Trackers.simklCheck(p, pn)) { onLinked(); return@LaunchedEffect } }
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { status = e.message ?: "Error" }
    }
    AlertDialog(onClose, confirmButton = { TextButton(onClose) { Text(t("done")) } }, title = { Text(name) }, text = {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            pin?.let { pn -> Text(pn.userCode, fontSize = 30.sp, fontWeight = FontWeight.Bold, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace)
                Capsule(tr("Mở $name", "Open $name")) { runCatching { ctx.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(pn.url)).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) } } } ?: CircularProgressIndicator()
            Text(status, fontSize = 13.sp)
        }
    })
}

@Composable
private fun MdbDialog(p: Prof, onClose: () -> Unit, onLinked: () -> Unit) {
    var key by remember { mutableStateOf(App.prefs.getString("mdblistKey", "") ?: "") }; var status by remember { mutableStateOf("") }; var working by remember { mutableStateOf(false) }
    AlertDialog(onClose, confirmButton = { TextButton({ if (key.isNotBlank() && !working) { working = true; status = ""; App.scope.launch { try { Trackers.connectMDB(p, key); onLinked() } catch (e: Exception) { status = e.message ?: "Error" }; working = false } } }) { Text(t("connect")) } },
        dismissButton = { TextButton(onClose) { Text(t("done")) } }, title = { Text("MDBList") }, text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(tr("Lấy API key ở mdblist.com, mục Preferences.", "Get your API key at mdblist.com under Preferences."), fontSize = 13.sp)
                androidx.compose.material3.OutlinedTextField(key, { key = it }, singleLine = true, placeholder = { Text("MDBList API key") })
                if (status.isNotEmpty()) Text(status, color = Color(0xFFFF6B6B), fontSize = 13.sp)
            }
        })
}


@Composable
fun HiddenPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(t("hiddenTitles"), back) {
        if (p.hidden.isEmpty()) Sect { row { Row2(t("noHidden")) } }
        else Sect { p.hidden.forEach { h -> row { Row2(h.name, null, { Text(t("unhide"), color = Theme.light, fontSize = 15.sp, modifier = Modifier.tap { App.unhide(h.id) }) }) } } }
    }
}

@Composable
fun AdvancedPage(back: () -> Unit) {
    val p = App.current ?: return; App.rev
    Page(tr("Tải xuống và bộ nhớ", "Downloads and storage"), back) {
        Sect {
            row { Row2(t("downloads")) { Nav.page("dl") { b -> Page(t("downloads"), b) { DownloadsContent() } } } }
            row { Toggle(tr("Hỏi tải phụ đề khi tải phim", "Ask which subtitles to download"), tr("Bật: bấm tải sẽ hiện bảng phụ đề để chọn. Tắt: tự tải 2 ngôn ngữ ưu tiên đầu. Phụ đề đã tải dùng được khi xem offline.", "On: tapping download shows a subtitle picker. Off: the top two languages are downloaded automatically. Downloaded subtitles work offline."), pref("askDownloadSubs", false)) { setPref("askDownloadSubs", it) } }
            row { Toggle(tr("Tải thông minh", "Smart downloads"), tr("Với series đã tải trên máy này: xem xong một tập thì tự tải tập kế khi có Wi-Fi, và tự xoá tập đã xem khi đóng trình phát.", "For series downloaded on this device: after you finish an episode, the next one downloads on Wi-Fi and the watched one is deleted when the player closes."), pref(SmartDownloads.KEY, false)) { setPref(SmartDownloads.KEY, it) } }
            row { Row2(t("clearCache")) { App.scope.launch(Dispatchers.IO) { Net.clearAll(); withContext(Dispatchers.Main) { App.reloadTick++; App.showToast(tr("Đã xoá bộ nhớ đệm", "Cache cleared")) } } } }
            row { Row2(t("resetHomeRows")) { App.edit(p.id) { it.homeRows = HomeRow.defaults; it.rowsCustom = false }; App.scope.launch { App.syncCatalogRows() }; App.reloadTick++ } }
        }
    }
}

val IosSwitch @Composable get() = androidx.compose.material3.SwitchDefaults.colors(checkedTrackColor = Theme.brand, checkedThumbColor = androidx.compose.ui.graphics.Color.White, checkedBorderColor = Theme.brand)

val AccentSwitch @Composable get() = androidx.compose.material3.SwitchDefaults.colors(checkedTrackColor = Theme.brand, checkedThumbColor = androidx.compose.ui.graphics.Color.White, checkedBorderColor = Theme.brand,
    uncheckedTrackColor = androidx.compose.ui.graphics.Color(0xFF39393D), uncheckedThumbColor = androidx.compose.ui.graphics.Color.White, uncheckedBorderColor = androidx.compose.ui.graphics.Color(0xFF39393D))

@Composable
private fun DebridPage(back: () -> Unit) {
    Debrid.rev
    Page("Debrid", back) {
        DebridSpeedSection()
        DebridKeyRow("torbox", "TorBox", tr("Dán API key TorBox của bạn (torbox.app, mục Settings).", "Paste your TorBox API key (torbox.app, Settings)."))
        DebridKeyRow("rd", "Real-Debrid", tr("Dán API token Real-Debrid của bạn (real-debrid.com/apitoken).", "Paste your Real-Debrid API token (real-debrid.com/apitoken)."))
        DebridKeyRow("ad", "AllDebrid", tr("Dán API key AllDebrid của bạn (alldebrid.com/apikeys).", "Paste your AllDebrid API key (alldebrid.com/apikeys)."))
        DebridKeyRow("pm", "Premiumize", tr("Dán API key Premiumize của bạn (premiumize.me/account).", "Paste your Premiumize API key (premiumize.me/account)."))
        Text(tr("Mỗi người dùng key của chính mình. Nguồn torrent được đổi thành link phát trực tiếp qua dịch vụ debrid. ⚡ (TorBox, Premiumize) = file đã có sẵn.", "Everyone uses their own key. Torrent sources are turned into direct links by your debrid service. ⚡ (TorBox, Premiumize) = already cached."), color = Theme.text.copy(alpha = 0.5f), fontSize = 12.sp, modifier = Modifier.padding(horizontal = 16.dp))
    }
}

/** Speed test (APP_SPEC 6.14): finds the best parallel connections x chunk size for this device and network. */
@Composable
private fun ColumnScope.DebridSpeedSection() {
    var tune by remember { mutableStateOf(DebridTune.saved) }; var on by remember { mutableStateOf(DebridTune.enabled) }
    var busy by remember { mutableStateOf(false) }; var status by remember { mutableStateOf("") }
    Sect(tr("Tốc độ phát", "Playback speed"), tr("Thử vài cấu hình (số kết nối song song × kích thước đoạn) trên link debrid gần nhất bạn đã phát (hết hạn sau 3 giờ) rồi nhớ cấu hình nhanh nhất cho máy này, giúp file 10-15 GB đỡ đứng hình. Mất khoảng 30 giây.",
        "Tries a few settings (parallel connections × chunk size) on the debrid link you played last (expires after 3 hours) and remembers the fastest for this device, so 10-15 GB files buffer less. Takes about 30 seconds.")) {
        row { Row2(if (busy) tr("Đang thử…", "Testing…") else tr("Chạy thử tốc độ", "Run speed test"), status.ifEmpty { null }, { }) {
            if (busy) return@Row2
            val u = Debrid.latestResolved()
            if (u == null) { status = tr("Hãy phát một nguồn debrid trước rồi quay lại đây.", "Play a debrid source first, then come back."); return@Row2 }
            busy = true; status = ""
            App.scope.launch {
                val r = DebridTune.benchmark(u) { s -> status = s }
                tune = DebridTune.saved; busy = false
                status = if (r == null) tr("Không thử được: link không hỗ trợ tải theo đoạn hoặc file nhỏ hơn 512 MB.", "Could not test: the link does not support ranged downloads or the file is under 512 MB.") else tr("Xong.", "Done.")
            } } }
        tune?.let { t ->
            row { Row2(String.format(java.util.Locale.US, tr("Nhanh nhất: %d kết nối × %d MB · %.1f MB/s (gấp %.1f lần 1 kết nối)", "Fastest: %d connections × %d MB · %.1f MB/s (%.1f× one connection)"), t.conns, t.chunkMB, t.mbps, t.gain), if (t.gain < 1.25) tr("Mạng này chưa nhanh hơn rõ rệt nên Orbo vẫn dùng 1 kết nối.", "Not clearly faster on this network, so Orbo keeps using one connection.") else null, { }) }
            row { Toggle(tr("Dùng khi phát debrid", "Use when playing debrid"), null, on) { on = it; DebridTune.enabled = it } }
        }
    }
}

@Composable
private fun ColumnScope.DebridKeyRow(svc: String, title: String, footer: String) {
    var k by remember { mutableStateOf(Debrid.key(svc) ?: "") }; var status by remember { mutableStateOf<String?>(null) }; var busy by remember { mutableStateOf(false) }
    Sect(title, footer) {
        row { BasicTextField(k, { k = it; status = null }, singleLine = true, textStyle = TextStyle(color = Color.White, fontSize = 16.sp), cursorBrush = SolidColor(Color.White), modifier = Modifier.fillMaxWidth().padding(16.dp, 14.dp), visualTransformation = TightMask,
            decorationBox = { f -> if (k.isEmpty()) Text("API key", color = Color.White.copy(alpha = 0.4f), fontSize = 16.sp); f() }) }
        row { Row2(if (busy) tr("Đang kiểm tra…", "Checking…") else tr("Lưu và kiểm tra", "Save and check"), status, { }) {
            if (busy) return@Row2
            if (k.isBlank()) { Debrid.setKey(svc, ""); status = tr("Đã xoá key", "Key removed"); return@Row2 }
            busy = true; App.scope.launch { val r = Debrid.verify(svc, k.trim()); if (r != null) { Debrid.setKey(svc, k); status = "✓ $r" } else status = tr("Key không hợp lệ", "Invalid key"); busy = false } } }
    }
}


private fun sendTestNotification(c: android.content.Context) {
    val nm = c.getSystemService(android.content.Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
    if (android.os.Build.VERSION.SDK_INT >= 26) nm.createNotificationChannel(android.app.NotificationChannel("orbo", "Orbo", android.app.NotificationManager.IMPORTANCE_DEFAULT))
    val b = if (android.os.Build.VERSION.SDK_INT >= 26) android.app.Notification.Builder(c, "orbo") else @Suppress("DEPRECATION") android.app.Notification.Builder(c)
    nm.notify(1001, b.setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle("Orbo").setContentText(tr("Thông báo hoạt động.", "Notifications work.")).setAutoCancel(true).build())
}


@Composable
internal fun FreeColorDialog(title: String, hex: String, dismiss: () -> Unit, onPick: (String) -> Unit) {
    val hsv = remember { FloatArray(3).also { android.graphics.Color.colorToHSV(android.graphics.Color.parseColor("#$hex"), it) } }
    var h by remember { mutableFloatStateOf(hsv[0]) }; var sat by remember { mutableFloatStateOf(hsv[1]) }; var v by remember { mutableFloatStateOf(hsv[2]) }
    val argb = android.graphics.Color.HSVToColor(floatArrayOf(h, sat, v))
    val out = "%06X".format(argb and 0xFFFFFF)
    AlertDialog(onDismissRequest = dismiss, containerColor = Color(0xFF1C1C1E), title = { Text(title, color = Color.White) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.fillMaxWidth().height(44.dp).clip(RoundedCornerShape(12.dp)).background(Color(argb)))
            Text(tr("Sắc độ", "Hue"), color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp); Slider(h, { h = it }, valueRange = 0f..360f, colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Theme.light))
            Text(tr("Độ đậm", "Saturation"), color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp); Slider(sat, { sat = it }, colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Theme.light))
            Text(tr("Độ sáng", "Brightness"), color = Theme.text.copy(alpha = 0.6f), fontSize = 12.sp); Slider(v, { v = it }, colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Theme.light))
            Text("#$out", color = Theme.text.copy(alpha = 0.6f), fontSize = 13.sp)
        } },
        confirmButton = { TextButton({ onPick(out); dismiss() }) { Text("OK", color = Theme.light) } },
        dismissButton = { TextButton(dismiss) { Text(t("cancel"), color = Color.White.copy(alpha = 0.6f)) } })
}
