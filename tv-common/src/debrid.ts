// The user's own debrid keys (port of Debrid.kt / Debrid.swift, APP_SPEC 5.6b): torrent-only sources become playable links.
// The keys live in the profile (`debridKeys`), so a key added on the phone works here and the other way round.
// Only the packaged TV apps can do this: their pages may call the services directly, a normal web page may not.
import { state, edit } from '@web/store';
import type { Stream } from '@web/addons';

const TB = 'https://api.torbox.app/v1/api', RD = 'https://api.real-debrid.com/rest/1.0', AD = 'https://api.alldebrid.com', PM = 'https://www.premiumize.me/api';
export const SERVICES: [string, string][] = [['torbox', 'TorBox'], ['rd', 'Real-Debrid'], ['ad', 'AllDebrid'], ['pm', 'Premiumize']];
export const debridKey = (s: string): string | null => { const k = state.current?.debridKeys?.[s]; return typeof k === 'string' && k.trim() ? k.trim() : null; };
const resolved = new Map<string, { at: number; url: string }>(), LIVE = 3 * 3600_000, HASH = 'orbo-debrid://';
export function setDebridKey(s: string, k: string) { edit((p) => { const d = { ...(p.debridKeys ?? {}) }; if (k.trim()) d[s] = k.trim(); else delete d[s]; p.debridKeys = d; }); resolved.clear(); }

const enc = encodeURIComponent, wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
/** null = no answer or an HTTP error. */
async function call(url: string, key: string | null, body?: string, method = body === undefined ? 'GET' : 'POST', secs = 30): Promise<any | null> {
  const c = new AbortController(), tm = setTimeout(() => c.abort(), secs * 1000);
  try { const r = await fetch(url, { method, body, signal: c.signal, headers: { ...(key ? { Authorization: 'Bearer ' + key } : {}), ...(body === undefined ? {} : { 'Content-Type': 'application/x-www-form-urlencoded' }) } }); return r.ok ? await r.json().catch(() => ({})) : null; } catch { return null; } finally { clearTimeout(tm); }
}
/** A short account description when the key works, else null. */
export async function verifyKey(s: string, k: string): Promise<string | null> {
  if (s === 'ad') { const u = (await call(`${AD}/v4/user`, k))?.data?.user; return u ? (u.username || 'AllDebrid') + (u.isPremium ? ' · premium' : ' · free') : null; }
  if (s === 'pm') { const o = await call(`${PM}/account/info?apikey=${enc(k)}`, null); return o?.status === 'success' ? 'Premiumize' + ((o.premium_until ?? 0) * 1000 > Date.now() ? ' · premium' : ' · free') : null; }
  if (s === 'torbox') return (await call(`${TB}/user/me`, k))?.data?.email || null;
  const o = await call(`${RD}/user`, k); return o?.username ? o.username + (o.type === 'premium' ? ' · premium' : '') : null;
}
const label = (s: string) => (s === 'torbox' ? '⚡ TorBox' : s === 'pm' ? '⚡ Premiumize' : s === 'ad' ? 'AD' : 'RD');

/** Adds an entry per debrid service for torrent-only sources (16 at most). TorBox and Premiumize say what is cached (⚡); Real-Debrid
 *  and AllDebrid cannot, so their best candidates are offered and tried when played. */
export async function expand(streams: Stream[]): Promise<Stream[]> {
  const tb = debridKey('torbox'), rd = debridKey('rd'), ad = debridKey('ad'), pm = debridKey('pm'); if (!tb && !rd && !ad && !pm) return streams;
  const uniq = (l: Stream[], k: (s: Stream) => string) => { const seen = new Set<string>(); return l.filter((s) => !seen.has(k(s)) && seen.add(k(s))); };
  const nzb = tb ? uniq(streams.filter((s) => s.nzbUrl && !s.url), (s) => s.nzbUrl!).slice(0, 8).map((s) => ({ ...s, playable: true, url: `${HASH}usenet/${enc(s.nzbUrl!)}`, name: '📰 TorBox Usenet · ' + s.name })) : [];
  const tor = uniq(streams.filter((s) => s.infoHash && !s.url), (s) => s.infoHash!.toLowerCase()).slice(0, 16); if (!tor.length) return [...streams, ...nzb];
  const hashes = tor.map((s) => s.infoHash!.toLowerCase()), [tbC, pmC] = await Promise.all([tb ? torboxCached(tb, hashes) : new Set<string>(), pm ? premiumizeCached(pm, hashes) : new Set<string>()]);
  const checked = !!(tb || pm), left: Record<string, number> = { rd: rd ? (checked ? 3 : 5) : 0, ad: ad ? (checked || rd ? 3 : 5) : 0 }, out: Stream[] = [...nzb];
  for (const s of tor) {
    const h = s.infoHash!.toLowerCase(), svc: string[] = []; if (tbC.has(h)) svc.push('torbox'); if (pmC.has(h)) svc.push('pm'); if (!svc.length) for (const x of ['rd', 'ad']) if (left[x] > 0) { svc.push(x); left[x]--; }
    for (const x of svc) out.push({ ...s, playable: true, url: `${HASH}${x}/${h}`, name: `${label(x)} · ${s.name}` });
  }
  return [...streams, ...out];
}
async function torboxCached(k: string, hashes: string[]): Promise<Set<string>> {
  const d = (await call(`${TB}/torrents/checkcached?format=list&hash=${hashes.join(',')}`, k, undefined, 'GET', 25))?.data, out = new Set<string>();
  if (Array.isArray(d)) { for (const x of d) { const h = typeof x === 'string' ? x : x?.hash; if (h) out.add(String(h).toLowerCase()); } } else if (d) for (const h of Object.keys(d)) if (d[h]) out.add(h.toLowerCase()); return out;
}
async function premiumizeCached(k: string, hashes: string[]): Promise<Set<string>> { const r = (await call(`${PM}/cache/check?apikey=${enc(k)}&${hashes.map((h) => 'items[]=' + h).join('&')}`, null, undefined, 'GET', 25))?.response; return new Set(Array.isArray(r) ? hashes.filter((_, i) => r[i] === true) : []); }

type F = { id: string; name: string; size: number }; const VIDEO = /\.(mkv|mp4|avi|m4v|mov|ts|webm|wmv|mpg|mpeg)$/i;
/** The file of this film or episode inside a torrent. */
export function pickFile(files: F[], vid: string): F | null {
  const v = files.filter((f) => VIDEO.test(f.name)), l = v.length ? v : files, big = (x: F[]) => x.reduce<F | null>((a, b) => (!a || b.size > a.size ? b : a), null), p = vid.split(':');
  if (p.length >= 3 && /^\d+$/.test(p[p.length - 2]) && /^\d+$/.test(p[p.length - 1])) { const s = +p[p.length - 2], e = +p[p.length - 1], a = new RegExp(`s0*${s}[ ._-]*e0*${e}(?!\\d)`, 'i'), b = new RegExp(`(^|\\D)${s}x0*${e}(?!\\d)`, 'i'), m = l.filter((f) => a.test(f.name) || b.test(f.name)); return m.length ? big(m) : l.length === 1 ? l[0] : null; }
  return big(l);
}
export const isPlaceholder = (u: string) => u.startsWith(HASH);
const http = (u: any): string | null => (typeof u === 'string' && u.startsWith('http') ? u : null), magnet = (h: string) => enc('magnet:?xt=urn:btih:' + h);
/** The real link behind a debrid entry (kept 3 h), or null when the file is not available. */
export async function resolve(url: string, vid: string): Promise<string | null> {
  const m = /^orbo-debrid:\/\/(torbox|rd|ad|pm|usenet)\/(.+)$/.exec(url); if (!m) return null; const k = `${m[1]}|${m[2]}|${vid}`, hit = resolved.get(k); if (hit && Date.now() - hit.at < LIVE) return hit.url;
  const f = { torbox: () => torbox('torrents', 'createtorrent', `magnet=${magnet(m[2])}&seed=3`, 'torrent_id', vid), usenet: () => torbox('usenet', 'createusenetdownload', 'link=' + m[2], 'usenet_id', vid), rd: () => realDebrid(m[2], vid), ad: () => allDebrid(m[2], vid), pm: () => premiumize(m[2], vid) }[m[1]]!;
  const link = await f().catch(() => null); if (link) { if (resolved.size > 40) resolved.clear(); resolved.set(k, { at: Date.now(), url: link }); } return link;
}
async function torbox(part: string, make: string, body: string, idName: string, vid: string): Promise<string | null> {
  const k = debridKey('torbox'); if (!k) return null; const d = (await call(`${TB}/${part}/${make}`, k, body, 'POST', 40))?.data, id = d?.[idName] ?? d?.usenetdownload_id; if (!id) return null;
  const files = (await call(`${TB}/${part}/mylist?bypass_cache=true&id=${id}`, k))?.data?.files; if (!Array.isArray(files)) return null; const f = pickFile(files.map((x: any) => ({ id: String(x.id), name: x.name ?? '', size: +x.size || 0 })), vid); if (!f) return null;
  return http((await call(`${TB}/${part}/requestdl?token=${enc(k)}&${idName}=${id}&file_id=${f.id}&zip_link=false&redirect=false`, k))?.data);
}
async function allDebrid(hash: string, vid: string): Promise<string | null> {
  const k = debridKey('ad'); if (!k) return null; const mg = (await call(`${AD}/v4/magnet/upload`, k, 'magnets[]=' + enc(hash)))?.data?.magnets?.[0], id = mg?.id; if (!id) return null; let ready = !!mg.ready;
  for (let i = 0; !ready && i < 10; i++) { await wait(1200); const d = (await call(`${AD}/v4.1/magnet/status`, k, 'id=' + id, 'POST', 20))?.data?.magnets, c = (Array.isArray(d) ? d[0] : d)?.statusCode ?? -1; if (c === 4) ready = true; else if (c >= 5) break; }
  if (!ready) { await call(`${AD}/v4/magnet/delete`, k, 'id=' + id, 'POST', 15); return null; }
  const tree = (await call(`${AD}/v4/magnet/files`, k, 'id[]=' + id, 'POST', 20))?.data?.magnets?.[0]?.files, flat: F[] = []; if (!Array.isArray(tree)) return null;
  const walk = (l: any[], pre: string) => { for (const n of l) { if (Array.isArray(n?.e)) walk(n.e, pre + n.n + '/'); else if (n?.l) flat.push({ id: n.l, name: pre + n.n, size: +n.s || 0 }); } }; walk(tree, ''); const f = pickFile(flat, vid);
  return f ? http((await call(`${AD}/v4/link/unlock`, k, 'link=' + enc(f.id), 'POST', 20))?.data?.link) : null;
}
async function premiumize(hash: string, vid: string): Promise<string | null> {
  const k = debridKey('pm'); if (!k) return null; const o = await call(`${PM}/transfer/directdl?apikey=${enc(k)}`, null, 'src=' + magnet(hash)); if (o?.status !== 'success' || !Array.isArray(o.content)) return null;
  return http(pickFile(o.content.map((x: any) => ({ id: x.link ?? '', name: x.path ?? '', size: +x.size || 0 })), vid)?.id);
}
async function realDebrid(hash: string, vid: string): Promise<string | null> {
  const k = debridKey('rd'); if (!k) return null; const id = (await call(`${RD}/torrents/addMagnet`, k, 'magnet=' + magnet(hash)))?.id; if (!id) return null;
  const get = () => call(`${RD}/torrents/info/${id}`, k), link = await (async () => {
    const files = (await get())?.files; if (!Array.isArray(files)) return null; const f = pickFile(files.map((x: any) => ({ id: String(x.id), name: x.path ?? '', size: +x.bytes || 0 })), vid); if (!f) return null; if ((await call(`${RD}/torrents/selectFiles/${id}`, k, 'files=' + f.id)) === null) return null;
    for (let i = 0; i < 10; i++) { await wait(1200); const o = await get(), st = o?.status; if (st === 'downloaded') return o.links?.[0] ? http((await call(`${RD}/unrestrict/link`, k, 'link=' + enc(o.links[0])))?.download) : null; if (['magnet_error', 'error', 'virus', 'dead'].includes(st)) return null; } return null;
  })(); if (!link) await call(`${RD}/torrents/delete/${id}`, k, undefined, 'DELETE', 15); return link;
}
