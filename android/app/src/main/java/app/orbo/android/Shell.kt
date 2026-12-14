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

@Composable
fun MainShell() {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val p = App.current
    LaunchedEffect(App.currentID) { Remote.refresh() }
    NavHost {
        Box(Modifier.fillMaxSize()) {
            val seen = remember { mutableStateListOf(0) }
            if (tab !in seen) seen.add(tab)
            for (i in seen) Box(Modifier.fillMaxSize().zIndex(if (i == tab) 1f else 0f).graphicsLayer { alpha = if (i == tab) 1f else 0f }.then(if (i == tab) Modifier else Modifier.pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial).changes.forEach { c -> c.consume() } } })) {
                when (i) { 0 -> HomeScreen(); 1 -> LibraryScreen(); 2 -> SearchScreen(); else -> ProfileTab() }
            }
            TabBar(tab) { if (it != tab) { Haptic.select(); tab = it } }
        }
    }
    Remote.blocked?.let { BlockedScreen(it) }
    Remote.notice?.let { NoticeSheet(it) }
}

@Composable
private fun BoxScope.TabBar(tab: Int, onTab: (Int) -> Unit) {
    val items = listOf(Icons.Filled.Home to "home", Icons.Filled.VideoLibrary to "library", Icons.Filled.Search to "search", Icons.Filled.AccountCircle to "profile")
    val shape = androidx.compose.foundation.shape.RoundedCornerShape(34.dp)
    Row(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(horizontal = 14.dp, vertical = 8.dp).fillMaxWidth().clip(shape)
        .background(Color(0xFF1B1C24).copy(alpha = 0.97f)).border(0.6.dp, Color.White.copy(alpha = 0.16f), shape).padding(5.dp)) {
        items.forEachIndexed { i, (icon, key) ->
            Column(Modifier.weight(1f).clip(androidx.compose.foundation.shape.RoundedCornerShape(28.dp)).background(if (tab == i) Color.Black.copy(alpha = 0.35f) else Color.Transparent).tap { onTab(i) }.padding(vertical = 7.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(icon, null, tint = if (tab == i) Theme.light else Color.White, modifier = Modifier.size(26.dp))
                Text(t(key), color = if (tab == i) Theme.light else Color.White, fontSize = 11.sp, fontWeight = FontWeight.Medium)
            }
        }
    }
}
