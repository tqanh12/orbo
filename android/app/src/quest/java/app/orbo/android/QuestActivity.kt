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
import com.meta.spatial.toolkit.Box
import com.meta.spatial.toolkit.Material
import com.meta.spatial.toolkit.Visible
import com.meta.spatial.core.Color4
import android.net.Uri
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

    private fun screenSettings() = UIPanelSettings(
        shape = QuadShapeOptions(width = 4.0f, height = 2.25f),
        display = DpDisplayOptions(width = 1600f, height = 900f),
    )

    private fun controlSettings() = UIPanelSettings(
        shape = QuadShapeOptions(width = 0.9f, height = 0.16f),
        style = PanelStyleOptions(themeResourceId = R.style.Theme_OrboQuestPanel),
        display = DpDisplayOptions(width = 600f, height = 107f),
    )

    override fun registerPanels(): List<PanelRegistration> = listOf(
        // The Orbo app itself. 1600x900 dp keeps the phone-tablet layout (>=600dp wide); the panel size in metres is changed live.
        ActivityPanelRegistration(
            R.id.orbo_panel,
            classIdCreator = { MainActivity::class.java },
            settingsCreator = { screenSettings() },
        ),
        ComposeViewPanelRegistration(
            R.id.orbo_controls,
            composeViewCreator = { _, ctx -> ComposeView(ctx).apply { setContent { Controls() } } },
            settingsCreator = { controlSettings() },
        ),
    )

    override fun onSceneReady() {
        super.onSceneReady()
        scene.setReferenceSpace(ReferenceSpace.LOCAL_FLOOR)
        scene.setViewOrigin(0.0f, 0.0f, 2.0f, 180.0f)
        // dark room: almost no ambient light, no sun
        scene.setLightingEnvironment(ambientColor = Vector3(0.0f), sunColor = Vector3(0.0f), sunDirection = -Vector3(1f, 3f, 2f), environmentIntensity = 0.0f)
        scene.enablePassthrough(false)
        buildRoom()
        screen = Entity.create(listOf(Panel(R.id.orbo_panel), Transform(Pose(Vector3(0f, 1.5f, 0f)))))
        Entity.create(listOf(Panel(R.id.orbo_controls), Transform(Pose(Vector3(0f, 0.6f, 0.6f)))))
    }

    private val room = mutableListOf<Entity>()

    /** One unlit coloured box (centre c, size sz in metres). */
    private fun box(c: Vector3, sz: Vector3, argb: Long) {
        val h = Vector3(sz.x / 2f, sz.y / 2f, sz.z / 2f)
        room += Entity.create(
            Mesh(Uri.parse("mesh://box")),
            Box(Vector3(-h.x, -h.y, -h.z), h),
            Material().apply { baseColor = Color4(((argb shr 16) and 0xFF) / 255f, ((argb shr 8) and 0xFF) / 255f, (argb and 0xFF) / 255f, 1f); unlit = true },
            Transform(Pose(c)),
        )
    }

    /** Cinema: screen on the z = 0 wall, viewer at z = 2 looking at it, three seat rows (the first one is the viewer's), dark red carpet and walls. */
    private fun buildRoom() {
        val wall = 0xFF14101C; val carpet = 0xFF3A0F18; val seat = 0xFF5A1426; val trim = 0xFF8C6A2B
        box(Vector3(0f, -0.03f, 4.2f), Vector3(10f, 0.06f, 10.6f), carpet)           // floor
        box(Vector3(0f, 4.0f, 4.2f), Vector3(10f, 0.1f, 10.6f), 0xFF0B0911)           // ceiling
        box(Vector3(0f, 2.0f, -0.25f), Vector3(10f, 4f, 0.1f), wall)                   // screen wall
        box(Vector3(0f, 2.0f, 9.5f), Vector3(10f, 4f, 0.1f), wall)                     // back wall
        box(Vector3(-5f, 2.0f, 4.2f), Vector3(0.1f, 4f, 10.6f), wall)                  // side walls
        box(Vector3(5f, 2.0f, 4.2f), Vector3(0.1f, 4f, 10.6f), wall)
        box(Vector3(0f, 1.5f, -0.12f), Vector3(6.4f, 3.7f, 0.04f), 0xFF050407)         // black screen surround
        box(Vector3(0f, 0.12f, 0.5f), Vector3(6.4f, 0.24f, 1.0f), 0xFF1E1426)          // stage step
        for (sx in floatArrayOf(-4.9f, 4.9f)) for (z in 1.0f..9.0f step 1.6f)           // wall lights
            box(Vector3(sx * 0.98f, 1.6f, z), Vector3(0.06f, 0.5f, 0.12f), trim)
        box(Vector3(-4.8f, 0.04f, 4.2f), Vector3(0.08f, 0.04f, 10f), trim)             // floor guide strips
        box(Vector3(4.8f, 0.04f, 4.2f), Vector3(0.08f, 0.04f, 10f), trim)
        for ((row, z) in floatArrayOf(2.0f, 3.6f, 5.2f).withIndex()) {
            val lift = row * 0.12f                                                       // each row a little higher
            for (x in -2.4f..2.4f step 0.8f) {
                box(Vector3(x, 0.22f + lift, z), Vector3(0.62f, 0.12f, 0.6f), seat)            // cushion
                box(Vector3(x, 0.55f + lift, z + 0.3f), Vector3(0.62f, 0.62f, 0.12f), seat)    // backrest
                box(Vector3(x, 0.1f + lift, z), Vector3(0.5f, 0.2f, 0.5f), 0xFF22101A)         // base
            }
        }
    }

    private fun showRoom(v: Boolean) = room.forEach { it.setComponent(Visible(v)) }

    @Composable
    private fun Controls() {
        Row(
            Modifier.fillMaxSize().clip(RoundedCornerShape(24.dp)).background(Color(0xCC12101F)).padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically,
        ) {
            Btn(if (passthrough) "Phòng tối" else "Xuyên thấu") {
                passthrough = !passthrough
                scene.enablePassthrough(passthrough)
                showRoom(!passthrough)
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

private infix fun ClosedFloatingPointRange<Float>.step(d: Float): List<Float> = generateSequence(start) { it + d }.takeWhile { it <= endInclusive + 1e-3f }.toList()
