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
import com.meta.spatial.toolkit.Mesh
import com.meta.spatial.toolkit.Material
import com.meta.spatial.toolkit.Visible
import android.net.Uri
import com.meta.spatial.toolkit.Transform
import com.meta.spatial.toolkit.UIPanelSettings
import com.meta.spatial.vr.VRFeature

/**
 * "Orbo Cinema": the full Orbo app (MainActivity, same code as the phone build) shown on one big screen inside a 360 photo,
 * plus a small control strip (passthrough on/off, screen size). Everything inside the panel is the normal app:
 * login, profiles, add-ons, player, subtitles, downloads, trackers.
 */
class QuestActivity : AppSystemActivity() {
    private val sizes = floatArrayOf(2.8f, 4.0f, 5.6f)   // screen width in metres (16:9)
    private var sizeIdx by mutableIntStateOf(1)
    private var passthrough by mutableStateOf(false)
    private var screen: Entity? = null

    override fun registerFeatures(): List<SpatialFeature> = listOf(VRFeature(this), ComposeFeature())

    private fun screenSettings() = UIPanelSettings(
        shape = QuadShapeOptions(width = 4.0f, height = 2.25f),
        display = DpDisplayOptions(width = 1600f, height = 900f),
    )

    private fun controlSettings() = UIPanelSettings(
        shape = QuadShapeOptions(width = 1.8f, height = 0.16f),
        style = PanelStyleOptions(themeResourceId = R.style.Theme_OrboQuestPanel),
        display = DpDisplayOptions(width = 1200f, height = 107f),
    )

    override fun registerPanels(): List<PanelRegistration> = listOf(
        // The Orbo app itself. 1600x900 dp keeps the phone-tablet layout (>=600dp wide); the panel size in metres is changed live.
        ActivityPanelRegistration(
            R.id.orbo_panel,
            classIdCreator = { QuestPanelActivity::class.java },
            settingsCreator = { screenSettings() },
        ),
        ComposeViewPanelRegistration(
            R.id.orbo_controls,
            composeViewCreator = { _, ctx -> ComposeView(ctx).apply { setContent { Controls() } } },
            settingsCreator = { controlSettings() },
        ),
    )

    private var controls: Entity? = null
    private var sky: Entity? = null

    override fun onSceneReady() {
        super.onSceneReady()
        scene.setReferenceSpace(ReferenceSpace.LOCAL_FLOOR)
        scene.setViewOrigin(0.0f, 0.0f, 3.6f, 180.0f)       // viewer 3.6 m in front of the screen, looking at it
        scene.enablePassthrough(false)
        // 360 photo around the viewer (Poly Haven "Stierberg Sunrise", CC0): equirect image on the built-in skybox mesh
        sky = Entity.create(
            Mesh(Uri.parse("mesh://skybox")),
            Material().apply { baseTextureAndroidResourceId = R.drawable.sky_snow; unlit = true },
        )
        screen = Entity.create(listOf(Panel(R.id.orbo_panel), Transform(Pose(Vector3(0f, 1.7f, 0f)))))
        controls = Entity.create(listOf(Panel(R.id.orbo_controls), Transform(Pose(Vector3(0f, 0.9f, 2.7f)))))
    }

    @Composable
    private fun Controls() {
        Row(
            Modifier.fillMaxSize().clip(RoundedCornerShape(24.dp)).background(Color(0xCC12101F)).padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically,
        ) {
            Btn(if (passthrough) "Cảnh tuyết" else "Xuyên thấu") {
                passthrough = !passthrough
                scene.enablePassthrough(passthrough)
                sky?.setComponent(Visible(!passthrough))
            }
            Btn("Nhỏ") { resize(0) }
            Btn("Vừa") { resize(1) }
            Btn("Lớn") { resize(2) }
        }
    }

    @Composable
    private fun Btn(label: String, onClick: () -> Unit) {
        Box(Modifier.clip(RoundedCornerShape(16.dp)).background(Color(0xFF3B3470)).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 12.dp)) {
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
