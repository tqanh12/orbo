package app.orbo.android

import androidx.compose.runtime.Composable

/** Android TV build (app.orbo.tv): same logic as the phone app, 10-foot UI from TvApp (APP_SPEC 16). */
object Flavor {
    const val tv = true
    /** App leaves the screen: refresh the Android TV home "Continue watching" row (Watch Next). */
    /** The phone can cast to this TV only while Orbo is on screen (APP_SPEC 16.7). */
    fun onStop(a: android.app.Activity) { TvWatchNext.sync(a); TvLan.visible = false; TvLan.stop(a) }
    /** ExoPlayer drew no picture: switch this playback to libVLC unless the user pinned Exo. true = switched. */
    fun noPicture(req: PlayRequest, pos: Double): Boolean { if (TvVlc.mode() == "exo") return false; TvVlc.take(req, pos); return true }
    fun onStart(a: android.app.Activity) { TvLan.visible = true; TvLan.start(a) }
}

@Composable
fun FlavorContent(@Suppress("UNUSED_PARAMETER") phone: @Composable () -> Unit) = TvApp()
