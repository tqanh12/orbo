// Phone side of the Orbo TV QR flows (Android TV / Apple TV). The TV shows a QR to
// /tv.html?c=CODE; this page either approves an Orbo login (the server mints the TV its
// own session) or hands the TV a value that is painful to type with a remote.
// Server: Cinesense /api/tv/* (src/tvpair.js). Spec: docs/APP_SPEC.md 16.
import * as sb from './supabase';
import { CINESENSE } from './config';

const vi = (navigator.language || '').toLowerCase().startsWith('vi');
const T = (v: string, e: string) => (vi ? v : e);
const app = document.getElementById('app')!;
const q = new URLSearchParams(location.search);
const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]!));
const TRAKT_KEY = 'orbo.tvtrakt';

type Pair = { kind: 'login' | 'trakt' | 'mdblist' | 'addon' | 'debrid'; status: string; meta: Record<string, string> };

function view(html: string) { app.innerHTML = `<img class="logo" src="/icon-192.png" alt="">${html}`; }
function done(msg: string) { view(`<div class="ok">✓</div><h1>${esc(msg)}</h1><p>${T('Bạn có thể đóng trang này.', 'You can close this page.')}</p>`); }
function fail(msg: string) { view(`<h1>${T('Không dùng được mã này', 'This code does not work')}</h1><p>${esc(msg)}</p><p>${T('Mở lại mã QR mới trên TV.', 'Show a new QR code on the TV.')}</p>`); }

async function approve(code: string, payload?: unknown, bearer?: string) {
  const h: Record<string, string> = { 'Content-Type': 'application/json' };
  if (bearer) h.Authorization = 'Bearer ' + bearer;
  const r = await fetch(`${CINESENSE}/api/tv/${code}/approve`, { method: 'POST', headers: h, body: JSON.stringify(payload === undefined ? {} : { payload }) });
  const j: any = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j.error || 'HTTP ' + r.status);
}

function busy(btn: HTMLButtonElement, on: boolean) { btn.disabled = on; }

function login(code: string) {
  const who = sb.signedIn() ? sb.email() : '';
  if (who) {
    view(`<h1>${T('Đăng nhập Orbo trên TV?', 'Sign in to Orbo on your TV?')}</h1><p>${T('Tài khoản', 'Account')}: <b>${esc(who)}</b></p><div class="code">${esc(code)}</div>
      <button id="go">${T('Đăng nhập TV', 'Sign in TV')}</button><button class="ghost" id="other">${T('Dùng tài khoản khác', 'Use another account')}</button><div class="err" id="err"></div>`);
    const go = document.getElementById('go') as HTMLButtonElement;
    go.onclick = async () => {
      busy(go, true);
      try { const t = await sb.token(); if (!t) throw new Error(T('Phiên đăng nhập hết hạn', 'Session expired')); await approve(code, undefined, t); done(T('TV đã đăng nhập', 'Your TV is signed in')); }
      catch (e: any) { document.getElementById('err')!.textContent = e.message; busy(go, false); }
    };
    document.getElementById('other')!.onclick = async () => { await sb.signOut(); login(code); };
    return;
  }
  view(`<h1>${T('Đăng nhập Orbo trên TV', 'Sign in to Orbo on your TV')}</h1><div class="code">${esc(code)}</div>
    <input id="em" type="email" autocomplete="email" placeholder="Email"><input id="pw" type="password" autocomplete="current-password" placeholder="${T('Mật khẩu', 'Password')}">
    <button id="go">${T('Đăng nhập', 'Sign in')}</button><div class="err" id="err"></div>
    <p>${T('Dùng Google? Đăng nhập ở', 'Using Google? Sign in at')} <a href="/" target="_blank">orbo-tv.pages.dev</a> ${T('rồi mở lại trang này.', 'then reopen this page.')}</p>`);
  const go = document.getElementById('go') as HTMLButtonElement;
  go.onclick = async () => {
    const em = (document.getElementById('em') as HTMLInputElement).value.trim(), pw = (document.getElementById('pw') as HTMLInputElement).value;
    busy(go, true);
    try { await sb.signIn(em, pw); login(code); }
    catch (e: any) { document.getElementById('err')!.textContent = e?.kind === 'invalid' ? T('Sai email hoặc mật khẩu', 'Wrong email or password') : (e.message || 'Error'); busy(go, false); }
  };
}

function b64url(b: Uint8Array) { return btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); }
const traktRedirect = () => location.origin + '/trakt/callback';   // the one https redirect registered for Orbo's Trakt app; trakt/callback/index.html sends it back to the root

async function trakt(code: string, p: Pair) {
  const back = q.get('code') && q.get('state') ? { c: q.get('code')!, s: q.get('state')! } : null;
  let saved: any = null; try { saved = JSON.parse(sessionStorage.getItem(TRAKT_KEY) || 'null'); } catch { /* none */ }
  if (back && saved && saved.state === back.s) {
    sessionStorage.removeItem(TRAKT_KEY);
    view(`<h1>Trakt…</h1>`);
    try {
      const r = await fetch('https://api.trakt.tv/oauth/token', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ code: back.c, client_id: saved.cid, redirect_uri: traktRedirect(), grant_type: 'authorization_code', code_verifier: saved.verifier }) });
      const j: any = await r.json().catch(() => ({}));
      if (!r.ok || !j.access_token) throw new Error(j.error_description || 'Trakt ' + r.status);
      let user: string | null = null;
      try { const u = await fetch('https://api.trakt.tv/users/settings', { headers: { 'trakt-api-version': '2', 'trakt-api-key': saved.cid, Authorization: 'Bearer ' + j.access_token } }); user = (await u.json())?.user?.username ?? null; } catch { /* optional */ }
      await approve(saved.pair, { access: j.access_token, refresh: j.refresh_token ?? null, user });
      done(T('Đã kết nối Trakt với TV', 'Trakt is linked to your TV'));
    } catch (e: any) { fail(e.message); }
    return;
  }
  const cid = p.meta.service;
  if (!cid) return fail('Trakt client id?');
  view(`<h1>${T('Kết nối Trakt cho TV', 'Link Trakt to your TV')}</h1>${p.meta.profile ? `<p>Profile: <b>${esc(p.meta.profile)}</b></p>` : ''}<button id="go">${T('Đăng nhập Trakt', 'Sign in with Trakt')}</button>`);
  document.getElementById('go')!.onclick = async () => {
    const verifier = b64url(crypto.getRandomValues(new Uint8Array(48)));
    const challenge = b64url(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))));
    const state = b64url(crypto.getRandomValues(new Uint8Array(12)));
    sessionStorage.setItem(TRAKT_KEY, JSON.stringify({ pair: code, cid, verifier, state }));
    location.href = `https://trakt.tv/oauth/authorize?response_type=code&client_id=${encodeURIComponent(cid)}&redirect_uri=${encodeURIComponent(traktRedirect())}&state=${state}&code_challenge=${challenge}&code_challenge_method=S256`;
  };
}

function field(code: string, p: Pair) {
  const k = p.kind;
  const title = k === 'mdblist' ? T('Nhập API key MDBList cho TV', 'MDBList API key for your TV') : k === 'addon' ? T('Thêm add-on vào TV', 'Add an add-on to your TV') : T('Nhập key debrid cho TV', 'Debrid key for your TV');
  const svc = k === 'debrid' ? `<select id="svc"><option value="torbox">TorBox</option><option value="rd">Real-Debrid</option><option value="ad">AllDebrid</option><option value="pm">Premiumize</option></select>` : '';
  const hint = k === 'mdblist' ? `<p><a href="https://mdblist.com/preferences/" target="_blank">mdblist.com/preferences</a> → API key</p>` : k === 'addon' ? `<p>${T('Dán link manifest.json (hoặc stremio://).', 'Paste the manifest.json link (or stremio://).')}</p>` : '';
  view(`<h1>${title}</h1>${p.meta.profile ? `<p>Profile: <b>${esc(p.meta.profile)}</b></p>` : ''}${hint}${svc}<input id="v" autocomplete="off" autocapitalize="off" spellcheck="false" placeholder="${k === 'addon' ? 'https://…/manifest.json' : 'API key'}"><button id="go">${T('Gửi sang TV', 'Send to TV')}</button><div class="err" id="err"></div>`);
  if (k === 'debrid' && p.meta.service) (document.getElementById('svc') as HTMLSelectElement).value = p.meta.service;
  const go = document.getElementById('go') as HTMLButtonElement;
  go.onclick = async () => {
    let v = (document.getElementById('v') as HTMLInputElement).value.trim();
    if (!v) return;
    if (k === 'addon') v = v.replace(/^stremio:\/\//, 'https://');
    const payload = k === 'debrid' ? { service: (document.getElementById('svc') as HTMLSelectElement).value, key: v } : k === 'addon' ? { url: v } : { key: v };
    busy(go, true);
    try { await approve(code, payload); done(T('Đã gửi sang TV', 'Sent to your TV')); }
    catch (e: any) { document.getElementById('err')!.textContent = e.message; busy(go, false); }
  };
}

async function main() {
  let code = (q.get('c') || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (!code && q.get('state')) { try { code = JSON.parse(sessionStorage.getItem(TRAKT_KEY) || 'null')?.pair || ''; } catch { /* none */ } }
  if (!code) {
    view(`<h1>Orbo TV</h1><p>${T('Nhập mã hiện trên TV', 'Enter the code shown on your TV')}</p><input id="c" autocapitalize="characters" maxlength="9"><button id="go">OK</button>`);
    document.getElementById('go')!.onclick = () => { const c = (document.getElementById('c') as HTMLInputElement).value; location.search = '?c=' + encodeURIComponent(c); };
    return;
  }
  const r = await fetch(`${CINESENSE}/api/tv/${code}`).catch(() => null);
  if (!r || !r.ok) return fail(T('Mã đã hết hạn hoặc không đúng.', 'The code expired or is wrong.'));
  const p: Pair = await r.json();
  if (p.status !== 'pending') return fail(T('Mã này đã được dùng.', 'This code was already used.'));
  if (p.kind === 'login') return login(code);
  if (p.kind === 'trakt') return trakt(code, p);
  return field(code, p);
}
void main();
