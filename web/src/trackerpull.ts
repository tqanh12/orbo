/**
 * Trakt / Simkl -> Orbo (same rules as iOS TrackerPull.swift, docs/APP_SPEC.md 8.3): what was watched or paused in OTHER apps linked to
 * the same Trakt/Simkl account shows up in this profile's history and "Continue watching". One "last activities" call per service at most
 * every 15 min; the playback list / new history are fetched only when that call says something changed.
 */
import { state, persist, Hist, HIST_CAP } from './store';
import * as cine from './cinesense';
import { links, trackingKeys } from './tracking';

interface Remote { videoID: string; imdb: string; type: string; name: string; at: number; progress: number; runtime: number; completed: boolean }
const EVERY = 15 * 60_000;
const pk = (s: string, pid: string, f: string) => `orbo.trkPull.${s}.${pid}.${f}`;
const ls = { get: (k: string) => localStorage.getItem(k), set: (k: string, v: string) => localStorage.setItem(k, v) };
const ms = (s: any) => (typeof s === 'string' ? Date.parse(s) || null : null);
const imdbOf = (o: any): string | null => (typeof o?.ids?.imdb === 'string' && o.ids.imdb.startsWith('tt') ? o.ids.imdb : null);
const iso14 = () => new Date(Date.now() - 14 * 86_400_000).toISOString().replace(/\.\d{3}Z$/, 'Z');

/** Token from this browser's link, else from the profile (trackerSecrets synced by the apps). */
function access(s: 'trakt' | 'simkl'): string | null {
  return links()[s]?.access ?? (state.current as any)?.trackerSecrets?.[s]?.token ?? null;
}

async function getJSON(url: string, headers: Record<string, string>, method = 'GET'): Promise<any | null> {
  try { const r = await fetch(url, { method, headers }); return r.ok ? await r.json() : null; } catch { return null; }
}

async function pullTrakt(pid: string, tok: string, cid: string): Promise<Remote[] | null> {
  const h = { 'Content-Type': 'application/json', 'trakt-api-version': '2', 'trakt-api-key': cid, Authorization: 'Bearer ' + tok };
  const a = await getJSON('https://api.trakt.tv/sync/last_activities', h); if (!a) return null;
  const paused = `${a.movies?.paused_at ?? ''}|${a.episodes?.paused_at ?? ''}`, watched = `${a.movies?.watched_at ?? ''}|${a.episodes?.watched_at ?? ''}`;
  const item = (x: any, at: number, progress: number, completed: boolean): Remote | null => {
    if (x.type === 'movie') { const id = imdbOf(x.movie); return id ? { videoID: id, imdb: id, type: 'movie', name: x.movie.title ?? '', at, progress, runtime: (x.movie.runtime ?? 0) * 60, completed } : null; }
    const id = imdbOf(x.show), e = x.episode; if (!id || e?.season == null || e?.number == null) return null;
    return { videoID: `${id}:${e.season}:${e.number}`, imdb: id, type: 'series', name: x.show.title ?? '', at, progress, runtime: (e.runtime ?? 0) * 60, completed };
  };
  const out: Remote[] = [];
  if (paused !== ls.get(pk('trakt', pid, 'paused'))) {
    const list = await getJSON('https://api.trakt.tv/sync/playback?extended=full', h); if (!Array.isArray(list)) return null;
    for (const x of list) { const at = ms(x.paused_at); const r = at ? item(x, at, Math.min(1, Math.max(0, (x.progress ?? 0) / 100)), false) : null; if (r) out.push(r); }
    ls.set(pk('trakt', pid, 'paused'), paused);
  }
  if (watched !== ls.get(pk('trakt', pid, 'watched'))) {
    const since = ls.get(pk('trakt', pid, 'since')) ?? iso14();
    const list = await getJSON(`https://api.trakt.tv/sync/history?start_at=${encodeURIComponent(since)}&limit=100`, h); if (!Array.isArray(list)) return out;
    let newest = since;
    for (const x of list) { const at = ms(x.watched_at); if (!at) continue; if ((ms(newest) ?? 0) < at) newest = x.watched_at; const r = item(x, at, 1, true); if (r) out.push(r); }
    ls.set(pk('trakt', pid, 'since'), newest); ls.set(pk('trakt', pid, 'watched'), watched);
  }
  return out;
}

async function pullSimkl(pid: string, tok: string, cid: string): Promise<Remote[] | null> {
  const qs = `client_id=${encodeURIComponent(cid)}&app-name=orbo&app-version=1.0`;
  const h = { Authorization: 'Bearer ' + tok, 'simkl-api-key': cid, 'Content-Type': 'application/json' };
  const call = (path: string, method = 'GET') => getJSON(`https://api.simkl.com${path}${path.includes('?') ? '&' : '?'}${qs}`, h, method);
  const a = await call('/sync/activities', 'POST'); if (!a?.all) return null;
  const prevAll = ls.get(pk('simkl', pid, 'all')); if (prevAll === a.all) return [];
  const buckets = ['movies', 'tv_shows', 'anime'].map((k) => a[k] ?? {});
  const playback = buckets.map((b) => b.playback ?? '').join('|'), lists = buckets.map((b) => b.all ?? '').join('|');
  const out: Remote[] = [];
  if (playback !== ls.get(pk('simkl', pid, 'playback'))) {
    const list = await call('/sync/playback'); if (!Array.isArray(list)) return null;
    for (const x of list) {
      const at = ms(x.paused_at); if (!at) continue; const progress = Math.min(1, Math.max(0, (x.progress ?? 0) / 100));
      if (x.type === 'movie') { const id = imdbOf(x.movie); if (id) out.push({ videoID: id, imdb: id, type: 'movie', name: x.movie.title ?? '', at, progress, runtime: 0, completed: false }); continue; }
      const s = x.show ?? x.anime, id = imdbOf(s), e = x.episode; if (!id || e?.season == null || e?.number == null) continue;
      out.push({ videoID: `${id}:${e.season}:${e.number}`, imdb: id, type: 'series', name: s.title ?? '', at, progress, runtime: 0, completed: false });
    }
    ls.set(pk('simkl', pid, 'playback'), playback);
  }
  if (lists !== ls.get(pk('simkl', pid, 'lists'))) {
    const from = prevAll ?? iso14(), since = ms(from) ?? 0;
    for (const kind of ['movies', 'shows', 'anime']) {
      const j = await call(`/sync/all-items/${kind}?date_from=${encodeURIComponent(from)}${kind === 'movies' ? '' : '&extended=full&episode_watched_at=yes'}`); if (!j) return out;
      for (const x of j[kind] ?? []) {
        if (kind === 'movies') { const id = imdbOf(x.movie), at = ms(x.last_watched_at); if (id && at && at > since && x.status === 'completed') out.push({ videoID: id, imdb: id, type: 'movie', name: x.movie.title ?? '', at, progress: 1, runtime: 0, completed: true }); continue; }
        const s = x.show ?? x.anime, id = imdbOf(s); if (!id) continue;
        for (const se of x.seasons ?? []) for (const e of se.episodes ?? []) { const at = ms(e.watched_at); if (at && at > since && se.number != null && e.number != null) out.push({ videoID: `${id}:${se.number}:${e.number}`, imdb: id, type: 'series', name: s.title ?? '', at, progress: 1, runtime: 0, completed: true }); }
      }
    }
    ls.set(pk('simkl', pid, 'lists'), lists);
  }
  ls.set(pk('simkl', pid, 'all'), a.all);
  return out;
}

/** "45 min", "1h 30min", "2h" -> seconds. */
export function runtimeSeconds(s?: string | null): number {
  const l = (s ?? '').toLowerCase(), n = (l.match(/\d+/g) ?? []).map(Number); if (!n.length) return 0;
  if (l.includes('h') && n.length >= 2) return (n[0] * 60 + n[1]) * 60;
  if (l.includes('h') && !l.includes('m')) return n[0] * 3600;
  return n[0] * 60;
}

let busy = false;
/** true when the profile's history changed (caller re-renders Home). */
export async function pullTrackers(force = false): Promise<boolean> {
  const p = state.current; if (busy || !p) return false;
  busy = true;
  try {
    const keys = await trackingKeys();
    const remote: Remote[] = [];
    for (const svc of ['trakt', 'simkl'] as const) {
      const tok = access(svc), cid = svc === 'trakt' ? keys?.traktClientId : keys?.simklClientId; if (!tok || !cid) continue;
      const atK = pk(svc, p.id, 'at'); if (!force && Date.now() - Number(ls.get(atK) ?? 0) < EVERY) continue; ls.set(atK, String(Date.now()));
      remote.push(...((await (svc === 'trakt' ? pullTrakt(p.id, tok, cid) : pullSimkl(p.id, tok, cid))) ?? []));
    }
    if (!remote.length || state.current?.id !== p.id) return false;
    const best = new Map<string, Remote>(); for (const r of remote) if ((best.get(r.videoID)?.at ?? 0) < r.at) best.set(r.videoID, r);
    const hist = p.history ?? [];
    const fresh = [...best.values()].filter((r) => { const h = hist.find((x) => x.videoID === r.videoID); return !h || h.watchedAt + 60_000 < r.at; }).sort((a, b) => b.at - a.at);
    if (!fresh.length) return false;
    const metas = new Map<string, any>();
    if (p.cinesenseToken && p.appKey) {
      const ids = [...new Map(fresh.map((r) => [r.imdb, { type: r.type, id: r.imdb }])).values()].slice(0, 50);
      for (const m of (await cine.metas(p.cinesenseToken, p.appKey, ids, p.language)) ?? []) metas.set(m.id, m);
    }
    const items: Hist[] = fresh.map((r) => {
      const m = metas.get(r.imdb); let dur = r.runtime || runtimeSeconds(m?.runtime); if (!dur) dur = r.type === 'movie' ? 6000 : 2700;
      const done = r.completed || r.progress >= 0.9;
      return { videoID: r.videoID, imdb: r.imdb, type: r.type, name: m?.name || r.name, poster: m?.poster ?? `https://images.metahub.space/poster/medium/${r.imdb}/img`, watchedAt: r.at, position: done ? dur : dur * r.progress, duration: dur, completed: done };
    });
    const h = [...hist];
    for (const it of items) { const j = h.findIndex((x) => x.videoID === it.videoID); if (j >= 0) h.splice(j, 1); const i = h.findIndex((x) => x.watchedAt < it.watchedAt); h.splice(i < 0 ? h.length : i, 0, it); }
    p.history = h.slice(0, HIST_CAP);
    persist(p);
    // Cinesense learns the finished ones (never pushed back to the trackers: they came from there)
    const done = items.filter((x) => x.completed);
    if (done.length && p.cinesenseToken && p.appKey) {
      void cine.postHistory(p.cinesenseToken, p.appKey, done.map((x) => { const ev: cine.HistEvent = { imdb: x.imdb, type: x.type, watchedAt: x.watchedAt, progress: 1, completed: true }; const s = x.videoID.split(':'); if (x.type === 'series' && s.length >= 3) { ev.season = +s[s.length - 2]; ev.episode = +s[s.length - 1]; } return ev; }));
    }
    return true;
  } finally { busy = false; }
}
