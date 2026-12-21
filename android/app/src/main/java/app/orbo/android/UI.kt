package app.orbo.android

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.em
import androidx.compose.ui.window.Popup
import coil.ImageLoader
import coil.compose.AsyncImage
import coil.disk.DiskCache
import coil.memory.MemoryCache
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.size.Size
import java.io.File

fun imageLoader(c: android.content.Context) = ImageLoader.Builder(c)
    .memoryCache { MemoryCache.Builder(c).maxSizePercent(0.25).build() }
    .diskCache { DiskCache.Builder().directory(File(c.cacheDir, "img")).maxSizeBytes(600L * 1024 * 1024).build() }
    .okHttpClient { okhttp3.OkHttpClient.Builder().connectTimeout(15, java.util.concurrent.TimeUnit.SECONDS).readTimeout(20, java.util.concurrent.TimeUnit.SECONDS)
        .dispatcher(okhttp3.Dispatcher().apply { maxRequests = 64; maxRequestsPerHost = 24 }).build() }   // default is 5 per host: posters of one CDN (metahub) queued up
    .respectCacheHeaders(false).crossfade(false).build()

/** Metahub small posters are upgraded to /big/ (same as String.hiRes on iOS). */
fun String.hiRes(): String = replace("/medium/", "/big/").replace("/small/", "/big/")

@Composable
fun OImage(url: String?, modifier: Modifier = Modifier, maxPx: Int = 600, scale: ContentScale = ContentScale.Crop, alignment: Alignment = Alignment.Center, fade: Int = 250, fallback: String? = null, onLoaded: (() -> Unit)? = null, onFailed: (() -> Unit)? = null) {
    var useFb by remember(url) { mutableStateOf(false) }
    val shown = if (useFb) fallback else url
    if (shown.isNullOrEmpty()) { Box(modifier); return }
    val ctx = LocalContext.current
    AsyncImage(
        model = ImageRequest.Builder(ctx).data(shown).size(Size(maxPx, maxPx)).precision(coil.size.Precision.INEXACT).crossfade(fade).memoryCachePolicy(CachePolicy.ENABLED).diskCachePolicy(CachePolicy.ENABLED).build(),
        contentDescription = null, modifier = modifier, contentScale = scale, alignment = alignment, onSuccess = { onLoaded?.invoke() }, onError = { if (!useFb && fallback != null) useFb = true else onFailed?.invoke() })
}

/** Click without ripple. */
fun Modifier.tap(enabled: Boolean = true, onClick: () -> Unit): Modifier = clickable(interactionSource = null, indication = null, enabled = enabled, onClick = onClick)

@OptIn(ExperimentalFoundationApi::class)
fun Modifier.tapOrHold(onHold: () -> Unit, onClick: () -> Unit): Modifier = combinedClickable(interactionSource = null, indication = null, onClick = onClick, onLongClick = { Haptic.medium(); onHold() })

@Composable fun H(text: String, style: TextStyle = TextStyle(), modifier: Modifier = Modifier, color: Color = Theme.text, size: Int = 14, weight: FontWeight = FontWeight.Normal, maxLines: Int = Int.MAX_VALUE, align: androidx.compose.ui.text.style.TextAlign? = null) =
    Text(text, modifier, color = color, fontSize = size.sp, fontWeight = weight, maxLines = maxLines, overflow = TextOverflow.Ellipsis, textAlign = align, style = style)

@Composable
fun Capsule(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector? = null, filled: Boolean = true, modifier: Modifier = Modifier, onHold: (() -> Unit)? = null, onClick: () -> Unit) {
    val bgc = if (filled) Color.White else Color.White.copy(alpha = 0.2f); val fg = if (filled) Color.Black else Color.White
    Row(modifier.clip(CircleShape).background(bgc).let { if (onHold != null) it.tapOrHold(onHold, onClick) else it.tap(onClick = onClick) }.padding(horizontal = 22.dp, vertical = 11.dp),
        Arrangement.Center, Alignment.CenterVertically) {
        if (icon != null) { Icon(icon, null, tint = fg, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(6.dp)) }
        Text(label, color = fg, fontSize = 15.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable fun Pill(label: String, selected: Boolean, onClick: () -> Unit) {
    Box(Modifier.clip(CircleShape).background(if (selected) Color.White else Color(0xFF767680).copy(alpha = 0.24f)).border(1.dp, if (selected) Color.White else Color.White.copy(alpha = 0.1f), CircleShape).tap { Haptic.select(); onClick() }.padding(horizontal = 16.dp, vertical = 7.dp)) {   // Glass pill (web html.glass .pill)
        Text(label, color = if (selected) Theme.onAccent else Color.White, fontSize = 15.sp, fontWeight = FontWeight.Medium)
    }
}

/** Glassy surface (stand-in for iOS ultraThinMaterial: translucent dark + hairline). */
fun Modifier.glass(shape: androidx.compose.ui.graphics.Shape = RoundedCornerShape(18.dp), alpha: Float = 0.55f): Modifier =
    this.clip(shape).background(Color(0xFF2A2A2E).copy(alpha = alpha)).border(1.dp, Color.White.copy(alpha = 0.2f), shape)

@Composable
fun Toast() {
    val s = App.toast
    Box(Modifier.fillMaxSize().statusBarsPadding(), Alignment.TopCenter) {
        AnimatedVisibility(s != null, enter = slideInVertically { -it } + fadeIn(), exit = slideOutVertically { -it } + fadeOut()) {
            Text(s ?: "", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 8.dp).glass(CircleShape, 0.85f).padding(horizontal = 16.dp, vertical = 9.dp))
        }
    }
}

// ---- Poster card with long-press menu
data class MenuItem(val label: String, val destructive: Boolean = false, val icon: androidx.compose.ui.graphics.vector.ImageVector? = null, val onClick: () -> Unit)

object MenuState { var open by mutableIntStateOf(0) }

@Composable
fun HoldMenu(items: List<MenuItem>, onDismiss: () -> Unit) {
    DisposableEffect(Unit) { MenuState.open++; onDispose { MenuState.open-- } }
    val d = LocalDensity.current
    val margin = with(d) { 12.dp.roundToPx() }; val bottomReserve = with(d) { 110.dp.roundToPx() }
    val pos = remember(d) { object : androidx.compose.ui.window.PopupPositionProvider {
        override fun calculatePosition(anchorBounds: androidx.compose.ui.unit.IntRect, windowSize: androidx.compose.ui.unit.IntSize, layoutDirection: androidx.compose.ui.unit.LayoutDirection, popupContentSize: androidx.compose.ui.unit.IntSize): androidx.compose.ui.unit.IntOffset {
            val x = (anchorBounds.center.x - popupContentSize.width / 2).coerceIn(margin, maxOf(margin, windowSize.width - popupContentSize.width - margin))
            val below = anchorBounds.bottom + margin
            val y = if (below + popupContentSize.height <= windowSize.height - bottomReserve) below
                else (anchorBounds.top - popupContentSize.height - margin).let { if (it >= margin) it else (windowSize.height - bottomReserve - popupContentSize.height).coerceAtLeast(margin) }
            return androidx.compose.ui.unit.IntOffset(x, y)
        } } }
    Popup(popupPositionProvider = pos, onDismissRequest = onDismiss) {
        Column(Modifier.width(230.dp).glass(RoundedCornerShape(16.dp), 0.96f).padding(vertical = 6.dp)) {
            items.forEach { item ->
                Row(Modifier.fillMaxWidth().tap { onDismiss(); item.onClick() }.padding(horizontal = 16.dp, vertical = 11.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    item.icon?.let { ic -> Icon(ic, null, tint = if (item.destructive) Color(0xFFFF6B6B) else Color.White.copy(alpha = 0.9f), modifier = Modifier.size(18.dp)) }
                    Text(item.label, color = if (item.destructive) Color(0xFFFF6B6B) else Color.White, fontSize = 15.sp, modifier = Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
fun posterMenu(m: Meta, extra: List<MenuItem> = emptyList()): List<MenuItem> {
    val inList = App.inWatchlist(m); val watched = App.isWatched(m)
    return buildList {
        add(MenuItem(t(if (inList) "removeFromList" else "addToList")) { App.toggleWatchlist(m) })
        if (!watched) add(MenuItem(t("markWatched")) { App.markWatched(m); App.showToast(t("markWatched")) })
        addAll(extra)
        add(MenuItem(t("hideTitle"), true) { App.hide(m) })
    }
}

@Composable
fun PosterCard(m: Meta, width: Dp = (100 * App.posterScale).dp, showTitle: Boolean? = null, onOpen: (Meta) -> Unit) {
    App.rev; val showTitle = showTitle ?: App.prefs.getBoolean("showTitles", false)
    var menu by remember { mutableStateOf(false) }
    val bounds = remember { arrayOfNulls<androidx.compose.ui.geometry.Rect>(1) }
    Column(Modifier.width(width)) {
        Box(Modifier.width(width).aspectRatio(1f / 1.5f).onGloballyPositioned { c -> bounds[0] = androidx.compose.ui.geometry.Rect(c.positionInWindow(), androidx.compose.ui.geometry.Size(c.size.width.toFloat(), c.size.height.toFloat())) }
            .clip(RoundedCornerShape(14.dp)).background(Theme.surface).tapOrHold({ menu = true }) { Haptic.tap(); bounds[0]?.let { Nav.zoom = ZoomFrom(it, m.poster?.takeIf { u -> u.isNotEmpty() }?.hiRes(), System.currentTimeMillis()) }; onOpen(m) }) {
            val fb = if (m.id.startsWith("tt")) "https://images.metahub.space/poster/medium/${m.imdbID}/img" else null
            Text(m.name, color = Theme.text, fontSize = 11.sp, modifier = Modifier.padding(6.dp))   // shows when the poster is missing or fails to load
            if (!m.poster.isNullOrEmpty() || fb != null) OImage(m.poster?.takeIf { it.isNotEmpty() }?.hiRes() ?: fb, Modifier.fillMaxSize(), maxPx = (width.value * 3).toInt(), fallback = fb)
            Box(Modifier.matchParentSize().glassRim(RoundedCornerShape(14.dp)))
            if (menu) HoldMenu(posterMenu(m)) { menu = false }
        }
        if (showTitle) Text(m.name, color = Theme.text.copy(alpha = 0.85f), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
    }
}

@Composable fun SkeletonCard(width: Dp = (100 * App.posterScale).dp) {
    Box(Modifier.width(width).aspectRatio(1f / 1.5f).clip(RoundedCornerShape(14.dp)).shimmer())
}

/** Netflix-style pull to refresh indicator (12 spokes) driven by pull distance. */
@Composable
fun SpokeSpinner(progress: Float, spinning: Boolean, modifier: Modifier = Modifier) {
    val inf = rememberInfiniteTransition(label = "spin")
    val step by inf.animateFloat(0f, 12f, infiniteRepeatable(tween(1000, easing = LinearEasing)), label = "s")
    // same geometry as iOS SpokeSpinner: 2.6 x 8 capsules whose centre sits 11 from the middle (spokes span 7..15),
    // whatever frame the caller gives (it used to scale with a 44 dp frame and looked far too big, Cane 19/12)
    androidx.compose.foundation.Canvas(modifier) {
        val w = 2.6.dp.toPx(); val r0 = 7.dp.toPx() + w / 2; val r1 = 15.dp.toPx() - w / 2
        for (i in 0 until 12) {
            val lit = if (spinning) { val d = ((step.toInt() - i) % 12 + 12) % 12; 1f - d / 12f * 0.8f } else if (progress * 12 > i) 1f else 0.25f
            val a = Math.toRadians(i * 30.0 - 90)
            val c = Offset(center.x + (r0 * Math.cos(a)).toFloat(), center.y + (r0 * Math.sin(a)).toFloat())
            val e = Offset(center.x + (r1 * Math.cos(a)).toFloat(), center.y + (r1 * Math.sin(a)).toFloat())
            drawLine(Color.White.copy(alpha = lit.coerceIn(0.25f, 1f)), c, e, w, cap = androidx.compose.ui.graphics.StrokeCap.Round)
        }
    }
}

fun Color.alphaMul(a: Float) = copy(alpha = alpha * a)

/** White ring while the element has D-pad focus (Android TV remote); never shows on touch screens. */
@Composable
fun Modifier.focusRing(shape: androidx.compose.ui.graphics.Shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp), width: Dp = 2.dp): Modifier {
    var f by remember { mutableStateOf(false) }
    // D-pad focus ring drawn OUTSIDE the item with a small gap (Cane 18/12): it stays visible on a selected (white) item too
    return this.onFocusChanged { f = it.isFocused }.drawWithContent {
        drawContent()
        if (f) { val g = 4.dp.toPx(); val sw = width.toPx()
            val o = shape.createOutline(androidx.compose.ui.geometry.Size(size.width + 2 * g, size.height + 2 * g), layoutDirection, this)
            translate(-g, -g) { drawOutline(o, Color.White, style = Stroke(sw)) } }
    }
}

/** Password / API-key mask with the dots close together like iOS (Cane 19/12): the platform bullet of some system fonts
 *  (e.g. MIUI/HyperOS) has a very wide advance, so the dots are drawn in the fixed-width monospace face, slightly tightened. */
object TightMask : androidx.compose.ui.text.input.VisualTransformation {
    override fun filter(text: androidx.compose.ui.text.AnnotatedString): androidx.compose.ui.text.input.TransformedText {
        val n = text.length
        val s = androidx.compose.ui.text.AnnotatedString("\u2022".repeat(n), spanStyles = if (n == 0) emptyList() else listOf(
            androidx.compose.ui.text.AnnotatedString.Range(androidx.compose.ui.text.SpanStyle(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace, letterSpacing = (-0.1).em), 0, n)))
        return androidx.compose.ui.text.input.TransformedText(s, androidx.compose.ui.text.input.OffsetMapping.Identity)
    }
}
