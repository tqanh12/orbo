package app.orbo.android

import kotlinx.coroutines.delay

/** One batched POST /api/:token/metas for the first titles of Home so detail pages open instantly (port of MetaPrefetch). */
object MetaPrefetch {
    private val mem = java.util.concurrent.ConcurrentHashMap<String, Meta>()
    fun trim() = mem.clear()
    private var disabled = false
    private val prefs get() = Net.ctx.getSharedPreferences("orbo-prefetch", 0)
    fun get(id: String, lang: String): Meta? = mem["$id|$lang"] ?: prefs.getString("metasnap|$id|$lang", null)?.let { s -> runCatching { Meta.parse(org.json.JSONObject(s), true)?.also { mem["$id|$lang"] = it } }.getOrNull() }

    suspend fun run(heroes: List<Meta>) {
        val p = App.current ?: return; if (p.kid || disabled) return
        val tok = p.cinesenseToken ?: return; val key = p.appKey ?: return; val lang = App.lang
        val stamp = "last|${p.id}|$lang"
        if (System.currentTimeMillis() - prefs.getLong(stamp, 0) < 6 * 3600_000L) return
        val ids = LinkedHashMap<String, String>()
        heroes.forEach { ids[it.id] = it.type }
        App.catalogRows.take(4).forEach { c -> AddonClient.cachedCatalog(c.addon, c.cat).take(10).forEach { ids[it.id] = it.type } }
        if (ids.isEmpty()) return
        val res = Cine.metas(tok, key, ids.entries.take(50).map { it.value to it.key }, lang)
        if (res == null) { disabled = true; return }
        val ed = prefs.edit()
        if (prefs.all.size > 600) ed.clear()   // whole file is held in RAM: bounded
        for (m in res) { mem["${m.id}|$lang"] = m; ed.putString("metasnap|${m.id}|$lang", m.toJson().toString()) }
        ed.putLong(stamp, System.currentTimeMillis()).apply()
        for (m in res.take(8)) { m.bgURL?.let { Backdrop.loadBitmap(it, 1500) }; delay(50) }
    }
}
