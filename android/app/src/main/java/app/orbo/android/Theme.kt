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

object Theme {
    val bg = Color(0xFF02030D); val deep = Color(0xFF0B0F35); val surface = Color(0xFF10165A); val accent = Color(0xFF4658F0)
    val light = Color(0xFF8FA6FF); val text = Color(0xFFDFE6FF); val purple = Color(0xFF8A4DFF)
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
