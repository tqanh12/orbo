package app.orbo.android

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.meta.spatial.compose.ComposeFeature
import com.meta.spatial.compose.ComposeViewPanelRegistration
import com.meta.spatial.core.Entity
import com.meta.spatial.core.Pose
import com.meta.spatial.core.SpatialFeature
import com.meta.spatial.core.Vector3
import com.meta.spatial.runtime.ReferenceSpace
import com.meta.spatial.toolkit.ActivityPanelRegistration
import com.meta.spatial.toolkit.AppSystemActivity
import com.meta.spatial.toolkit.DpDisplayOptions
import com.meta.spatial.toolkit.PanelRegistration
import com.meta.spatial.toolkit.PanelStyleOptions
import com.meta.spatial.toolkit.Panel
import com.meta.spatial.toolkit.QuadShapeOptions
import com.meta.spatial.toolkit.Scale
import com.meta.spatial.toolkit.Transform
import com.meta.spatial.toolkit.UIPanelSettings
import com.meta.spatial.vr.VRFeature

/**
 * "Orbo Cinema": the full Orbo app (MainActivity, same code as the phone build) shown on one big screen in a dark room,
 * plus a small control strip (passthrough on/off, screen size). Everything inside the panel is the normal app:
 * login, profiles, add-ons, player, subtitles, downloads, trackers.
 */
class QuestActivity : AppSystemActivity() {
    private val sizes = floatArrayOf(2.8f, 4.0f, 5.6f)   // screen width in metres (16:9)
    private var sizeIdx by mutableIntStateOf(1)
    private var passthrough by mutableStateOf(false)
    private var screen: Entity? = null

    override fun registerFeatures(): List<SpatialFeature> = listOf(VRFeature(this), ComposeFeature())

    override fun registerPanels(): List<PanelRegistration> = listOf(
        // The Orbo app itself. 1600x900 dp keeps the phone-tablet layout (>=600dp wide); the panel size in metres is changed live.
        ActivityPanelRegistration(
            R.id.orbo_panel,
            classIdCreator = { MainActivity::class.java },
            settingsCreator = {
                UIPanelSettings(
                    shape = QuadShapeOptions(width = sizes[1], height = sizes[1] * 9f / 16f),
                    display = DpDisplayOptions(width = 1600f, height = 900f),
                )
            },
        ),
        ComposeViewPanelRegistration(
            R.id.orbo_controls,
            composeViewCreator = { _, ctx -> ComposeView(ctx).apply { setContent { Controls() } } },
            settingsCreator = {
                UIPanelSettings(
                    shape = QuadShapeOptions(width = 0.9f, height = 0.16f),
                    style = PanelStyleOptions(themeResourceId = R.style.Theme_OrboQuestPanel),
                    display = DpDisplayOptions(width = 600f, height = 107f),
                )
            },
        ),
    )

    override fun onSceneReady() {
        super.onSceneReady()
        scene.setReferenceSpace(ReferenceSpace.LOCAL_FLOOR)
        scene.setViewOrigin(0.0f, 0.0f, 2.0f, 180.0f)
        // dark room: almost no ambient light, no sun
        scene.setLightingEnvironment(ambientColor = Vector3(0.0f), sunColor = Vector3(0.0f), sunDirection = -Vector3(1f, 3f, 2f), environmentIntensity = 0.0f)
        scene.enablePassthrough(false)
        screen = Entity.create(listOf(Panel(R.id.orbo_panel), Transform(Pose(Vector3(0f, 1.5f, 0f)))))
        Entity.create(listOf(Panel(R.id.orbo_controls), Transform(Pose(Vector3(0f, 0.6f, 0.6f)))))
    }

    @Composable
    private fun Controls() {
        Row(
            Modifier.fillMaxSize().clip(RoundedCornerShape(24.dp)).background(Color(0xCC12101F)).padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically,
        ) {
            Btn(if (passthrough) "Phòng tối" else "Xuyên thấu") {
                passthrough = !passthrough
                scene.enablePassthrough(passthrough)
            }
            Btn("Màn hình nhỏ") { resize(0) }
            Btn("Vừa") { resize(1) }
            Btn("Lớn") { resize(2) }
        }
    }

    @Composable
    private fun Btn(label: String, onClick: () -> Unit) {
        Box(Modifier.clip(RoundedCornerShape(16.dp)).background(Color(0xFF3B3470)).clickable(onClick = onClick).padding(horizontal = 18.dp, vertical = 12.dp)) {
            Text(label, color = Color.White, fontSize = 18.sp)
        }
    }

    /** Resizes the screen by scaling its entity (height keeps 16:9). */
    private fun resize(i: Int) {
        sizeIdx = i
        val k = sizes[i] / sizes[1]
        screen?.setComponent(Scale(Vector3(k, k, 1f)))
    }
}
