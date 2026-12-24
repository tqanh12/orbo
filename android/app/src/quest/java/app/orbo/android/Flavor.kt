package app.orbo.android

import androidx.compose.runtime.Composable

/** Meta Quest build (app.orbo.quest): the phone app in a big panel (QuestActivity, Spatial SDK). Same logic as phone. */
object Flavor {
    const val tv = false
    fun onStop(a: android.app.Activity) {}
    fun onStart(a: android.app.Activity) {}
}

@Composable
fun FlavorContent(phone: @Composable () -> Unit) = phone()
