import { CINESENSE, CINEMETA, PLATFORM, DESKTOP } from './config';
import { getJSON } from './util';

export interface CatalogDef { type: string; id: string; name?: string; searchable: boolean; searchOnly: boolean; requiresExtra: boolean }
export interface Addon { id: string; name: string; base: string; catalogs: CatalogDef[]; provides: string[]; builtin?: boolean; disabled?: boolean | null; about?: string; logo?: string }
export interface Meta { id: string; type: string; name: string; poster?: string; background?: string; logo?: string; description?: string; releaseInfo?: string; imdbRating?: string; runtime?: string; year?: string; genres?: string[]; cast?: string[]; videos?: Video[]; fromCinesense?: boolean; logoDark?: boolean }
export interface Video { id: string; season?: number; episode?: number; title?: string; released?: string; thumbnail?: string; overview?: string }
export interface Stream { addon: string; name: string; detail: string; url?: string; infoHash?: string; fileIdx?: number; sources?: string[]; filename?: string; playable: boolean; nzbUrl?: string; lines?: string[]; urlName?: string; videoSize?: number; videoHash?: string; headers?: Record<string, string>; subs?: { url: string; lang: string; id?: string }[] }

export const OPENSUBTITLES: Addon = { id: 'org.stremio.opensubtitlesv3', name: 'OpenSubtitles', base: 'https://opensubtitles-v3.strem.io', catalogs: [], provides: ['subtitles'], builtin: true };
export const CINEMETA_ADDON: Addon = {
  id: 'com.linvo.cinemeta', name: 'Cinemeta', base: CINEMETA, builtin: true, provides: ['catalog', 'meta'],
  catalogs: [
    { type: 'movie', id: 'top', name: 'Popular movies', searchable: true, searchOnly: false, requiresExtra: false },
    { type: 'series', id: 'top', name: 'Popular series', searchable: true, searchOnly: false, requiresExtra: false },
  ],
};

let cineLang = 'en';
export const setCineLang = (l: string) => { cineLang = l; };
const isCine = (u: string) => u.startsWith(CINESENSE);
const enc = (s: string) => encodeURIComponent(s).replace(/[!'()*]/g, (c) => '%' + c.charCodeAt(0).toString(16));
const withLang = (u: string, lang?: string) => (isCine(u) ? u + (u.includes('?') ? '&' : '?') + 'lang=' + (lang ?? cineLang) : u);

export function normalize(url: string): string {
  let s = url.trim();
  if (s.startsWith('stremio://')) s = 'https://' + s.slice('stremio://'.length);
  if (s.endsWith('/manifest.json')) s = s.slice(0, -'/manifest.json'.length);
  return s.replace(/\/+$/, '');
}

export async function loadAddon(url: string, builtin = false): Promise<Addon> {
  const base = normalize(url);
  const m: any = await getJSON(base + '/manifest.json' + (isCine(base) ? `?lang=${cineLang}&t=${Math.floor(Date.now() / 3600_000)}` : ''), 60_000);
  if (!m?.id) throw new Error('bad manifest');
  const catalogs: CatalogDef[] = (m.catalogs ?? []).filter((c: any) => c?.type && c?.id).map((c: any) => {
    const extras: any[] = c.extra ?? [], req: string[] = c.extraRequired ?? [];
    const search = extras.find((e) => e.name === 'search');
    return {
      type: c.type, id: c.id, name: c.name, searchable: !!search,
      searchOnly: search?.isRequired === true || req.includes('search'),
      requiresExtra: extras.some((e) => e.isRequired === true && e.name !== 'search') || req.some((r) => r !== 'search'),
    };
  });
  const provides = (m.resources ?? []).map((r: any) => (typeof r === 'string' ? r : r?.name)).filter(Boolean);
  return { id: m.id, name: m.name ?? m.id, base, catalogs, provides, builtin, about: m.description, logo: m.logo };
}

const clean = (m: any): Meta | null => (m && m.id ? { ...m, id: String(m.id), type: m.type ?? 'movie', name: m.name ?? '', videos: Array.isArray(m.videos) ? m.videos.map((v: any) => ({ ...v, title: v.title ?? v.name })) : undefined } : null);

export async function catalog(a: Addon, c: CatalogDef, o: { search?: string; skip?: number; genre?: string; lang?: string } = {}): Promise<Meta[]> {
  const extra: string[] = [];
  if (o.genre) extra.push('genre=' + enc(o.genre));
  if (o.search) extra.push('search=' + enc(o.search));
  if (o.skip) extra.push('skip=' + o.skip);
  const path = `${a.base}/catalog/${c.type}/${enc(c.id)}${extra.length ? '/' + extra.join('&') : ''}.json`;
  const d: any = await getJSON(withLang(path, o.lang), o.search ? 30_000 : 15 * 60_000);
  return (d?.metas ?? []).map(clean).filter(Boolean) as Meta[];
}

function merge(m: Meta, o: Meta): Meta {
  const r = { ...m };
  if (o.fromCinesense) { // localized to the profile language: its text and logo win
    if (o.logo) r.logo = o.logo; if (o.description) r.description = o.description;
    if (o.genres?.length) r.genres = o.genres; if (o.name) r.name = o.name; r.fromCinesense = true;
  }
  r.poster ||= o.poster; r.background ||= o.background; r.logo ||= o.logo; r.description ||= o.description;
  r.releaseInfo ??= o.releaseInfo; r.imdbRating ??= o.imdbRating; r.runtime ??= o.runtime; r.year ??= o.year; r.genres ??= o.genres; r.cast ??= o.cast;
  if (o.videos?.length) { const seen = new Set((r.videos ?? []).map((v) => v.id)); r.videos = [...(r.videos ?? []), ...o.videos.filter((v) => !seen.has(v.id))]; }
  return r;
}

export async function meta(addons: Addon[], type: string, id: string): Promise<Meta | null> {
  const list = addons.filter((a) => a.provides.includes('meta'));
  const res = await Promise.all(list.map(async (a) => {
    const d: any = await getJSON(withLang(`${a.base}/meta/${type}/${enc(id)}.json`), 7 * 86400_000);
    const m = clean(d?.meta); if (m && isCine(a.base)) m.fromCinesense = true; return m;
  }));
  const found = res.filter(Boolean) as Meta[];
  if (type === 'series' && id.startsWith('tt') && !list.some((a) => a.base === CINEMETA)) { // never lose new seasons / specials
    const d: any = await getJSON(`${CINEMETA}/meta/series/${enc(id)}.json`, 7 * 86400_000); const m = clean(d?.meta); if (m) found.push(m);
  }
  if (!found.length) return null;
  return found.slice(1).reduce(merge, found[0]);
}

const SUBEXT = /\.(srt|ass|ssa|vtt|sub)(\?|#|$)/i;
export const fileOf = (u: string, fallback = 'subtitle.srt') => { try { return decodeURIComponent(new URL(u).pathname.split('/').pop() || '') || fallback; } catch { return fallback; } };
const fkey = (f: string) => f.replace(/\.[a-z0-9]{2,4}$/i, '').toLowerCase().replace(/[^a-z0-9]/g, '');
// ---- Port of the iOS app's logic (AddonClient.swift: isSubtitleStream / streamFile / subFile / fileKey), kept identical on purpose ----
const VIDEXT = ['mkv', 'mp4', 'm4v', 'avi', 'mov', 'ts', 'webm', 'm3u8'], SUBXT = ['srt', 'ass', 'ssa', 'vtt', 'sub'];
const extOf = (s: string) => (s.toLowerCase().match(/\.([a-z0-9]+)$/)?.[1] ?? '');
const urlNameOf = (u?: string) => { try { return decodeURIComponent(new URL(u ?? '').pathname.split('/').pop() ?? ''); } catch { return ''; } };
type Raw = { name?: string; title?: string; description?: string; filename?: string; url?: string };
const linesOf = (s: Raw) => [s.name, s.title, s.description].filter(Boolean).flatMap((x) => String(x).split('\n')).map((x) => x.trim());
const isSubtitleStream = (s: Raw) => {
  if (SUBXT.includes(extOf(urlNameOf(s.url))) || SUBXT.includes(extOf(s.filename ?? ''))) return true;
  const t = [s.name, s.title, s.description].filter(Boolean).join(' ').toLowerCase();
  return t.includes('[subtitle') || t.includes('[sub]');
};
const streamFile = (s: Raw) => {
  if (s.filename) return s.filename;
  const l = linesOf(s).find((x) => VIDEXT.includes(extOf(x.replace('...', ''))));
  if (l) return l;
  const u = urlNameOf(s.url); return VIDEXT.includes(extOf(u)) ? u : '';
};
const subFile = (s: Raw) => {
  if (s.filename) return s.filename;
  const l = linesOf(s).find((x) => SUBXT.includes(extOf(x))); if (l) return l;
  const u = urlNameOf(s.url); if (SUBXT.includes(extOf(u))) return u;
  return linesOf(s).map((x) => x.replace(/\[subtitle\]/gi, '').trim()).find((x) => x) ?? u;
};
const fileKey = (f: string) => {
  let n = f.replace(/\[subtitle\]/gi, '').replace('...', '').replace(/^[^\p{L}\p{N}]*file\s*:\s*/iu, ''); // ("File: " label written into descriptions)
  const e = extOf(n); if (VIDEXT.includes(e) || SUBXT.includes(e)) n = n.replace(/\.[^.]+$/, '');
  return n.toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
};
export const fileNameOf = (st: Stream) => streamFile({ filename: st.filename, url: st.url, name: st.lines?.join('\n') });
/** Loose subtitle files delivered by the SAME addon as the chosen stream, those matching the stream's file first (match = 1). */
export function looseSubs(all: Stream[], stream?: Stream): Sub[] {
  const vkey = stream ? fileKey(streamFile({ filename: stream.filename, url: stream.url, name: stream.lines?.join('\n') })) : '';
  const subs = all.filter((x) => x.url && isSubtitleStream({ name: x.lines?.join('\n') ?? x.name, filename: x.filename, url: x.url }) && (!stream || x.addon === stream.addon)).map((x) => {
    const f = subFile({ name: x.lines?.join('\n') ?? x.name, filename: x.filename, url: x.url });
    const k = fileKey(f);
    return { url: x.url!, lang: 'und', addon: x.addon, name: f, match: vkey && k && (k === vkey || k.startsWith(vkey) || vkey.startsWith(k)) ? 1 : 0 };
  });
  return subs.sort((a, b) => b.match - a.match);
}

/** Debrid link (APP_SPEC "Only debrid links"; same rule as iOS StreamItem.isDebrid): an addon http link that goes through a debrid
 *  service ("[RD+]", "[TB download]", "[RD⚡]", "RD ⚡", or the service's host / resolve path in the URL). Web has no own debrid entries. */
const DEBRID_NAME = /\[(rd|tb|ad|pm|dl|ed|oc|pio|pkp)[+⚡ ]|\b(rd|tb|ad|pm|dl|ed|oc)\s?(\+|⚡)|debrid|torbox|premiumize|offcloud/;
const DEBRID_URL = /real-?debrid|torbox|alldebrid|premiumize|debrid-?link|offcloud|easydebrid|\/resolve\/|\/playback\/|\/streaming_provider\//;
export function isDebrid(s: Stream): boolean {
  if (!s.url) return false;
  if (/^orbo-debrid:/i.test(s.url)) return true;
  return DEBRID_NAME.test(s.name.toLowerCase()) || DEBRID_URL.test(s.url.toLowerCase());
}

/** Smart stream filter + merge (APP_SPEC 5.6d; same rules as iOS StreamFilter / Android). Never empties a non-empty list. */
const EP_RX = /\bs(\d{1,2})\s?e(\d{1,3})\b/gi;
const SEASON_RX = /\bs(\d{1,2})\b(?!\s?e\d)/gi;
const YEAR_RX = /(?<!\d)(?<!\d[.,])(19\d{2}|20\d{2})(?!\d)(?!\s?(?:kbps|mbps|mb|gb|hz|p\b|k\b))/gi;
const streamTexts = (s: Stream) => [s.filename ?? '', ...s.detail.split('\n'), s.name];
function wrongEpisode(s: Stream, season: number, episode: number): boolean {
  const eps: [number, number][] = [], seasons: number[] = [];
  for (const t of streamTexts(s)) { if (!t) continue; for (const m of t.matchAll(EP_RX)) eps.push([+m[1], +m[2]]); for (const m of t.matchAll(SEASON_RX)) seasons.push(+m[1]); }
  if (!eps.length && !seasons.length) return false;
  return !eps.some((e) => e[0] === season && e[1] === episode) && !seasons.includes(season);
}
function wrongYear(s: Stream, year: number, title?: string): boolean {
  const tl = (title ?? '').toLowerCase(), ys = new Set<number>();
  for (const t of streamTexts(s)) { if (!t) continue; for (const m of t.matchAll(YEAR_RX)) { if (!tl.includes(m[1])) ys.add(+m[1]); } }
  return ys.size > 0 && ![...ys].some((y) => Math.abs(y - year) <= 1);
}
export function cleanStreams(list: Stream[], type: string, id: string, year?: number | null, title?: string): Stream[] {
  if (list.length < 2) return list;
  let kept = list;
  const parts = id.split(':');
  if (type === 'series' && parts.length >= 3 && !isNaN(+parts[parts.length - 2]) && !isNaN(+parts[parts.length - 1])) {
    const se = +parts[parts.length - 2], ep = +parts[parts.length - 1]; kept = kept.filter((s) => !wrongEpisode(s, se, ep));
  } else if (type === 'movie' && year && year > 1900) kept = kept.filter((s) => !wrongYear(s, year, title));
  if (!kept.length) kept = list;
  const out: Stream[] = [], index = new Map<string, number>();
  for (const s of kept) {
    const keys: string[] = [];
    if (s.url) keys.push('u:' + s.url); else if (s.infoHash) keys.push('h:' + s.infoHash.toLowerCase()); else if (s.nzbUrl) keys.push('n:' + s.nzbUrl);
    if (s.filename && s.videoSize) { let host = ''; try { host = s.url ? new URL(s.url).host : ''; } catch { /* */ } keys.push(`f:${s.filename.toLowerCase()}|${s.videoSize}|${host}`); }
    const hit = keys.map((k) => index.get(k)).find((i) => i !== undefined);
    if (hit !== undefined) {
      const m = out[hit];
      m.filename ??= s.filename; m.videoSize ??= s.videoSize; m.videoHash ??= s.videoHash;
      if (s.addon !== m.addon && !m.detail.includes('＋ ' + s.addon)) m.detail += (m.detail ? '\n' : '') + '＋ ' + s.addon;
      keys.forEach((k) => index.set(k, hit));
    } else { keys.forEach((k) => index.set(k, out.length)); out.push({ ...s }); }
  }
  return out;
}

const TV = PLATFORM === 'tizen' || PLATFORM === 'webos';   // TorBox Usenet sources: only the TV apps can open them (tv-common/src/debrid.ts)
export async function streams(addons: Addon[], type: string, id: string, year?: number | null, title?: string): Promise<Stream[]> {
  const list = addons.filter((a) => a.provides.includes('stream'));
  const res = await Promise.all(list.map(async (a) => {
    const d: any = await getJSON(`${a.base}/stream/${type}/${enc(id)}.json`, 5 * 60_000);
    return ((d?.streams ?? []) as any[]).filter((s) => s && (s.url || s.infoHash || (TV && s.nzbUrl))).map((s): Stream => ({
      addon: a.name, name: String(s.name ?? a.name).replace(/\n/g, ' '), detail: String(s.title ?? s.description ?? ''),
      url: s.url, infoHash: s.infoHash, nzbUrl: s.nzbUrl, filename: s.behaviorHints?.filename, ...(s.infoHash && !s.url ? { fileIdx: s.fileIdx ?? undefined, sources: Array.isArray(s.sources) ? s.sources.map(String) : undefined } : {}),   // which file of the torrent, and its trackers: only the desktop app opens them (APP_SPEC 19.9)
      videoSize: s.behaviorHints?.videoSize, videoHash: s.behaviorHints?.videoHash,
      headers: s.behaviorHints?.proxyHeaders?.request, subs: Array.isArray(s.subtitles) ? s.subtitles.filter((x: any) => x?.url) : undefined,   // used by the apps with their own player
      lines: [s.name, s.title, s.description].filter(Boolean).flatMap((x: string) => String(x).split('\n')).map((x: string) => x.trim()),
      playable: typeof s.url === 'string' && /^https?:/i.test(s.url) && !isSubtitleStream({ name: s.name, title: s.title, description: s.description, filename: s.behaviorHints?.filename, url: s.url }),
    }));
  }));
  return cleanStreams(res.flat(), type, id, year, title);
}

/** Higher = better: resolution first, then HDR/remux hints. Used to sort the stream list. */
export function streamScore(s: Stream): number {
  const t = (s.name + ' ' + s.detail + ' ' + (s.filename ?? '')).toLowerCase();
  let q = /2160|4k|uhd/.test(t) ? 40 : /1080/.test(t) ? 30 : /720/.test(t) ? 20 : /480|sd\b/.test(t) ? 10 : 15;
  if (/remux|bluray|blu-ray/.test(t)) q += 3; if (/hdr|dolby\s?vision|dv\b/.test(t)) q += 2; if (/cam|hdts|telesync|\bts\b/.test(t)) q -= 30;
  return q;
}
export function qualityLabel(s: Stream): string {
  const t = (s.name + ' ' + s.detail).toLowerCase();
  return /2160|4k|uhd/.test(t) ? '4K' : /1080/.test(t) ? '1080p' : /720/.test(t) ? '720p' : /480/.test(t) ? '480p' : '';
}

// ---- Same source for the next episode (APP_SPEC; same rules and JSON as iOS SeriesPick / Android). Web only orders the list and remembers the pick.
export interface SeriesPick { addon: string; group: string; res: number; hdr: boolean; dv: boolean; codec: string; debrid: boolean; sub?: string | null; at: number }
function pickInfo(s: Stream) {
  const t = (s.name + ' ' + s.detail).toLowerCase();
  const res = /2160p|\b4k\b|\buhd\b/.test(t) ? 2160 : /1440p/.test(t) ? 1440 : /1080p|\bfhd\b/.test(t) ? 1080 : /720p/.test(t) ? 720 : /480p|\bsd\b/.test(t) ? 480 : 0;
  const codec = /av1/.test(t) ? 'AV1' : /hevc|x265|h\.?265/.test(t) ? 'HEVC' : /x264|h\.?264|\bavc\b/.test(t) ? 'H.264' : '';
  return { res, hdr: /hdr/.test(t), dv: /dolby.?vision|\bdovi\b|\bdv\b/.test(t), codec };
}
const GROUP_RX = /(?:s\d{1,2}e\d{1,3}|\d{3,4}p|x26[45]|h\.?26[45]|hevc|web|bluray|hdtv)\S*-([a-z0-9]{2,15})(?:\.(?:mkv|mp4|avi|m4v|ts))?(?![a-z0-9.])/i;
const NOT_GROUPS = new Set(['dl', 'rip', 'hd', 'sdr', 'hdr', 'x264', 'x265', 'h264', 'h265', 'hevc', 'web', 'ma', 'audio', 'dts', 'uhd', 'mkv', 'mp4']);
/** Release group of the file ("Show.S01E02.1080p.WEB.h264-NTb.mkv" -> "ntb"), '' if none. */
export function releaseGroup(s: Stream): string {
  for (const l of [s.filename ?? '', ...s.detail.split('\n'), s.name]) {
    if (!l) continue;
    const g = GROUP_RX.exec(l)?.[1]?.toLowerCase();
    if (g && !NOT_GROUPS.has(g)) return g;
  }
  return '';
}
export function makePick(s: Stream, old?: SeriesPick | null): SeriesPick {
  const i = pickInfo(s);
  return { ...(old ?? { sub: null }), addon: s.addon, group: releaseGroup(s), res: i.res, hdr: i.hdr, dv: i.dv, codec: i.codec, debrid: isDebrid(s), at: Date.now() };
}
export function pickScore(s: Stream, p: SeriesPick): number {
  const i = pickInfo(s); let sc = 0;
  if (p.group && releaseGroup(s) === p.group) sc += 8;
  if (p.res > 0 && i.res === p.res) sc += 4;
  if (s.addon === p.addon) sc += 2;
  if (i.dv === p.dv && i.hdr === p.hdr) sc += 1;
  if (isDebrid(s) === p.debrid) sc += 1;
  if (p.codec && i.codec === p.codec) sc += 1;
  return sc;
}
/** Streams like the remembered one first (score >= 6), best first; the rest keep their order. */
export function pickFirst(list: Stream[], p?: SeriesPick | null): Stream[] {
  if (!p?.addon) return list;
  const good = list.map((s, i) => ({ s, i, sc: pickScore(s, p) })).filter((x) => x.sc >= 6).sort((a, b) => b.sc - a.sc || a.i - b.i).map((x) => x.s);
  return [...good, ...list.filter((s) => !good.includes(s))];
}

export interface Sub { url: string; lang: string; addon: string; name?: string; match?: number }
const ISO3: Record<string, string[]> = { en: ['eng'], vi: ['vie'], de: ['ger', 'deu'], fr: ['fre', 'fra'], es: ['spa'], it: ['ita'], pt: ['por', 'pob'], nl: ['dut', 'nld'], pl: ['pol'], tr: ['tur'], ru: ['rus'], ja: ['jpn'], ko: ['kor'], zh: ['chi', 'zho', 'zht'], th: ['tha'], id: ['ind'], ar: ['ara'], hi: ['hin'] };
/** iOS rule: a "language" that is not a plain language tag (release name, "dual"...) marks a subtitle of unknown language. */
export const isUnknownLang = (l: string) => l.length > 8 || /[^a-zA-Z_-]/.test(l);
export const subMatches = (tag: string, code: string) => { const t = tag.toLowerCase(); return t === code || t.startsWith(code + '-') || (ISO3[code] ?? []).includes(t); };
/** Subtitle files from every addon that offers them (one request per addon). */
export const subStatus: { addon: string; ok: boolean; n: number }[] = [];
export async function subtitles(addons: Addon[], type: string, id: string, extra: Record<string, string> = {}): Promise<Sub[]> {
  // like the iOS app: the stream's file name (and size/hash) go along, some addons (e.g. dual subtitles) build the subtitle for that exact file
  const ex = Object.entries(extra).filter(([, v]) => v).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
  subStatus.length = 0;
  const res = await Promise.all(addons.filter((a) => a.provides.includes('subtitles')).map(async (a) => {
    const url = `${a.base}/subtitles/${type}/${enc(id)}${ex ? '/' + ex : ''}.json`;
    let d: any = await getJSON(url, 30 * 60_000);
    if (!d) d = DESKTOP ? await (await import('./desktop')).fetchJson(url) : await getJSON(`/px?u=${encodeURIComponent(url)}`, 30 * 60_000); // addon without CORS headers: ask through our own server
    const out = ((d?.subtitles ?? []) as any[]).filter((x) => x?.url && x?.lang).map((x): Sub => ({ url: x.url, lang: String(x.lang), addon: a.name }));
    subStatus.push({ addon: a.name, ok: !!d, n: out.length });
    return out;
  }));
  return res.flat();
}
