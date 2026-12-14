import { SUPABASE_URL, SUPABASE_ANON } from './config';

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

let refreshing: Promise<boolean> | null = null;
export function refresh(): Promise<boolean> {
  if (!sess?.refresh) return Promise.resolve(false);
  refreshing ??= (async () => {
    try {
      const { code, data } = await raw('POST', '/auth/v1/token?grant_type=refresh_token', { refresh_token: sess!.refresh }, null);
      if (code === 200 && apply(data)) return true;
      if (code === 400 || code === 401) store(null);
      return false;
    } catch { return false; } finally { refreshing = null; }
  })();
  return refreshing;
}
/** A token valid for at least a minute (refreshes when needed). Used as Bearer for Supabase and Cinesense. */
export async function token(): Promise<string | null> {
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
  const { code, data } = await raw('POST', '/auth/v1/signup?redirect_to=' + encodeURIComponent(location.origin + '/'), { email: emailAddr, password }, null);
  if (code >= 300) throw failure(code, data);
  return apply(data);
}
export async function resetPassword(emailAddr: string) {
  const { code, data } = await raw('POST', '/auth/v1/recover?redirect_to=' + encodeURIComponent(location.origin + '/'), { email: emailAddr }, null);
  if (code >= 300) throw failure(code, data);
}
/** Google Identity Services credential (an ID token) -> Supabase session. `nonce` is the RAW nonce; Google got its SHA-256. */
export async function googleIdSignIn(idToken: string, nonce: string) {
  const { code, data } = await raw('POST', '/auth/v1/token?grant_type=id_token', { provider: 'google', id_token: idToken, nonce }, null);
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
  const t = sess?.access;
  store(null);
  if (t) { try { await raw('POST', '/auth/v1/logout', undefined, t); } catch { /* ignore */ } }
}

// ---- profiles table: one row per profile, whole profile in `data` (same schema as the iOS app) ----
export async function loadProfiles(): Promise<any[]> {
  const t = await token();
  const { code, data } = await raw('GET', '/rest/v1/profiles?select=data&order=updated_at.asc', undefined, t);
  if (code !== 200 || !Array.isArray(data)) throw new AuthFail('other', 'HTTP ' + code);
  return data.map((r) => r.data).filter(Boolean);
}
export async function saveProfile(p: any) {
  const t = await token();
  const row = { id: String(p.id).toLowerCase(), data: p, updated_at: new Date().toISOString() };
  const { code, data } = await raw('POST', '/rest/v1/profiles', [row], t, { Prefer: 'resolution=merge-duplicates,return=minimal' });
  if (code >= 300) throw failure(code, data);
}
export async function removeProfile(id: string) {
  const t = await token();
  await raw('DELETE', `/rest/v1/profiles?id=eq.${String(id).toLowerCase()}`, undefined, t);
}
