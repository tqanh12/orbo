package app.orbo.android

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily

private fun c(v: Long) = Color(0xFF000000 or v)

/** Fixed colours (Cane 18/12, APP_SPEC 1.2), same as iOS Theme / web style.css: UI white/black; app icon, intro and toggles keep the original Orbo purple-blue.
 *  The app colour option (6 presets) was removed again; a later theme feature can make these state again. */
object Theme {
    val bg = c(0x000000); val deep = c(0x0E0E10); val surface = c(0x1C1C20); val accent = c(0xF2F2F2)
    val light = c(0xD9D9D9); val text = c(0xF5F5F5); val purple = c(0x9A9A9A)
    val onAccent = Color.Black
    /** Orbo purple: toggles (switch "on" track). */
    val brand = c(0x4658F0)
    /** Continue-watching / progress bars keep the original blue -> violet (heritage, Cane 17/12). */
    val heritageBar = listOf(Color(0xFF4658F0), Color(0xFF8A4DFF))
    val imdb = Color(0xFFF5C518)
}

val RankFont = FontFamily(Font(R.font.cinesence))

object Haptic {
    private fun vib(): Vibrator? = runCatching {
        if (Build.VERSION.SDK_INT >= 31) (Net.ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
        else @Suppress("DEPRECATION") Net.ctx.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
    }.getOrNull()
    private fun predefined(id: Int, fallbackMs: Long) { runCatching { val v = vib() ?: return
        if (Build.VERSION.SDK_INT >= 29) v.vibrate(VibrationEffect.createPredefined(id)) else v.vibrate(VibrationEffect.createOneShot(fallbackMs, VibrationEffect.DEFAULT_AMPLITUDE)) } }
    fun tap() = predefined(VibrationEffect.EFFECT_TICK, 12)
    fun tick() = predefined(VibrationEffect.EFFECT_HEAVY_CLICK, 20)
    fun select() = predefined(VibrationEffect.EFFECT_TICK, 8)
    fun success() = predefined(VibrationEffect.EFFECT_CLICK, 25)
    fun medium() = predefined(VibrationEffect.EFFECT_CLICK, 18)
    fun view(v: View) { runCatching { v.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS) } }
}

/** Breathing placeholder (opacity 1 <-> 0.45, 0.9 s). */
@Composable
fun Modifier.pulse(): Modifier {
    val a = rememberInfiniteTransition(label = "pulse").animateFloat(1f, 0.45f, infiniteRepeatable(tween(900, easing = FastOutSlowInEasing), RepeatMode.Reverse), label = "p")
    return alpha(a.value)
}

fun Modifier.skeleton(c: Color = Color.White.copy(alpha = 0.07f)): Modifier = background(c)

/** The ORBO wordmark + intro letters: iOS draws them in SF .ultraLight (weight 100). Android's ExtraLight (200) fell back to a
 *  heavier face on some phones, so the system thin face (Roboto Thin, "sans-serif-thin") is asked for by name (Cane 19/12). */
/** SF Pro Display Ultralight, glyphs O R B O only (res/font/orbo_thin.otf): the wordmark looks the same as on iOS / web. */
val OrboThin = FontFamily(Font(R.font.orbo_thin, androidx.compose.ui.text.font.FontWeight.Thin))
