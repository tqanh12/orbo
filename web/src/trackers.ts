// Trakt, Simkl, MDBList and WeTrakr on the website and the TV apps (ports of Sync.kt, TrackerPull.kt, Trackers.kt; APP_SPEC 8.3):
// logins travel with the account, what was watched in other apps comes in, ratings go out. WeTrakr can only be linked in the TV apps and the Windows / Mac app: its server refuses requests from web pages.
import { state, edit, persist, HIST_CAP, type Hist, type Profile } from './store';
import { links, trackingKeys, importOnce as webImport, startSimkl, type Pin } from './tracking';
import { metas } from './metas';
import * as cine from './cinesense';
import { PLATFORM } from './config';

/** The TV apps send finished titles to Cinesense themselves (`pending`); the website has no player and sends them at once. */
const QUEUED = PLATFORM === 'tizen' || PLATFORM === 'webos';
export type Svc = 'trakt' | 'simkl' | 'mdblist' | 'wetrakr';
export const TRACKERS: [Svc, string][] = [['trakt', 'Trakt'], ['simkl', 'Simkl'], ['mdblist', 'MDBList'], ['wetrakr', 'WeTrakr']];
interface Login { access: string; refresh?: string; user?: string; reauth?: boolean }
type Logins = Partial<Record<Svc, Login>>;
const read = (k: string): any => { try { return JSON.parse(localStorage.getItem(k) ?? '{}') || {}; } catch { return {}; } }, write = (k: string, v: unknown) => localStorage.setItem(k, JSON.stringify(v));
const KEY = (id: string) => 'orbo.trk.' + id, SEEN = (id: string) => 'orbo.trksync.' + id, DONE = (id: string) => 'orbo.trkdone.' + id;   // KEY = the website's own store, so its code keeps working
export const login = (s: Svc): Login | undefined => (links() as Logins)[s];
export const trackerLinked = (s: Svc) => !!login(s)?.access;

function mirror(p: Profile, s: Svc, l?: Login) {
  const all = { ...(p.trackerSecrets ?? {}) }, seen = read(SEEN(p.id)); if (l) { all[s] = { token: l.access, refresh: l.refresh ?? '', user: l.user ?? '' }; seen[s] = l.access; } else { delete all[s]; delete seen[s]; }
  write(SEEN(p.id), seen); p.trackerSecrets = all; const own = read(KEY(p.id)); p.linkedServices = TRACKERS.map((x) => x[0]).filter((x) => own[x]?.access); persist(p);
}
export function setLogin(p: Profile, s: Svc, l: Login | null) {
  const own = read(KEY(p.id));
  if (s === 'mdblist') { if (l) (p.prefs ??= {}).mdblistKey = l.access; else if (p.prefs?.mdblistKey === own[s]?.access) delete p.prefs?.mdblistKey; }   // the login is also the key of the extra ratings
  if (l) own[s] = l; else delete own[s]; write(KEY(p.id), own); mirror(p, s, l ?? undefined); }
/** After the profiles came from the account: logins made or removed on another device count here too. */
export function syncLogins() {
  for (const p of state.profiles) {
    const own: Logins = read(KEY(p.id)), seen = read(SEEN(p.id)), acct = p.trackerSecrets ?? {};
    for (const [s] of TRACKERS) {
      const a = acct[s]?.token as string | undefined, mine = own[s]?.access;
      if (a) { if (a !== mine) own[s] = { access: a, refresh: acct[s].refresh || undefined, user: acct[s].user || undefined }; seen[s] = a; }
      else if (mine) { if (seen[s] === mine) { delete own[s]; delete seen[s]; } else { write(KEY(p.id), own); mirror(p, s, own[s]); seen[s] = mine; } }
    }
    write(KEY(p.id), own); write(SEEN(p.id), seen);
  }
}

// ---- requests
const WTR = 'https://api.wetrakr.com', WID = String(import.meta.env.VITE_WETRAKR_CLIENT_ID ?? '').trim(), enc = encodeURIComponent, REDIRECT = 'https://orbo-tv.pages.dev/trakt/callback', iso = (ms: number) => new Date(ms).toISOString().replace(/\.\d+Z/, 'Z');
type Res = { code: number; j: any; next: string | null };
/** Windows / Mac app: the app itself asks WeTrakr (files.rs). Also from the film page, which sits in a frame. */
const appInvoke = (): ((c: string, a: object) => Promise<ArrayBuffer>) | undefined => { try { return ((window as any).__TAURI__ ?? (parent as any).__TAURI__)?.core.invoke; } catch { return undefined; } };
async function send(url: string, headers: Record<string, string>, body?: unknown, method = body === undefined ? 'GET' : 'POST'): Promise<Res> {
  const ask = url.startsWith(WTR) ? appInvoke() : undefined;
  if (ask) try { const b = new Uint8Array(await ask('fetch_server', { method, url, headers: { 'Content-Type': 'application/json', ...headers }, body: body === undefined ? '' : JSON.stringify(body), secs: 25 })), i = b.indexOf(10), [code, next] = new TextDecoder().decode(b.subarray(0, i)).split(' '); let j: any = {}; try { j = JSON.parse(new TextDecoder().decode(b.subarray(i + 1))); } catch { /* no JSON */ } return { code: +code, j, next: next || null }; } catch { return { code: 0, j: {}, next: null }; }
  const c = new AbortController(), tm = setTimeout(() => c.abort(), 25_000); try { const r = await fetch(url, { method, signal: c.signal, headers: { 'Content-Type': 'application/json', ...headers }, body: body === undefined ? undefined : JSON.stringify(body) }); return { code: r.status, j: await r.json().catch(() => ({})), next: r.headers.get('X-Pagination-Next') }; } catch { return { code: 0, j: {}, next: null }; } finally { clearTimeout(tm); } }
const wtr = (tok?: string): Record<string, string> => ({ 'wetrakr-api-version': '1', 'wetrakr-api-key': WID, ...(tok ? { Authorization: 'Bearer ' + tok } : {}) });
const simklQS = (cid: string) => `client_id=${enc(cid)}&app-name=orbo&app-version=1.0`;
async function ids() { const k = await trackingKeys(); return { trakt: k?.traktClientId ?? '', simkl: k?.simklClientId ?? '' }; }
async function refresh(p: Profile, s: Svc): Promise<string | null> {
  const l: Login | undefined = read(KEY(p.id))[s]; if (!l?.refresh || (s !== 'trakt' && s !== 'wetrakr')) return null; const cid = (await ids()).trakt;
  const r = s === 'trakt' ? await send('https://api.trakt.tv/oauth/token', { 'trakt-api-version': '2', 'trakt-api-key': cid }, { refresh_token: l.refresh, client_id: cid, redirect_uri: REDIRECT, grant_type: 'refresh_token' }) : await send(WTR + '/oauth/token/refresh', wtr(), { refresh_token: l.refresh });
  if (r.code !== 200 || !r.j.access_token) return null; setLogin(p, s, { ...l, access: r.j.access_token, refresh: r.j.refresh_token || l.refresh, reauth: false }); return r.j.access_token;
}
/** One signed request; an expired login is renewed once, else marked "sign in again". */
async function api(p: Profile, s: Svc, path: string, body?: unknown, method?: string): Promise<Res | null> {
  for (let n = 0; n < 2; n++) {
    const l: Login | undefined = read(KEY(p.id))[s]; if (!l?.access || l.reauth) return null; const k = await ids(); let url: string, h: Record<string, string> = {};
    if (s === 'trakt') { if (!k.trakt) return null; url = 'https://api.trakt.tv' + path; h = { 'trakt-api-version': '2', 'trakt-api-key': k.trakt, Authorization: 'Bearer ' + l.access }; }
    else if (s === 'simkl') { if (!k.simkl) return null; url = `https://api.simkl.com${path}${path.includes('?') ? '&' : '?'}${simklQS(k.simkl)}`; h = { 'simkl-api-key': k.simkl, Authorization: 'Bearer ' + l.access }; }
    else if (s === 'wetrakr') { url = WTR + path; h = wtr(l.access); } else url = `https://api.mdblist.com${path}?apikey=${enc(l.access)}`;
    const r = await send(url, h, body, method); if (r.code !== 401 && r.code !== 403) return r; if (n === 0 && (await refresh(p, s))) continue;
    if (s === 'simkl' && (await send(`https://api.simkl.com/users/settings?${simklQS(k.simkl)}`, h, undefined, 'POST')).code === 200) return r;   // one odd answer, the login is fine
    const own = read(KEY(p.id)); if (own[s]) { own[s].reauth = true; write(KEY(p.id), own); } return null;
  }
  return null;
}

// ---- WeTrakr: device code
export interface DevicePin extends Pin { poll: () => Promise<Login | null>; every: number }
export async function startDevice(s: 'simkl' | 'wetrakr'): Promise<DevicePin> {
  if (s === 'simkl') { const p = await startSimkl(), cid = (await ids()).simkl; return { ...p, every: 5, poll: async () => { const a = (await send(`https://api.simkl.com/oauth/pin/${p.code}?${simklQS(cid)}`, {})).j?.access_token; if (!a) return null; const u = await send(`https://api.simkl.com/users/settings?${simklQS(cid)}`, { Authorization: 'Bearer ' + a, 'simkl-api-key': cid }, undefined, 'POST'); return { access: a, user: u.j?.user?.name }; } }; }
  if (!WID) throw new Error('WeTrakr: app key missing'); const r = await send(WTR + '/oauth/device/code', wtr(), { client_id: WID }), code = r.j.device_code; if (r.code !== 200 || !code) throw new Error('WeTrakr: ' + (r.j.message || r.j.error || 'HTTP ' + r.code));
  return { code: r.j.user_code ?? '', url: r.j.verification_url || r.j.verification_uri || 'https://wetrakr.com/activate', every: r.j.interval || 5, poll: async () => {
    const x = await send(WTR + '/oauth/device/token', wtr(), { code, client_id: WID }); if (x.code === 0 || x.code === 400 || x.code === 429) return null; if (x.code !== 200 || !x.j.access_token) throw new Error('WeTrakr: ' + (x.code === 410 ? 'code expired' : x.code === 418 ? 'access denied' : 'HTTP ' + x.code));
    const u = (await send(WTR + '/account/settings', wtr(x.j.access_token))).j, n = u?.user ?? u; return { access: x.j.access_token, refresh: x.j.refresh_token, user: n?.username || n?.slug || n?.name };
  } };
}
/** One-time import of the watched history into the recommendations. */
export async function importTracker(p: Profile, s: Svc): Promise<number> {
  if (s !== 'wetrakr') return webImport(s); if (!p.cinesenseToken || !p.appKey) return 0; const ev: cine.HistEvent[] = [];
  for (const kind of ['movies', 'episodes']) for (let after = '', page = 0; page < 40; page++) {
    const r = await api(p, s, `/sync/tracking/watched/history/${kind}?compact=true&limit=5000${after ? '&after=' + enc(after) : ''}`); if (!r || r.code !== 200) throw new Error('WeTrakr: HTTP ' + (r?.code ?? 0)); const rows: any[] = Array.isArray(r.j) ? r.j : [];
    for (const x of rows) { const at = Date.parse(x.watched_at || x.tracked_at || '') || Date.now(); if (kind === 'movies') { const id = x.ids?.imdb || x.movie?.ids?.imdb; if (id) ev.push({ imdb: id, type: 'movie', watchedAt: at, progress: 1, completed: true }); } else { const id = x.show_ids?.imdb || x.episode?.show?.ids?.imdb, sn = x.season_number ?? x.episode?.season_number, n = x.number ?? x.episode?.number; if (id && sn != null && n != null) ev.push({ imdb: id, type: 'series', watchedAt: at, progress: 1, completed: true, season: sn, episode: n }); } }
    after = r.next ?? ''; if (!after || !rows.length) break;
  }
  for (let i = 0; i < ev.length; i += 500) await cine.postHistory(p.cinesenseToken, p.appKey, ev.slice(i, i + 500)); return ev.length;
}

// ---- out: watched titles and ratings
const doneIds = (id: string): string[] => { const l = read(DONE(id)); return Array.isArray(l) ? l : []; }, markDone = (id: string, l: string[]) => write(DONE(id), [...new Set([...doneIds(id), ...l])].slice(-1500));
export async function pushWatched(p: Profile, items: Hist[]) {
  const done = new Set(doneIds(p.id)), l = items.filter((h) => h.completed && h.imdb && (h.type === 'movie' || h.videoID.split(':').length > 2) && !done.has(h.videoID)); if (!l.length) return; markDone(p.id, l.map((h) => h.videoID));
  const body = (w: boolean) => { const at = (h: Hist) => (w ? { status: 'watched', tracked_at: iso(h.watchedAt) } : { watched_at: iso(h.watchedAt) }), movies: any[] = [], shows = new Map<string, Map<number, any[]>>();
    for (const h of l) { if (h.type === 'movie') { movies.push({ ids: { imdb: h.imdb }, ...at(h) }); continue; } const v = h.videoID.split(':'); if (v.length < 3) continue; const s = +v[v.length - 2], n = +v[v.length - 1]; if (!shows.has(h.imdb)) shows.set(h.imdb, new Map()); const m = shows.get(h.imdb)!; if (!m.has(s)) m.set(s, []); m.get(s)!.push({ number: n, ...at(h) }); }
    return { movies, shows: [...shows].map(([imdb, m]) => ({ ids: { imdb }, seasons: [...m].map(([number, episodes]) => ({ number, episodes })) })) }; };
  for (const [s] of TRACKERS) await api(p, s, s === 'wetrakr' ? '/sync/tracking' : '/sync/history', body(s === 'wetrakr'));
}
/** 1 / 2 / 3 = 1 / 8 / 10 out of ten, 0 removes the rating. */
export async function pushRating(m: { id: string; type: string }, r: number) {
  const p = state.current, imdb = m.id.split(':')[0]; if (!p || !imdb.startsWith('tt')) return; const o = [{ ids: { imdb }, ...(r ? { rating: [0, 1, 8, 10][r] } : {}) }], b = m.type === 'movie' ? { movies: o, shows: [] } : { movies: [], shows: o };
  for (const [s] of TRACKERS) await api(p, s, r ? '/sync/ratings' : '/sync/ratings/remove', b);
}

// ---- in: what was watched or paused in other apps (one "anything new?" call per service, at most every 15 min)
interface Remote { vid: string; imdb: string; type: string; name: string; at: number; progress: number; secs: number; done: boolean }
const when = (s: any) => Date.parse(s ?? '') || 0, imdbIn = (o: any): string | null => (String(o?.ids?.imdb ?? '').startsWith('tt') ? o.ids.imdb : null);
function item(x: any, at: number, progress: number, done: boolean): Remote | null {
  if (!at) return null; if (x.type === 'movie') { const id = imdbIn(x.movie); return id ? { vid: id, imdb: id, type: 'movie', name: x.movie.title ?? '', at, progress, secs: (x.movie.runtime ?? 0) * 60, done } : null; }
  const sh = x.show ?? x.anime, e = x.episode, id = imdbIn(sh); return id && e?.season != null && e?.number != null ? { vid: `${id}:${e.season}:${e.number}`, imdb: id, type: 'series', name: sh.title ?? '', at, progress, secs: (e.runtime ?? 0) * 60, done } : null;
}
async function pullTrakt(p: Profile, st: any, out: Remote[]) {
  const get = async (path: string) => { const r = await api(p, 'trakt', path); return r?.code === 200 ? r.j : null; }, a = await get('/sync/last_activities'); if (!a) return; const paused = `${a.movies?.paused_at}|${a.episodes?.paused_at}`, watched = `${a.movies?.watched_at}|${a.episodes?.watched_at}`;
  if (paused !== st.paused) { const l = await get('/sync/playback?extended=full'); if (!Array.isArray(l)) return; for (const x of l) { const r = item(x, when(x.paused_at), Math.max(0, Math.min(1, (x.progress ?? 0) / 100)), false); if (r) out.push(r); } st.paused = paused; }
  if (watched !== st.watched) { let since: string = st.since ?? iso(Date.now() - 14 * 86_400_000); const l = await get(`/sync/history?start_at=${enc(since)}&limit=100`); if (!Array.isArray(l)) return; for (const x of l) { const at = when(x.watched_at); if (at > when(since)) since = x.watched_at; const r = item(x, at, 1, true); if (r) out.push(r); } st.since = since; st.watched = watched; }
}
async function pullSimkl(p: Profile, st: any, out: Remote[]) {
  const get = async (path: string, method = 'GET') => { const r = await api(p, 'simkl', path, undefined, method); return r?.code === 200 ? r.j : null; }, a = await get('/sync/activities', 'POST'); if (!a?.all || a.all === st.all) return; const b = [a.movies, a.tv_shows, a.anime], playback = b.map((x) => x?.playback).join('|'), lists = b.map((x) => x?.all).join('|');
  if (playback !== st.playback) { const l = await get('/sync/playback'); if (!Array.isArray(l)) return; for (const x of l) { const r = item(x, when(x.paused_at), Math.max(0, Math.min(1, (x.progress ?? 0) / 100)), false); if (r) out.push(r); } st.playback = playback; }
  if (lists !== st.lists) {
    const from: string = st.all ?? iso(Date.now() - 14 * 86_400_000), since = when(from);
    for (const kind of ['movies', 'shows', 'anime']) {
      const l = await get(`/sync/all-items/${kind}?date_from=${enc(from)}${kind === 'movies' ? '' : '&extended=full&episode_watched_at=yes'}`); if (!l) return;
      for (const x of l[kind] ?? []) { if (kind === 'movies') { const at = when(x.last_watched_at), r = x.status === 'completed' && at > since ? item({ type: 'movie', movie: x.movie }, at, 1, true) : null; if (r) out.push(r); continue; } for (const s of x.seasons ?? []) for (const e of s.episodes ?? []) { const at = when(e.watched_at), r = at > since ? item({ show: x.show ?? x.anime, episode: { season: s.number, number: e.number } }, at, 1, true) : null; if (r) out.push(r); } }
    } st.lists = lists;
  } st.all = a.all;
}
/** "45 min", "1h 30min", "2h" -> seconds. */
export function runtimeSecs(s?: string | null): number { const l = (s ?? '').toLowerCase(), n = (l.match(/\d+/g) ?? []).map(Number); return !n.length ? 0 : l.includes('h') && n.length > 1 ? (n[0] * 60 + n[1]) * 60 : l.includes('h') && !l.includes('m') ? n[0] * 3600 : n[0] * 60; }
let pulling = false;
/** true = the history changed (Continue watching has to be drawn again). */
export async function pullTrackers(force = false): Promise<boolean> {
  const p = state.current; if (!p || pulling) return false; pulling = true;
  try {
    const out: Remote[] = [], SK = 'orbo.trkpull.' + p.id, st = read(SK);
    for (const [s, f] of [['trakt', pullTrakt], ['simkl', pullSimkl]] as const) { const l: Login | undefined = read(KEY(p.id))[s]; st[s] ??= {}; if (!l?.access || l.reauth || (!force && Date.now() - (st[s].at ?? 0) < 900_000)) continue; st[s].at = Date.now(); await f(p, st[s], out).catch(() => {}); } write(SK, st);
    const best = new Map<string, Remote>(); for (const r of out) if ((best.get(r.vid)?.at ?? 0) < r.at) best.set(r.vid, r); const cur = state.current; if (!cur || cur.id !== p.id) return false;
    const fresh = [...best.values()].filter((r) => { const h = (cur.history ?? []).find((x) => x.videoID === r.vid); return (!h || h.watchedAt + 60_000 < r.at) && !((cur.histDel ?? {})[r.vid] >= r.at); }).sort((a, b) => b.at - a.at); if (!fresh.length) return false;
    const info = await metas(cur, [...new Map(fresh.map((r) => [r.imdb, r.type]))].slice(0, 50)), items = fresh.map((r): Hist => { const m = info.get(r.imdb), done = r.done || r.progress >= 0.9, dur = r.secs || runtimeSecs(m?.runtime) || (r.type === 'movie' ? 6000 : 2700); return { videoID: r.vid, imdb: r.imdb, type: r.type, name: m?.name || r.name, poster: m?.poster ?? `https://images.metahub.space/poster/medium/${r.imdb}/img`, watchedAt: r.at, position: done ? dur : dur * r.progress, duration: dur, completed: done }; });
    markDone(p.id, items.filter((h) => h.completed).map((h) => h.videoID));   // never sent back as a new play
    edit((x) => { const n = new Set(items.map((h) => h.videoID)); x.history = [...items, ...(x.history ?? []).filter((h) => !n.has(h.videoID))].sort((a, b) => b.watchedAt - a.watchedAt).slice(0, HIST_CAP); if (QUEUED) x.pending = [...(x.pending ?? []), ...items]; });
    const done = items.filter((h) => h.completed); if (!QUEUED && done.length && p.cinesenseToken && p.appKey) void cine.postHistory(p.cinesenseToken, p.appKey, done.map((h) => { const v = h.videoID.split(':'), e: cine.HistEvent = { imdb: h.imdb, type: h.type, watchedAt: h.watchedAt, progress: 1, completed: true }; if (v.length > 2) { e.season = +v[v.length - 2]; e.episode = +v[v.length - 1]; } return e; }));
    return true;
  } finally { pulling = false; }
}
