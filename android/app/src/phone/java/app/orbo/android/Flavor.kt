package app.orbo.android

import androidx.compose.runtime.Composable

/** Phone / tablet build (app.orbo.android). The TV build has its own copy of this file in src/tv. */
object Flavor { const val tv = false }

@Composable
fun FlavorContent(phone: @Composable () -> Unit) = phone()
