package app.orbo.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.blur
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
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
/** Where the tapped poster was (window pixels) and its picture: the detail page grows out of it (Glass, APP_SPEC 4.4a). */
class ZoomFrom(val rect: androidx.compose.ui.geometry.Rect, val url: String?, val t: Long)

object Nav {
    var zoom: ZoomFrom? = null
    /** Window position of the last touch-down; the tablet detail panel flies out from there. */
    var lastTouch = androidx.compose.ui.geometry.Offset.Zero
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
    if (r is Route.Detail && width > 700) {   // tablet: centred detail panel that springs out of the tapped poster
        val origin = remember { Nav.lastTouch }
        var center by remember { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }; var size by remember { mutableStateOf(androidx.compose.ui.unit.IntSize(1, 1)) }
        val sp = remember { Animatable(0f) }
        LaunchedEffect(Unit) { sp.animateTo(1f, spring(dampingRatio = 0.86f, stiffness = 195f)) }
        val close = { if (top) { scope.launch { sp.animateTo(0f, spring(dampingRatio = 0.9f, stiffness = 247f)); Nav.pop() } }; Unit }
        BackHandler(top) { close() }
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.4f * sp.value.coerceIn(0f, 1f))).tap { close() }) {
            val pw = minOf(640, width - 40).dp
            Box(Modifier.align(Alignment.Center).width(pw).fillMaxHeight()
                .onSizeChanged { size = it }.onGloballyPositioned { c -> val pos = c.positionInWindow(); center = androidx.compose.ui.geometry.Offset(pos.x + c.size.width / 2f, pos.y + c.size.height / 2f) }
                .graphicsLayer {
                    val v = sp.value
                    val sx = (110.dp.toPx() / size.width).let { it + (1f - it) * v }; val sy = (165.dp.toPx() / size.height).let { it + (1f - it) * v }
                    scaleX = sx; scaleY = sy
                    translationX = (1f - v) * (origin.x - center.x); translationY = (1f - v) * (origin.y - center.y)
                    alpha = (v * 3f).coerceIn(0f, 1f)
                }
                .clip(RoundedCornerShape(22.dp)).background(Theme.bg).tap { }) {
                DetailScreen(r.meta, r.autoDownload, close)
                Box(Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(12.dp).size(34.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).tap { close() }, Alignment.Center) { Icon(Icons.Filled.Close, null, tint = Color.White, modifier = Modifier.size(18.dp)) }
            }
        }
        return
    }
    if (r is Route.Detail) {
        val zf = remember { Nav.zoom?.takeIf { System.currentTimeMillis() - it.t < 800 }.also { Nav.zoom = null } }
        if (zf != null) {   // phone: a grey page grows out of the poster, the poster picture fades at once, the page's own layout fades in on top
            var sz by remember { mutableStateOf(androidx.compose.ui.unit.IntSize(1, 1)) }
            Box(Modifier.fillMaxSize().onSizeChanged { sz = it }) {
                Box(Modifier.fillMaxSize().graphicsLayer {
                    val v = p.value
                    val sx = zf.rect.width / sz.width; val sy = zf.rect.height / sz.height
                    scaleX = sx + (1f - sx) * v; scaleY = sy + (1f - sy) * v
                    transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 0f)
                    translationX = zf.rect.left * (1f - v); translationY = zf.rect.top * (1f - v)
                    clip = true; shape = RoundedCornerShape((14f * density * (1f - v)) / scaleX.coerceAtLeast(0.2f))
                }.background(Color(0xFF202024)))
                zf.url?.let { u -> OImage(u, Modifier.offset { androidx.compose.ui.unit.IntOffset(zf.rect.left.toInt(), zf.rect.top.toInt()) }.size(with(d) { zf.rect.width.toDp() }, with(d) { zf.rect.height.toDp() })
                    .graphicsLayer { alpha = (1f - p.value * 4f).coerceIn(0f, 1f) }.clip(RoundedCornerShape(14.dp)), 400) }
                Box(Modifier.fillMaxSize().graphicsLayer { alpha = ((p.value - 0.3f) / 0.5f).coerceIn(0f, 1f) }) { DetailScreen(r.meta, r.autoDownload, back) }
            }
            return
        }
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
