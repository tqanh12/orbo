package app.orbo.android

import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.focusProperties
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Backspace
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.material.icons.filled.Edit
import androidx.compose.ui.input.key.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

/** Sign-in (APP_SPEC 16.2): QR by default (scan with the phone, confirm there), email + password below. Like Netflix TV. */
@Composable
fun TvLogin() {
    var manual by remember { mutableStateOf(false) }
    var msg by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Box(Modifier.fillMaxSize()) {
        PosterWall(Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(listOf(Color.Black, Color.Black.copy(alpha = 0.92f), Color.Black.copy(alpha = 0.75f)))))
        if (!manual) Row(Modifier.fillMaxSize().padding(horizontal = 80.dp, vertical = 50.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(70.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                Text("ORBO", color = Color.White, fontSize = 44.sp, fontFamily = OrboThin, fontWeight = FontWeight.Thin, letterSpacing = 8.sp)
                Text(tr("Đăng nhập bằng điện thoại", "Sign in with your phone"), color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
                Step(1, tr("Quét mã QR bằng camera điện thoại.", "Scan the QR code with your phone camera."))
                Step(2, tr("Đăng nhập (hoặc xác nhận) tài khoản Orbo trên điện thoại.", "Sign in to (or confirm) your Orbo account on the phone."))
                Step(3, tr("TV tự đăng nhập, hồ sơ và cài đặt được đồng bộ.", "The TV signs in by itself; profiles and settings sync."))
                Spacer(Modifier.height(10.dp))
                val fr = remember { FocusRequester() }
                LaunchedEffect(Unit) { runCatching { fr.requestFocus() } }
                TvButton(tr("Đăng nhập bằng email và mật khẩu", "Sign in with email and password"), modifier = Modifier.focusRequester(fr)) { manual = true; msg = null }
                if (busy) TvSpinner()
                msg?.let { Text(it, color = Color(0xFFFF8A7A), fontSize = 15.sp) }
            }
            PairQr("login", size = 280.dp) { p ->
                val h = p.optString("token_hash"); if (h.isEmpty()) throw IllegalStateException("no token")
                busy = true
                try { App.signInWithHash(h) } catch (e: Throwable) { msg = App.authMessage(e); throw e } finally { busy = false }
            }
        } else Box(Modifier.fillMaxSize(), Alignment.Center) {
            var email by remember { mutableStateOf("") }; var pw by remember { mutableStateOf("") }
            val fr = remember { FocusRequester() }
            LaunchedEffect(Unit) { runCatching { fr.requestFocus() } }
            fun go() { if (busy) return; if (!email.contains("@")) { msg = t("errInvalid"); return }; if (pw.length < 6) { msg = t("errWeak"); return }; busy = true; msg = null
                scope.launch { try { App.signIn(email.trim(), pw) } catch (e: Throwable) { msg = App.authMessage(e) } finally { busy = false } } }
            Column(Modifier.width(460.dp), verticalArrangement = Arrangement.spacedBy(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(tr("Đăng nhập Orbo", "Sign in to Orbo"), color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Bold)
                msg?.let { Text(it, color = Color(0xFFFF8A7A), fontSize = 15.sp, textAlign = TextAlign.Center) }   // above the fields: the on-screen keyboard covers what is below them
                TvField("Email", email, { email = it }, Modifier.focusRequester(fr), KeyboardType.Email)
                TvField(tr("Mật khẩu", "Password"), pw, { pw = it }, password = true, onDone = { go() })
                TvButton(if (busy) "…" else tr("Đăng nhập", "Sign in"), modifier = Modifier.fillMaxWidth()) { go() }
                TvButton(tr("Dùng mã QR", "Use QR code"), modifier = Modifier.fillMaxWidth()) { manual = false; msg = null }
            }
            androidx.activity.compose.BackHandler { manual = false }
        }
    }
}

@Composable
private fun Step(n: Int, s: String) = Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
    Box(Modifier.size(34.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.14f)), Alignment.Center) { Text("$n", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold) }
    Text(s, color = Color.White.copy(alpha = 0.85f), fontSize = 19.sp)
}

/** Text box for the remote: OK opens the TV keyboard. */
@Composable
fun TvField(placeholder: String, value: String, onChange: (String) -> Unit, modifier: Modifier = Modifier, keyboard: KeyboardType = KeyboardType.Text, password: Boolean = false, onDone: (() -> Unit)? = null) {
    var f by remember { mutableStateOf(false) }
    BasicTextField(value, onChange, modifier.fillMaxWidth().onFocusChanged { f = it.isFocused }, singleLine = true,
        textStyle = TextStyle(color = Color.White, fontSize = 19.sp), cursorBrush = SolidColor(Color.White),
        visualTransformation = if (password) TightMask else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(keyboardType = if (password) KeyboardType.Password else keyboard, imeAction = if (onDone != null) ImeAction.Done else ImeAction.Next),
        keyboardActions = KeyboardActions(onDone = { onDone?.invoke() }),
        decorationBox = { inner -> Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = if (f) 0.16f else 0.08f))
            .border(2.dp, if (f) Color.White else Color.Transparent, RoundedCornerShape(10.dp)).padding(horizontal = 18.dp, vertical = 15.dp)) {
            if (value.isEmpty()) Text(placeholder, color = Color.White.copy(alpha = 0.45f), fontSize = 19.sp); inner() } })
}

/**
 * "Who's watching?" like Netflix TV (Cane 18/12, APP_SPEC 16.3): a vertical column of profiles on the left, centred
 * vertically, under the Orbo name; the focused profile grows, shows its name on the right and a pencil on the left (◀ then OK
 * = edit). Right side: key art + title logo that fades into black towards the left (no blur, no mirror). Order = creation.
 * PIN profiles ask for the PIN with the remote's number keys or the on-screen pad.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun TvProfiles() {
    var pinFor by remember { mutableStateOf<Prof?>(null) }
    var adding by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<Prof?>(null) }
    var active by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { App.refreshProfilesIfStale() }   // the account's current profiles, also ones made on another device
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        TvPickerArt(active, Modifier.fillMaxHeight().fillMaxWidth(0.8f).align(Alignment.CenterEnd))
        Column(Modifier.fillMaxHeight().padding(start = 70.dp), verticalArrangement = Arrangement.Center) {
            Column(Modifier.width(PICK_W), horizontalAlignment = Alignment.CenterHorizontally) {
                Text("ORBO", color = Color.White, fontSize = 34.sp, fontFamily = OrboThin, fontWeight = FontWeight.Thin, letterSpacing = 6.sp)
                Text(t("whoIsWatching"), color = Color.White.copy(alpha = 0.85f), fontSize = 16.sp, fontWeight = FontWeight.Medium)
            }
            Spacer(Modifier.height(18.dp))
            val fr = remember { FocusRequester() }
            val last = App.prefs.getString("lastProfileID", null)
            val list = App.profiles
            // focus never leaves the column: Up on the top profile / Down on "+" do nothing (Cane 18/12)
            Column(Modifier.focusProperties { exit = { if (it == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else FocusRequester.Cancel } }.focusGroup(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                list.forEach { p ->
                    val first = p.id == last || (list.none { it.id == last } && p == list.first())
                    PickRow(p.id == active, { active = p.id }, p.name, p.pin != null, if (first) Modifier.focusRequester(fr) else Modifier,
                        onEdit = { editing = p }, avatar = { sz -> MascotTile(p.avatar, sz) }) { if (p.pin != null) pinFor = p else App.select(p.id) }
                }
                if (list.size < App.maxProfiles) PickRow(active == "+", { active = "+" }, t("addProfile"), false, Modifier, onEdit = null,
                    avatar = { sz -> Box(Modifier.size(sz).clip(RoundedCornerShape(sz * 0.2f)).background(Color.White.copy(alpha = 0.12f)), Alignment.Center) { Icon(Icons.Filled.Add, null, tint = Color.White, modifier = Modifier.size(sz * 0.5f)) } }) { adding = true }
            }
            LaunchedEffect(list.size) { kotlinx.coroutines.delay(150); runCatching { fr.requestFocus() } }
        }
        pinFor?.let { p -> TvPin(p, { pinFor = null }) { pinFor = null; App.select(p.id) } }
        if (adding) TvNewProfile { adding = false }
        editing?.let { p -> TvProfileEditor(p.id, onSignOut = { editing = null; scope.launch { App.signOut() } }) { editing = null } }
    }
}

private val PICK_W = 220.dp

/** One profile in the picker column: [pencil][avatar][name]; pencil and name only on the active (focused) one. */
@Composable
private fun PickRow(isActive: Boolean, onActive: () -> Unit, name: String, locked: Boolean, modifier: Modifier, onEdit: (() -> Unit)?, avatar: @Composable (androidx.compose.ui.unit.Dp) -> Unit, onClick: () -> Unit) {
    var af by remember { mutableStateOf(false) }
    val sz by androidx.compose.animation.core.animateDpAsState(if (af) 88.dp else 56.dp, androidx.compose.animation.core.tween(180), label = "pick")
    Row(Modifier.width(PICK_W + 200.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(60.dp), Alignment.Center) {
            if (onEdit != null && isActive) {
                var ef by remember { mutableStateOf(false) }
                Box(Modifier.size(40.dp).onFocusChanged { ef = it.isFocused; if (it.isFocused) onActive() }.tvClick(CircleShape, 1.1f, ring = false) { onEdit() }
                    .background(if (ef) Color.White else Color.Transparent, CircleShape), Alignment.Center) {
                    Icon(Icons.Filled.Edit, tr("Sửa", "Edit"), tint = if (ef) Color.Black else Color.White.copy(alpha = 0.85f), modifier = Modifier.size(22.dp))
                }
            }
        }
        Box(Modifier.width(PICK_W - 120.dp), Alignment.Center) {
            Box(modifier.onFocusChanged { af = it.isFocused; if (it.isFocused) onActive() }.tvClick(RoundedCornerShape(sz * 0.2f), 1f, onClick = onClick)) { avatar(sz) }
        }
        Box(Modifier.width(60.dp + 200.dp).padding(start = 14.dp)) {
            if (isActive) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(name, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                if (locked) Icon(Icons.Filled.Lock, null, tint = Color.White.copy(alpha = 0.7f), modifier = Modifier.size(18.dp))
            }
        }
    }
}

/** Loaded picker sets with their bitmaps, per profile id ("" = generic), so moving back to a profile shows its art at once. */
private object TvArtMemo { val m = HashMap<String, List<Slide>>() }

/** Loads (saved set first, rebuilt when older than 12 h) the picker art of profile [key] ("" = generic) with its bitmaps into [TvArtMemo]. */
private suspend fun tvLoadArt(profileKey: String, appLang: String, onSlides: (List<Slide>) -> Unit) {
    // a profile's art is in ITS language (logos, "Series • 2018"), so a profile switched to English on the phone never shows Vietnamese logos
    val lang = App.profiles.firstOrNull { it.id == profileKey }?.language ?: appLang
    val key = "$profileKey|$lang"; val gen = "|$lang"
    TvArtMemo.m[key]?.let { onSlides(it); return }
    // the first picture is shown as soon as it is decoded (originals are several MB: waiting for all of them left a black screen on a slow TV)
    val load: suspend (List<Slide>) -> List<Slide> = { l -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        val one: suspend (Slide) -> Slide? = { sl -> (Backdrop.loadBitmap(sl.url.tvHQ(), 1600) ?: Backdrop.loadBitmap(sl.url, 1280))?.let { b -> sl.bmp = b.asImageBitmap(); sl.logoBmp = sl.logo?.let { u -> Backdrop.loadBitmap(u, 500)?.asImageBitmap() }; sl } }
        val first = l.firstNotNullOfOrNull { one(it) }
        if (first == null) emptyList() else { onSlides(listOf(first)); listOf(first) + l.filter { it !== first }.pmap { one(it) }.filterNotNull() } } }
    val prof = App.profiles.firstOrNull { it.id == profileKey }
    if (prof != null) {
        val mine = Backdrop.loadFor(prof.id, lang, true)
        if (mine != null) load(mine.first).takeIf { it.isNotEmpty() }?.let { TvArtMemo.m[key] = it; onSlides(it) }
        if (mine == null || !mine.second) {
            val fresh = Backdrop.buildFor(prof, lang, true)
            if (fresh.isNotEmpty()) { Backdrop.saveFor(prof.id, lang, true, fresh); if (TvArtMemo.m[key] == null) load(fresh).takeIf { it.isNotEmpty() }?.let { TvArtMemo.m[key] = it; onSlides(it) } }
        }
        if (TvArtMemo.m[key] != null) return
    }
    if (TvArtMemo.m[gen] == null) {
        Backdrop.load(lang, true)?.let { l -> load(l).takeIf { it.isNotEmpty() }?.let { TvArtMemo.m[gen] = it; onSlides(it) } }
        val fresh = Backdrop.build(lang, true)
        if (fresh.isNotEmpty()) { Backdrop.save(lang, true, fresh); if (TvArtMemo.m[gen] == null) load(fresh).takeIf { it.isNotEmpty() }?.let { TvArtMemo.m[gen] = it; onSlides(it) } }
    } else onSlides(TvArtMemo.m[gen]!!)
    if (profileKey.isNotEmpty() && TvArtMemo.m[key] == null) TvArtMemo.m[gen]?.let { TvArtMemo.m[key] = it }
}

/**
 * Uses the intro to get the next screens ready (Cane 18/12): the picker art of the profile used last on this TV (with its pictures) and
 * the two Top 10 lists + their posters. Runs once per app start; everything comes from the same cached sources the screens use.
 */
object TvPrefetch {
    private var started = false
    fun run() {
        if (started || App.email == null || App.profiles.isEmpty()) return
        started = true
        App.scope.launch(kotlinx.coroutines.Dispatchers.IO) {
            val lang = App.lastLang
            val last = App.prefs.getString("lastProfileID", null)
            val p = App.profiles.firstOrNull { it.id.equals(last, true) } ?: App.profiles.first()
            runCatching { tvLoadArt(p.id, lang) {} }
            runCatching {
                val kid = if (p.kid) p.kidMaxAge else null
                val ctx = Net.ctx; val loader = imageLoader(ctx)
                listOf(false, true).flatMap { SharedTop10.load(it, kid, p.onlyReleased, p.language.ifEmpty { lang }).take(10) }
                    .mapNotNull { m -> m.poster?.takeIf { it.isNotEmpty() }?.hiRes() }
                    .forEach { u -> loader.enqueue(coil.request.ImageRequest.Builder(ctx).data(u).size(420).build()) }
            }
        }
    }
}

/**
 * Right side of the picker: the FOCUSED profile's own key art (what it watched lately / My List + related titles, APP_SPEC 3.6;
 * generic trending without horror when it has too little history) + logo, fading to black on the left.
 */
@Composable
private fun TvPickerArt(pid: String?, modifier: Modifier) {
    val key = pid?.takeIf { it != "+" } ?: ""
    val lang = App.profiles.firstOrNull { it.id == key }?.language ?: App.lastLang
    val memo = "$key|$lang"
    var slides by remember { mutableStateOf(TvArtMemo.m[memo] ?: TvArtMemo.m["|$lang"] ?: emptyList()) }
    LaunchedEffect(lang, key, App.langEpoch) {
        TvArtMemo.m[memo]?.let { slides = it; return@LaunchedEffect }
        kotlinx.coroutines.delay(350)   // focus just passing through: don't fetch for every profile on the way
        tvLoadArt(key, App.lastLang) { slides = it }
    }
    val hid = remember(App.profiles) { App.hiddenAnyProfile() }
    val shown = remember(slides, hid) { slides.filter { sl -> sl.bmp != null && sl.ids.none { it in hid } } }
    var idx by remember { mutableIntStateOf(0) }
    LaunchedEffect(slides) { idx = 0 }
    LaunchedEffect(shown.size, slides) { while (shown.size > 1) { kotlinx.coroutines.delay(9000); idx = (idx + 1) % shown.size } }
    Box(modifier) {
        androidx.compose.animation.Crossfade(shown.getOrNull(idx % maxOf(1, shown.size)), animationSpec = androidx.compose.animation.core.tween(1400), label = "art") { sl ->
            if (sl != null) Box(Modifier.fillMaxSize()) {
                TvFocalCanvas(sl.bmp!!, sl.focalX, sl.focalY, Modifier.fillMaxSize(), tx = 0.64f, ty = 0.4f, zoom = 1.0f)
                Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Color.Black, 0.1f to Color.Black.copy(alpha = 0.72f), 0.3f to Color.Black.copy(alpha = 0.18f), 0.5f to Color.Transparent)))   // less dark on the left (Cane 18/12)
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.6f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.75f))))
                Column(Modifier.align(Alignment.BottomEnd).padding(end = 56.dp, bottom = 48.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    val lb = sl.logoBmp?.takeIf { runCatching { !LogoTone.isOpaqueBox(it.asAndroidBitmap()) }.getOrDefault(true) }   // a solid-box "logo" would turn into a white rectangle
                    if (lb != null) { val dk = remember(lb) { runCatching { LogoTone.isDark(lb.asAndroidBitmap()) }.getOrDefault(false) }
                        androidx.compose.foundation.Image(lb, null, Modifier.size(300.dp, 96.dp), contentScale = androidx.compose.ui.layout.ContentScale.Fit, colorFilter = if (dk) androidx.compose.ui.graphics.ColorFilter.tint(Color.White) else null) }
                    else Text(sl.name, color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
                    if (sl.subtitle.isNotEmpty()) Text(sl.subtitle, color = Color.White.copy(alpha = 0.85f), fontSize = 14.sp)
                }
            }
        }
    }
}

/**
 * Edit a profile on the TV (Cane 18/12): name, avatar, language, PIN, kids + age limit, delete; from the picker's pencil and
 * Settings > Profile & language. Same fields and sync as the phone (APP_SPEC 3.x); [onSignOut] only from the picker.
 */
@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun TvProfileEditor(id: String, onSignOut: (() -> Unit)?, onDone: () -> Unit) {
    App.rev
    val p = App.profiles.firstOrNull { it.id == id } ?: run { LaunchedEffect(Unit) { onDone() }; return }
    var sub by remember { mutableStateOf<String?>(null) }   // name | avatar | lang | pin
    var confirmDelete by remember { mutableStateOf(false) }
    androidx.activity.compose.BackHandler { if (sub != null) sub = null else onDone() }
    val fr = remember(sub) { FocusRequester() }
    var inside by remember { mutableStateOf(false) }
    LaunchedEffect(sub) { repeat(4) { kotlinx.coroutines.delay(80L * (it + 1)); if (it > 0 && inside) return@LaunchedEffect; runCatching { fr.requestFocus() } } }   // a sub-screen always starts on its first item
    fun saveAge(v: Int?) { p.cinesenseToken?.let { tk -> App.scope.launch(kotlinx.coroutines.Dispatchers.IO) { Cine.saveMaxAge(tk, v) } } }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.95f))) {
        Row(Modifier.fillMaxSize().padding(horizontal = 70.dp, vertical = 40.dp), horizontalArrangement = Arrangement.spacedBy(50.dp)) {
            Column(Modifier.width(220.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                MascotTile(p.avatar, 130.dp)
                Text(p.name, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                TvDim(tr("Sửa hồ sơ", "Edit profile"), size = 15)
            }
            Box(Modifier.weight(1f).fillMaxHeight().onFocusChanged { inside = it.hasFocus }.focusProperties { exit = { if (it == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else FocusRequester.Cancel } }.focusGroup()) {
                when (sub) {
                    "name" -> Column(Modifier.width(480.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        var name by remember { mutableStateOf(p.name) }
                        fun save() { if (name.isNotBlank()) App.edit(id) { it.name = name.trim() }; sub = null }
                        TvField(tr("Tên", "Name"), name, { name = it }, Modifier.focusRequester(fr), onDone = { save() })
                        TvButton(tr("Lưu", "Save"), modifier = Modifier.fillMaxWidth()) { save() }
                    }
                    "avatar" -> androidx.compose.foundation.lazy.grid.LazyVerticalGrid(androidx.compose.foundation.lazy.grid.GridCells.Adaptive(96.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp), contentPadding = PaddingValues(8.dp)) {
                        var i0 = 0
                        Mascot.groups(App.email, p.language).forEach { (title, ids) ->
                        if (title != null) item(span = { androidx.compose.foundation.lazy.grid.GridItemSpan(maxLineSpan) }) { Text(title, color = Color.White, fontSize = 20.sp) }
                        val start = i0; i0 += ids.size
                        items(ids.size) { k -> val a = ids[k]; val i = start + k
                            // the focus ring hugs the tile (same size and corner as MascotTile), centred in its cell (Cane 18/12)
                            Box(Modifier.fillMaxWidth(), Alignment.Center) {
                                Box(Modifier.size(96.dp).then(if (i == 0) Modifier.focusRequester(fr) else Modifier)
                                    .tvClick(RoundedCornerShape(19.2.dp), 1.1f) { App.edit(id) { it.avatar = a }; sub = null }) { MascotTile(a, 96.dp) } } }
                        }
                    }
                    "lang" -> LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 8.dp)) {
                        items(Langs.all.size) { i -> val l = Langs.all[i]
                            TvRow(l.name, if (p.language == l.code) "✓" else null, modifier = if (i == 0) Modifier.focusRequester(fr) else Modifier) {
                                App.changeLanguage(id, l.code); sub = null } }
                    }
                    "pin" -> Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        var code by remember { mutableStateOf("") }
                        fun add(d: String) { if (code.length < 4) code += d; if (code.length == 4) { App.edit(id) { it.pin = code }; sub = null } }
                        Text(tr("Nhập PIN mới (4 số)", "Enter a new 4-digit PIN"), color = Color.White, fontSize = 22.sp)
                        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) { repeat(4) { i -> Box(Modifier.size(18.dp).clip(CircleShape).background(if (i < code.length) Color.White else Color.White.copy(alpha = 0.2f))) } }
                        Column(Modifier.onKeyDigit { add(it) }, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("", "0", "⌫")).forEach { row -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                row.forEach { k -> if (k.isEmpty()) Spacer(Modifier.size(60.dp)) else
                                    Box(Modifier.size(60.dp).then(if (k == "1") Modifier.focusRequester(fr) else Modifier).tvClick(CircleShape, 1.1f) { if (k == "⌫") code = code.dropLast(1) else add(k) }
                                        .background(Color.White.copy(alpha = 0.12f)), Alignment.Center) {
                                        if (k == "⌫") Icon(Icons.Filled.Backspace, null, tint = Color.White) else Text(k, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.SemiBold) } } } }
                        }
                    }
                    else -> LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 8.dp)) {
                        item { TvRow(tr("Tên", "Name"), p.name, modifier = Modifier.focusRequester(fr)) { sub = "name" } }
                        item { TvRow(tr("Avatar", "Avatar"), null) { sub = "avatar" } }
                        item { TvRow(t("language"), Langs.name(p.language)) { sub = "lang" } }
                        item { if (p.pin == null) TvRow(tr("Đặt PIN", "Set a PIN"), null) { sub = "pin" }
                               else TvRow(tr("Xoá PIN", "Remove PIN"), "••••") { App.edit(id) { it.pin = null } } }
                        item { TvToggleRow(t("kidProfile"), p.kid) { v -> App.edit(id) { it.kid = v }; saveAge(if (v) p.kidMaxAge else null); App.reloadTick++ } }
                        if (p.kid) item { TvRow(t("kidAge"), "${p.kidMaxAge}+", tr("OK để đổi: 7 → 12 → 16", "OK cycles 7 → 12 → 16")) {
                            val n = when (p.kidMaxAge) { 7 -> 12; 12 -> 16; else -> 7 }; App.edit(id) { it.kidMaxAge = n }; saveAge(n); App.reloadTick++ } }
                        if (App.profiles.size > 1) item { TvRow(if (confirmDelete) tr("Bấm OK lần nữa để xoá vĩnh viễn", "Press OK again to delete for good") else tr("Xoá hồ sơ", "Delete profile"), null) {
                            if (!confirmDelete) confirmDelete = true else { if (App.currentID == id) App.currentID = null; App.deleteProfile(id); onDone() } } }
                        if (onSignOut != null) item { TvRow(t("signOut"), App.email) { onSignOut() } }
                        item { TvDim(tr("Phụ đề, hàng Home, nguồn tìm kiếm: chỉnh trên điện thoại.", "Subtitles, home rows, search sources: edit on your phone."), size = 14) }
                    }
                }
            }
        }
    }
}

@Composable
private fun TvPin(p: Prof, onClose: () -> Unit, onOK: () -> Unit) {
    var code by remember { mutableStateOf("") }; var err by remember { mutableStateOf(false) }
    androidx.activity.compose.BackHandler { onClose() }
    fun add(d: String) { if (code.length >= 4) return; code += d; err = false
        if (code.length == 4) { if (code == p.pin) onOK() else { err = true; code = "" } } }
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { fr.requestFocus() } }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.92f))
        .then(Modifier.onKeyDigit { add(it) }), Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            TvAvatar(p, 90.dp)
            Text(if (err) t("wrongPin") else t("enterPin"), color = if (err) Color(0xFFFF8A7A) else Color.White, fontSize = 22.sp)
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) { repeat(4) { i -> Box(Modifier.size(18.dp).clip(CircleShape).background(if (i < code.length) Color.White else Color.White.copy(alpha = 0.2f))) } }
            val keys = listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("", "0", "⌫"))
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                keys.forEachIndexed { r, row -> Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    row.forEach { k -> if (k.isEmpty()) Spacer(Modifier.size(64.dp)) else
                        Box(Modifier.size(64.dp).then(if (r == 0 && k == "1") Modifier.focusRequester(fr) else Modifier).tvClick(CircleShape, 1.1f) { if (k == "⌫") code = code.dropLast(1) else add(k) }
                            .background(Color.White.copy(alpha = 0.12f)), Alignment.Center) {
                            if (k == "⌫") Icon(Icons.Filled.Backspace, null, tint = Color.White) else Text(k, color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.SemiBold) } } } }
            }
        }
    }
}

/** Number keys on the remote type digits (PIN). */
fun Modifier.onKeyDigit(f: (String) -> Unit): Modifier = this.onPreviewKeyEvent { e ->
    val c = e.nativeKeyEvent.keyCode
    if (e.type == KeyEventType.KeyDown && c in android.view.KeyEvent.KEYCODE_0..android.view.KeyEvent.KEYCODE_9) { f((c - android.view.KeyEvent.KEYCODE_0).toString()); true } else false
}

@OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun TvNewProfile(onDone: () -> Unit) {
    var name by remember { mutableStateOf("") }; var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope(); val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { fr.requestFocus() } }
    androidx.activity.compose.BackHandler { onDone() }
    // like TvProfileEditor: the picker behind is still there, the remote must not walk into it
    fun go() { if (name.isBlank() || busy) return; busy = true; scope.launch { App.createProfile(name.trim(), App.lastLang, copyAddons = true); busy = false; onDone() } }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.92f)).focusProperties { exit = { if (it == androidx.compose.ui.focus.FocusDirection.Enter) FocusRequester.Default else FocusRequester.Cancel } }.focusGroup(), Alignment.Center) {
        Column(Modifier.width(460.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(tr("Hồ sơ mới", "New profile"), color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
            TvField(tr("Tên", "Name"), name, { name = it }, Modifier.focusRequester(fr), onDone = { go() })
            TvDim(tr("Add-on được chép từ hồ sơ đầu tiên. Avatar, PIN, trẻ em: chỉnh trên điện thoại.", "Add-ons are copied from the first profile. Avatar, PIN, kids: edit on your phone."), size = 14)
            TvButton(if (busy) "…" else tr("Tạo", "Create"), modifier = Modifier.fillMaxWidth()) { go() }
        }
    }
}
