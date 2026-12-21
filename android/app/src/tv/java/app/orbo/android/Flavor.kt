package app.orbo.android

import androidx.compose.runtime.Composable

/** Android TV build (app.orbo.tv): same logic as the phone app, 10-foot UI from TvApp (APP_SPEC 16). */
object Flavor {
    const val tv = true
    /** App leaves the screen: refresh the Android TV home "Continue watching" row (Watch Next). */
    /** The phone can cast to this TV only while Orbo is on screen (APP_SPEC 16.7). */
    fun onStop(a: android.app.Activity) { TvWatchNext.sync(a); TvLan.visible = false; TvLan.stop(a) }
    /** libVLC engine (TV only): allowed unless Settings > Playback > Player is pinned to Exo; [vlcFirst] = the user picked VLC. */
    fun vlcAllowed() = TvVlc.mode() != "exo"
    fun vlcFirst() = TvVlc.mode() == "vlc"
    fun vlcInfo(p: androidx.media3.common.Player): String? = TvVlc.info(p)
    fun vlcPlayer(ctx: android.content.Context): androidx.media3.common.Player? = TvVlc.create(ctx)
    fun onStart(a: android.app.Activity) { TvLan.visible = true; TvLan.start(a) }
}

@Composable
fun FlavorContent(@Suppress("UNUSED_PARAMETER") phone: @Composable () -> Unit) = TvApp()
