import { clearCache } from './util';
import { traktWatchlist } from './tracking';
import { pushWatched, pushRating, syncLogins } from './trackers';
import * as sb from './supabase';
import * as cine from './cinesense';
import { Addon, OPENSUBTITLES, CINEMETA_ADDON, loadAddon, setCineLang } from './addons';
import { CINESENSE, DESKTOP, cineHost } from './config';
import { deviceLang, setLang, t } from './i18n';

/** Profile JSON exactly as the iOS app stores it (we only touch known keys and keep the rest untouched). */
export interface Profile {
  id: string; name: string; language: string; primarySub: string; secondarySub?: string | null; preferredSubs: string[];
  cinesenseToken?: string | null; appKey?: string | null; cinesenseNote?: string | null; addons: Addon[];
  watchlist: Saved[]; favorites: Saved[]; history: Hist[]; histDel?: Record<string, number>; pending: Hist[]; ratings: Record<string, number>;
  /** creation time (ms); profiles are listed by it (APP_SPEC 3.8) */
  createdAt?: number;
  avatar: number; pin?: string | null; kid: boolean; kidMaxAge: number; onlyReleased: boolean; [k: string]: any;
}
export interface Saved { id: string; type: string; name: string; poster?: string | null }
export interface Hist { videoID: string; imdb: string; type: string; name: string; poster?: string | null; watchedAt: number; position: number; duration: number; completed: boolean; favorite?: boolean | null; rating?: number | null }

export const MAX_PROFILES = 5;
export const state = {
  profiles: [] as Profile[],
  currentID: sessionStorage.getItem('orbo.cur') ?? '',
  get current(): Profile | undefined { return this.profiles.find((p) => p.id === this.currentID); },
  get addons(): Addon[] { return [...(this.current?.addons ?? [OPENSUBTITLES]).filter((a) => a.disabled !== true), CINEMETA_ADDON]; },
};

/** Nothing to play: "add a stream addon" only for those who have none. */
export const noSource = () => t(state.addons.some((a) => a.provides.includes('stream')) ? 'noSource' : 'noStreams');

const uuid = () => (crypto.randomUUID ? crypto.randomUUID().toUpperCase() : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => { const r = (Math.random() * 16) | 0; return (c === 'x' ? r : (r & 3) | 8).toString(16); }).toUpperCase());

/** Same constant as iOS Profile.legacyCreated / Android LEGACY_CREATED (2026-12-13). */
const LEGACY_CREATED = 1_797_000_000_000;
/** Order of creation (APP_SPEC 3.8): createdAt, or for older profiles their oldest watch, or a fixed point before the field shipped. */
export function createdKey(p: Profile): number {
  if (p.createdAt && p.createdAt > 0) return p.createdAt;
  const t = (p.history ?? []).map((h) => h.watchedAt).filter((x) => x > 0);
  return t.length ? Math.min(...t) : LEGACY_CREATED;
}
let lastPull = 0, savesInFlight = 0;
/** Desktop app only: the profiles as last seen, so that the app opens and plays downloads without a network (iOS keeps them too).
 *  `offline` = the profiles on screen are this copy: nothing is uploaded from it, or it would overwrite newer data in the account.
 *  `unsent` = profiles whose last upload is not confirmed. Both mean for the next start: merge the copy's watch history into the account. */
const COPY = 'orbo.profiles'; let offline = false; const unsent = new Map<string, number>(); let uploads = 0;
const keep = () => { if (DESKTOP) try { localStorage.setItem(COPY, JSON.stringify({ email: sb.email(), offline: offline || unsent.size > 0, list: state.profiles })); } catch { /* full */ } };
export async function pullOrSaved(changed: () => void) {
  if (!DESKTOP) { try { await pull(); } catch { /* offline: pick again later */ } return; }
  let c: { email: string; offline?: boolean; list: Profile[] } | null = null; try { c = JSON.parse(localStorage.getItem(COPY) ?? 'null'); } catch { /* broken: ask the account */ }
  if (c?.email !== sb.email() || !Array.isArray(c?.list)) c = null;
  if (c?.offline) state.profiles = c.list;   // what was watched without a network: pull() merges it into the account
  try { await pull(); return; } catch { if (!c?.list.length) return; }
  state.profiles = c.list; offline = true;
  const again = async () => { if (!offline || !sb.signedIn()) return; try { await pull(); changed(); } catch { return; } clearInterval(tm); removeEventListener('online', again); }, tm = setInterval(again, 20_000); addEventListener('online', again);
}
export async function pull(got?: Profile[]) {
  const list: Profile[] = got ?? await sb.loadProfiles();
  for (const p of list) for (const a of p.addons ?? []) a.base = cineHost(a.base);
  lastPull = Date.now();
  const old = state.profiles;
  // watch history is merged, not replaced (APP_SPEC 9.12): what only this browser has goes back up to the account
  const push: Profile[] = [];
  for (const p of list) {
    const was = old.find((x) => x.id === p.id); if (!was) continue;
    const del = mergeDel(was.histDel ?? {}, p.histDel ?? {});
    const h = mergeHistory(was.history ?? [], p.history ?? [], del);
    if (JSON.stringify(h) !== JSON.stringify(p.history ?? []) || JSON.stringify(del) !== JSON.stringify(p.histDel ?? {})) { p.history = h; p.histDel = del; push.push(p); }
  }
  state.profiles = list.map((p, i) => [p, i] as const).sort((a, b) => createdKey(a[0]) - createdKey(b[0]) || a[1] - b[1]).map((x) => x[0]);
  // older profiles get their creation time written once, so every device and platform agrees on the order
  for (const p of state.profiles) if (!(p.createdAt && p.createdAt > 0)) { p.createdAt = createdKey(p); persist(p); }
  offline = false; unsent.clear(); for (const p of push) { unsent.set(p.id, ++uploads); persist(p); } keep();
  syncLogins();   // tracker logins made or removed on another device
  // the language belongs to the PROFILE and comes from the account (Cane 21/12): changed on another device → follow it here
  const cur = state.current, was = cur && old.find((x) => x.id === cur.id);
  if (cur && was && was.language !== cur.language) {
    await setLang(cur.language); setCineLang(cur.language);
    localStorage.setItem('orbo.dataLang:' + cur.id, cur.language);
    clearCache();
    const i = (cur.addons ?? []).findIndex((a) => a.base.startsWith(CINESENSE));   // catalog names follow ?lang=
    if (i >= 0) { try { cur.addons[i] = await loadAddon(cur.addons[i].base, true); persist(cur); } catch { /* keep old */ } }
  }
}
/** Watch history sync (APP_SPEC 9.12, same rule as iOS HistSync / Android HistSync). The profile is still uploaded whole, so a
 *  device with an older copy could wipe what another device just watched. Per videoID the newer watchedAt wins (same time: the
 *  finished one, else the account's), titles deleted after their last watch are dropped, newest first, at most HIST_CAP. */
export const HIST_CAP = 200;
export function mergeDel(a: Record<string, number>, b: Record<string, number>): Record<string, number> {
  const all: Record<string, number> = { ...a };
  for (const [k, v] of Object.entries(b)) all[k] = Math.max(v, all[k] ?? v);
  const e = Object.entries(all);
  if (e.length <= 100) return all;
  return Object.fromEntries(e.sort((x, y) => y[1] - x[1] || (x[0] < y[0] ? -1 : 1)).slice(0, 100));
}
export function mergeHistory(local: Hist[], remote: Hist[], deleted: Record<string, number>): Hist[] {
  const by = new Map<string, Hist>();
  for (const r of remote) if (!by.has(r.videoID)) by.set(r.videoID, r);
  for (const l of local) {
    const r = by.get(l.videoID);
    if (!r || l.watchedAt > r.watchedAt || (l.watchedAt === r.watchedAt && l.completed && !r.completed)) by.set(l.videoID, l);
  }
  return [...by.values()].filter((h) => !(deleted[h.videoID] >= h.watchedAt))
    .sort((x, y) => y.watchedAt - x.watchedAt || (x.videoID < y.videoID ? -1 : x.videoID > y.videoID ? 1 : 0)).slice(0, HIST_CAP);
}
/** Back on the page: fetch the account's profiles again so changes made on another device (add-on order, settings…) show
 *  without a reload. One Supabase read, at most every 30 s, skipped while edits here wait to upload. true = the open profile changed. */
export async function refreshOnForeground(): Promise<boolean> {
  if (!sb.signedIn() || saveTimers.size || savesInFlight || Date.now() - lastPull < 30_000) return false;
  const before = JSON.stringify(state.current ?? null);
  const list: Profile[] | null = await sb.loadProfiles().then((l) => l, () => null);
  if (!list || saveTimers.size || savesInFlight) return false;   // edited while the read was on the wire: keep the edit
  await pull(list);
  return JSON.stringify(state.current ?? null) !== before;
}
const saveTimers = new Map<string, number>();
const save = (p: Profile) => {
  const n = ++uploads; unsent.set(p.id, n); keep(); if (offline) return; savesInFlight++;
  sb.saveProfile(p).then(() => { if (unsent.get(p.id) === n) { unsent.delete(p.id); keep(); } }, () => {}).finally(() => { savesInFlight--; });   // a newer edit of the same profile keeps its own mark
};
/** Debounced upsert so rapid edits (toggles, ratings) become one request. */
export function persist(p: Profile) {
  clearTimeout(saveTimers.get(p.id));
  saveTimers.set(p.id, window.setTimeout(() => { saveTimers.delete(p.id); save((DESKTOP && state.profiles.find((x) => x.id === p.id)) || p); }, 800));
}
export function flush() { for (const [id, tm] of saveTimers) { clearTimeout(tm); const p = state.profiles.find((x) => x.id === id); if (p) save(p); } saveTimers.clear(); }

/** Synced settings (APP_SPEC 9.11): same keys as iOS UserDefaults / Android prefs, kept in the profile's `prefs`. */
export function pref<T>(k: string, def: T): T { const v = state.current?.prefs?.[k]; return v === undefined || v === null ? def : v as T; }
export function setPref(k: string, v: unknown) { edit((p) => { (p.prefs ??= {})[k] = v; }); }
addEventListener('pagehide', flush);
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') flush(); });

export function edit(fn: (p: Profile) => void) { const p = state.current; if (!p) return; fn(p); persist(p); }

export async function select(id: string) {
  state.currentID = id; sessionStorage.setItem('orbo.cur', id); localStorage.setItem('orbo.last', id);
  const p = state.current; if (!p) return;
  // the profile's language may have been changed on another device: drop data cached here in another language (Cane 18/12)
  const dk = 'orbo.dataLang:' + id, was = localStorage.getItem(dk);
  if (was && was !== p.language) clearCache();
  localStorage.setItem(dk, p.language);
  await setLang(p.language); setCineLang(p.language);
  // one time: switches that used to live only in this browser move into the profile (APP_SPEC 9.11)
  const lt = localStorage.getItem('orbo.showTitles'), ls = localStorage.getItem('orbo.showSubStreams');
  if (lt !== null && p.prefs?.showTitles === undefined) setPref('showTitles', lt === '1');
  if (ls !== null && p.prefs?.hideSubStreams === undefined) setPref('hideSubStreams', ls !== '1');
  if (p.cinesenseToken) { // only tell Cinesense when the flag differs from what it was last sent (saves a request per profile pick)
    const fk = 'orbo.flag:' + p.cinesenseToken, fv = String(p.onlyReleased === true);
    if (localStorage.getItem(fk) !== fv) { cine.saveFlags(p.cinesenseToken, p.onlyReleased === true); localStorage.setItem(fk, fv); }
  }
  if (!p.cinesenseToken && !p.cinesenseNote) void ensureLink(p);
}

export async function ensureLink(p: Profile): Promise<boolean> {
  if (p.cinesenseToken) return true;
  const r = await cine.createProfile(p.name, p.language);
  if (!r) { p.cinesenseNote = 'failed'; return false; }
  p.cinesenseToken = r.token; p.appKey = r.appKey; p.cinesenseNote = null;
  try {
    const a = await loadAddon(`${CINESENSE}/${r.token}`, true);
    p.addons = [a, ...p.addons.filter((x) => !x.base.startsWith(CINESENSE))];
  } catch { /* link exists; addon list refreshes next time */ }
  persist(p); return true;
}

export async function createProfile(name: string, language: string, opts: { avatar?: number; kid?: boolean; kidMaxAge?: number; pin?: string; subs?: string[]; copyAddons?: boolean } = {}) {
  if (state.profiles.length >= MAX_PROFILES) return;
  // no subtitle language by default (APP_SPEC 3.8): the player lists every language
  const p: Profile = {
    id: uuid(), name, language, primarySub: '', secondarySub: null,
    preferredSubs: [], addons: [OPENSUBTITLES], watchlist: [], favorites: [], history: [], pending: [],
    ratings: {}, avatar: opts.avatar ?? 12 + Math.floor(Math.random() * 16), pin: opts.pin?.length === 4 ? opts.pin : null,
    kid: !!opts.kid, kidMaxAge: opts.kidMaxAge ?? 12, onlyReleased: false, hue: 0.55 + Math.random() * 0.25, homeRowsV: 3, createdAt: Date.now(),
  };
  if (opts.subs?.length) { p.preferredSubs = opts.subs; p.primarySub = opts.subs[0]; p.secondarySub = opts.subs[1] ?? null; p.onlyPreferredSubs = true; }
  // "Copy add-ons from <first profile>": same list, order and on/off state; Cinesense is personal, ensureLink adds the new profile's own
  if (opts.copyAddons && state.profiles[0]) { const c = (state.profiles[0].addons ?? []).filter((a) => !a.base.startsWith(CINESENSE)); if (c.length) p.addons = JSON.parse(JSON.stringify(c)); }
  await ensureLink(p);
  if (p.kid && p.cinesenseToken) fetch(`${CINESENSE}/api/${p.cinesenseToken}/save`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ maxAge: p.kidMaxAge }) }).catch(() => {});
  state.profiles.push(p);
  await sb.saveProfile(p);
  return p;
}
export async function deleteProfile(id: string) {
  const p = state.profiles.find((x) => x.id === id); if (!p) return;
  if (p.cinesenseToken) void cine.deleteProfile(p.cinesenseToken);
  state.profiles = state.profiles.filter((x) => x.id !== id);
  await sb.removeProfile(id);
  if (state.currentID === id) { state.currentID = ''; sessionStorage.removeItem('orbo.cur'); }
}

export async function changeLanguage(code: string, onReady?: () => void) {
  const p = state.current; if (!p) return;
  p.language = code; await setLang(code); setCineLang(code);
  localStorage.setItem('orbo.dataLang:' + p.id, code);
  clearCache(); // every caller (settings, profile editor): nothing fetched in the old language may stay (rows, metas, logos)
  onReady?.(); // redraw with the new texts right away; the network refresh below must not delay it
  if (p.cinesenseToken) await cine.saveLang(p.cinesenseToken, code);
  // the Cinesense manifest follows ?lang=: refresh its catalog names
  const i = p.addons.findIndex((a) => a.base.startsWith(CINESENSE));
  if (i >= 0) { try { p.addons[i] = await loadAddon(p.addons[i].base, true); } catch { /* keep old */ } }
  persist(p);
}

// ---- library helpers ----
export const inList = (list: Saved[] | undefined, id: string) => !!list?.some((s) => s.id === id);
export function toggleList(kind: 'watchlist' | 'favorites', m: { id: string; type: string; name: string; poster?: string }) {
  if (kind === 'watchlist') traktWatchlist(m.id.split(':')[0], m.type, !inList(state.current?.watchlist, m.id));
  edit((p) => {
    const l = (p[kind] ??= []);
    const i = l.findIndex((s) => s.id === m.id);
    if (i >= 0) l.splice(i, 1); else l.unshift({ id: m.id, type: m.type, name: m.name, poster: m.poster ?? null });
  });
}

/** Records that a stream was opened / title marked watched and tells Cinesense when it matters (batched, one request). */
export function recordWatch(m: { id: string; type: string; name: string; poster?: string }, videoID: string, completed: boolean) {
  const p = state.current; if (!p) return;
  const h: Hist = { videoID, imdb: m.id.split(':')[0], type: m.type, name: m.name, poster: m.poster ?? null, watchedAt: Date.now(), position: 0, duration: 0, completed };
  p.history = [h, ...(p.history ?? []).filter((x) => x.videoID !== videoID)].slice(0, HIST_CAP);
  if (completed) {
    const ev: cine.HistEvent = { imdb: h.imdb, type: h.type, watchedAt: h.watchedAt, progress: 1, completed: true };
    const parts = videoID.split(':'); if (h.type === 'series' && parts.length >= 3) { ev.season = +parts[parts.length - 2]; ev.episode = +parts[parts.length - 1]; }
    if (p.cinesenseToken && p.appKey) void cine.postHistory(p.cinesenseToken, p.appKey, [ev]);
    void pushWatched(p, [h]);
  }
  persist(p);
}
/** Forget the resume position of an episode (long-press menu). It does NOT count as watched: the history entry is removed and a delete mark keeps other devices from restoring it. */
export function clearProgress(videoID: string) {
  edit((p) => { p.history = (p.history ?? []).filter((x) => x.videoID !== videoID); p.histDel = mergeDel(p.histDel ?? {}, { [videoID]: Date.now() }); });
}
/** Forget the resume position of every unfinished entry of a title (Continue watching menu, long-press on Resume). Not counted as watched. */
export function clearProgressFor(imdb: string) {
  edit((p) => { const gone = (p.history ?? []).filter((x) => x.imdb === imdb && !x.completed).map((x) => x.videoID); if (!gone.length) return; p.history = (p.history ?? []).filter((x) => !gone.includes(x.videoID)); const del: Record<string, number> = {}; for (const id of gone) del[id] = Date.now(); p.histDel = mergeDel(p.histDel ?? {}, del); });
}
/** A vote counts as "watched" (one tap: rating + watched go to Cinesense in one event). */
export function rate(m: { id: string; type: string; name?: string; poster?: string }, r: number) {
  edit((p) => {
    const watched = r > 0; // a vote means watched (movies and series; for a series a series-level event, no episode numbers)
    if (watched) {
      const h: Hist = { videoID: m.id, imdb: m.id.split(':')[0], type: m.type, name: m.name ?? '', poster: m.poster ?? null, watchedAt: Date.now(), position: 0, duration: 0, completed: true };
      p.history = [h, ...(p.history ?? []).filter((x) => x.videoID !== m.id)].slice(0, HIST_CAP);
    }
    p.ratings ??= {}; if (r === 0) delete p.ratings[m.id]; else p.ratings[m.id] = r;
    if (p.cinesenseToken && p.appKey) {
      const ev: cine.HistEvent = { imdb: m.id.split(':')[0], type: m.type, watchedAt: Date.now(), progress: watched ? 1 : 0, completed: watched, rating: r };
      if (r === 3) ev.favorite = true; else if (r === 0) ev.favorite = false;
      void cine.postHistory(p.cinesenseToken, p.appKey, [ev]);
    }
    if (watched) void pushWatched(p, [p.history![0]]); void pushRating(m, r);
  });
}

export async function boot(): Promise<void> { await setLang(deviceLang()); }

export const isWatched = (id: string) => !!state.current?.history?.some((h) => h.videoID === id && h.completed);
/** Hidden titles are left out everywhere (APP_SPEC 6.6): ids plus their IMDb part ("tt1:1:2" -> "tt1"). */
export const hiddenIds = (): Set<string> => new Set<string>((state.current?.hidden ?? []).flatMap((h: Saved) => [h.id, h.id.split(':')[0]]));
export const isHidden = (hid: Set<string>, id: string) => hid.has(id) || hid.has(id.split(':')[0]);
export function hideTitle(m: { id: string; type: string; name: string; poster?: string | null }) {
  edit((p) => { p.hidden = [{ id: m.id, type: m.type, name: m.name, poster: m.poster ?? null }, ...(p.hidden ?? []).filter((x: Saved) => x.id !== m.id)]; });
}
