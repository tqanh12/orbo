package app.orbo.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.Alignment
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

sealed class Route {
    abstract val key: String
    data class Detail(val meta: Meta, val autoDownload: Boolean = false) : Route() { override val key = "d:" + meta.id + ":" + System.identityHashCode(this) }
    data class Person(val ref: PersonRef) : Route() { override val key = "p:" + ref.id + ref.company }
    data class Play(val req: PlayRequest) : Route() { override val key = "play:" + System.identityHashCode(req) }
    data class Page(val id: String, val content: @Composable (back: () -> Unit) -> Unit) : Route() { override val key = "pg:$id" }
}

/** Simple navigation stack drawn above the tabs (iOS-like push: zoom/slide in, slide back out). */
object Nav {
    val stack = mutableStateListOf<Route>()
    fun push(r: Route) { Haptic.tap(); stack.add(r) }
    fun open(m: Meta) = push(Route.Detail(m))
    fun pop() { if (stack.isNotEmpty()) stack.removeAt(stack.lastIndex) }
    fun page(id: String, content: @Composable (back: () -> Unit) -> Unit) = push(Route.Page(id, content))
}

@Composable
fun NavHost(content: @Composable () -> Unit) {
    val tablet = LocalConfiguration.current.screenWidthDp > 700
    val panelOpen = tablet && Nav.stack.any { it is Route.Detail }
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().then(if (panelOpen && android.os.Build.VERSION.SDK_INT >= 31) Modifier.blur(14.dp) else Modifier)) { content() }
        Nav.stack.forEachIndexed { i, r ->
            key(r.key) { PushLayer(i == Nav.stack.lastIndex, r) }
        }
    }
}

@Composable
private fun PushLayer(top: Boolean, r: Route) {
    val p = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { p.animateTo(1f, tween(320, easing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f))) }
    val width = LocalConfiguration.current.screenWidthDp
    val isPlayer = r is Route.Play
    val back = { if (top) { scope.launch { p.animateTo(0f, tween(240, easing = FastOutSlowInEasing)); Nav.pop() } }; Unit }
    BackHandler(top && !isPlayer) { back() }
    val d = LocalDensity.current
    if (r is Route.Detail && width > 700) {   // tablet: centred detail panel over a dimmed, blurred app
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.4f * p.value)).tap { back() }) {
            val pw = minOf(640, width - 40).dp
            Box(Modifier.align(Alignment.Center).width(pw).fillMaxHeight().statusBarsPadding().padding(vertical = 16.dp)
                .graphicsLayer { val sc = 0.9f + 0.1f * p.value; scaleX = sc; scaleY = sc; alpha = p.value.coerceIn(0f, 1f) }
                .clip(RoundedCornerShape(22.dp)).background(Theme.bg).tap { }) {
                DetailScreen(r.meta, r.autoDownload, back)
                Box(Modifier.align(Alignment.TopEnd).padding(12.dp).size(34.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).tap { back() }, Alignment.Center) { Icon(Icons.Filled.Close, null, tint = Color.White, modifier = Modifier.size(18.dp)) }
            }
        }
        return
    }
    Box(Modifier.fillMaxSize().graphicsLayer {
        if (isPlayer) alpha = p.value else {
            translationX = (1f - p.value) * width * d.density * 0.35f
            val s = 0.94f + 0.06f * p.value; scaleX = s; scaleY = s; alpha = p.value.coerceIn(0f, 1f)
        }
    }.background(Theme.bg)) {
        when (r) {
            is Route.Detail -> DetailScreen(r.meta, r.autoDownload, back)
            is Route.Person -> PersonScreen(r.ref, back)
            is Route.Play -> PlayerScreen(r.req) { Nav.pop() }
            is Route.Page -> r.content(back)
        }
    }
}
