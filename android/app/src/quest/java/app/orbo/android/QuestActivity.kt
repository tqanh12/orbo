package app.orbo.android

import android.content.Context
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.KeyEvent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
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
import com.meta.spatial.core.Quaternion
import com.meta.spatial.core.SpatialFeature
import com.meta.spatial.core.Vector3
import com.meta.spatial.runtime.ReferenceSpace
import com.meta.spatial.toolkit.ActivityPanelRegistration
import com.meta.spatial.toolkit.AppSystemActivity
import com.meta.spatial.toolkit.DpDisplayOptions
import com.meta.spatial.toolkit.Mesh
import com.meta.spatial.toolkit.Material
import com.meta.spatial.toolkit.Box
import com.meta.spatial.toolkit.createPanelEntity
import com.meta.spatial.core.Color4
import com.meta.spatial.toolkit.Panel
import com.meta.spatial.toolkit.PanelRegistration
import com.meta.spatial.toolkit.PanelRenderMode
import com.meta.spatial.toolkit.PanelStyleOptions
import com.meta.spatial.toolkit.QuadShapeOptions
import com.meta.spatial.toolkit.Scale
import com.meta.spatial.toolkit.Transform
import com.meta.spatial.toolkit.UIPanelRenderOptions
import com.meta.spatial.toolkit.UIPanelSettings
import com.meta.spatial.toolkit.Visible
import com.meta.spatial.vr.VRFeature

/**
 * "Orbo Cinema": the full Orbo app (MainActivity, same code as the phone build) on a big screen in a VIP cinema room
 * (modelled in code, exported as glTF: room_body.glb lit through the scene ambient light so it can be dimmed, room_led.glb = unlit LED strips and ceiling stars).
 * 2 rows x 5 recliners (pick any), screen distance/size, lights slider/off, auto-dim while something plays, controller shortcuts.
 */
class QuestActivity : AppSystemActivity() {
    private val TAG = "OrboQuest"
    // ---- layout of the room (metres, designed with the screen wall at z=0 and the seats at z>0) ----
    private val seatX = floatArrayOf(-2.5f, -1.25f, 0f, 1.25f, 2.5f)
    private val rowZ = floatArrayOf(3.4f, 6.6f)
    private val rowY = floatArrayOf(0f, 0.85f)               // floor level of each row (back row is raised)
    private val sizes = floatArrayOf(2.8f, 4.0f, 5.6f)       // screen width (16:9)
    private val screenY = 1.85f
    private val screenZ = -0.38f                              // just in front of the black screen recess

    /** +1 when the glTF loader mirrors z like the docs say (expected); -1 if the room turns out mirrored ("Đảo hướng" button / Y). */
    private var orient by mutableFloatStateOf(1f)
    private var row by mutableIntStateOf(0)
    private var seat by mutableIntStateOf(2)
    private var sizeIdx by mutableIntStateOf(1)
    private var pull by mutableFloatStateOf(0f)              // screen pulled towards the viewer (m)
    private var lift by mutableFloatStateOf(0f)              // viewer height correction (m)
    private var level by mutableFloatStateOf(0.5f)           // room lights 0..1
    private var lightsOff by mutableStateOf(false)
    private var auto by mutableStateOf(true)                 // dim while something plays
    private var playing by mutableStateOf(false)
    private var passthrough by mutableStateOf(false)
    private var roomOn by mutableStateOf(false)

    private var screen: Entity? = null
    private var controls: Entity? = null
    private var body: Entity? = null
    private var led: Entity? = null
    private var clicks by mutableIntStateOf(0)
    private val ui = Handler(Looper.getMainLooper())

    override fun registerFeatures(): List<SpatialFeature> = listOf(VRFeature(this), ComposeFeature())

    private fun screenSettings() = UIPanelSettings(
        shape = QuadShapeOptions(width = 4.0f, height = 2.25f),
        display = DpDisplayOptions(width = 1600f, height = 900f),
        rendering = UIPanelRenderOptions(renderMode = PanelRenderMode.Mesh()),
    )

    private fun controlSettings() = UIPanelSettings(
        shape = QuadShapeOptions(width = 1.1f, height = 0.62f),
        style = PanelStyleOptions(themeResourceId = R.style.Theme_OrboQuestPanel),
        display = DpDisplayOptions(width = 1360f, height = 760f),
        rendering = UIPanelRenderOptions(renderMode = PanelRenderMode.Mesh()),
    )

    override fun registerPanels(): List<PanelRegistration> = listOf(
        // The Orbo app itself. 1600x900 dp keeps the phone-tablet layout (>=600dp wide); the size in metres is changed live.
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
        scene.enablePassthrough(false)
        // fallback floor (primitive, 12 cm under the room's floor): if the glTF room fails to load you still see the ground
        Entity.create(listOf(Mesh(Uri.parse("mesh://box")), Box(Vector3(-0.5f, -0.5f, -0.5f), Vector3(0.5f, 0.5f, 0.5f)), Material().apply { baseColor = Color4(0.05f, 0.22f, 0.25f, 1f); unlit = true },
            Transform(Pose(Vector3(0f, -0.14f, 0f))), Scale(Vector3(14f, 0.02f, 18f))))
        // the room: two URI spellings of the same asset (whichever the loader accepts; both identical if both load)
        // createPanelEntity adds what a pointer needs to hit and click a panel
        screen = Entity.createPanelEntity(R.id.orbo_panel, Transform(Pose(Vector3(0f, screenY, 0f))))
        controls = Entity.createPanelEntity(R.id.orbo_controls, Transform(Pose(Vector3(0f, 0.5f, 2.5f))))
        Log.i(TAG, "sceneReady: floor + 2 panels created")
        applyAll()
        poll()
    }

    /** The room is optional and off by default: a bad/heavy glTF must never hide the panels. */
    private fun toggleRoom() {
        roomOn = !roomOn
        if (roomOn && body == null) {
            body = Entity.create(listOf(Mesh(Uri.parse("apk:///models/room_body.glb")), Transform(Pose(Vector3(0f, 0f, 0f)))))
            led = Entity.create(listOf(Mesh(Uri.parse("apk:///models/room_led.glb")), Transform(Pose(Vector3(0f, 0f, 0f)))))
        }
        applyAll()
    }

    override fun onDestroy() { ui.removeCallbacksAndMessages(null); super.onDestroy() }

    // ---------------- pose / lights ----------------
    private fun applyAll() { applyPose(); applyLights(); applySize() }

    private fun faceViewer() = if (orient > 0f) Quaternion(0f, 0f, 0f) else Quaternion(0f, 180f, 0f)

    private fun applyPose() {
        val vx = -orient * seatX[seat]                         // seat index grows to the viewer's right
        val vz = orient * rowZ[row]
        val vy = rowY[row] + lift
        scene.setViewOrigin(vx, vy, vz, if (orient > 0f) 180.0f else 0.0f)
        screen?.setComponent(Transform(Pose(Vector3(0f, screenY, orient * (screenZ + pull)), faceViewer())))
        // control board at lap height, 0.95 m in front of the viewer (towards the screen)
        controls?.setComponent(Transform(Pose(Vector3(vx, rowY[row] + 0.55f + lift, vz - orient * 1.3f), faceViewer())))
    }

    private fun effectiveLevel(): Float = if (lightsOff) 0f else if (auto && playing) minOf(level, 0.04f) else level

    private fun applyLights() {
        val e = effectiveLevel()
        val a = if (lightsOff) 0.012f else 0.02f + 2.4f * e
        scene.setLightingEnvironment(Vector3(a, a, a), Vector3(0f, 0f, 0f), Vector3(0f, -1f, 0f), 1.0f)
        led?.setComponent(Visible(roomOn && !lightsOff && !passthrough))
        body?.setComponent(Visible(roomOn && !passthrough))
    }

    private fun applySize() {
        val k = sizes[sizeIdx] / sizes[1]
        screen?.setComponent(Scale(Vector3(k, k, 1f)))
    }

    /** Auto-dim: Android reports "music active" while the player (or any video) makes sound. */
    private fun poll() {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val p = am.isMusicActive
        if (p != playing) { playing = p; applyLights() }
        ui.postDelayed({ poll() }, 700)
    }

    private fun nudge(f: () -> Unit) { f(); applyAll() }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean = when (keyCode) {
        KeyEvent.KEYCODE_BUTTON_A -> { lightsOff = !lightsOff; applyLights(); true }
        KeyEvent.KEYCODE_BUTTON_B -> { auto = !auto; applyLights(); true }
        KeyEvent.KEYCODE_BUTTON_X -> { pull = (pull + 0.4f).coerceAtMost(2.0f); applyPose(); true }
        KeyEvent.KEYCODE_BUTTON_Y -> { pull = (pull - 0.4f).coerceAtLeast(0f); applyPose(); true }
        else -> super.onKeyDown(keyCode, event)
    }

    // ---------------- control board ----------------
    @Composable
    private fun Controls() {
        Column(
            Modifier.fillMaxSize().clip(RoundedCornerShape(36.dp)).background(Color(0xE60F0D1C)).padding(28.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Line("Chỗ ngồi") {
                Btn("Hàng −") { nudge { row = (row - 1).coerceAtLeast(0) } }
                Text("Hàng ${row + 1}, ghế ${seat + 1}", color = Color.White, fontSize = 26.sp)
                Btn("Hàng +") { nudge { row = (row + 1).coerceAtMost(1) } }
                Btn("◀ Ghế") { nudge { seat = (seat - 1).coerceAtLeast(0) } }
                Btn("Ghế ▶") { nudge { seat = (seat + 1).coerceAtMost(4) } }
                Btn("Cao ▲") { nudge { lift = (lift + 0.1f).coerceAtMost(0.6f) } }
                Btn("Thấp ▼") { nudge { lift = (lift - 0.1f).coerceAtLeast(-0.6f) } }
            }
            Line("Màn hình") {
                Btn("Gần") { nudge { pull = (pull + 0.4f).coerceAtMost(2.0f) } }
                Btn("Xa") { nudge { pull = (pull - 0.4f).coerceAtLeast(0f) } }
                Btn("Nhỏ", sizeIdx == 0) { nudge { sizeIdx = 0 } }
                Btn("Vừa", sizeIdx == 1) { nudge { sizeIdx = 1 } }
                Btn("Lớn", sizeIdx == 2) { nudge { sizeIdx = 2 } }
            }
            Line("Đèn phòng") {
                Slider(
                    value = level, onValueChange = { level = it; lightsOff = false; applyLights() },
                    modifier = Modifier.weight(1f),
                    colors = SliderDefaults.colors(thumbColor = Color(0xFFE8A860), activeTrackColor = Color(0xFFE8A860)),
                )
                Btn(if (lightsOff) "Bật đèn" else "Tắt đèn", lightsOff) { lightsOff = !lightsOff; applyLights() }
                Btn(if (auto) "Tự tối khi chiếu: bật" else "Tự tối khi chiếu: tắt", auto) { auto = !auto; applyLights() }
            }
            Line("Khác") {
                Btn(if (passthrough) "Về phòng chiếu" else "Xuyên thấu", passthrough) {
                    passthrough = !passthrough; scene.enablePassthrough(passthrough); applyLights()
                }
                Btn(if (roomOn) "Tắt phòng chiếu" else "Bật phòng chiếu", roomOn) { toggleRoom() }
                Btn("Đảo hướng phòng") { nudge { orient = -orient } }
                Text("Tay cầm: A tắt/bật đèn · B tự tối · X gần · Y xa", color = Color(0xFF9A96C0), fontSize = 18.sp)
            }
            Text("Chẩn đoán v3 · số lần bấm: $clicks · app Orbo trong màn: ${if (QuestStatus.panelStarted) "đã mở" else "CHƯA mở"}", color = Color(0xFFE8A860), fontSize = 20.sp)
        }
    }

    @Composable
    private fun Line(label: String, content: @Composable RowScope.() -> Unit) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(label, color = Color(0xFFB8B4E0), fontSize = 22.sp, modifier = Modifier.width(150.dp))
            content()
        }
    }

    @Composable
    private fun Btn(label: String, on: Boolean = false, onClick: () -> Unit) {
        Box(
            Modifier.clip(RoundedCornerShape(18.dp)).background(if (on) Color(0xFF6A58D8) else Color(0xFF3B3470))
                .clickable { clicks++; Log.i("OrboQuest", "click $label"); onClick() }.padding(horizontal = 18.dp, vertical = 14.dp),
        ) { Text(label, color = Color.White, fontSize = 22.sp) }
    }
}
