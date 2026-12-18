import { clearCache } from './util';
import { scrobble } from './tracking';
import * as sb from './supabase';
import * as cine from './cinesense';
import { Addon, OPENSUBTITLES, CINEMETA_ADDON, loadAddon, setCineLang } from './addons';
import { CINESENSE } from './config';
import { deviceLang, setLang } from './i18n';

/** Profile JSON exactly as the iOS app stores it (we only touch known keys and keep the rest untouched). */
export interface Profile {
  id: string; name: string; language: string; primarySub: string; secondarySub?: string | null; preferredSubs: string[];
  cinesenseToken?: string | null; appKey?: string | null; cinesenseNote?: string | null; addons: Addon[];
  watchlist: Saved[]; favorites: Saved[]; history: Hist[]; pending: Hist[]; ratings: Record<string, number>;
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

const uuid = () => (crypto.randomUUID ? crypto.randomUUID().toUpperCase() : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => { const r = (Math.random() * 16) | 0; return (c === 'x' ? r : (r & 3) | 8).toString(16); }).toUpperCase());

/** Same constant as iOS Profile.legacyCreated / Android LEGACY_CREATED (2026-12-13). */
const LEGACY_CREATED = 1_797_000_000_000;
/** Order of creation (APP_SPEC 3.8): createdAt, or for older profiles their oldest watch, or a fixed point before the field shipped. */
export function createdKey(p: Profile): number {
  if (p.createdAt && p.createdAt > 0) return p.createdAt;
  const t = (p.history ?? []).map((h) => h.watchedAt).filter((x) => x > 0);
  return t.length ? Math.min(...t) : LEGACY_CREATED;
}
export async function pull() {
  const list: Profile[] = await sb.loadProfiles();
  state.profiles = list.map((p, i) => [p, i] as const).sort((a, b) => createdKey(a[0]) - createdKey(b[0]) || a[1] - b[1]).map((x) => x[0]);
  // older profiles get their creation time written once, so every device and platform agrees on the order
  for (const p of state.profiles) if (!(p.createdAt && p.createdAt > 0)) { p.createdAt = createdKey(p); persist(p); }
}
const saveTimers = new Map<string, number>();
/** Debounced upsert so rapid edits (toggles, ratings) become one request. */
export function persist(p: Profile) {
  clearTimeout(saveTimers.get(p.id));
  saveTimers.set(p.id, window.setTimeout(() => { sb.saveProfile(p).catch(() => {}); }, 800));
}
export function flush() { for (const [id, tm] of saveTimers) { clearTimeout(tm); const p = state.profiles.find((x) => x.id === id); if (p) sb.saveProfile(p).catch(() => {}); } saveTimers.clear(); }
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
  p.history = [h, ...(p.history ?? []).filter((x) => x.videoID !== videoID)].slice(0, 300);
  if (completed) {
    const ev: cine.HistEvent = { imdb: h.imdb, type: h.type, watchedAt: h.watchedAt, progress: 1, completed: true };
    const parts = videoID.split(':'); if (h.type === 'series' && parts.length >= 3) { ev.season = +parts[parts.length - 2]; ev.episode = +parts[parts.length - 1]; }
    if (p.cinesenseToken && p.appKey) void cine.postHistory(p.cinesenseToken, p.appKey, [ev]);
    void scrobble(h.imdb, h.type, ev.season, ev.episode, h.watchedAt);
  }
  persist(p);
}
/** A vote counts as "watched" (one tap: rating + watched go to Cinesense in one event). */
export function rate(m: { id: string; type: string; name?: string; poster?: string }, r: number) {
  edit((p) => {
    const watched = r > 0; // a vote means watched (movies and series; for a series a series-level event, no episode numbers)
    if (watched) {
      const h: Hist = { videoID: m.id, imdb: m.id.split(':')[0], type: m.type, name: m.name ?? '', poster: m.poster ?? null, watchedAt: Date.now(), position: 0, duration: 0, completed: true };
      p.history = [h, ...(p.history ?? []).filter((x) => x.videoID !== m.id)].slice(0, 300);
    }
    p.ratings ??= {}; if (r === 0) delete p.ratings[m.id]; else p.ratings[m.id] = r;
    if (p.cinesenseToken && p.appKey) {
      const ev: cine.HistEvent = { imdb: m.id.split(':')[0], type: m.type, watchedAt: Date.now(), progress: watched ? 1 : 0, completed: watched, rating: r };
      if (r === 3) ev.favorite = true; else if (r === 0) ev.favorite = false;
      void cine.postHistory(p.cinesenseToken, p.appKey, [ev]);
    }
    if (watched) void scrobble(m.id.split(':')[0], m.type);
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
