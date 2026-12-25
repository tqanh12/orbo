package app.orbo.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.zIndex
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.vector.path
import dev.chrisbanes.haze.*

val TabHaze = HazeState()

@Composable
fun MainShell() {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val p = App.current
    LaunchedEffect(App.currentID) { Remote.refresh() }
    HandleAppLinks { tab = it }   // widgets, app shortcuts, download notification (APP_SPEC 17.2)
    // a text field (search) must never keep focus behind another tab or across a trip out of the app:
    // it used to blink unseen and bring the keyboard back over Home when the app was reopened (Cane 19/12)
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    LaunchedEffect(tab) { focus.clearFocus(force = true) }
    androidx.lifecycle.compose.LifecycleEventEffect(androidx.lifecycle.Lifecycle.Event.ON_STOP) { focus.clearFocus(force = true) }
    androidx.lifecycle.compose.LifecycleEventEffect(androidx.lifecycle.Lifecycle.Event.ON_RESUME) { ExtReturn.onResume() }
    ExternalReturnAsk()
    NavHost {
        Box(Modifier.fillMaxSize()) {
            val seen = remember { mutableStateListOf(0) }
            if (tab !in seen) seen.add(tab)
            Box(Modifier.fillMaxSize().haze(TabHaze)) { for (i in seen) Box(Modifier.fillMaxSize().zIndex(if (i == tab) 1f else 0f).graphicsLayer { alpha = if (i == tab) 1f else 0f }.then(if (i == tab) Modifier else Modifier.pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial).changes.forEach { c -> c.consume() } } })) {
                when (i) { 0 -> HomeScreen(); 1 -> LibraryScreen(); 2 -> SearchScreen(); else -> ProfileTab() }
            } }
            TabBar(tab) { if (it != tab) { Haptic.select(); tab = it } }
        }
    }
    Remote.blocked?.let { BlockedScreen(it) }
    Remote.notice?.let { NoticeSheet(it) }
    UpdateHost { UpdateSheet() }
}

@Composable
private fun BoxScope.TabBar(tab: Int, onTab: (Int) -> Unit) {
    val items = listOf(Icons.Filled.Home to "home", BooksIcon to "library", Icons.Filled.Search to "search", Icons.Filled.AccountCircle to "profile")
    val shape = androidx.compose.foundation.shape.RoundedCornerShape(34.dp)
    if (androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp > 700) {   // tablet: floating pill, items 66 wide
        Row(Modifier.align(Alignment.BottomCenter).zIndex(5f).navigationBarsPadding().padding(bottom = 14.dp).clip(shape).hazeChild(TabHaze, shape, HazeStyle(backgroundColor = Color(0xFF1B1C24), tint = HazeTint(Color(0xFF1B1C24).copy(alpha = 0.6f)), blurRadius = 24.dp, noiseFactor = 0f))
            .background(Color(0xFF1B1C24).copy(alpha = 0.35f)).border(0.8.dp, Color.White.copy(alpha = 0.12f), shape).padding(4.dp)) {
            items.forEachIndexed { i, (icon, key) ->
                Column(Modifier.width(66.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(28.dp)).background(if (tab == i) Color.Black.copy(alpha = 0.35f) else Color.Transparent).tap { onTab(i) }.padding(vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(icon, null, tint = if (tab == i) GlassC.blue else Color.White, modifier = Modifier.size(16.dp))
                    Text(t(key), color = if (tab == i) GlassC.blue else Color.White, fontSize = 9.5.sp, fontWeight = FontWeight.Medium)
                }
            }
        }
        return
    }
    // phone: iOS-26 style capsule. Dark frosted glass, 1 px light rim, a darker glass blob that springs to the current tab, filled icons, blue when selected
    val cap = CircleShape
    BoxWithConstraints(Modifier.align(Alignment.BottomCenter).zIndex(5f).navigationBarsPadding().padding(horizontal = 22.dp).padding(bottom = 4.dp).fillMaxWidth()) {
        val itemW = (maxWidth - 8.dp) / items.size
        val bx by androidx.compose.animation.core.animateDpAsState(itemW * tab, androidx.compose.animation.core.spring(0.62f, 420f), label = "blob")
        Box(Modifier.fillMaxWidth().clip(cap).hazeChild(TabHaze, cap, HazeStyle(backgroundColor = Color(0xFF1E1E20), tint = HazeTint(Color(0xFF1E1E20).copy(alpha = 0.5f)), blurRadius = 26.dp, noiseFactor = 0f))
            .background(Color(0xFF1E1E20).copy(alpha = 0.35f)).glassRim(cap, 0.2f).padding(4.dp)) {
            Box(Modifier.matchParentSize()) { Box(Modifier.offset(x = bx).width(itemW).fillMaxHeight().clip(cap).background(Color.Black.copy(alpha = 0.28f)).glassRim(cap, 0.1f)) }
            Row(Modifier.fillMaxWidth()) {
                items.forEachIndexed { i, (icon, key) ->
                    val col = if (tab == i) GlassC.blue else Color.White
                    Column(Modifier.weight(1f).clip(cap).tap { onTab(i) }.padding(top = 7.dp, bottom = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(icon, null, tint = col, modifier = Modifier.size(23.dp))
                        Text(t(key), color = col, fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        }
    }
}

val BooksIcon: androidx.compose.ui.graphics.vector.ImageVector by lazy {
    androidx.compose.ui.graphics.vector.ImageVector.Builder("books", 24.dp, 24.dp, 24f, 24f).apply {
        path(fill = androidx.compose.ui.graphics.SolidColor(Color.White)) {
            moveTo(3.5f, 4f); lineTo(8f, 4f); lineTo(8f, 20f); lineTo(3.5f, 20f); close()
            moveTo(9.5f, 4f); lineTo(14f, 4f); lineTo(14f, 20f); lineTo(9.5f, 20f); close()
            moveTo(15.2f, 5.2f); lineTo(19.4f, 4.1f); lineTo(23f, 18.6f); lineTo(18.8f, 19.7f); close()
        }
    }.build()
}
