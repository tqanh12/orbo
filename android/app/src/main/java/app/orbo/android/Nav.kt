package app.orbo.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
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
    Box(Modifier.fillMaxSize()) {
        content()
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
