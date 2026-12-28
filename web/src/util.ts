export const $ = <T extends HTMLElement = HTMLElement>(s: string, r: ParentNode = document) => r.querySelector(s) as T | null;
export const esc = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/** Tiny IndexedDB key-value store (survives reloads; used for Home rows, hero data and long-lived metadata). */
let dbp: Promise<IDBDatabase> | null = null;
const db = (): Promise<IDBDatabase> => (dbp ??= new Promise((res, rej) => { const r = indexedDB.open('orbo', 1); r.onupgradeneeded = () => r.result.createObjectStore('kv'); r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); }));
export async function idbGet<T = any>(k: string): Promise<{ t: number; v: T } | null> {
  try { const d = await db(); return await new Promise((res) => { const q = d.transaction('kv').objectStore('kv').get(k); q.onsuccess = () => res(q.result ?? null); q.onerror = () => res(null); }); } catch { return null; }
}
export async function idbSet(k: string, v: unknown): Promise<void> {
  try { const d = await db(); await new Promise<void>((res) => { const tx = d.transaction('kv', 'readwrite'); tx.objectStore('kv').put({ t: Date.now(), v }, k); tx.oncomplete = () => res(); tx.onerror = () => res(); }); } catch { /* ignore */ }
}
/** Show the stored value at once; refresh in the background only when older than `fresh` ms; nothing stored yet: wait for `produce`. */
export async function cached<T>(k: string, fresh: number, produce: () => Promise<T>): Promise<T> {
  const o = await idbGet<T>(k);
  if (o) { if (Date.now() - o.t > fresh) void produce().then((v) => { if (v != null) void idbSet(k, v); }).catch(() => undefined); return o.v; }
  const v = await produce(); if (v != null) void idbSet(k, v); return v;
}

/** Small stale-while-valid JSON cache: memory + sessionStorage, concurrent identical requests share one fetch. */
const mem = new Map<string, { t: number; v: unknown }>();
const inflight = new Map<string, Promise<unknown>>();
export async function getJSON<T = any>(url: string, ttl = 15 * 60_000, init?: RequestInit): Promise<T | null> {
  const now = Date.now();
  const m = mem.get(url);
  if (m && now - m.t < ttl) return m.v as T;
  try {
    const s = sessionStorage.getItem('c:' + url);
    if (s) { const o = JSON.parse(s); if (now - o.t < ttl) { mem.set(url, o); return o.v as T; } }
  } catch { /* ignore */ }
  if (ttl >= 3 * 3600_000) { const o = await idbGet<T>('j:' + url); if (o && now - o.t < ttl) { mem.set(url, o); return o.v; } }
  let p = inflight.get(url) as Promise<T | null> | undefined;
  if (!p) {
    p = (async () => {
      try {
        const ctl = new AbortController(); const to = setTimeout(() => ctl.abort(), 20000);
        const r = await fetch(url, { ...init, signal: ctl.signal }); clearTimeout(to);
        if (!r.ok) return m ? (m.v as T) : null;
        const v = await r.json();
        const o = { t: Date.now(), v }; if (mem.size >= 300) mem.delete(mem.keys().next().value!); mem.set(url, o);   // bounded: a tab left open for days must not grow
        try { sessionStorage.setItem('c:' + url, JSON.stringify(o)); } catch { /* quota */ }
        if (ttl >= 3 * 3600_000) void idbSet('j:' + url, v);
        return v as T;
      } catch { return m ? (m.v as T) : null; }
      finally { inflight.delete(url); }
    })();
    inflight.set(url, p);
  }
  return p;
}
/** Forget stored Home rows / hero data (after hiding a title, changing language, clearing cache …). */
export async function clearRowCache(all = false): Promise<void> {
  try { const d = await db(); await new Promise<void>((res) => { const tx = d.transaction('kv', 'readwrite'); const st = tx.objectStore('kv'); const q = st.openCursor(); q.onsuccess = () => { const c = q.result; if (!c) return; if (all || /^(row|hero|top)/.test(String(c.key))) c.delete(); /* every versioned prefix (row7:, hero3…), not only the old row:/hero: */ c.continue(); }; tx.oncomplete = () => res(); tx.onerror = () => res(); }); } catch { /* ignore */ }
}
/** Tab hidden: drop the RAM copies (sessionStorage / IndexedDB keep them, so nothing is re-downloaded). */
export function trimMemory() { mem.clear(); }
export function clearCache() { void clearRowCache(true); mem.clear(); inflight.clear(); for (const k of Object.keys(sessionStorage)) if (k.startsWith('c:')) sessionStorage.removeItem(k); }

let toastTimer: number | undefined;
export function toast(msg: string) {
  let el = $('#toast');
  if (!el) { el = document.createElement('div'); el.id = 'toast'; document.body.appendChild(el); }
  el.textContent = msg; el.classList.add('show');
  clearTimeout(toastTimer); toastTimer = window.setTimeout(() => el!.classList.remove('show'), 2000);
}
export function haptic() { try { navigator.vibrate?.(8); } catch { /* ignore */ } }

// Profile pictures served from GitHub Pages (docs/avatars), numbers from 100, so new ones need no app update.
// The manifest is read once per visit and the last copy kept.
const AVATARS = 'https://tqanh12.github.io/orbo/avatars/';
type AvatarGroup = { name: Record<string, string>; items: { id: number; v: number }[] };
let avatarGroups: AvatarGroup[] = [];
try { avatarGroups = JSON.parse(localStorage.getItem('orbo.avatars') ?? '[]'); } catch { /* no storage */ }
if (typeof window !== 'undefined') void fetch(AVATARS + 'avatars.json', { cache: 'no-cache' }).then((r) => (r.ok ? r.json() : null)).then((m) => { if (m?.groups) { avatarGroups = m.groups; localStorage.setItem('orbo.avatars', JSON.stringify(avatarGroups)); } }).catch(() => {});
/** Profiles that still hold an old number show one of the first 29 web pictures (fixed mix, same on every platform);
 *  28 is the admin picture. The stored number stays, so older builds keep their own picture. */
export const shownAvatar = (i: number) => (i >= 100 || i === 28 ? i : 100 + (((((i - 12) % 29) + 29) % 29) * 7) % 29);
export const webAvatarUrl = (i: number) => `${AVATARS}${i}.jpg?v=${avatarGroups.flatMap((g) => g.items).find((x) => x.id === i)?.v ?? 1}`;
/** The picker's blocks; no titles while the manifest has never been read (bundled pictures then). */
export const avatarChoices = (code: string): { title: string; ids: number[] }[] => (avatarGroups.length ? avatarGroups.map((g) => ({ title: g.name[code] ?? g.name.en, ids: g.items.map((x) => x.id) })) : [{ title: '', ids: Array.from({ length: 16 }, (_, k) => 12 + k) }]);
export const defaultAvatar = () => { const ids = avatarChoices('en').flatMap((g) => g.ids); return ids[Math.floor(Math.random() * ids.length)]; };
