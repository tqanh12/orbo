package app.orbo.android

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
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
                Text("Orbo", color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black)
                Text(tr("Đăng nhập bằng điện thoại", "Sign in with your phone"), color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
                Step(1, tr("Quét mã QR bằng camera điện thoại.", "Scan the QR code with your phone camera."))
                Step(2, tr("Đăng nhập (hoặc xác nhận) tài khoản Orbo trên điện thoại.", "Sign in to (or confirm) your Orbo account on the phone."))
                Step(3, tr("TV tự đăng nhập, profile và cài đặt được đồng bộ.", "The TV signs in by itself; profiles and settings sync."))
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
            fun go() { if (busy || !email.contains("@") || pw.length < 6) return; busy = true; msg = null
                scope.launch { try { App.signIn(email.trim(), pw) } catch (e: Throwable) { msg = App.authMessage(e) } finally { busy = false } } }
            Column(Modifier.width(460.dp), verticalArrangement = Arrangement.spacedBy(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(tr("Đăng nhập Orbo", "Sign in to Orbo"), color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Bold)
                TvField("Email", email, { email = it }, Modifier.focusRequester(fr), KeyboardType.Email)
                TvField(tr("Mật khẩu", "Password"), pw, { pw = it }, password = true, onDone = { go() })
                TvButton(if (busy) "…" else tr("Đăng nhập", "Sign in"), modifier = Modifier.fillMaxWidth()) { go() }
                TvButton(tr("Dùng mã QR", "Use QR code"), modifier = Modifier.fillMaxWidth()) { manual = false; msg = null }
                msg?.let { Text(it, color = Color(0xFFFF8A7A), fontSize = 15.sp, textAlign = TextAlign.Center) }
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
        visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(keyboardType = if (password) KeyboardType.Password else keyboard, imeAction = if (onDone != null) ImeAction.Done else ImeAction.Next),
        keyboardActions = KeyboardActions(onDone = { onDone?.invoke() }),
        decorationBox = { inner -> Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = if (f) 0.16f else 0.08f))
            .border(2.dp, if (f) Color.White else Color.Transparent, RoundedCornerShape(10.dp)).padding(horizontal = 18.dp, vertical = 15.dp)) {
            if (value.isEmpty()) Text(placeholder, color = Color.White.copy(alpha = 0.45f), fontSize = 19.sp); inner() } })
}

/** "Who's watching?" (APP_SPEC 16.3). PIN profiles ask for the PIN with the remote's number keys or the on-screen pad. */
@Composable
fun TvProfiles() {
    var pinFor by remember { mutableStateOf<Prof?>(null) }
    var adding by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Box(Modifier.fillMaxSize()) {
        ProfileBackdrop(Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)))
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Text(t("whoIsWatching"), color = Color.White, fontSize = 36.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(40.dp))
            val fr = remember { FocusRequester() }
            val last = App.prefs.getString("lastProfileID", null)
            LazyRow(horizontalArrangement = Arrangement.spacedBy(34.dp), contentPadding = PaddingValues(horizontal = 40.dp)) {
                items(App.profiles, key = { it.id }) { p ->
                    var f by remember { mutableStateOf(false) }
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Box(Modifier.then(if (p.id == last || (last == null && p == App.profiles.first())) Modifier.focusRequester(fr) else Modifier)
                            .onFocusChanged { f = it.isFocused }.tvClick(CircleShape, 1.12f) { if (p.pin != null) pinFor = p else App.select(p.id) }) { TvAvatar(p, 130.dp) }
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(p.name, color = if (f) Color.White else Color.White.copy(alpha = 0.6f), fontSize = 20.sp, fontWeight = if (f) FontWeight.Bold else FontWeight.Normal)
                            if (p.pin != null) Icon(Icons.Filled.Lock, null, tint = Color.White.copy(alpha = 0.6f), modifier = Modifier.size(16.dp))
                        }
                    }
                }
                if (App.profiles.size < App.maxProfiles) item {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Box(Modifier.size(130.dp).tvClick(CircleShape, 1.12f) { adding = true }.background(Color.White.copy(alpha = 0.1f)), Alignment.Center) { Icon(Icons.Filled.Add, null, tint = Color.White, modifier = Modifier.size(54.dp)) }
                        Text(tr("Thêm profile", "Add profile"), color = Color.White.copy(alpha = 0.6f), fontSize = 20.sp)
                    }
                }
            }
            LaunchedEffect(App.profiles.size) { kotlinx.coroutines.delay(150); runCatching { fr.requestFocus() } }
            Spacer(Modifier.height(50.dp))
            TvButton(tr("Đăng xuất", "Sign out")) { scope.launch { App.signOut() } }
        }
        pinFor?.let { p -> TvPin(p, { pinFor = null }) { pinFor = null; App.select(p.id) } }
        if (adding) TvNewProfile { adding = false }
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
            Text(if (err) t("errInvalid") else t("enterPin"), color = if (err) Color(0xFFFF8A7A) else Color.White, fontSize = 22.sp)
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

@Composable
private fun TvNewProfile(onDone: () -> Unit) {
    var name by remember { mutableStateOf("") }; var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope(); val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { fr.requestFocus() } }
    androidx.activity.compose.BackHandler { onDone() }
    fun go() { if (name.isBlank() || busy) return; busy = true; scope.launch { App.createProfile(name.trim(), App.lastLang, copyAddons = true); busy = false; onDone() } }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.92f)), Alignment.Center) {
        Column(Modifier.width(460.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(tr("Profile mới", "New profile"), color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
            TvField(tr("Tên", "Name"), name, { name = it }, Modifier.focusRequester(fr), onDone = { go() })
            TvDim(tr("Add-on được chép từ profile đầu tiên. Avatar, PIN, trẻ em: chỉnh trên điện thoại.", "Add-ons are copied from the first profile. Avatar, PIN, kids: edit on your phone."), size = 14)
            TvButton(if (busy) "…" else tr("Tạo", "Create"), modifier = Modifier.fillMaxWidth()) { go() }
        }
    }
}
