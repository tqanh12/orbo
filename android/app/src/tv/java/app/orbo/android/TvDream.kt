package app.orbo.android

import android.service.dreams.DreamService
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.SavedStateRegistry
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Android TV screensaver (APP_SPEC 16.9): a slow slideshow of backdrops + title logos from Top 10 (movies, series) and the
 *  TV's last profile's My List, with a clock. Picked in Android TV Settings > Screen saver (shortcut in Orbo Settings > Account).
 *  Kid profiles get the kids Top 10 only; hidden titles never show; a PIN profile's My List is left out. */
class OrboDream : DreamService(), LifecycleOwner, SavedStateRegistryOwner {
    private val reg = LifecycleRegistry(this)
    private val saved = SavedStateRegistryController.create(this)
    override val lifecycle: Lifecycle get() = reg
    override val savedStateRegistry: SavedStateRegistry get() = saved.savedStateRegistry

    override fun onCreate() { super.onCreate(); saved.performRestore(null); reg.handleLifecycleEvent(Lifecycle.Event.ON_CREATE) }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        isInteractive = false; isFullscreen = true
        window.decorView.setViewTreeLifecycleOwner(this); window.decorView.setViewTreeSavedStateRegistryOwner(this)
        setContentView(ComposeView(this).apply { setViewTreeLifecycleOwner(this@OrboDream); setViewTreeSavedStateRegistryOwner(this@OrboDream); setContent { DreamSlides() } })
    }
    override fun onDreamingStarted() { super.onDreamingStarted(); reg.handleLifecycleEvent(Lifecycle.Event.ON_START); reg.handleLifecycleEvent(Lifecycle.Event.ON_RESUME) }
    override fun onDreamingStopped() { reg.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE); reg.handleLifecycleEvent(Lifecycle.Event.ON_STOP); super.onDreamingStopped() }
    override fun onDestroy() { reg.handleLifecycleEvent(Lifecycle.Event.ON_DESTROY); super.onDestroy() }
}

private data class DreamSlide(val meta: Meta, val art: String, val tag: String)

private suspend fun dreamSlides(): List<DreamSlide> = withContext(Dispatchers.IO) {
    val p = App.prefs.getString("lastProfileID", null)?.let { id -> App.profiles.firstOrNull { it.id.equals(id, true) } } ?: App.profiles.firstOrNull()
    val lang = p?.language ?: App.lastLang
    if (Backend.access == null && App.email != null) runCatching { Backend.restore() }
    val hid = (p?.hidden ?: emptyList()).flatMap { listOf(it.id, it.id.substringBefore(":")) }.toSet()
    val kidAge = if (p?.kid == true) p.kidMaxAge else null
    val top = runCatching {
        val m = SharedTop10.load(false, kidAge, p?.onlyReleased ?: false, lang); val s = SharedTop10.load(true, kidAge, p?.onlyReleased ?: false, lang)
        (0 until maxOf(m.size, s.size)).flatMap { listOfNotNull(m.getOrNull(it), s.getOrNull(it)) }
    }.getOrDefault(emptyList()).mapNotNull { m -> m.background?.let { DreamSlide(m, it, "Top 10") } }
    val mine = if (p == null || p.pin != null || p.kid) emptyList() else p.watchlist.filter { it.id.startsWith("tt") }.take(20).map {
        DreamSlide(it.meta(), "https://images.metahub.space/background/large/${it.id.substringBefore(":")}/img", tr("Danh sách của tôi", "My List")) }
    val seen = mutableSetOf<String>()
    (top + mine).filter { it.meta.id !in hid && it.meta.imdbID !in hid && seen.add(it.meta.imdbID) }.shuffled().take(40)
}

@Composable
private fun DreamSlides() {
    var slides by remember { mutableStateOf<List<DreamSlide>>(emptyList()) }
    var i by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { slides = dreamSlides() }
    LaunchedEffect(slides) { if (slides.size > 1) while (true) { delay(10_000); i = (i + 1) % slides.size } }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        Crossfade(slides.getOrNull(i), animationSpec = tween(1600), label = "dream") { s ->
            if (s != null) Box(Modifier.fillMaxSize()) {
                // slow push-in (Ken Burns), restarted per slide
                val k = remember { Animatable(1f) }
                LaunchedEffect(Unit) { k.animateTo(1.08f, tween(11_600, easing = LinearEasing)) }
                AsyncImage(s.art, null, Modifier.fillMaxSize().graphicsLayer { scaleX = k.value; scaleY = k.value }, contentScale = ContentScale.Crop)
                Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Color.Black.copy(alpha = 0.75f), 0.55f to Color.Transparent)))
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.55f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.8f))))
                Column(Modifier.align(Alignment.BottomStart).padding(start = 64.dp, bottom = 56.dp)) {
                    LogoView(s.meta, maxWidth = 420.dp, maxHeight = 140.dp, fontSize = 40)
                    Text(s.tag, color = Color.White.copy(alpha = 0.7f), fontSize = 16.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 14.dp))
                }
            }
        }
        DreamClock(Modifier.align(Alignment.TopEnd).padding(top = 40.dp, end = 56.dp))
    }
}

@Composable
private fun DreamClock(modifier: Modifier) {
    val fmt = remember { java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT) }
    var now by remember { mutableStateOf(fmt.format(java.util.Date())) }
    LaunchedEffect(Unit) { while (true) { now = fmt.format(java.util.Date()); delay(15_000) } }
    Column(modifier, horizontalAlignment = Alignment.End) {
        Text(now, color = Color.White, fontSize = 40.sp, fontWeight = FontWeight.Light)
        Text("ORBO", color = Color.White.copy(alpha = 0.55f), fontSize = 16.sp, fontFamily = OrboThin, fontWeight = FontWeight.Thin, letterSpacing = 4.sp)
    }
}
