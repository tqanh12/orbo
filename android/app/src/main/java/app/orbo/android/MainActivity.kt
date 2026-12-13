package app.orbo.android

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.Color
import coil.compose.AsyncImage
import kotlinx.coroutines.launch
import org.json.JSONObject

private val Bg = Color(0xFF02030D)
private val Deep = Color(0xFF0B0F35)
private val Accent = Color(0xFF4658F0)
private val Light = Color(0xFF8FA6FF)
private val Txt = Color(0xFFDFE6FF)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val sb = Supabase(applicationContext)
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(primary = Accent, background = Bg, surface = Deep, onBackground = Txt, onSurface = Txt)) {
                Surface(Modifier.fillMaxSize(), color = Bg) { OrboApp(sb) }
            }
        }
    }
}

sealed interface Screen {
    data object Boot : Screen
    data object Login : Screen
    data object Profiles : Screen
    data object Home : Screen
    data class Detail(val type: String, val id: String) : Screen
}

@Composable
fun OrboApp(sb: Supabase) {
    var screen by remember { mutableStateOf<Screen>(Screen.Boot) }
    var profiles by remember { mutableStateOf(listOf<JSONObject>()) }
    var profile by remember { mutableStateOf<JSONObject?>(null) }
    val scope = rememberCoroutineScope()
    val stack = remember { mutableStateListOf<Screen>() }

    LaunchedEffect(Unit) {
        if (sb.configured && sb.restore()) { profiles = sb.profiles(); screen = Screen.Profiles } else screen = Screen.Login
    }
    BackHandler(enabled = screen is Screen.Detail) { screen = stack.removeLastOrNull() ?: Screen.Home }

    when (val s = screen) {
        Screen.Boot -> Box(Modifier.fillMaxSize(), Alignment.Center) { Text("ORBO", fontSize = 28.sp, letterSpacing = 8.sp, color = Txt) }
        Screen.Login -> LoginScreen(sb) { scope.launch { profiles = sb.profiles(); screen = Screen.Profiles } }
        Screen.Profiles -> ProfilesScreen(profiles, onPick = { profile = it; screen = Screen.Home }, onSignOut = { sb.signOut(); screen = Screen.Login })
        Screen.Home -> MainTabs(profile!!) { stack.add(Screen.Home); screen = Screen.Detail(it.type, it.id) }
        is Screen.Detail -> DetailScreen(sb, profile!!, s.type, s.id) { screen = stack.removeLastOrNull() ?: Screen.Home }
    }
}

@Composable
fun LoginScreen(sb: Supabase, onDone: () -> Unit) {
    var email by remember { mutableStateOf("") }
    var pw by remember { mutableStateOf("") }
    var err by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize().padding(28.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        Text("ORBO", fontSize = 30.sp, letterSpacing = 10.sp, color = Txt)
        Spacer(Modifier.height(28.dp))
        if (!sb.configured) { Text("Supabase is not configured for this build.", color = Color(0xFFFF8A8A)); return@Column }
        OutlinedTextField(email, { email = it }, label = { Text("Email") }, singleLine = true, modifier = Modifier.widthIn(max = 420.dp).fillMaxWidth())
        Spacer(Modifier.height(10.dp))
        OutlinedTextField(pw, { pw = it }, label = { Text("Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation(), modifier = Modifier.widthIn(max = 420.dp).fillMaxWidth())
        if (err.isNotEmpty()) Text(err, color = Color(0xFFFF8A8A), modifier = Modifier.padding(top = 8.dp))
        Spacer(Modifier.height(16.dp))
        Button(enabled = !busy && email.isNotBlank() && pw.length >= 6, onClick = {
            busy = true; err = ""
            scope.launch { if (sb.signIn(email.trim(), pw)) onDone() else { err = "Wrong email or password"; busy = false } }
        }, modifier = Modifier.widthIn(max = 420.dp).fillMaxWidth()) { Text("Sign in") }
    }
}

@Composable
fun ProfilesScreen(profiles: List<JSONObject>, onPick: (JSONObject) -> Unit, onSignOut: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(24.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        Text("Who's watching?", fontSize = 22.sp, color = Txt)
        Spacer(Modifier.height(24.dp))
        LazyRow(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            items(profiles) { p ->
                Column(Modifier.clickable { onPick(p) }.padding(6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.size(84.dp).clip(CircleShape).background(Deep), Alignment.Center) { Text(p.optString("name").take(1).uppercase(), fontSize = 32.sp, color = Light) }
                    Spacer(Modifier.height(6.dp))
                    Text(p.optString("name"), color = Txt, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        Spacer(Modifier.height(28.dp))
        TextButton(onSignOut) { Text("Sign out", color = Light) }
        if (profiles.isEmpty()) Text("No profiles yet. Create one in the Orbo web or iOS app.", color = Color(0xFF8A93B8))
    }
}

@Composable
fun HomeScreen(profile: JSONObject, onOpen: (Item) -> Unit) {
    val lang = profile.optString("language", "en")
    val hidden = remember(profile) { val h = profile.optJSONArray("hidden"); (0 until (h?.length() ?: 0)).map { h!!.getJSONObject(it).optString("id") }.toSet() }
    val rows = remember(profile) { Addons.fromProfile(profile).flatMap { a -> a.catalogs.filter { !it.searchOnly && !it.requiresExtra }.map { a to it } } }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 36.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        item { Text("ORBO", fontSize = 22.sp, letterSpacing = 6.sp, color = Txt, modifier = Modifier.padding(horizontal = 16.dp)) }
        items(rows) { (addon, cat) ->
            val items by produceState<List<Item>?>(null, addon, cat) { value = Addons.catalog(addon, cat, lang, hidden) }
            val list = items
            if (list == null || list.isNotEmpty()) {
                Column {
                    Text(cat.name, fontSize = 18.sp, color = Txt, modifier = Modifier.padding(start = 16.dp, bottom = 8.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(list ?: emptyList()) { PosterCard(it) { onOpen(it) } }
                    }
                }
            }
        }
    }
}

@Composable
fun PosterCard(it: Item, onClick: () -> Unit) {
    var focused by remember { mutableStateOf(false) } // D-pad / TV remote highlight
    Box(Modifier.width(120.dp).aspectRatio(2f / 3f).clip(RoundedCornerShape(10.dp)).background(Deep)
        .border(if (focused) 3.dp else 0.dp, Light, RoundedCornerShape(10.dp)).onFocusChanged { f -> focused = f.isFocused }.clickable(onClick = onClick)) {
        AsyncImage(it.poster, it.name, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

@Composable
fun DetailScreen(sb: Supabase, profile: JSONObject, type: String, id: String, onBack: () -> Unit) {
    val lang = profile.optString("language", "en")
    val addons = remember(profile) { Addons.fromProfile(profile) }
    val meta by produceState<Item?>(null, id) { value = Addons.meta(addons, type, id, lang) }
    var season by remember { mutableIntStateOf(1) }
    var streams by remember { mutableStateOf<List<Stream>?>(null) }
    var streamTitle by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val ctx = LocalContext.current
    var inList by remember(profile, id) { mutableStateOf(inArray(profile.optJSONArray("watchlist"), id)) }
    var seen by remember(profile, id) { mutableStateOf(false) }
    val prefs = remember(profile) { val a = profile.optJSONArray("preferredSubs"); a.strings().ifEmpty { listOf(profile.optString("language", "en")) } }

    fun play(videoID: String) {
        streams = emptyList(); streamTitle = videoID
        scope.launch { streams = Addons.streams(addons, type, videoID) }
    }

    val m = meta
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
        if (m == null) { item { Box(Modifier.fillMaxWidth().padding(80.dp), Alignment.Center) { CircularProgressIndicator() } }; return@LazyColumn }
        item { AsyncImage(m.background ?: m.poster, m.name, Modifier.fillMaxWidth().height(240.dp), contentScale = ContentScale.Crop) }
        item {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (m.logo != null) AsyncImage(m.logo, m.name, Modifier.height(80.dp), contentScale = ContentScale.Fit) else Text(m.name, fontSize = 26.sp, color = Txt)
                Text(listOfNotNull(m.year, m.genres.take(3).joinToString(" · ").ifEmpty { null }).joinToString("  ·  "), color = Color(0xFF8A93B8), fontSize = 13.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(onClick = {
                        val arr = profile.optJSONArray("watchlist") ?: org.json.JSONArray().also { profile.put("watchlist", it) }
                        if (inList) { val keep = org.json.JSONArray(); for (i in 0 until arr.length()) if (arr.getJSONObject(i).optString("id") != id) keep.put(arr.getJSONObject(i)); profile.put("watchlist", keep) }
                        else { val n = org.json.JSONArray().put(JSONObject().put("id", id).put("type", type).put("name", m.name).put("poster", m.poster ?: JSONObject.NULL)); for (i in 0 until arr.length()) n.put(arr.getJSONObject(i)); profile.put("watchlist", n) }
                        inList = !inList
                        scope.launch { sb.saveProfile(profile) }
                    }) { Text(if (inList) "✓ My List" else "+ My List") }
                    if (type == "movie") OutlinedButton(enabled = !seen, onClick = {
                        seen = true
                        val h = profile.optJSONArray("history") ?: org.json.JSONArray().also { profile.put("history", it) }
                        val e = JSONObject().put("videoID", id).put("imdb", id.substringBefore(":")).put("type", type).put("name", m.name).put("poster", m.poster ?: JSONObject.NULL)
                            .put("watchedAt", System.currentTimeMillis().toDouble()).put("position", 0).put("duration", 0).put("completed", true)
                        val n = org.json.JSONArray().put(e); for (i in 0 until h.length()) if (h.getJSONObject(i).optString("videoID") != id) n.put(h.getJSONObject(i))
                        profile.put("history", n)
                        scope.launch { sb.saveProfile(profile); Cine.watched(profile, id, type) }
                    }) { Text(if (seen) "✓ Watched" else "Mark watched") }
                }
                Button(onClick = { play(if (type == "series") (m.videos.firstOrNull { it.season > 0 } ?: m.videos.firstOrNull())?.id ?: id else id) }) { Text("Play") }
                m.description?.let { Text(it, color = Txt, fontSize = 14.sp) }
                TextButton(onBack) { Text("Back", color = Light) }
            }
        }
        if (type == "series") {
            val seasons = m.videos.map { it.season }.distinct().sorted()
            item { LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) { items(seasons) { s -> FilterChip(selected = s == season, onClick = { season = s }, label = { Text(if (s == 0) "Specials" else "Season $s") }) } } }
            items(m.videos.filter { it.season == season }) { v ->
                Text("${v.episode}. ${v.title}", color = Txt, modifier = Modifier.fillMaxWidth().clickable { play(v.id) }.padding(horizontal = 16.dp, vertical = 12.dp))
            }
        }
    }

    streams?.let { list ->
        AlertDialog(onDismissRequest = { streams = null }, confirmButton = { TextButton({ streams = null }) { Text("Close") } }, title = { Text("Streams") }, text = {
            if (list.isEmpty()) CircularProgressIndicator() else LazyColumn {
                items(list.filter { it.url != null && it.url.startsWith("http") }) { s ->
                    Column(Modifier.fillMaxWidth().clickable {
                        scope.launch {
                            val sub = Addons.subtitle(addons, type, streamTitle, prefs)
                            val i = Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse(s.url), "video/*")
                            if (sub != null) i.putExtra("subtitles_location", sub) // VLC for Android
                            ctx.startActivity(Intent.createChooser(i, "Orbo"))
                        }
                    }.padding(vertical = 8.dp)) {
                        Text(s.name, color = Txt, fontSize = 14.sp)
                        Text(s.detail, color = Color(0xFF8A93B8), fontSize = 12.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        })
    }
}

@Composable
fun MainTabs(profile: JSONObject, onOpen: (Item) -> Unit) {
    var tab by remember { mutableIntStateOf(0) }
    Scaffold(containerColor = Bg, bottomBar = {
        NavigationBar(containerColor = Deep) {
            listOf("Home", "Search", "Library").forEachIndexed { i, n ->
                NavigationBarItem(selected = tab == i, onClick = { tab = i }, icon = { Text(listOf("⌂", "⌕", "▤")[i], fontSize = 20.sp) }, label = { Text(n) })
            }
        }
    }) { pad ->
        Box(Modifier.padding(pad)) {
            when (tab) {
                0 -> HomeScreen(profile, onOpen)
                1 -> SearchScreen(profile, onOpen)
                else -> LibraryScreen(profile, onOpen)
            }
        }
    }
}

@Composable
fun SearchScreen(profile: JSONObject, onOpen: (Item) -> Unit) {
    val lang = profile.optString("language", "en")
    val addons = remember(profile) { Addons.fromProfile(profile) }
    val hidden = remember(profile) { val h = profile.optJSONArray("hidden"); (0 until (h?.length() ?: 0)).map { h!!.getJSONObject(it).optString("id") }.toSet() }
    var q by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Triple<String, String, List<Item>>>>(emptyList()) }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(q) {
        if (q.trim().length < 2) { results = emptyList(); return@LaunchedEffect }
        kotlinx.coroutines.delay(450) // debounce: one request per addon catalog after typing stops
        busy = true
        val seen = mutableSetOf<String>()
        val out = mutableListOf<Triple<String, String, List<Item>>>()
        for (a in addons) for (c in a.catalogs.filter { it.searchable }) {
            val r = Addons.search(a, c, q.trim(), lang, hidden).filter { seen.add(it.id) }
            if (r.isNotEmpty()) out += Triple(a.name, c.name, r)
        }
        results = out; busy = false
    }
    Column(Modifier.fillMaxSize().padding(top = 36.dp)) {
        OutlinedTextField(q, { q = it }, singleLine = true, label = { Text("Search") }, modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp))
        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth().padding(top = 8.dp))
        LazyColumn(contentPadding = PaddingValues(vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            items(results) { (addon, name, list) ->
                Column {
                    Text("$name · $addon", fontSize = 16.sp, color = Txt, modifier = Modifier.padding(start = 16.dp, bottom = 8.dp))
                    LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) { items(list) { PosterCard(it) { onOpen(it) } } }
                }
            }
        }
    }
}

@Composable
fun LibraryScreen(profile: JSONObject, onOpen: (Item) -> Unit) {
    var tab by remember { mutableIntStateOf(0) }
    val keys = listOf("watchlist" to "My List", "favorites" to "Favorites")
    val saved = remember(profile, tab) {
        val a = profile.optJSONArray(keys[tab].first)
        (0 until (a?.length() ?: 0)).map { a!!.getJSONObject(it) }.map { Item(it.optString("id"), it.optString("type", "movie"), it.optString("name"), it.optString("poster").ifEmpty { null }, null, null, null, null, emptyList(), emptyList()) }
    }
    Column(Modifier.fillMaxSize().padding(top = 36.dp)) {
        Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            keys.forEachIndexed { i, k -> FilterChip(selected = tab == i, onClick = { tab = i }, label = { Text(k.second) }) }
        }
        if (saved.isEmpty()) Text("Nothing here yet", color = Color(0xFF8A93B8), modifier = Modifier.padding(24.dp))
        LazyVerticalGrid(GridCells.Adaptive(120.dp), contentPadding = PaddingValues(16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            gridItems(saved) { PosterCard(it) { onOpen(it) } }
        }
    }
}

private fun inArray(a: org.json.JSONArray?, id: String): Boolean = a != null && (0 until a.length()).any { a.getJSONObject(it).optString("id") == id }
