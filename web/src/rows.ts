// Home row and search source rules (APP_SPEC 4.5, 7.2, 9.5) without any UI, so the TV apps (tv-common/) use exactly the web's logic.
import { state, edit } from './store';
import * as A from './addons';
import { CINESENSE } from './config';

/** Cinesense's own rank / chart catalogs are never shown or requested: Orbo draws its own Top 10 rows (rule for every Orbo platform). */
export const isCineRank = (a: { base: string }, c: { id: string }) => a.base.startsWith(CINESENSE) && ['top10', 'rank', 'netflix'].some((w) => c.id.toLowerCase().includes(w));

export type HomeRow = { key: string; on: boolean };
const DEFAULT_ROWS: HomeRow[] = [{ key: 'continue', on: true }, { key: 'topMovies', on: true }, { key: 'topSeries', on: true }];
export const catKey = (a: A.Addon, c: A.CatalogDef) => `cat:${a.id}|${c.type}|${c.id}`;
/** Catalogs of the enabled addons that can be Home rows (AppState.catalogRows): built-in Cinemeta hides once own addons exist; Cinesense rank catalogs never. */
export function catalogRows(): { key: string; a: A.Addon; c: A.CatalogDef }[] {
  const all = state.addons.filter((a) => a.catalogs?.length);
  const hasCine = all.some((a) => !a.builtin || a.base.startsWith(CINESENSE));
  const out: { key: string; a: A.Addon; c: A.CatalogDef }[] = [];
  for (const a of all) {
    if (a.id === A.CINEMETA_ADDON.id && hasCine) continue;
    for (const c of a.catalogs) if (!c.searchOnly && !c.requiresExtra && !isCineRank(a, c)) out.push({ key: catKey(a, c), a, c });
  }
  return out;
}
/** syncCatalogRows: drop rows of removed catalogs, append new ones (on) and the default rows; saved only when something changed. */
export function syncRows(p: any): HomeRow[] {
  const cats = catalogRows(), keys = new Set(cats.map((x) => x.key)), on = () => rows.filter((r) => r.on).map((r) => r.key);
  let rows: HomeRow[] = ((p.homeRows as HomeRow[] | undefined) ?? []).filter((r) => !r.key.startsWith('cat:') || keys.has(r.key)).map((r) => ({ key: r.key, on: r.on }));
  const plain = untouched(p, on());
  for (const d of DEFAULT_ROWS) if (!rows.some((r) => r.key === d.key)) rows.push({ ...d });
  for (const c of cats) if (!rows.some((r) => r.key === c.key)) rows.push({ key: c.key, on: true });
  // until the user changes the list: stored in the default order (enabled rows first), so Settings lists the rows as Home shows them
  if (cats.length && plain) rows = [...defaultOrder(rawOrder(on()), seriesFirst(p)).map((key) => ({ key, on: true })), ...rows.filter((r) => !r.on)];
  if (JSON.stringify(rows) !== JSON.stringify(p.homeRows ?? null)) edit((x) => { x.homeRows = rows; });
  return rows;
}
/** AppState.arrangedKeys: a list that nobody has touched gets the default order; a list changed by hand is shown exactly as saved: rowsCustom says so,
 *  and in lists from before that flag it is told by the order itself, which is then not a default one (APP_SPEC 4.5). */
export const arrangedKeys = (p: any, keys: string[]): string[] => (untouched(p, keys) ? defaultOrder(rawOrder(keys), seriesFirst(p)) : keys);
function untouched(p: any, keys: string[]): boolean {
  if (p.prefs?.rowsCustom === true) return false;
  const raw = rawOrder(keys);
  return [raw, defaultOrder(raw, false), defaultOrder(raw, true)].some((x) => x.length === keys.length && x.every((k, i) => k === keys[i]));
}
const RAW = ['continue', 'topMovies', 'topSeries', 'prov:337', 'prov:9', 'prov:1899', 'prov:350', 'netflixMovies', 'netflixSeries'];   // HomeRow.defaults of the apps
function rawOrder(keys: string[]): string[] { const on = new Set(keys); return [...RAW, ...catalogRows().map((x) => x.key)].filter((k) => on.has(k)); }
function seriesFirst(p: any): boolean { const h = ((p.history ?? []) as any[]).slice(0, 60); return h.filter((x) => x.type === 'series').length * 2 > h.length; }
/** Films/series catalogs interleaved; the two Top 10 rows split (the one matching what the profile watches most goes to ~4th, the other to ~10th). */
function defaultOrder(keys: string[], seriesFirst: boolean): string[] {
  keys = [...keys];
  const types = new Map(catalogRows().map((x) => [x.key, x.c.type]));
  const slots = keys.map((k, i) => (k.startsWith('cat:') ? i : -1)).filter((i) => i >= 0);
  const tl = slots.map((i) => types.get(keys[i]) ?? '');
  const switches = tl.slice(1).filter((x, i) => x !== tl[i]).length;
  if (new Set(tl).size > 1 && switches === 1) {
    const q = new Map<string, string[]>(); slots.forEach((i) => { const ty = types.get(keys[i]) ?? ''; q.set(ty, [...(q.get(ty) ?? []), keys[i]]); });
    const lists = [...q.values()].sort((a, b) => b.length - a.length), merged: string[] = [];
    while (lists.some((l) => l.length)) for (const l of lists) if (l.length) merged.push(l.shift()!);
    slots.forEach((i, n) => { keys[i] = merged[n]; });
  }
  const a = keys.indexOf('topMovies'), b = keys.indexOf('topSeries');
  if (a >= 0 && b >= 0 && Math.abs(a - b) === 1) {
    keys = keys.filter((k) => k !== 'topMovies' && k !== 'topSeries');
    const [f, sn] = seriesFirst ? ['topSeries', 'topMovies'] : ['topMovies', 'topSeries'];
    const lead = keys[0] === 'continue' ? 1 : 0;
    keys.splice(Math.min(keys.length, lead + 3), 0, f);
    keys.splice(Math.min(keys.length, lead + 10), 0, sn);
  }
  return keys;
}
/** Rows that Home leaves out because they have (almost) nothing to show, known from the last time they were loaded; Settings says so. */
const emptyKey = (p: any) => `orbo.emptyrows.${p.id}`;
const emptyRows = (p: any): string[] => { try { return JSON.parse(localStorage.getItem(emptyKey(p)) ?? '[]'); } catch { return []; } };
export const rowIsEmpty = (p: any, key: string): boolean => (key === 'continue' ? !((p.history ?? []) as any[]).some((h) => { const x = h.duration > 0 ? h.position / h.duration : 0; return !h.completed && x > 0.02 && x < 0.95; }) : emptyRows(p).includes(key));
export function noteRow(p: any, key: string, empty: boolean): void {
  const l = emptyRows(p); if (l.includes(key) === empty) return;
  try { localStorage.setItem(emptyKey(p), JSON.stringify(empty ? [...l, key] : l.filter((k) => k !== key))); } catch { /* full or blocked: only the hint is missing */ }
}
/** AppState.searchCats: searchable catalogs of the enabled addons in the profile's order (searchRows); new ones are appended, on. */
/** Search routing (Cane 14/12, all platforms): plain ASCII query -> Cinemeta only (fast, costs Cinesense nothing); a query with diacritics or non-Latin script -> Cinesense only (it searches TMDB, so it understands other languages). */
export const needsCine = (term: string) => /[^\u0000-\u007F]/.test(term);
/** Vietnamese-specific letters/tone marks: Cinesense is asked in Vietnamese whatever the profile language is. */
export const searchLang = (term: string) => (/[ăâêôơưđảãạẻẽẹỉĩịỏõọủũụỷỹỵầấẩẫậằắẳẵặềếểễệồốổỗộờớởỡợừứửữựỳ]/i.test(term) ? 'vi' : undefined); // letters/marks that only Vietnamese uses (plain é, ü, ç… must not count)
export function searchCats(p: any, term?: string): { key: string; a: A.Addon; c: A.CatalogDef; on: boolean }[] {
  const all: { key: string; a: A.Addon; c: A.CatalogDef }[] = [];
  const list = state.addons.some((a) => a.id === A.CINEMETA_ADDON.id) ? state.addons : [A.CINEMETA_ADDON, ...state.addons];
  const hasCine = list.some((a) => a.base.startsWith(CINESENSE));
  const cineQ = term !== undefined && needsCine(term) && hasCine; // no Cinesense installed: Cinemeta answers anyway
  for (const a of list) {
    if (term !== undefined && a.base.startsWith(CINESENSE) !== cineQ && (a.base.startsWith(CINESENSE) || a.id === A.CINEMETA_ADDON.id)) continue; // exactly one main source per query
    const seen = new Set<string>();
    for (const c of a.catalogs) if (c.searchable && seen.add(`${c.type}|${c.name ?? c.id}`)) all.push({ key: catKey(a, c), a, c });
  }
  const saved: { key: string; on: boolean }[] = p.searchRows ?? [];
  const out = saved.map((r) => ({ r, x: all.find((y) => y.key === r.key) })).filter((z) => z.x).map((z) => ({ ...z.x!, on: z.r.on }));
  for (const x of all) if (!out.some((o) => o.key === x.key)) out.push({ ...x, on: true });
  return out;
}
