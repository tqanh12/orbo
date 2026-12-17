package app.orbo.android

import org.json.JSONObject
import java.util.Locale

data class Lang(val code: String, val name: String, val iso3: List<String>)

object Langs {
    val all = listOf(Lang("en", "English", listOf("eng")), Lang("vi", "Tiếng Việt", listOf("vie")), Lang("de", "Deutsch", listOf("ger", "deu")), Lang("fr", "Français", listOf("fre", "fra")),
        Lang("es", "Español", listOf("spa")), Lang("it", "Italiano", listOf("ita")), Lang("pt", "Português", listOf("por", "pob")), Lang("nl", "Nederlands", listOf("dut", "nld")),
        Lang("pl", "Polski", listOf("pol")), Lang("tr", "Türkçe", listOf("tur")), Lang("ru", "Русский", listOf("rus")), Lang("ja", "日本語", listOf("jpn")), Lang("ko", "한국어", listOf("kor")),
        Lang("zh", "中文", listOf("chi", "zho", "zht")), Lang("th", "ไทย", listOf("tha")), Lang("id", "Indonesia", listOf("ind")), Lang("ar", "العربية", listOf("ara")), Lang("hi", "हिन्दी", listOf("hin")))
        .sortedBy { it.name.lowercase() }
    fun deviceDefault(): String { val c = Locale.getDefault().language.take(2).lowercase(); return if (all.any { it.code == c }) c else "en" }
    fun name(code: String) = all.firstOrNull { it.code == code }?.name ?: code
    fun matches(tag: String, code: String): Boolean {
        val t = tag.lowercase(); if (t == code || t.startsWith("$code-")) return true
        return all.firstOrNull { it.code == code }?.iso3?.contains(t) == true
    }
}

/** UI strings: the iOS tables exported to assets/i18n/<lang>.json (same keys, same translations). */
object I18n {
    private var cur: Map<String, String> = emptyMap()
    private var en: Map<String, String> = emptyMap()
    var code = "en"; private set
    @Volatile var rev = 0

    private fun load(lang: String): Map<String, String> = runCatching {
        val o = JSONObject(Net.ctx.assets.open("i18n/$lang.json").bufferedReader().readText())
        o.keys().asSequence().associateWith { o.optString(it) }
    }.getOrDefault(emptyMap())

    fun set(lang: String) {
        val l = if (Langs.all.any { it.code == lang }) lang else "en"
        if (en.isEmpty()) en = load("en")
        cur = if (l == "en") en else load(l)
        code = l; rev++
    }
    fun t(key: String): String = cur[key] ?: WEB[key]?.get(code) ?: en[key] ?: WEB[key]?.get("en") ?: key
    fun t(key: String, vararg a: Any): String { var s = t(key); for (x in a) s = s.replaceFirst("%@", x.toString()).replaceFirst("%d", x.toString()); return s }

    private val WEB = mapOf(
        "appColor" to mapOf("en" to "App colour", "vi" to "Màu ứng dụng", "de" to "App-Farbe"),
        "appColorDesc" to mapOf("en" to "Logo, intro and highlights. Saved on this device.", "vi" to "Logo, intro và các điểm nhấn. Lưu trên thiết bị này.", "de" to "Logo, Intro und Akzente. Auf diesem Gerät gespeichert."),
        "colorWhite" to mapOf("en" to "White", "vi" to "Trắng", "de" to "Weiß"),
        "colorPurple" to mapOf("en" to "Purple", "vi" to "Tím", "de" to "Lila"),
        "colorRed" to mapOf("en" to "Red", "vi" to "Đỏ", "de" to "Rot"),
        "colorGreen" to mapOf("en" to "Green", "vi" to "Xanh lá", "de" to "Grün"),
        "colorYellow" to mapOf("en" to "Yellow", "vi" to "Vàng", "de" to "Gelb"),
        "colorBlue" to mapOf("en" to "Blue", "vi" to "Xanh dương", "de" to "Blau"),
        "recent" to mapOf("en" to "Recent searches", "vi" to "Tìm gần đây", "de" to "Zuletzt gesucht"),
        "clear" to mapOf("en" to "Clear", "vi" to "Xoá", "de" to "Löschen"),
        "showAll" to mapOf("en" to "Show all results for \"%@\"", "vi" to "Hiện tất cả kết quả cho \"%@\"", "de" to "Alle Ergebnisse für \"%@\" anzeigen"),
    )
}

fun t(key: String): String { I18n.rev; return I18n.t(key) }
fun t(key: String, vararg a: Any): String { I18n.rev; return I18n.t(key, *a) }
/** Inline strings for screens that have no table key: Vietnamese, else English. */
fun tr(vi: String, en: String): String = if (I18n.code == "vi") vi else en
