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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily

/** App colour presets (APP_SPEC 1.4 "App colour"), same values as iOS Theme / web theme.ts. White is the default; "purple" = the original look. */
enum class AccentPreset(val bg: Long, val deep: Long, val surface: Long, val accent: Long, val light: Long, val text: Long,
                        val glow: Long, val orbMid: Long, val rim: Long, val second: Long, val onAccentDark: Boolean, val ambient: Long) {
    white(0x000000, 0x0E0E10, 0x1C1C20, 0xF2F2F2, 0xD9D9D9, 0xF5F5F5, 0xFFFFFF, 0x1A1A1A, 0xFFFFFF, 0x9A9A9A, true, 0x2A2A2E),
    purple(0x02030D, 0x0B0F35, 0x10165A, 0x4658F0, 0x8FA6FF, 0xDFE6FF, 0x6A7BFF, 0x10165A, 0xCFE0FF, 0x8A4DFF, false, 0x0B0F35),
    red(0x000000, 0x140607, 0x2A1012, 0xE5484D, 0xFF9A9A, 0xFFE8E8, 0xFF5A5F, 0x3A0B0E, 0xFFD6D6, 0xFF7A45, false, 0x2E0C0F),
    green(0x000000, 0x06140B, 0x10291A, 0x2FBF71, 0x8FE3B5, 0xE4FFEF, 0x3DDC84, 0x0B3A1F, 0xD6FFE8, 0x22C3A6, true, 0x0C2E19),
    yellow(0x000000, 0x141106, 0x2A2410, 0xF2C94C, 0xFFE08A, 0xFFF8E1, 0xFFD54F, 0x3A300B, 0xFFF4CC, 0xFF9F1C, true, 0x2E270C),
    blue(0x000000, 0x06101C, 0x0F2236, 0x2F80ED, 0x8CC3FF, 0xE3F1FF, 0x4DA3FF, 0x0B2547, 0xD6ECFF, 0x00C2FF, false, 0x0C2140);
    val swatch get() = c(accent)
    val nameKey get() = "color" + name.replaceFirstChar { it.uppercase() }
}
private fun c(v: Long) = Color(0xFF000000 or v)

/** Every coloured UI piece reads Theme.*: values come from the chosen preset (state, so the UI recomposes when it changes). */
object Theme {
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-theme", 0)
    var preset by mutableStateOf(runCatching { AccentPreset.valueOf(Net.ctx.getSharedPreferences("orbo-theme", 0).getString("accent", "white")!!) }.getOrDefault(AccentPreset.white))
        private set
    fun set(p: AccentPreset) { prefs.edit().putString("accent", p.name).apply(); preset = p }
    val bg get() = c(preset.bg); val deep get() = c(preset.deep); val surface get() = c(preset.surface); val accent get() = c(preset.accent)
    val light get() = c(preset.light); val text get() = c(preset.text); val purple get() = c(preset.second)
    val glow get() = c(preset.glow); val ambient get() = c(preset.ambient); val orbMid get() = c(preset.orbMid); val rim get() = c(preset.rim)
    val onAccent get() = if (preset.onAccentDark) Color.Black else Color.White
    /** Continue-watching / progress bars keep the original blue -> violet in every preset (heritage, Cane 17/12). */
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
