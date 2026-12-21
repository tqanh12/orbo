package app.orbo.android

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Real picture aspect of a trailer whose 16:9 file has black bars baked in (21:9 films, Cane 18/12): YouTube's own frame grabs
 * (hq1-3.jpg = frames at 25/50/75 %, 480x360 with the 16:9 picture in the middle 270 rows) are scanned for dark rows; the
 * tallest picture of the three wins, so a dark scene never zooms too much. 16/9 when there are no bars or nothing could be read.
 */
object TrailerAspect {
    private val memo = HashMap<String, Float>()
    suspend fun of(key: String): Float = memo[key] ?: withContext(Dispatchers.IO) {
        var rows = 0
        for (i in 1..3) runCatching {
            val b = java.net.URL("https://i.ytimg.com/vi/$key/hq$i.jpg").openStream().use { android.graphics.BitmapFactory.decodeStream(it) } ?: return@runCatching
            val w = b.width; val h = b.height; val px = IntArray(w)
            var first = -1; var last = -1
            for (y in 0 until h) {
                b.getPixels(px, 0, w, 0, y, w, 1)
                var sum = 0L; var n = 0
                var x = 0; while (x < w) { val c = px[x]; sum += (((c shr 16) and 255) * 3 + ((c shr 8) and 255) * 6 + (c and 255)) / 10; n++; x += 4 }
                if (sum / n > 18) { if (first < 0) first = y; last = y }
            }
            b.recycle()
            if (first >= 0) rows = maxOf(rows, last - first + 1)
        }
        val a = if (rows <= 0) 16f / 9f else (480f / rows).coerceIn(16f / 9f, 2.8f)
        val r = if (a < 1.9f) 16f / 9f else a   // small differences = no bars (rounding, dark edges)
        memo[key] = r; r
    }
    fun remember(key: String, a: Float) { synchronized(memo) { memo[key] = a } }
    /** Share of the frame's height that is picture (1 = no black bars): rows brighter than black, only when the dark bands above
     *  and below are about equal (a dark scene is not a letterbox). */
    fun pictureShare(b: android.graphics.Bitmap): Float {
        val w = b.width; val h = b.height; if (w < 8 || h < 8) return 1f
        val px = IntArray(w); var first = -1; var last = -1
        for (y in 0 until h) {
            b.getPixels(px, 0, w, 0, y, w, 1)
            var sum = 0L; var n = 0
            var x = 0; while (x < w) { val c = px[x]; sum += (((c shr 16) and 255) * 3 + ((c shr 8) and 255) * 6 + (c and 255)) / 10; n++; x += 2 }
            if (sum / n > 18) { if (first < 0) first = y; last = y }
        }
        if (first < 0) return 1f
        val top = first; val bottom = h - 1 - last
        if (top < h * 0.04f || kotlin.math.abs(top - bottom) > h * 0.04f) return 1f
        return (last - first + 1).toFloat() / h
    }
    /** Extra zoom so a letterboxed picture of aspect [a] covers a [w] x [h] box after object-fit: cover. */
    fun zoom(a: Float, w: Float, h: Float): Float { val s = maxOf(w / 16f, h / 9f); val contentH = s * 16f / a; return maxOf(1f, h / contentH) }
}
