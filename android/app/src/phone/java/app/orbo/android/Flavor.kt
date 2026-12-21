package app.orbo.android

import androidx.compose.runtime.Composable

/** Phone / tablet build (app.orbo.android). The TV build has its own copy of this file in src/tv. */
object Flavor {
    const val tv = false
    fun onStop(a: android.app.Activity) {}
    fun noPicture(@Suppress("UNUSED_PARAMETER") req: PlayRequest, @Suppress("UNUSED_PARAMETER") pos: Double) = false
    fun onStart(a: android.app.Activity) {}
}

@Composable
fun FlavorContent(phone: @Composable () -> Unit) = phone()
