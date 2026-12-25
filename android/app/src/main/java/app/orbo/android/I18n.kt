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
        "recent" to mapOf("en" to "Recent searches", "vi" to "Tìm gần đây", "de" to "Zuletzt gesucht"),
        "clear" to mapOf("en" to "Clear", "vi" to "Xoá", "de" to "Löschen"),
        "showAll" to mapOf("en" to "Show all results for \"%@\"", "vi" to "Hiện tất cả kết quả cho \"%@\"", "de" to "Alle Ergebnisse für \"%@\" anzeigen"),
    )
}

fun t(key: String): String { I18n.rev; return I18n.t(key) }
fun t(key: String, vararg a: Any): String { I18n.rev; return I18n.t(key, *a) }
/** Inline strings for screens that have no table key: Vietnamese, else English. */
/** Nothing to play: "add a stream addon" only for those who have none. */
fun noSource(): String = t(if (App.addons.any { it.has("stream") }) "noSource" else "noStreams")
fun tr(vi: String, en: String): String = if (I18n.code == "vi") vi else en
/** "3 seasons": mirrors seasonCount in tv-common/src/dom.ts (the shared tables only hold the word for one). */
fun seasonCount(n: Int): String {
    val one = t("season").lowercase()
    val l = I18n.code
    val w = when (l) { "en" -> listOf("season", "seasons"); "vi" -> listOf("mùa"); "de" -> listOf("Staffel", "Staffeln"); "fr" -> listOf("saison", "saisons"); "es", "pt" -> listOf("temporada", "temporadas"); "it" -> listOf("stagione", "stagioni"); "nl" -> listOf("seizoen", "seizoenen"); "pl" -> listOf("sezon", "sezony", "sezonów"); "ru" -> listOf("сезон", "сезона", "сезонов"); "ar" -> listOf("موسم", "مواسم", "موسمًا"); else -> listOf(one) }
    val d = n % 10; val teen = n % 100 in 11..19
    val i = when (l) { "ru" -> if (teen || d > 4 || d == 0) 2 else if (d == 1) 0 else 1; "pl" -> if (n == 1) 0 else if (!teen && d in 2..4) 1 else 2; "ar" -> if (n == 1) 0 else if (n < 11) 1 else 2; else -> if (n == 1) 0 else 1 }
    return "$n ${w[minOf(i, w.size - 1)]}"
}
