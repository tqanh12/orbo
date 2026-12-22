import { CINESENSE } from './config';
import * as sb from './supabase';

async function post(path: string, body: unknown, bearer: string, method = 'POST'): Promise<{ code: number; data: any }> {
  try {
    const r = await fetch(CINESENSE + path, { method, headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + bearer }, body: JSON.stringify(body) });
    return { code: r.status, data: await r.json().catch(() => ({})) };
  } catch { return { code: 0, data: {} }; }
}

/** Creates the profile's Cinesense link (auth = the user's Supabase token) -> config token + app key. */
export async function createProfile(name: string, lang: string): Promise<{ token: string; appKey: string } | null> {
  for (let i = 0; i < 2; i++) {
    const t = await sb.token(); if (!t) return null;
    const { code, data } = await post('/api/app/profiles', { name, lang }, t);
    if (code === 200 && data.token && data.appKey) return { token: data.token, appKey: data.appKey };
    if (code === 401) await sb.refresh(); else break;
  }
  return null;
}
export async function deleteProfile(token: string) {
  const t = await sb.token(); if (t) await post(`/api/app/profiles/${token}`, {}, t, 'DELETE');
}
export async function saveLang(token: string, lang: string) {
  try { await fetch(`${CINESENSE}/api/${token}/save`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ lang }) }); } catch { /* best effort */ }
}
export async function saveFlags(token: string, releasedOnly: boolean) {
  const sig = 'flags' + releasedOnly, k = `cineSent-${token}-flags`;
  if (localStorage.getItem(k) === sig) return;
  try { const r = await fetch(`${CINESENSE}/api/${token}/save`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ releasedOnly, streamableOnly: false }) }); if (r.ok) localStorage.setItem(k, sig); } catch { /* ignore */ }
}
export interface HistEvent { imdb: string; type: string; watchedAt: number; progress: number; completed: boolean; favorite?: boolean; rating?: number; season?: number; episode?: number }
export async function postHistory(token: string, appKey: string, events: HistEvent[]): Promise<boolean> {
  const { code } = await post(`/api/${token}/history`, { events, sync: events.some((e) => e.completed || e.favorite !== undefined || e.rating !== undefined) }, appKey);
  return code === 200;
}
/** Batch of title heads (localized name, text, art, logo) in one request. */
const metasCache = new Map<string, Promise<any[] | null>>();
export function metas(token: string, appKey: string, items: { type: string; id: string }[], lang: string): Promise<any[] | null> {
  const k = token + lang + items.slice(0, 50).map((i) => i.id).join(',');
  if (metasCache.size >= 60) metasCache.delete(metasCache.keys().next().value!);
  if (!metasCache.has(k)) metasCache.set(k, metasRaw(token, appKey, items, lang));
  return metasCache.get(k)!;
}
async function metasRaw(token: string, appKey: string, items: { type: string; id: string }[], lang: string): Promise<any[] | null> {
  const { code, data } = await post(`/api/${token}/metas`, { items: items.slice(0, 50), lang }, appKey);
  return code === 200 && Array.isArray(data.metas) ? data.metas : null;
}
