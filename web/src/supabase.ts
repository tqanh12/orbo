import { SUPABASE_URL, SUPABASE_ANON, PLATFORM, SITE, cineLegacy } from './config';

export type AuthError = 'invalid' | 'notConfirmed' | 'exists' | 'weak' | 'rate' | 'network' | 'other';
export class AuthFail extends Error { constructor(public kind: AuthError, msg = '') { super(msg || kind); } }

interface Session { access: string; refresh: string; exp: number; email: string }
const KEY = 'orbo.session';
let sess: Session | null = null;
try { sess = JSON.parse(localStorage.getItem(KEY) || 'null'); } catch { sess = null; }

export const configured = () => !!SUPABASE_URL && !!SUPABASE_ANON;
export const email = () => sess?.email ?? '';
export const signedIn = () => !!sess;

function store(s: Session | null) { sess = s; if (s) localStorage.setItem(KEY, JSON.stringify(s)); else localStorage.removeItem(KEY); }
function jwtExp(t: string): number { try { return JSON.parse(atob(t.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).exp * 1000; } catch { return Date.now() + 3600_000; } }

async function raw(method: string, path: string, body?: unknown, token?: string | null, extra: Record<string, string> = {}): Promise<{ code: number; data: any }> {
  const h: Record<string, string> = { apikey: SUPABASE_ANON, 'Content-Type': 'application/json', ...extra };
  const bearer = token === undefined ? undefined : token; // explicit null = anonymous
  if (bearer) h.Authorization = 'Bearer ' + bearer; else if (bearer === undefined && SUPABASE_ANON.startsWith('eyJ')) h.Authorization = 'Bearer ' + SUPABASE_ANON;
  try {
    const r = await fetch(SUPABASE_URL + path, { method, headers: h, body: body === undefined ? undefined : JSON.stringify(body) });
    const txt = await r.text();
    let data: any = null; try { data = txt ? JSON.parse(txt) : null; } catch { data = txt; }
    return { code: r.status, data };
  } catch { throw new AuthFail('network'); }
}

function failure(code: number, d: any): AuthFail {
  const ec = d?.error_code ?? '', msg = String(d?.msg ?? d?.error_description ?? d?.message ?? '').toLowerCase();
  if (ec === 'invalid_credentials' || msg.includes('invalid login')) return new AuthFail('invalid');
  if (ec === 'email_not_confirmed' || msg.includes('not confirmed')) return new AuthFail('notConfirmed');
  if (ec === 'user_already_exists' || msg.includes('already registered')) return new AuthFail('exists');
  if (ec === 'weak_password' || msg.includes('password should')) return new AuthFail('weak');
  if (String(ec).includes('rate_limit') || code === 429) return new AuthFail('rate');
  return new AuthFail('other', msg || 'HTTP ' + code);
}

function apply(d: any): boolean {
  if (!d?.access_token) return false;
  store({ access: d.access_token, refresh: d.refresh_token ?? sess?.refresh ?? '', exp: jwtExp(d.access_token), email: d.user?.email ?? sess?.email ?? '' });
  return true;
}

/** Another tab / the home-screen app may have rotated the refresh token: re-read it, never reuse a stale one (reuse revokes the whole session). */
function adoptStored() { try { const s = JSON.parse(localStorage.getItem(KEY) || 'null'); if (s?.refresh && (!sess || s.exp > sess.exp || s.refresh !== sess.refresh)) sess = s; } catch { /* ignore */ } }
addEventListener('storage', (e) => { if (e.key === KEY) adoptStored(); });
let refreshing: Promise<boolean> | null = null;
export function refresh(): Promise<boolean> {
  adoptStored();
  if (!sess?.refresh) return Promise.resolve(false);
  if (sess.exp - Date.now() > 60_000) return Promise.resolve(true); // a sibling tab already refreshed
  refreshing ??= (async () => {
    const used = sess!.refresh;
    try {
      const { code, data } = await raw('POST', '/auth/v1/token?grant_type=refresh_token', { refresh_token: used }, null);
      if (code === 200 && apply(data)) return true;
      if (code === 400 || code === 401) {
        adoptStored(); if (sess && sess.refresh !== used && sess.exp - Date.now() > 0) return true;
        // only a refresh token the server really rejects ends the session; any other 400/401 (rate limit, hiccup) keeps it for the next try
        const why = String(data?.error_code ?? data?.error ?? data?.msg ?? code), text = String(data?.msg ?? data?.error_description ?? '').toLowerCase();
        const dead = /refresh_token_not_found|refresh_token_already_used|session_not_found|session_expired|invalid_grant/.test(why + ' ' + text) || /invalid refresh token|refresh token not found|already used/.test(text);
        try { localStorage.setItem('orbo.sessionLost', JSON.stringify({ t: Date.now(), code, why, dead })); } catch { /* ignore */ }   // shown on the login screen so a forced sign-out can be traced
        if (dead) store(null);
      }
      return false;
    } catch { return false; } finally { refreshing = null; }
  })();
  return refreshing;
}
/** A token valid for at least a minute (refreshes when needed). Used as Bearer for Supabase and Cinesense. */
export async function token(): Promise<string | null> {
  adoptStored();
  if (!sess) return null;
  if (sess.exp - Date.now() < 60_000) await refresh();
  return sess?.access ?? null;
}

export async function signIn(emailAddr: string, password: string) {
  const { code, data } = await raw('POST', '/auth/v1/token?grant_type=password', { email: emailAddr, password }, null);
  if (code !== 200 || !apply(data)) throw failure(code, data);
}
/** true = signed in, false = email confirmation required. */
export async function signUp(emailAddr: string, password: string): Promise<boolean> {
  const { code, data } = await raw('POST', '/auth/v1/signup?redirect_to=' + encodeURIComponent(SITE + '/'), { email: emailAddr, password }, null);
  if (code >= 300) throw failure(code, data);
  return apply(data);
}
export async function resetPassword(emailAddr: string) {
  const { code, data } = await raw('POST', '/auth/v1/recover?redirect_to=' + encodeURIComponent(SITE + '/'), { email: emailAddr }, null);
  if (code >= 300) throw failure(code, data);
}
/** Google Identity Services credential (an ID token) -> Supabase session. `nonce` is the RAW nonce; Google got its SHA-256. */
export async function googleIdSignIn(idToken: string, nonce: string) {
  const { code, data } = await raw('POST', '/auth/v1/token?grant_type=id_token', { provider: 'google', id_token: idToken, nonce }, null);
  if (code !== 200 || !apply(data)) throw failure(code, data);
}
/** One-time token from the phone (TV sign-in by QR, APP_SPEC 16.2): the server minted a session of its own for this device. */
export async function tokenHashSignIn(hash: string) {
  const { code, data } = await raw('POST', '/auth/v1/verify', { type: 'magiclink', token_hash: hash }, null);
  if (code !== 200 || !apply(data)) throw failure(code, data);
}
/** Desktop app: sign-in in the system browser; it returns a one-time code that only this app's verifier can redeem. */
export const googlePkceUrl = (redirect: string, challenge: string) => `${SUPABASE_URL}/auth/v1/authorize?provider=google&redirect_to=${encodeURIComponent(redirect)}&code_challenge=${challenge}&code_challenge_method=s256`;
export async function pkceSignIn(authCode: string, verifier: string) {
  const { code, data } = await raw('POST', '/auth/v1/token?grant_type=pkce', { auth_code: authCode, code_verifier: verifier }, null);
  if (code !== 200 || !apply(data)) throw failure(code, data);
}
export function googleSignIn() {
  location.href = `${SUPABASE_URL}/auth/v1/authorize?provider=google&redirect_to=${encodeURIComponent(location.origin + '/')}`;
}
/** Picks up tokens delivered in the URL hash after Google / email-link redirects. Returns the link type if any. */
export async function adoptFromHash(): Promise<string | null> {
  const h = location.hash.startsWith('#') ? location.hash.slice(1) : '';
  if (!h.includes('access_token=')) return null;
  const p = new URLSearchParams(h);
  const access = p.get('access_token')!;
  history.replaceState(null, '', location.pathname + location.search + '#/');
  const { code, data } = await raw('GET', '/auth/v1/user', undefined, access);
  if (code !== 200) return null;
  store({ access, refresh: p.get('refresh_token') ?? '', exp: jwtExp(access), email: data?.email ?? '' });
  return p.get('type') ?? 'login';
}
export async function updatePassword(pw: string) {
  const t = await token();
  const { code, data } = await raw('PUT', '/auth/v1/user', { password: pw }, t);
  if (code >= 300) throw failure(code, data);
}
export async function signOut() {
  localStorage.removeItem('orbo.profiles');   // desktop: the offline copy (store.ts)
  const t = sess?.access;
  store(null);
  if (t) { try { await raw('POST', '/auth/v1/logout?scope=local', undefined, t); } catch { /* ignore */ } }
}

// ---- signed-in devices (APP_SPEC 9.10): Supabase RPCs from supabase/devices.sql; loaded on demand, never polled ----
export interface SignedInDevice { session_id: string; name: string | null; platform: string | null; app: string | null; user_agent: string | null; signed_in: string | null; last_active: string | null; current: boolean }
/** PostgREST RPC with the user's token; refreshes once on 401. 404 (function not installed) -> AuthFail('other', 'unavailable'). */
export async function rpc(fn: string, args: Record<string, unknown> = {}): Promise<any> {
  let r = await raw('POST', '/rest/v1/rpc/' + fn, args, await token());
  if (r.code === 401 && await refresh()) r = await raw('POST', '/rest/v1/rpc/' + fn, args, await token());
  if (r.code === 404) throw new AuthFail('other', 'unavailable');
  if (r.code >= 300) throw failure(r.code, r.data);
  return r.data;
}
function sessionId(): string | null { try { return JSON.parse(atob(sess!.access.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).session_id ?? null; } catch { return null; } }
function deviceId(): string { let v = localStorage.getItem('orbo.deviceID'); if (!v) { v = crypto.randomUUID ? crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, () => ((Math.random() * 16) | 0).toString(16)); localStorage.setItem('orbo.deviceID', v); } return v; }
/** Same rules as iOS `Devices.guessPlatform` / Android. */
export function guessPlatform(ua: string | null): string {
  const u = (ua ?? '').toLowerCase();
  if (u.includes('appletv') || u.includes('tvos')) return 'tvos';
  if (u.includes('android') || u.includes('dalvik') || u.includes('okhttp')) return u.includes('tv') ? 'androidtv' : 'android';
  if (u.includes('mozilla')) return 'web';
  if (u.includes('ipad')) return 'ipados';
  if (u.includes('cfnetwork') || u.includes('darwin') || u.includes('iphone') || u.includes('orbo')) return 'ios';
  return '';
}
/** Same rules as iOS `Devices.guess` / Android. */
export function deviceGuess(ua: string | null): string {
  const l = (ua ?? '').toLowerCase();
  if (l.includes('mozilla')) {
    const browser = l.includes('edg/') ? 'Edge' : l.includes('firefox') ? 'Firefox' : (l.includes('chrome') || l.includes('crios')) ? 'Chrome' : l.includes('safari') ? 'Safari' : 'Browser';
    const os = l.includes('iphone') ? 'iPhone' : l.includes('ipad') ? 'iPad' : l.includes('android') ? 'Android' : l.includes('windows') ? 'Windows' : l.includes('mac os') ? 'Mac' : l.includes('linux') ? 'Linux' : '';
    return os ? `${browser} · ${os}` : browser;
  }
  return ({ tvos: 'Apple TV', androidtv: 'Android TV', android: 'Android', ipados: 'iPad', ios: 'iPhone / iPad' } as Record<string, string>)[guessPlatform(ua)] ?? '?';
}
/** Names in the device list for the apps built from this code (PLATFORM in config.ts); a browser is named after itself. */
const APP_NAMES: Record<string, string> = { tizen: 'Samsung TV', webos: 'LG TV', desktop: navigator.userAgent.includes('Mac') ? 'Mac' : 'Windows PC' };
/** Tie this browser to its current session: at most once per 6 h per session, at once after a new sign-in. */
export async function deviceHello() {
  if (!sess) return;
  await token();
  const sid = sessionId(); if (!sid) return;
  try { const l = JSON.parse(localStorage.getItem('orbo.deviceHello') || 'null'); if (l?.s === sid && Date.now() - l.t < 6 * 3600_000) return; } catch { /* ignore */ }
  const standalone = matchMedia('(display-mode: standalone)').matches || (navigator as any).standalone === true;
  try {
    await rpc('orbo_device_hello', { p_device: deviceId(), p_name: APP_NAMES[PLATFORM] ?? deviceGuess(navigator.userAgent), p_platform: PLATFORM, p_app: APP_NAMES[PLATFORM] ? 'Orbo' : standalone ? 'Orbo web (app)' : 'Orbo web' });
    localStorage.setItem('orbo.deviceHello', JSON.stringify({ s: sid, t: Date.now() }));
  } catch { /* function not installed yet / offline */ }
}
export async function devices(): Promise<SignedInDevice[]> { const d = await rpc('orbo_devices'); return Array.isArray(d) ? d : []; }
export async function deviceLogout(session: string) { await rpc('orbo_device_logout', { p_session: session }); }
/** GoTrue logout with a scope: 'global' (every device, this one too) or 'others'. */
export async function signOutScope(scope: 'global' | 'others') {
  let r = await raw('POST', '/auth/v1/logout?scope=' + scope, undefined, await token());
  if (r.code === 401 && await refresh()) r = await raw('POST', '/auth/v1/logout?scope=' + scope, undefined, await token());
  if (r.code >= 300) throw failure(r.code, r.data);
  if (scope === 'global') store(null);
}

// ---- profiles table: one row per profile, whole profile in `data` (same schema as the iOS app) ----
export async function loadProfiles(): Promise<any[]> {
  const t = await token();
  const { code, data } = await raw('GET', '/rest/v1/profiles?select=data&order=updated_at.asc', undefined, t);
  if (code !== 200 || !Array.isArray(data)) throw new AuthFail('other', 'HTTP ' + code);
  void deviceHello();
  return data.map((r) => r.data).filter(Boolean);
}
export async function saveProfile(p: any) {
  const t = await token();
  const row = { id: String(p.id).toLowerCase(), data: Array.isArray(p.addons) ? { ...p, addons: p.addons.map((a: any) => ({ ...a, base: cineLegacy(String(a.base ?? '')) })) } : p, updated_at: new Date().toISOString() };
  const { code, data } = await raw('POST', '/rest/v1/profiles', [row], t, { Prefer: 'resolution=merge-duplicates,return=minimal' });
  if (code >= 300) throw failure(code, data);
}
export async function removeProfile(id: string) {
  const t = await token();
  await raw('DELETE', `/rest/v1/profiles?id=eq.${String(id).toLowerCase()}`, undefined, t);
}
