package app.orbo.android

import android.os.Bundle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** Quest-only status shown on the control board (diagnostics). */
object QuestStatus { var panelStarted by mutableStateOf(false) }

/** The Orbo app inside the cinema screen: MainActivity with a standard launch mode so it can be embedded in an ActivityPanel. */
class QuestPanelActivity : MainActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        QuestStatus.panelStarted = true
        super.onCreate(savedInstanceState)
    }
}
