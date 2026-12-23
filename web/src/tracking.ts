/**
 * Tracking links (Trakt / Simkl / MDBList), Cinesense-friendly:
 *  - linking sends the watch history to Cinesense ONCE (the token itself is never given to Cinesense),
 *  - afterwards Orbo scrobbles watched titles straight to the linked trackers (tokens stay in this browser only).
 * Not linked = nothing is read. Tokens are kept per profile in localStorage.
 */
import { CINESENSE } from './config';
import { state } from './store';

export type Service = 'trakt' | 'simkl' | 'mdblist';
interface Link { access: string; user?: string; exp?: number }
type Links = Partial<Record<Service, Link>>;

const KEY = (id: string) => 'orbo.trk.' + id;
export function links(): Links { try { return JSON.parse(localStorage.getItem(KEY(state.current?.id ?? '')) ?? '{}'); } catch { return {}; } }
function saveLinks(l: Links) { if (state.current) localStorage.setItem(KEY(state.current.id), JSON.stringify(l)); }
export const isLinked = (s: Service) => !!links()[s]?.access;
export function unlink(s: Service) { const l = links(); delete l[s]; saveLinks(l); }

const cs = () => ({ token: state.current?.cinesenseToken ?? '', appKey: state.current?.appKey ?? '' });
async function csCall(path: string, method: string, body?: unknown): Promise<{ code: number; data: any }> {
  const { token, appKey } = cs();
  try {
    const r = await fetch(`${CINESENSE}/api/${token}${path}`, { method, headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + appKey }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { code: r.status, data: await r.json().catch(() => ({})) };
  } catch { return { code: 0, data: {} }; }
}

let keys: { traktClientId: string | null; simklClientId: string | null } | null = null;
export async function trackingKeys() { if (!keys) { const r = await csCall('/tracking-keys', 'GET'); if (r.code === 200) keys = r.data; } return keys; }

// ---------- one-time import into Cinesense ----------
export async function importOnce(s: Service): Promise<number> {
  const l = links()[s]; if (!l) return 0;
  if (s === 'mdblist') return importMdblist(l.access);
  const k = await trackingKeys();
  const r = await csCall(`/import/${s}/token`, 'POST', { accessToken: l.access, clientId: s === 'trakt' ? k?.traktClientId : k?.simklClientId, sync: true });
  if (r.code !== 200) throw new Error(r.data?.error || 'import failed');
  return r.data.count ?? 0;
}
async function importMdblist(apikey: string): Promise<number> {
  // Response shape is not documented in one place: read movies / episodes / shows / bare arrays defensively; unknown rows are skipped.
  const seen = new Map<string, any>();
  for (const mt of ['movie', 'episode']) {
    let cursor = '';
    for (let page = 0; page < 5; page++) {
      const r = await fetch(`https://api.mdblist.com/sync/watched?apikey=${encodeURIComponent(apikey)}&mediatype=${mt}&limit=1000${cursor ? '&cursor=' + encodeURIComponent(cursor) : ''}`);
      if (!r.ok) throw new Error('MDBList ' + r.status);
      const j: any = await r.json();
      const rows: any[] = [...(j.movies ?? []), ...(j.episodes ?? []), ...(j.shows ?? []), ...(Array.isArray(j) ? j : [])];
      for (const x of rows) {
        const m = x.movie ?? x.show ?? x; const imdb = x.show?.ids?.imdb ?? m.ids?.imdb ?? m.imdb_id ?? m.imdbid ?? m.imdb; if (!imdb) continue;
        const type = x.show || mt === 'episode' ? 'series' : 'movie';
        const at = Date.parse(x.last_watched_at ?? x.watched_at ?? '') || Date.now(); const cur = seen.get(imdb);
        if (!cur || at > cur.watchedAt) seen.set(imdb, { imdb, type, watchedAt: at, progress: 1, completed: true });
      }
      cursor = j.pagination?.next_cursor ?? j.next_cursor ?? ''; if (!cursor) break;
    }
  }
  const ev = [...seen.values()];
  for (let i = 0; i < ev.length; i += 500) {
    const r2 = await csCall('/history', 'POST', { events: ev.slice(i, i + 500), sync: i + 500 >= ev.length });
    if (r2.code !== 200) throw new Error(r2.data?.error || 'history failed');
  }
  return ev.length;
}

// ---------- Trakt: OAuth with PKCE (no secret). Redirect URI = /trakt/callback; it must be registered in the Trakt app. ----------
export const traktRedirect = () => location.origin + '/trakt/callback';
const b64 = (b: ArrayBuffer) => btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
export async function startTrakt(): Promise<void> {
  const k = await trackingKeys(); if (!k?.traktClientId) throw new Error('Trakt is not configured');
  const verifier = b64(crypto.getRandomValues(new Uint8Array(48)).buffer), state_ = b64(crypto.getRandomValues(new Uint8Array(12)).buffer);
  const challenge = b64(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)));
  sessionStorage.setItem('orbo.trakt.pkce', JSON.stringify({ verifier, state: state_ }));
  location.href = `https://trakt.tv/oauth/authorize?response_type=code&client_id=${k.traktClientId}&redirect_uri=${encodeURIComponent(traktRedirect())}&state=${state_}&code_challenge=${challenge}&code_challenge_method=S256`;
}
export async function linkTraktDesktop(): Promise<void> {
  const k = await trackingKeys(); if (!k?.traktClientId) throw new Error('Trakt is not configured');
  const r = await (await import('./desktop')).traktInBrowser(k.traktClientId, state.current?.name ?? ''); const l = links(); l.trakt = { access: r.access, refresh: r.refresh, user: r.user } as typeof l.trakt; saveLinks(l);
}
/** Captured once at load: a Trakt redirect brings ?code=&state= back to the site root. */
export const pendingTrakt: { code: string; state: string } | null = (() => {
  const q = new URLSearchParams(location.search), code = q.get('code'), st = q.get('state');
  let saved: any = null; try { saved = JSON.parse(sessionStorage.getItem('orbo.trakt.pkce') ?? 'null'); } catch { /* none */ }
  if (!code || !st || !saved || saved.state !== st) return null;
  history.replaceState(null, '', location.pathname + location.hash);
  return { code, state: st };
})();
export async function finishTrakt(): Promise<void> {
  if (!pendingTrakt) return; const code = pendingTrakt.code;
  const saved = JSON.parse(sessionStorage.getItem('orbo.trakt.pkce') ?? '{}'); sessionStorage.removeItem('orbo.trakt.pkce');
  const k = await trackingKeys();
  const r = await fetch('https://api.trakt.tv/oauth/token', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ code, client_id: k?.traktClientId, redirect_uri: traktRedirect(), grant_type: 'authorization_code', code_verifier: saved.verifier }) });
  const j: any = await r.json().catch(() => ({})); if (!r.ok || !j.access_token) throw new Error(j.error_description || 'Trakt ' + r.status);
  const user = await traktUser(j.access_token, k?.traktClientId ?? ''); const l = links(); l.trakt = { access: j.access_token, user, exp: (j.created_at + j.expires_in) * 1000 }; saveLinks(l);
  (pendingTrakt as any).code = '';
}

// ---------- Simkl: PIN flow (Simkl answers 400 unless app-name + app-version are sent, like the apps do) ----------
const simklQS = (cid: string) => `client_id=${encodeURIComponent(cid)}&app-name=orbo&app-version=1.0`;
/** Account name shown as "Connected · name". */
async function simklUser(access: string, cid: string): Promise<string | undefined> {
  try { const r = await fetch(`https://api.simkl.com/users/settings?${simklQS(cid)}`, { method: 'POST', headers: { Authorization: 'Bearer ' + access, 'simkl-api-key': cid } }); const j: any = await r.json(); return j?.user?.name; } catch { return undefined; }
}
async function traktUser(access: string, cid: string): Promise<string | undefined> {
  try { const r = await fetch('https://api.trakt.tv/users/settings', { headers: { Authorization: 'Bearer ' + access, 'trakt-api-version': '2', 'trakt-api-key': cid } }); const j: any = await r.json(); return j?.user?.username ?? j?.user?.name; } catch { return undefined; }
}
export interface Pin { code: string; url: string }
export async function startSimkl(): Promise<Pin> {
  const k = await trackingKeys(); if (!k?.simklClientId) throw new Error('Simkl is not configured');
  const r = await fetch(`https://api.simkl.com/oauth/pin?${simklQS(k.simklClientId)}`); const j: any = await r.json().catch(() => ({}));
  if (!r.ok || !j.user_code) throw new Error('Simkl ' + r.status);
  return { code: j.user_code, url: j.verification_url || 'https://simkl.com/pin' };
}
export async function pollSimkl(code: string, stop: () => boolean): Promise<boolean> {
  const k = await trackingKeys();
  for (let i = 0; i < 120 && !stop(); i++) {
    await new Promise((r) => setTimeout(r, 5000));
    const r = await fetch(`https://api.simkl.com/oauth/pin/${code}?${simklQS(k?.simklClientId ?? '')}`).catch(() => null); const j: any = await r?.json().catch(() => ({}));
    if (j?.access_token) { const user = await simklUser(j.access_token, k?.simklClientId ?? ''); const l = links(); l.simkl = { access: j.access_token, user }; saveLinks(l); return true; }
  }
  return false;
}

// ---------- MDBList: the user's API key ----------
export async function linkMdblist(apikey: string): Promise<void> {
  const r = await fetch(`https://api.mdblist.com/user?apikey=${encodeURIComponent(apikey)}`); const j: any = await r.json().catch(() => ({}));
  if (!r.ok || j.error) throw new Error(j.error || 'MDBList ' + r.status);
  const l = links(); l.mdblist = { access: apikey, user: j.username ?? j.user_name }; saveLinks(l);
}

// ---------- Scrobbling: every watched title also goes to the linked trackers ----------
export async function scrobble(imdb: string, type: string, season?: number, episode?: number, at = Date.now()) {
  const l = links(); if (!l.trakt && !l.simkl && !l.mdblist) return; await trackingKeys(); const when = new Date(at).toISOString();
  const body = type === 'series' && season !== undefined && episode !== undefined
    ? { shows: [{ ids: { imdb }, seasons: [{ number: season, episodes: [{ number: episode, watched_at: when }] }] }] }
    : type === 'series' ? { shows: [{ ids: { imdb }, watched_at: when }] } : { movies: [{ ids: { imdb }, watched_at: when }] };
  const post = (url: string, headers: Record<string, string>) => void fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body) }).catch(() => {});
  if (l.trakt && keys?.traktClientId) post('https://api.trakt.tv/sync/history', { Authorization: 'Bearer ' + l.trakt.access, 'trakt-api-key': keys.traktClientId, 'trakt-api-version': '2' });
  if (l.simkl && keys?.simklClientId) post('https://api.simkl.com/sync/history', { Authorization: 'Bearer ' + l.simkl.access, 'simkl-api-key': keys.simklClientId });
  if (l.mdblist) post(`https://api.mdblist.com/sync/watched?apikey=${encodeURIComponent(l.mdblist.access)}`, {});
}

/** "My List" -> Trakt watchlist (Trakt only). */
export function traktWatchlist(imdb: string, type: string, add: boolean) {
  const t = links().trakt; if (!t || !imdb.startsWith('tt')) return;
  void trackingKeys().then((k) => {
    if (!k?.traktClientId) return; const o = [{ ids: { imdb } }];
    void fetch('https://api.trakt.tv/sync/watchlist' + (add ? '' : '/remove'), { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + t.access, 'trakt-api-key': k.traktClientId, 'trakt-api-version': '2' }, body: JSON.stringify(type === 'movie' ? { movies: o } : { shows: o }) }).catch(() => {});
  });
}

// ---------- Favourites (up to 20 titles that seed Cinesense's taste profile) ----------
export interface Seed { id: string; type: string; name: string }
export async function getSeeds(): Promise<Seed[]> { const r = await csCall('/seeds', 'GET'); return r.code === 200 ? r.data.items ?? [] : []; }
export async function putSeeds(items: Seed[]): Promise<boolean> { return (await csCall('/seeds', 'PUT', { items })).code === 200; }
