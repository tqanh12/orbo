// Title data and what gets saved while watching: same rules as Android (App.record, rememberLink, rememberPick, StreamPicker, collectStreams).
import * as A from '@web/addons';
import { state, edit, HIST_CAP, type Hist, type Profile } from '@web/store';
import * as cine from '@web/cinesense';
import { pushWatched } from '@web/trackers';
import { expand } from './debrid';
import { withLogo } from '@web/logo';
import { hiddenIds, isHidden } from '@web/store';
import { details, fillEpisodes, tmdb, find } from './tmdb';
import { lang } from '@web/i18n';
import { CINESENSE } from '@web/config';
import type { Meta, Stream, Video } from '@web/addons';

export const imdbOf = (id: string) => id.split(':')[0];
export const unhidden = <T extends { id: string }>(l: T[]) => { const h = hiddenIds(); return l.filter((m) => !isHidden(h, m.id)); };
const memo = new Map<string, Promise<Meta>>();
/** Full details of a title (add-ons first, TMDB fills gaps, logo resolved). */
export function full(m: Meta): Promise<Meta> {
  const k = lang() + m.type + m.id; if (memo.size > 80) memo.delete(memo.keys().next().value!);
  if (!memo.has(k)) memo.set(k, (async () => {
    const [a, d] = await Promise.all([A.meta(state.addons, m.type, imdbOf(m.id)).catch(() => null), details(m)]);
    const pick = <K extends keyof Meta>(key: K): Meta[K] => { const own = a?.fromCinesense ? a?.[key] : undefined, em = (x: any) => x === undefined || x === null || x === '' || (Array.isArray(x) && !x.length); for (const v of [own, (d as any)?.[key], a?.[key], m[key]]) if (!em(v)) return v; return undefined as Meta[K]; };
    const out: Meta = { ...m, ...(a ?? {}), id: m.id, type: m.type, name: pick('name') || m.name, description: pick('description'), genres: pick('genres'), cast: pick('cast'), background: m.background ?? pick('background'), poster: m.poster ?? pick('poster'), runtime: a?.runtime ?? pick('runtime'), videos: a?.videos };
    if (!a && !d) memo.delete(k);
    return withLogo(out);
  })());
  return memo.get(k)!;
}
export const withEpisodes = async (m: Meta) => { const v = m.type === 'series' ? await fillEpisodes(m).catch(() => null) : null; return v ? { ...m, videos: v } : m; };
export const yearOf = (m: Meta) => (m.releaseInfo || m.year || '').toString().split(/[–-]/)[0].slice(0, 4);
export const epNum = (vid: string): [number, number] | null => { const p = vid.split(':'); return p.length >= 3 ? [+p[p.length - 2], +p[p.length - 1]] : null; };
export const progress = (h?: Hist | null) => (h && h.duration > 0 ? Math.min(1, h.position / h.duration) : 0);
/** Episodes in order; with "Released only" the ones still to come are left out, as on the phone. */
export const sortedEps = (m: Meta): Video[] => (state.current?.onlyReleased ? (m.videos ?? []).filter((v) => !v.released || v.released.slice(0, 10) <= new Date().toISOString().slice(0, 10)) : [...(m.videos ?? [])]).sort((a, b) => ((a.season || 999) - (b.season || 999)) || ((a.episode ?? 0) - (b.episode ?? 0)));
export const historyOf = (imdb: string) => state.current?.history?.find((h) => h.imdb === imdb);

/** What Play starts (APP_SPEC 5): the last watched episode if unfinished, else the one after it, else the first. */
export function playTarget(m: Meta): { vid: string; ep?: Video; hist?: Hist; resume: boolean } {
  const id = imdbOf(m.id);
  if (m.type !== 'series') { const h = state.current?.history?.find((x) => x.videoID === m.id || x.videoID === id); return { vid: m.id, hist: h, resume: !!h && h.position > 30 && progress(h) < 0.95 }; }
  const eps = sortedEps(m), h = state.current?.history?.find((x) => x.imdb === id && x.videoID.includes(':')); let ep = eps.find((v) => (v.season ?? 0) > 0) ?? eps[0];
  if (h) { const i = eps.findIndex((v) => v.id === h.videoID); if (i >= 0) { if (!h.completed && progress(h) < 0.95) return { vid: h.videoID, ep: eps[i], hist: h, resume: h.position > 30 }; ep = eps[i + 1] ?? eps[i]; } else if (!eps.length) return { vid: h.videoID, hist: h, resume: h.position > 30 && progress(h) < 0.95 }; }
  return { vid: ep?.id ?? m.id, ep, resume: false };
}

// ---- streams
export interface StreamPrefs { mode: string; regex: string; fallback: boolean; timeout: number; allowedAddons: string[]; reuseLast: boolean; onlyDebrid: boolean }
export const streamPrefs = (): StreamPrefs => ({ mode: 'highest', regex: '', fallback: true, timeout: 3, allowedAddons: [], reuseLast: false, onlyDebrid: false, ...((state.current as any)?.stream ?? {}) });
export const setStreamPrefs = (x: Partial<StreamPrefs>) => { edit((p) => { p.stream = { ...(p.stream ?? {}), ...x }; }); streamMemo.clear(); };
const has = (t: string, r: RegExp) => r.test(t);
export function info(s: Stream) {
  const t = (s.name + ' ' + s.detail).toLowerCase(), res = has(t, /2160p|\b4k\b|\buhd\b/) ? 2160 : has(t, /1440p/) ? 1440 : has(t, /1080p|\bfhd\b/) ? 1080 : has(t, /720p/) ? 720 : has(t, /480p|\bsd\b/) ? 480 : 0;
  const codec = has(t, /av1/) ? 'AV1' : has(t, /hevc|x265|h\.?265/) ? 'HEVC' : has(t, /x264|h\.?264|\bavc\b/) ? 'H.264' : '', m = /(\d+(?:[.,]\d+)?)\s?(gb|gib|mb|mib)/.exec(t), n = m ? +m[1].replace(',', '.') : 0, gb = m ? (m[2][0] === 'm' ? n / 1024 : n) : 0;
  const audio = [has(t, /truehd/) ? 'TrueHD' : has(t, /dts.?x\b/) ? 'DTS:X' : has(t, /dts.?hd|dts.?ma/) ? 'DTS-HD' : has(t, /\bddp|dd\+|e-?ac-?3|dolby digital plus/) ? 'DD+' : '', has(t, /atmos/) ? 'Atmos' : ''].filter(Boolean).join(' ');
  return { res, codec, gb, audio, hdr: has(t, /hdr/), dv: has(t, /dolby.?vision|\bdovi\b|\bdv\b/) };
}
export const streamLabel = (s: Stream) => { const i = info(s); return [i.res >= 2160 ? '4K' : i.res ? i.res + 'p' : '', i.dv ? 'Dolby Vision' : i.hdr ? 'HDR' : '', i.codec, i.audio, i.gb ? i.gb.toFixed(1) + ' GB' : ''].filter(Boolean).join(' · '); };
/** Which files this TV can open comes from the TV itself; a phone's "MKV last" rule would hide the best sources here. */
let mkv: boolean | null = null, av1: boolean | null = null;
function playableHere(s: Stream): boolean {
  const v = document.createElement('video'), avplay = !!(window as any).webapis?.avplay; mkv ??= avplay || !!v.canPlayType('video/x-matroska') || /Web0S/i.test(navigator.userAgent); av1 ??= !!v.canPlayType('video/mp4; codecs="av01.0.08M.08"');
  const ext = /\.([a-z0-9]{2,4})$/i.exec((s.filename || s.url || '').split('?')[0])?.[1]?.toLowerCase() ?? '';
  return !(['avi', 'wmv', 'flv'].includes(ext) || (ext === 'mkv' && !mkv) || (info(s).codec === 'AV1' && !av1));
}
export const score = (s: Stream) => { const i = info(s); return (playableHere(s) ? 1_000_000 : 0) + i.res * 100 + (i.dv ? 30 : 0) + (i.hdr ? 20 : 0) + (i.codec === 'HEVC' ? 5 : 0) + (i.audio.includes('Atmos') ? 3 : 0) + Math.min(i.gb, 99) * 0.01; };
export function order(all: Stream[], prefs = streamPrefs(), pick?: A.SeriesPick | null): Stream[] {
  const direct = all.filter((s) => s.playable); let base: Stream[];
  if (prefs.mode === 'first') base = direct;
  else if (prefs.mode === 'regex') { let rx: RegExp | null = null; try { rx = new RegExp(prefs.regex, 'i'); } catch { /* invalid */ } const m = direct.filter((s) => rx?.test(s.name + ' ' + s.detail)); base = [...m, ...direct.filter((s) => !m.includes(s))]; }
  else base = direct.map((s) => ({ s, k: score(s) })).sort((a, b) => b.k - a.k).map((x) => x.s);
  return A.pickFirst(base, pick);
}
const streamMemo = new Map<string, { at: number; list: Stream[] }>();
/** Asks every stream add-on at once; ready when all answered, or after `wait` s with something, or after 25 s. */
export function collect(m: Meta, vid: string, wait: number): Promise<Stream[]> {
  const pf = streamPrefs(), list = state.addons.filter((a) => a.provides.includes('stream') && (!pf.allowedAddons.length || pf.allowedAddons.includes(a.id))); if (!list.length) return Promise.resolve([]);
  const deb = (l: Stream[]) => (pf.onlyDebrid ? l.filter((s) => A.isDebrid(s) || !s.playable) : l), key = list.map((a) => a.base).join() + JSON.stringify(state.current?.debridKeys ?? 0) + m.type + vid, hit = streamMemo.get(key); if (hit && Date.now() - hit.at < 600_000) return Promise.resolve(deb(hit.list));
  return new Promise((res) => {
    const got: (Stream[] | undefined)[] = list.map(() => undefined); let over = false; const t0 = Date.now();
    const finish = () => { if (over) return; const all = got.flatMap((x) => x ?? []), n = got.filter(Boolean).length, el = (Date.now() - t0) / 1000;
      if (n === list.length || (el >= wait && all.length) || el > 25) { over = true; clearInterval(tm); void expand(all).then((full) => { const c = A.cleanStreams(full, m.type, vid, +yearOf(m) || null, m.name); if (c.length) streamMemo.set(key, { at: Date.now(), list: c }); if (streamMemo.size > 30) streamMemo.delete(streamMemo.keys().next().value!); res(deb(c)); }); } };
    const tm = window.setInterval(finish, 150); list.forEach((a, i) => A.streams([a], m.type, vid).catch(() => []).then((r) => { got[i] = r; finish(); }));
  });
}

// ---- saved while watching
const limit = <T>(o: Record<string, T>, n: number) => { const k = Object.keys(o); for (const x of k.slice(0, Math.max(0, k.length - n))) delete o[x]; return o; };
export const rememberLink = (vid: string, url: string) => { if (/^https?:/i.test(url) && state.current?.lastLinks?.[vid] !== url) edit((p) => { p.lastLinks = limit({ ...(p.lastLinks ?? {}), [vid]: url }, 60); }); };
export const lastLink = (vid: string): string | undefined => state.current?.lastLinks?.[vid];
export const seriesPick = (m: Meta): A.SeriesPick | undefined => (m.type === 'series' ? state.current?.seriesPicks?.[imdbOf(m.id)] : undefined);
export function rememberPick(m: Meta, s: Stream | null, sub: string | null) {
  const id = imdbOf(m.id); if (m.type !== 'series' || !id.startsWith('tt')) return; const old = seriesPick(m); let p: any = s ? A.makePick(s, old) : old ? { ...old } : { addon: '', group: '', res: 0, hdr: false, dv: false, codec: '', debrid: false, sub: null, at: 0 };
  if (sub !== null) p.sub = sub; if (!p.addon && !p.sub) return; if (old && JSON.stringify({ ...old, at: 0 }) === JSON.stringify({ ...p, at: 0 })) return; p.at = Date.now();
  edit((x) => { const l: Record<string, any> = { ...(x.seriesPicks ?? {}) }; delete l[id]; l[id] = p; x.seriesPicks = limit(l, 100); });
}
type Pend = Hist & { secs?: number | null; day?: string; hour?: number };
/** Progress of the running film: history entry + one queued event per title and day (its watch time adds up). */
export function record(m: Meta, vid: string, position: number, duration: number, watched: number) {
  if (duration <= 0) return; const id = imdbOf(m.id), now = new Date(), day = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;
  const h: Hist = { videoID: vid, imdb: id, type: m.type === 'series' ? 'series' : 'movie', name: m.name, poster: m.poster ?? null, watchedAt: Date.now(), position, duration, completed: position / duration >= 0.9 };
  edit((p) => {
    p.history = [h, ...(p.history ?? []).filter((x) => x.videoID !== vid)].slice(0, HIST_CAP); let secs = Math.max(0, watched);
    const keep = ((p.pending ?? []) as Pend[]).filter((x) => { const mg = x.imdb === id && x.favorite == null && x.rating == null && (x.day == null || x.day === day) && (x.videoID === vid || !x.secs); if (mg) secs += x.secs ?? 0; return !mg; });
    p.pending = [...keep, { ...h, secs: secs > 0 ? Math.round(secs) : null, day, hour: now.getHours() } as Pend];
  });
}
let flushing = false;
/** Sends the queue to the recommendation service and the linked trackers (when a film is left, never every few seconds). */
export async function flushHistory(p: Profile | undefined = state.current) {
  const sent = [...((p?.pending ?? []) as Pend[])]; if (!p?.cinesenseToken || !p.appKey || !sent.length || flushing) return; flushing = true;
  try {
    const ok = await cine.postHistory(p.cinesenseToken, p.appKey, sent.slice(0, 500).map((e) => { const n = e.type === 'series' ? epNum(e.videoID) : null;
      return { imdb: e.imdb, type: e.type, watchedAt: Math.round(e.watchedAt), progress: progress(e), completed: e.completed, ...(e.favorite != null ? { favorite: e.favorite } : {}), ...(e.rating != null ? { rating: e.rating } : {}), ...(e.secs ? { secs: Math.round(e.secs), dev: 'tv' } : {}), ...(e.day ? { day: e.day } : {}), ...(e.hour != null ? { hour: e.hour } : {}), ...(n ? { season: n[0], episode: n[1] } : {}) }; }));
    if (!ok) return; if (p) void pushWatched(p, sent);
    if (state.current === p) edit((c) => { c.pending = (c.pending ?? []).filter((x) => !sent.some((s) => s.imdb === x.imdb && s.watchedAt === x.watchedAt)); });
  } finally { flushing = false; }
}
export const subPriority = (): string[] => { const p = state.current; if (!p) return []; const l = p.preferredSubs?.length ? p.preferredSubs : [p.primarySub, p.secondarySub ?? '']; return [...new Set(l.filter((x) => x && x.trim()))] as string[]; };
export { tmdb, find };

/** The kids age limit goes to the profile's recommendations as well (iOS: Cinesense.saveMaxAge); sent only when it changed. */
export async function sendMaxAge(p: Profile) {
  if (!p.cinesenseToken) return; const age = p.kid ? p.kidMaxAge ?? 12 : null, k = `cineSent-${p.cinesenseToken}-maxAge`, was = localStorage.getItem(k); if (was === String(age) || (was === null && age === null)) return;
  try { const r = await fetch(`${CINESENSE}/api/${p.cinesenseToken}/save`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ maxAge: age }) }); if (r.ok) localStorage.setItem(k, String(age)); } catch { /* next time */ }
}
