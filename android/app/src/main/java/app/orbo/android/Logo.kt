package app.orbo.android

import android.graphics.Bitmap
import androidx.compose.ui.draw.blur
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.layout.Box
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.*
import java.util.concurrent.ConcurrentHashMap

/** Title logos: loaded once, "is it readable on dark?" measured on a 32x32 sample (port of LogoTone.swift). */
object LogoTone {
    private val images = ConcurrentHashMap<String, Bitmap>()
    /** Memory trim (background / low memory): decoded logos go, they come back from the disk cache. */
    fun trim() = images.clear()
    private val dark = ConcurrentHashMap<String, Boolean>()
    private val missing = ConcurrentHashMap.newKeySet<String>()
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-logos", 0)
    fun resolved(key: String): String? = prefs.getString(key, null)
    fun remember(key: String, url: String) { if (prefs.all.size > 400) prefs.edit().clear().apply(); prefs.edit().putString(key, url).apply() }

    suspend fun image(url: String): Bitmap? {
        images[url]?.let { return it }
        if (url in missing) return null
        repeat(3) {
            val b = Backdrop.loadBitmap(url, 600)
            if (b != null) { val t = trimmed(b); if (images.size >= 120) images.clear(); images[url] = t; return t }   // bounded: long sessions
            delay(400)
        }
        return null
    }

    /** TMDB logos come with very different transparent borders, so one language's logo looked bigger than another's: the empty margin is cut off. */
    private fun trimmed(b: Bitmap): Bitmap {
        val w = b.width; val h = b.height; if (w == 0 || h == 0) return b
        val px = IntArray(w * h); b.getPixels(px, 0, w, 0, 0, w, h)
        var x0 = w; var x1 = -1; var y0 = h; var y1 = -1
        for (y in 0 until h) for (x in 0 until w) if ((px[y * w + x] ushr 24) > 100) { if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y }
        if (x1 < x0 || y1 < y0 || (x1 - x0 + 1 == w && y1 - y0 + 1 == h)) return b
        return Bitmap.createBitmap(b, x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }

    suspend fun isDark(url: String): Boolean = dark[url] ?: withContext(Dispatchers.Default) {
        val b = image(url) ?: return@withContext false
        val d = isDark(b); dark[url] = d; d
    }

    /** A "logo" with no transparent pixels is a picture, not a cut-out: drawn white-tinted it becomes a solid white box (Cane 25/12, TV picker). */
    fun isOpaqueBox(b: Bitmap): Boolean {
        val s = Bitmap.createScaledBitmap(b, 32, 32, true); var clear = 0
        for (y in 0 until 32) for (x in 0 until 32) if ((s.getPixel(x, y) ushr 24) < 26) clear++
        return clear < 8
    }

    /** Same rule on a loaded logo (key-art slides): black / near-black / dark grey logos are drawn white (APP_SPEC 3.6 LogoTone). */
    fun isDark(b: Bitmap): Boolean {
        val s = Bitmap.createScaledBitmap(b, 32, 32, true)
        var vis = 0.0; var w = 0.0; var clear = 0
        for (y in 0 until 32) for (x in 0 until 32) {
            val p = s.getPixel(x, y); val a = (p ushr 24) / 255.0; if (a < 0.1) clear++; if (a <= 0.8) continue   // only the solid core counts: a soft dark glow around white letters is not the logo
            val r = ((p shr 16) and 255) / 255.0 / a; val g = ((p shr 8) and 255) / 255.0 / a; val bl = (p and 255) / 255.0 / a
            w += 1; val mx = maxOf(r, g, bl); val mn = minOf(r, g, bl); val sat = if (mx > 0) (mx - mn) / mx else 0.0
            if (mx > 0.5 || (0.2126 * r + 0.7152 * g + 0.0722 * bl) > 0.4 || (sat > 0.35 && mx > 0.15)) vis += 1
        }
        return clear >= 8 && w > 0 && vis / w < 0.2   // no transparent margin = a picture, not a cut-out: tinting it would draw a white box
    }
}

@Composable
fun LogoView(meta: Meta, maxWidth: Dp = 260.dp, maxHeight: Dp = 90.dp, modifier: Modifier = Modifier, alignment: Alignment = Alignment.CenterStart, fontSize: Int = 30, bgLum: Float? = null, halo: Boolean = true, fit: Boolean = true, imgModifier: Modifier = Modifier, onSub: ((String?) -> Unit)? = null) {
    var img by remember(meta.id) { mutableStateOf<Bitmap?>(null) }; var isDark by remember(meta.id) { mutableStateOf(false) }; var failed by remember(meta.id) { mutableStateOf(false) }
    val lang = App.lang
    LaunchedEffect(meta.id, lang, meta.logo) {
        val given = meta.logo?.takeIf { it.isNotEmpty() }; val imdb = meta.id.startsWith("tt")
        var found: String? = null
        suspend fun firstLoadable(l: List<String>): String? { for (u in l) if (LogoTone.image(u) != null) return u; return null }
        val memo = "${meta.id}|$lang"
        // Cane 31/12: language of the logo that is shown (null = none, "?" = unknown) so the localized name can be printed under an original-language logo
        var iso: String? = "?"
        val set = if (onSub != null && Tmdb.key.isNotEmpty() && imdb) TmdbDetail.logoSet(meta.imdbID, meta.type == "series", lang) else null
        fun tail(u: String) = u.substringBefore("?").substringAfterLast("/")
        // a Cinesense logo is the same TMDB file in another size (w300/w780/original): match by file name, not by whole URL
        fun isoOf(u: String): String? = set?.logos?.firstOrNull { it.first == u || ("image.tmdb.org" in u && tail(it.first) == tail(u)) }?.let { it.second ?: "" } ?: if ("images.metahub.space" in u) "en" else "?"
        LogoTone.resolved(memo)?.let { found = firstLoadable(listOf(it)); if (found != null) iso = LogoTone.resolved("$memo|iso") ?: isoOf(it) }
        if (found == null && meta.fromCinesense && given != null) { found = firstLoadable(listOf(given)); if (found != null) iso = isoOf(given) }
        if (found == null && Tmdb.key.isNotEmpty() && imdb) {
            var darkOne: String? = null
            for (c in (set?.logos?.map { it.first } ?: TmdbDetail.logos(meta.imdbID, meta.type == "series", lang)).take(6)) {
                if (LogoTone.image(c) == null) continue
                if (LogoTone.isDark(c)) { if (darkOne == null) darkOne = c } else { found = c; break }
            }
            if (found == null) found = darkOne
            found?.let { iso = isoOf(it) }
        }
        if (found == null && imdb) { found = firstLoadable(listOf("https://images.metahub.space/logo/medium/${meta.imdbID}/img")); if (found != null) iso = "en" }
        if (found == null && given != null) { found = firstLoadable(listOf(given)); if (found != null) iso = isoOf(given) }
        val u = found; val b = u?.let { LogoTone.image(it) }
        if (u == null || b == null) { failed = true; onSub?.invoke(null); return@LaunchedEffect }
        LogoTone.remember(memo, u); LogoTone.remember("$memo|iso", iso ?: "?"); isDark = LogoTone.isDark(u); img = b; failed = false
        if (onSub != null) {
            fun plain(x: String) = java.text.Normalizer.normalize(x, java.text.Normalizer.Form.NFD).replace(Regex("\\p{Mn}"), "").replace('đ', 'd').replace('Đ', 'd').lowercase().replace(Regex("[^a-z0-9]+"), "")
            val sub = if (lang == "en" || iso == "?" || iso == lang || meta.name.isBlank()) null
                else (set?.names ?: emptyList()).let { names -> meta.name.takeIf { n -> plain(n).isNotEmpty() && names.none { plain(it) == plain(n) } } }
            onSub(sub)
        }
    }
    Box(modifier, contentAlignment = alignment) {
        val b = img
        // low contrast against the picture behind it (e.g. an orange logo on fire): white instead of its own colour
        val logoLum = remember(b) { b?.let { bm -> var sum = 0f; var n = 0; val sm = Bitmap.createScaledBitmap(bm, 32, 16, true); for (y in 0 until 16) for (x in 0 until 32) { val c = sm.getPixel(x, y); if (android.graphics.Color.alpha(c) > 128) { sum += (0.299f * android.graphics.Color.red(c) + 0.587f * android.graphics.Color.green(c) + 0.114f * android.graphics.Color.blue(c)) / 255f; n++ } }; if (n > 0) sum / n else null } }
        // a coloured logo keeps its own colours: when it does not stand out from the picture behind the text (brightness difference < 0.45) a soft dark halo is drawn behind it;
        // (Cane 28/12: dark halo only, a coloured logo never turns white)
        val diff = if (bgLum != null && logoLum != null) kotlin.math.abs(logoLum - bgLum) else null
        // a dark logo only needs to turn white on a dark picture; on a bright one (the art is no longer darkened) it stays readable as it is
        val whiteLogo = isDark && !(bgLum != null && bgLum >= 0.35f)
        val showHalo = halo && !whiteLogo && diff != null && diff < 0.45f
        if (b != null) {
            val sizeMod = if (fit) { val asp = b.width.toFloat() / b.height; val w = if (maxWidth.value / asp <= maxHeight.value) maxWidth else (maxHeight.value * asp).dp; Modifier.size(w, (w.value / asp).dp) } else Modifier.sizeIn(maxWidth = maxWidth, maxHeight = maxHeight)   // fit: every logo fills the box (small ones are enlarged)
            if (showHalo) repeat(3) { Image(b.asImageBitmap(), null, sizeMod.blur(7.dp), contentScale = ContentScale.Fit, colorFilter = ColorFilter.tint(Color.Black.copy(alpha = 0.9f))) }
            Image(b.asImageBitmap(), null, sizeMod.then(imgModifier), contentScale = ContentScale.Fit, colorFilter = if (whiteLogo) ColorFilter.tint(Color.White) else null)
        }
        else if (failed) Text(meta.name, color = Color.White, fontSize = fontSize.sp, fontWeight = FontWeight.ExtraBold)
        else Spacer(Modifier.height(maxHeight))
    }
}

/** Image with a detected subject, placed at (centre, targetY). Used by the hero and the detail header. */
@Composable
fun FocusImage(url: String?, modifier: Modifier = Modifier, targetY: Float = 0.4f, maxPx: Int = 1500) {
    var loaded by remember(url) { mutableStateOf<Triple<androidx.compose.ui.graphics.ImageBitmap, Float, Float>?>(null) }
    LaunchedEffect(url) {
        if (url.isNullOrEmpty()) return@LaunchedEffect
        FocusStore.get(url)?.let { loaded = it; return@LaunchedEffect }
        val b = Backdrop.loadBitmap(url, maxPx) ?: return@LaunchedEffect
        val (fx, fy) = withContext(Dispatchers.Default) { Backdrop.focal(b) }
        val t = Triple(b.asImageBitmap(), fx, fy); FocusStore.put(url, t); loaded = t
    }
    val a by androidx.compose.animation.core.animateFloatAsState(if (loaded != null) 1f else 0f, androidx.compose.animation.core.tween(300), label = "fi")
    loaded?.let { (img, fx, fy) -> FocusCanvas(img, fx, fy, targetY, 1f, modifier.graphicsLayerAlpha(a)) }
}
private fun Modifier.graphicsLayerAlpha(a: Float) = this.alpha(a)

/** Same picture logic, but with fallbacks: the first url that loads is shown (a failed or missing one no longer leaves the card grey for good), and a better
 *  url arriving later (episode still) replaces it without flashing. A fallback is only requested when the one before it failed (no extra requests otherwise). */
@Composable
fun FocusImage(urls: List<String?>, modifier: Modifier = Modifier, targetY: Float = 0.4f, maxPx: Int = 1500) {
    val list = urls.filter { !it.isNullOrEmpty() }.map { it!! }.distinct()
    var loaded by remember { mutableStateOf<Triple<androidx.compose.ui.graphics.ImageBitmap, Float, Float>?>(null) }
    LaunchedEffect(list) {
        for (u in list) {
            val hit = FocusStore.get(u)
            if (hit != null) { loaded = hit; return@LaunchedEffect }
            val b = Backdrop.loadBitmap(u, maxPx) ?: continue
            val (fx, fy) = withContext(Dispatchers.Default) { Backdrop.focal(b) }
            val t = Triple(b.asImageBitmap(), fx, fy); FocusStore.put(u, t); loaded = t; return@LaunchedEffect
        }
    }
    val a by androidx.compose.animation.core.animateFloatAsState(if (loaded != null) 1f else 0f, androidx.compose.animation.core.tween(300), label = "fi2")
    loaded?.let { (img, fx, fy) -> FocusCanvas(img, fx, fy, targetY, 1f, modifier.graphicsLayerAlpha(a)) }
}

object FocusStore {
    private val m = object : LinkedHashMap<String, Triple<androidx.compose.ui.graphics.ImageBitmap, Float, Float>>(16, 0.75f, true) { override fun removeEldestEntry(e: MutableMap.MutableEntry<String, Triple<androidx.compose.ui.graphics.ImageBitmap, Float, Float>>?) = size > 24 }
    @Synchronized fun get(u: String) = m[u]
    @Synchronized fun put(u: String, v: Triple<androidx.compose.ui.graphics.ImageBitmap, Float, Float>) { m[u] = v }
}
