package app.orbo.android

import androidx.compose.runtime.Composable

/** Phone / tablet build (app.orbo.android). The TV build has its own copy of this file in src/tv. */
object Flavor {
    const val tv = false
    fun onStop(a: android.app.Activity) {}
    fun vlcAllowed() = false
    fun vlcFirst() = false
    fun vlcInfo(@Suppress("UNUSED_PARAMETER") p: androidx.media3.common.Player): String? = null
    fun vlcPlayer(@Suppress("UNUSED_PARAMETER") ctx: android.content.Context): androidx.media3.common.Player? = null
    fun onStart(a: android.app.Activity) {}
}

@Composable
fun FlavorContent(phone: @Composable () -> Unit) = phone()
