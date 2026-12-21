package app.orbo.android

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** "Orbo Glass" building blocks (web glass.css is the reference, APP_SPEC 4.4a): thin light rim, frosted dark glass, iOS-style blue. */
object GlassC {
    val blue = Color(0xFF4C8DFF)
    val rim = Color.White.copy(alpha = 0.2f)
    val card = Color(0xFF1C1C1E)
    val frost = Color(0xFF3A3A40)
}

/** The 1 px light rim of every glass surface (web "style 2"). */
fun Modifier.glassRim(shape: Shape, alpha: Float = 0.2f): Modifier = this.border(1.dp, Color.White.copy(alpha = alpha), shape)

/** Frosted dark surface used by menus, buttons and small panels. */
fun Modifier.frost(shape: Shape, alpha: Float = 0.62f): Modifier = this.clip(shape).background(GlassC.frost.copy(alpha = alpha)).glassRim(shape)

/** Round glass button (back, +, ⋯). */
@Composable
fun GlassCircle(size: Dp = 44.dp, modifier: Modifier = Modifier, onClick: () -> Unit, content: @Composable BoxScope.() -> Unit) {
    Box(modifier.size(size).frost(CircleShape, 0.5f).tap { Haptic.tap(); onClick() }, Alignment.Center, content = content)
}

/** Big white pill (Play). */
@Composable
fun PlayPill(label: String, modifier: Modifier = Modifier, wide: Boolean = false, onHold: (() -> Unit)? = null, onClick: () -> Unit) {
    Row(modifier.height(50.dp).widthIn(min = if (wide) 280.dp else 190.dp).clip(CircleShape).background(Color(0xF7F6F6F8))
        .let { if (onHold != null) it.tapOrHold(onHold, onClick) else it.tap(onClick = onClick) }.padding(horizontal = 26.dp), Arrangement.Center, Alignment.CenterVertically) {
        Icon(Icons.Filled.PlayArrow, null, tint = Color.Black, modifier = Modifier.size(22.dp)); Spacer(Modifier.width(8.dp))
        Text(label, color = Color.Black, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }
}

/** Page dots: the current one is a pill that fills while the slide is shown (progress 0..1); dots at the edge shrink. */
@Composable
fun PageDots(n: Int, cur: Int, progress: () -> Float, modifier: Modifier = Modifier) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        for (i in 0 until n) {
            val d = kotlin.math.abs(i - cur)
            val w by animateDpAsState(if (d == 0) 28.dp else if (d <= 2) 7.dp else if (d == 3) 5.dp else 3.dp, tween(400), label = "dw")
            val h by animateDpAsState(if (d <= 2) 7.dp else if (d == 3) 5.dp else 3.dp, tween(400), label = "dh")
            Box(Modifier.size(w, h).clip(CircleShape).background(Color.White.copy(alpha = 0.36f))) {
                if (d == 0) Box(Modifier.fillMaxHeight().fillMaxWidth().graphicsLayer { scaleX = progress().coerceIn(0.25f, 1f); transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 0.5f) }.background(Color.White))
            }
        }
    }
}

/** Fades [content] in from nothing at the top to full at the bottom (used to blend a blurred copy of the picture into the sharp one). */
fun Modifier.fadeInDown(from: Float = 0.54f): Modifier = this.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
    drawContent()
    // web .gblur: the bottom 46 % blurs, fully blurred from 60 % of that band down
    drawRect(Brush.verticalGradient(0f to Color.Transparent, from to Color.Transparent, from + (1f - from) * 0.6f to Color.Black, 1f to Color.Black), blendMode = BlendMode.DstIn)
}

/** Grey placeholder with a light band sweeping across (web .skel). */
@Composable
fun Modifier.shimmer(base: Color = Color(0xFF26262B)): Modifier {
    val x by rememberInfiniteTransition(label = "shim").animateFloat(-1f, 2f, infiniteRepeatable(tween(1300, easing = FastOutSlowInEasing)), label = "sx")
    return this.background(base).drawWithContent {
        drawContent()
        val w = size.width
        drawRect(Brush.linearGradient(listOf(Color.Transparent, Color.White.copy(alpha = 0.1f), Color.Transparent), start = Offset(x * w - w * 0.3f, 0f), end = Offset(x * w + w * 0.3f, 0f)))
    }
}

val GlassCardShape = RoundedCornerShape(24.dp)
