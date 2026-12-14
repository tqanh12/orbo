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
            for (i in seen) Box(if (i == tab) Modifier.fillMaxSize() else Modifier.size(0.dp)) {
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
    Row(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(androidx.compose.ui.graphics.Brush.verticalGradient(listOf(Color.Transparent, Theme.bg.copy(alpha = 0.92f), Theme.bg))).navigationBarsPadding().padding(top = 8.dp, bottom = 4.dp)) {
        items.forEachIndexed { i, (icon, key) ->
            Column(Modifier.weight(1f).tap { onTab(i) }.padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(icon, null, tint = if (tab == i) Theme.light else Color.White.copy(alpha = 0.5f), modifier = Modifier.size(26.dp))
                Text(t(key), color = if (tab == i) Theme.light else Color.White.copy(alpha = 0.5f), fontSize = 10.sp, fontWeight = FontWeight.Medium)
            }
        }
    }
}
