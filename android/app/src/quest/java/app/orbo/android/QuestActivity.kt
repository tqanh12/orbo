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

    override fun onSceneReady() {
        super.onSceneReady()
        scene.setReferenceSpace(ReferenceSpace.LOCAL_FLOOR)
        // dark room: almost no ambient light, no sun
        scene.setLightingEnvironment(ambientColor = Vector3(0.0f), sunColor = Vector3(0.0f), sunDirection = -Vector3(1f, 3f, 2f), environmentIntensity = 0.0f)
        scene.enablePassthrough(false)
        buildRoom()
        screen = Entity.create(listOf(Panel(R.id.orbo_panel), Transform(Pose(Vector3(0f, 1.9f, 0f)))))
        controls = Entity.create(listOf(Panel(R.id.orbo_controls), Transform(Pose(Vector3(0f, 0.8f, 1.2f)))))
        sit()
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

    private val rows = 6
    private val cols = 7
    private fun rowZ(r: Int) = 2.0f + r * 1.3f
    private fun rowH(r: Int) = r * 0.3f              // each row stands on a 30 cm step, so the floor slopes up like a real cinema
    private fun seatX(c: Int) = -2.4f + c * 0.8f
    private var seatRow by mutableIntStateOf(1)
    private var seatCol by mutableIntStateOf(3)
    private var controls: Entity? = null

    /** Moves the viewer to the chosen seat (the screen stays on the z = 0 wall) and keeps the control strip in front of them. */
    private fun sit() {
        val x = seatX(seatCol); val z = rowZ(seatRow); val h = rowH(seatRow)
        scene.setViewOrigin(x, h, z, 180.0f)
        controls?.setComponent(Transform(Pose(Vector3(x, h + 0.7f, z - 0.8f))))
    }

    /** Cinema: screen on the z = 0 wall, six rows on rising steps, curtains, wall slats, ceiling lights. Geometry comes from RoomData (generated). */
    private fun buildRoom() {
        for (p in RoomData.BOXES.split(';')) {
            val v = p.split(',')
            box(Vector3(v[0].toFloat(), v[1].toFloat(), v[2].toFloat()), Vector3(v[3].toFloat(), v[4].toFloat(), v[5].toFloat()), v[6].toLong())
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
            Btn("Nhỏ") { resize(0) }
            Btn("Vừa") { resize(1) }
            Btn("Lớn") { resize(2) }
            Btn("Hàng −") { if (seatRow > 0) { seatRow--; sit() } }
            Text("Hàng ${seatRow + 1} · Ghế ${seatCol + 1}", color = Color.White, fontSize = 18.sp)
            Btn("Hàng +") { if (seatRow < rows - 1) { seatRow++; sit() } }
            Btn("◀ Ghế") { if (seatCol > 0) { seatCol--; sit() } }
            Btn("Ghế ▶") { if (seatCol < cols - 1) { seatCol++; sit() } }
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

private infix fun ClosedFloatingPointRange<Float>.step(d: Float): List<Float> = generateSequence(start) { it + d }.takeWhile { it <= endInclusive + 1e-3f }.toList()
