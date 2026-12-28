package app.orbo.android

import android.app.Application
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.ImageLoader
import coil.ImageLoaderFactory
import kotlinx.coroutines.launch

class OrboApplication : Application(), ImageLoaderFactory {
    override fun onCreate() {
        super.onCreate()
        Net.init(this); Backend.init(this); App.init(this)
        // keep the last crash's stack trace (shown on TV in Settings > About), then let Android handle it as usual
        val prev = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
            runCatching { getSharedPreferences("orbo-crash", 0).edit().putString("last", "${java.util.Date()} · ${t.name}\n" + android.util.Log.getStackTraceString(e).take(1500)).commit() }
            prev?.uncaughtException(t, e)
        }
    }
    override fun newImageLoader(): ImageLoader = imageLoader(this)
    /** Background / low memory: drop in-memory caches (images, logos, metas, responses); disk copies stay (APP_SPEC "Memory"). */
    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            runCatching { coil.Coil.imageLoader(this).memoryCache?.clear() }
            LogoTone.trim(); MetaPrefetch.trim(); DetailMemo.clear(); Net.trimMemory()
        }
    }
}

fun uiOrientation(c: android.content.Context): Int = if (Flavor.tv) android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED else if (c.resources.configuration.smallestScreenWidthDp >= 600) android.content.pm.ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR else android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT

open class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        requestedOrientation = uiOrientation(this)   // phones: portrait only (player rotates to landscape); tablets rotate freely
        enableEdgeToEdge(statusBarStyle = androidx.activity.SystemBarStyle.dark(android.graphics.Color.TRANSPARENT), navigationBarStyle = androidx.activity.SystemBarStyle.dark(android.graphics.Color.TRANSPARENT))
        super.onCreate(savedInstanceState)
        handle(intent)
        setContent { FlavorContent {
            val baseD = androidx.compose.ui.platform.LocalDensity.current; val cfgM = androidx.compose.ui.platform.LocalConfiguration.current
            val shortDp = minOf(cfgM.screenWidthDp, cfgM.screenHeightDp)
            val k = if (shortDp < 600) shortDp / 440f else 1f
            val cfgScaled = androidx.compose.runtime.remember(cfgM, k) { android.content.res.Configuration(cfgM).also { it.screenWidthDp = (cfgM.screenWidthDp / k).toInt(); it.screenHeightDp = (cfgM.screenHeightDp / k).toInt() } }
            androidx.compose.runtime.CompositionLocalProvider(androidx.compose.ui.platform.LocalDensity provides androidx.compose.ui.unit.Density(baseD.density * k, baseD.fontScale), androidx.compose.ui.platform.LocalConfiguration provides cfgScaled) {
            MaterialTheme(colorScheme = darkColorScheme(primary = Theme.accent, background = Theme.bg, surface = Theme.deep, onBackground = Theme.text, onSurface = Theme.text)) {
                Surface(Modifier.fillMaxSize(), color = Theme.bg) { OrboRoot() }
            }
            }
        } }
    }
    override fun dispatchTouchEvent(ev: android.view.MotionEvent): Boolean { if (ev.actionMasked == android.view.MotionEvent.ACTION_DOWN) Nav.lastTouch = androidx.compose.ui.geometry.Offset(ev.rawX, ev.rawY); return super.dispatchTouchEvent(ev) }
    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); handle(intent) }
    private fun handle(i: Intent?) {
        if (i?.action == Intent.ACTION_SEARCH) i.getStringExtra(android.app.SearchManager.QUERY)?.let { DeepLink.search = it }
        val u = i?.data ?: return
        // orbo://open?id=..&type=..&vid=.. (TV Watch Next) goes to DeepLink; orbo://open/<page>, title/, resume/ (widgets, shortcuts) to AppLinks
        if (u.scheme == "orbo" && u.host == "open" && u.getQueryParameter("id") != null) { DeepLink.handle(u); return }
        if (AppLinks.accept(u)) return
        if (u.scheme == "orbo" && u.host == "auth") App.handleAuthUri(u) else if (u.scheme == "orbo" && u.host == "trakt") Trackers.onCallback(u) else DeepLink.handle(u)
    }
    override fun onStop() { super.onStop(); WidgetFeed.update(); App.scope.launch { App.flushSaves(); App.flushHistory() }; Flavor.onStop(this) }
    override fun onStart() { super.onStart(); Flavor.onStart(this); App.scope.launch { App.refreshOnForeground(); App.pullTrackers() } }   // other devices' changes (30 s) + Trakt/Simkl -> Continue watching (15 min)
}

@Composable
fun OrboRoot() {
    var introDone by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { App.boot() }
    // profile screen pictures are decoded while the intro plays (before and right after the account loads)
    val wideScreen = androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp > 700
    LaunchedEffect(Unit) { Backdrop.prewarm(wideScreen) }
    LaunchedEffect(App.booting) { if (!App.booting && App.current == null) Backdrop.prewarm(wideScreen) }
    LaunchedEffect(App.currentID, App.lang, App.booting) { if (!App.booting) { WidgetFeed.update(); AppShortcuts.install() } }
    Box(Modifier.fillMaxSize().background(Theme.bg)) {
        val show = introDone && !App.booting
        if (show) {
            if (App.current == null) GateHost() else MainShell()
        }
        AnimatedVisibility(!show, enter = fadeIn(), exit = fadeOut(tween(600))) { IntroScreen { introDone = true } }
        Toast()
        if (App.switchingLanguage) LanguageOverlay()
        App.recoveryToken?.let { NewPasswordSheet { App.recoveryToken = null } }
        if (show && App.email != null) DeepLink.pairCode?.let { c -> key(c) { PairApproveSheet(c) { DeepLink.pairCode = null } } }
    }
}

@Composable
fun LanguageOverlay() {
    Box(Modifier.fillMaxSize().background(Theme.bg.copy(alpha = 0.92f)).tap { }, Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            CircularProgressIndicator(color = Color.White, modifier = Modifier.size(36.dp))
            Text(t("applyingLanguage"), color = Color.White, fontSize = 16.sp)
            App.langError?.let { Text(it, color = Color(0xFFFFA24A), fontSize = 13.sp) }
        }
    }
}

@Composable
fun GateHost() {
    var edit by remember { mutableStateOf<Prof?>(null) }
    GateScreen(onEdit = { edit = it })
    edit?.let { p -> androidx.activity.compose.BackHandler { edit = null }; ProfileEditStandalone(p.id) { edit = null } }
}
