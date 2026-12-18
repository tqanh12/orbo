package app.orbo.android

import androidx.compose.runtime.Composable

/** Android TV build (app.orbo.tv): same logic as the phone app, 10-foot UI from TvApp (APP_SPEC 16). */
object Flavor { const val tv = true }

@Composable
fun FlavorContent(@Suppress("UNUSED_PARAMETER") phone: @Composable () -> Unit) = TvApp()
