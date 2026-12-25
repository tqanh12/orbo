package app.orbo.android

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay

/** New version on the TV (Update.kt): its own window like the exit dialog, so the remote stays inside. Back = Later. */
@Composable
fun TvUpdateDialog() {
    val ctx = LocalContext.current; val fr = remember { FocusRequester() }; val loading = Updates.progress != null
    Dialog({ Updates.later() }, DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
        LaunchedEffect(loading) { for (i in 0 until 10) { delay(80); if (runCatching { fr.requestFocus() }.isSuccess) break } }   // the buttons change when the download starts or ends
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)), contentAlignment = Alignment.Center) {
            Column(Modifier.width(600.dp).background(Color(0xFF262833), RoundedCornerShape(20.dp)).padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(Updates.title, color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.Bold)
                TvDim(Updates.text)
                Updates.offer?.notes?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Color.White.copy(alpha = 0.85f), fontSize = 17.sp, textAlign = TextAlign.Center, maxLines = 6) }
                Updates.progress?.let { UpdateBar(it); TvDim(tr("Đang tải ", "Downloading ") + "${(it * 100).toInt()}%") }
                    ?: Text(Updates.error ?: Updates.hint, color = if (Updates.error != null) Color(0xFFFFA24A) else Color.White.copy(alpha = 0.6f), fontSize = 15.sp, textAlign = TextAlign.Center)
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    if (loading) TvButton(tr("Huỷ", "Cancel"), modifier = Modifier.focusRequester(fr)) { Updates.later() }
                    else {
                        TvButton(Updates.go, modifier = Modifier.focusRequester(fr)) { Updates.start(ctx) }
                        TvButton(tr("Để sau", "Later")) { Updates.later() }
                    }
                }
            }
        }
    }
}
