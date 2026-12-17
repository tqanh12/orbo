package app.orbo.android

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Port of IntroView.swift: 600x300 canvas, orb grows, ripples, slides into the first slot of "ORBO". */
@Composable
fun IntroScreen(done: () -> Unit) {
    val orbScale = remember { Animatable(0.03f) }
    val orbX = remember { Animatable(0f) }; val orbY = remember { Animatable(0f) }
    val orbA = remember { Animatable(0f) }
    val ripple = remember { Animatable(0f) }; var rippleOn by remember { mutableStateOf(false) }
    val letters = remember { List(3) { Animatable(0f) } }
    val fade = remember { Animatable(1f) }
    val breathe = rememberInfiniteTransition(label = "halo")
    var pulseOn by remember { mutableStateOf(false) }
    val halo by breathe.animateFloat(1f, 0.55f, infiniteRepeatable(tween(1300, easing = FastOutSlowInEasing), RepeatMode.Reverse), label = "h")
    var slotInRow by remember { mutableStateOf(Offset.Zero) }; var rowPos by remember { mutableStateOf(Offset.Zero) }
    val slotCenterS = rememberUpdatedState(rowPos + slotInRow)
    val d = LocalDensity.current
    val glow = Theme.glow; val bg = Theme.bg; val orbMid = Theme.orbMid; val rim = Theme.rim
    var boxCoords by remember { mutableStateOf<androidx.compose.ui.layout.LayoutCoordinates?>(null) }; var slotCoords by remember { mutableStateOf<androidx.compose.ui.layout.LayoutCoordinates?>(null) }
    var boxSize by remember { mutableStateOf(androidx.compose.ui.unit.IntSize.Zero) }

    LaunchedEffect(Unit) {
        launch { delay(300); orbScale.animateTo(1f, tween(1000, easing = CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f))) }
        launch { delay(300); orbA.animateTo(1f, tween(150, easing = FastOutLinearInEasing)) }
        launch { delay(1200); rippleOn = true; ripple.animateTo(1f, tween(1000, easing = LinearOutSlowInEasing)) }
        launch { delay(1600); pulseOn = true }
        launch {
            delay(2000)
            val ease = CubicBezierEasing(0.6f, 0f, 0.2f, 1f)
            val bc = boxCoords; val sc = slotCoords
            val target = if (bc != null && sc != null && bc.isAttached && sc.isAttached) bc.localPositionOf(sc, Offset(sc.size.width / 2f, sc.size.height / 2f)) else slotCenterS.value
            val cx = boxSize.width / 2f; val cy = boxSize.height / 2f
            launch { orbScale.animateTo(0.514f, tween(900, easing = ease)) }
            launch { orbX.animateTo(target.x - cx, tween(900, easing = ease)) }
            launch { orbY.animateTo(target.y - cy, tween(900, easing = ease)) }
        }
        for (i in 0..2) launch { delay(2500L + i * 180); letters[i].animateTo(1f, tween(550, easing = LinearOutSlowInEasing)) }
        launch { delay(4300); fade.animateTo(0f, tween(400, easing = FastOutLinearInEasing)) }
        delay(4700); done()
    }

    BoxWithConstraints(Modifier.fillMaxSize().background(Brush.radialGradient(listOf(Theme.ambient, Theme.bg)))) {
        val k = minOf(maxWidth.value * 0.96f / 600f, maxHeight.value / 300f, 1f)
        Box(Modifier.align(Alignment.Center).size(600.dp, 300.dp).graphicsLayer { scaleX = k; scaleY = k; alpha = fade.value }.onSizeChanged { boxSize = it }.onGloballyPositioned { boxCoords = it }) {
            // ripple
            if (rippleOn) Canvas(Modifier.fillMaxSize()) {
                val r = 70.dp.toPx() * (1f + 1.3f * ripple.value)
                drawCircle(Theme.light.copy(alpha = 0.7f * (1f - ripple.value)), r, Offset(size.width / 2, size.height / 2), style = Stroke(3.dp.toPx()))
            }
            // orb
            Canvas(Modifier.fillMaxSize().graphicsLayer {
                translationX = orbX.value; translationY = orbY.value; scaleX = orbScale.value; scaleY = orbScale.value; alpha = orbA.value
            }) {
                val c = Offset(size.width / 2, size.height / 2)
                val haloAlpha = if (pulseOn) halo else 1f
                drawCircle(Brush.radialGradient(listOf(glow.copy(alpha = 0.7f * haloAlpha), glow.copy(alpha = 0f)), c, 130.dp.toPx()), 130.dp.toPx(), c)
                drawCircle(Brush.radialGradient(0f to bg, 0.55f to orbMid, 0.86f to glow.copy(alpha = 0.9f), 1f to rim, center = c, radius = 70.dp.toPx()), 70.dp.toPx(), c)
                drawCircle(rim.copy(alpha = 0.6f), 69.dp.toPx(), c, style = Stroke(2.dp.toPx()))
            }
            Row(Modifier.align(Alignment.Center).onGloballyPositioned { c -> rowPos = c.positionInParent() }, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
                Box(Modifier.size(72.dp).alignBy { it.measuredHeight - with(d) { 2.5.dp.roundToPx() } }.onGloballyPositioned { c -> slotCoords = c; slotInRow = c.positionInParent().let { p -> Offset(p.x + c.size.width / 2f, p.y + c.size.height / 2f) } })
                listOf("R", "B", "O").forEachIndexed { i, s ->
                    androidx.compose.material3.Text(s, color = Theme.text, fontSize = 96.sp, fontWeight = FontWeight.ExtraLight, modifier = Modifier.alignByBaseline().graphicsLayer { alpha = letters[i].value; translationX = (-14f + 14f * letters[i].value) * density })
                }
            }
        }
    }
}

