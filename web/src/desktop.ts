// The Windows / Mac app (desktop/): this web app in a Tauri window. Only loaded when VITE_PLATFORM=desktop.
// Differences from the web and why: docs/APP_SPEC.md 19.
import * as sb from './supabase';
import * as addons from './addons';
import * as cinesense from './cinesense';
import * as config from './config';
import * as i18n from './i18n';
import * as logo from './logo';
import * as store from './store';
import * as trackers from './trackers';
import * as util from './util';
import { CINESENSE, SITE } from './config';
import { askExternalResume } from './extresume';
import { lang } from './i18n';
import { toast } from './util';
const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
// macOS 11 to 12.2: WebKit there has no randomUUID yet
(crypto as { randomUUID?: () => string }).randomUUID ??= () => { const b = crypto.getRandomValues(new Uint8Array(16)); b[6] = (b[6] & 15) | 64; b[8] = (b[8] & 63) | 128; return [...b].map((x, i) => ([4, 6, 8, 10].includes(i) ? '-' : '') + x.toString(16).padStart(2, '0')).join(''); };
/** The computer's system. */
export const OS: 'Windows' | 'Mac' | 'Linux' = /Mac/.test(navigator.userAgent) ? 'Mac' : /Linux/.test(navigator.userAgent) ? 'Linux' : 'Windows';
interface Tauri { core: { invoke<T>(cmd: string, args?: Record<string, unknown>): Promise<T> }; event: { listen(name: string, f: (e: { payload: any }) => void): Promise<unknown> } }
const T = () => (window as unknown as { __TAURI__: Tauri }).__TAURI__;
export const listen = <R>(name: string, f: (x: R) => void) => T().event.listen(name, (e) => f(e.payload as R));
export const invoke = <R>(cmd: string, args?: Record<string, unknown>) => T().core.invoke<R>(cmd, args);

/** Players found on this computer, then the browser. Filled before the first screen. */
export const desktopPlayers: [string, string][] = [['browser', 'Browser']];
export const openLink = (url: string) => { void invoke('open_link', { url }).catch((e) => toast(String(e))); };
export async function playIn(player: string, url: string, sub: string | undefined, start: number, title: string) {
  try { await invoke('play', { player, url, sub, start: Math.round(start), title }); } catch (e) { toast(tr('Không mở được player: ', 'Could not open the player: ') + e); }
}
/** The built-in player (desktop/player): a see-through frame over the film that libmpv draws in the window. It uses this page's modules, so account and lists exist once. */
let frame: Promise<HTMLIFrameElement> | null = null;
/** What the film screen's code (tv-common) also knows: asking the add-ons, ranking sources, debrid. */
export interface PlayerTools {
  collect(m: addons.Meta, vid: string, wait: number): Promise<addons.Stream[]>; order(l: addons.Stream[], prefs?: unknown, pick?: addons.SeriesPick | null): addons.Stream[]; lastLink(vid: string): string | undefined; seriesPick(m: addons.Meta): addons.SeriesPick | undefined;
  SERVICES: [string, string][]; debridKey(s: string): string | null; setDebridKey(s: string, k: string): void; verifyKey(s: string, k: string): Promise<string | null>; isPlaceholder(u: string): boolean; resolve(u: string, vid: string): Promise<string | null>;
}
export const playerTools = async (): Promise<PlayerTools> => ((await playerFrame()).contentWindow as any).orboTools;
/** Settings pages only the desktop app has (desk-settings.ts). */
export const deskPages: Record<string, (el: HTMLElement) => void> = {};
/** What the title page and the player tell the downloads (desk-downloads.ts). */
export const deskHooks: { recommended?(el: HTMLElement, live: () => boolean): Promise<void>; history?(el: HTMLElement): void; pin?(remove: boolean, done: () => void): void; corner?(el: HTMLElement): void; decorate?(el: HTMLElement, vid: string, start: (vid: string) => void): void; download?(m: addons.Meta, vid: string, st: addons.Stream): void; saved?(m: addons.Meta, vid: string): boolean; playing?(m: addons.Meta): void } = {};
function playerFrame() {
  const w = window as any; w.__orbo ??= { addons, cinesense, config, i18n, logo, store, supabase: sb, trackers, util };
  frame ??= new Promise((ok) => { const f = document.createElement('iframe'); f.id = 'orbo-player'; w.__orboPlayerReady = () => ok(f); f.src = '/player/index.html'; document.body.appendChild(f); });
  return frame;
}
export async function playHere(req: { meta: addons.Meta; vid: string; url: string; start: number; streams: addons.Stream[]; stream: addons.Stream | null; fallback: boolean }) {
  deskHooks.playing?.(req.meta); document.documentElement.classList.add('playing'); const f = await playerFrame();
  (f.contentWindow as any).orboPlay(req, innerWidth === screen.width && innerHeight === screen.height, () => { document.documentElement.classList.remove('playing'); window.focus(); setTimeout(() => window.dispatchEvent(new Event('orbo-hist')), 50); });
}
/** Subtitle file on disk for the player; '' = could not be fetched. */
export const fetchSub = (url: string, name: string, keepBold: boolean) => invoke<string>('fetch_sub', { url, name, keepBold }).catch(() => '');

/** An add-on without CORS headers: the app asks for the page (web: functions/px.ts). */
export const fetchJson = (url: string) => invoke<unknown>('fetch_json', { url }).catch(() => null);

// ---- Google sign-in in the system browser (Google refuses embedded windows); the browser comes back with orbo://auth?code=…
const b64 = (b: ArrayBuffer) => btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const PKCE = 'orbo.desk.pkce';
export async function googleInBrowser() {
  const verifier = b64(crypto.getRandomValues(new Uint8Array(48)).buffer), challenge = b64(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)));
  localStorage.setItem(PKCE, JSON.stringify({ verifier, at: Date.now() })); openLink(sb.googlePkceUrl('orbo://auth', challenge));
}
/** A link without a sign-in started here in the last 15 minutes is ignored: another site must not be able to sign this app in. */
async function takeAuth(): Promise<boolean> {
  const link = await invoke<string | null>('take_auth').catch(() => null); if (!link) return false;
  let saved: { verifier: string; at: number } | null = null; try { saved = JSON.parse(localStorage.getItem(PKCE) ?? 'null'); } catch { /* none */ }
  const code = new URL(link).searchParams.get('code'); if (!code || !saved || Date.now() - saved.at > 15 * 60_000) return false;
  localStorage.removeItem(PKCE);
  try { await sb.pkceSignIn(code, saved.verifier); return true; } catch (e) { toast(String((e as Error).message || e)); return false; }
}

/** Trakt only returns to the live site: use the same hand-over as Orbo TV (APP_SPEC 16.2), with the browser of this computer instead of a phone. */
export async function traktInBrowser(clientId: string, profile: string): Promise<{ access: string; refresh?: string; user?: string }> {
  const post = async (p: string, body: unknown) => { const r = await fetch(CINESENSE + p, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) }); return { code: r.status, j: await r.json().catch(() => ({})) }; };
  const s = (await post('/api/tv/start', { kind: 'trakt', device: OS === 'Windows' ? 'Windows PC' : OS, service: clientId, profile })).j; if (!s.code || !s.secret || !String(s.url).startsWith(SITE + '/')) throw new Error('Trakt');
  openLink(s.url); toast(tr('Đăng nhập Trakt trong trình duyệt vừa mở, rồi quay lại đây.', 'Sign in to Trakt in the browser that just opened, then come back here.'));
  for (const until = Date.now() + 10 * 60_000; Date.now() < until;) {
    await new Promise((r) => setTimeout(r, 3000)); const r = await post(`/api/tv/${s.code}/poll`, { secret: s.secret }).catch(() => null); if (r?.code === 404) break;
    if (r?.j?.status === 'done') return r.j.payload;
  }
  throw new Error(tr('Hết thời gian chờ Trakt', 'Trakt did not answer in time'));
}

/** The app's content policy refuses onload="…" / onerror="…" in the page (nothing an add-on sends may run as code), so pictures would stay hidden: do what those attributes say here. (On document: a picture's load event never reaches window.) */
function pictureHandlers() {
  document.addEventListener('load', (e) => { const i = e.target; if (!(i instanceof HTMLImageElement)) return; const a = i.getAttribute('onload'); if (!a) return; i.classList.add('ld'); if (a.includes("'has'")) i.parentElement?.classList.add('has'); }, true);
  document.addEventListener('error', (e) => {
    const i = e.target; if (!(i instanceof HTMLImageElement)) return; const a = i.getAttribute('onerror'); if (!a) return;
    if (a.includes('replaceWith')) { i.replaceWith(Object.assign(document.createElement('span'), { className: 'alogo aph', textContent: i.dataset.l ?? '' })); return; }
    const next = /this\.src='([^']+)'/.exec(a)?.[1]; if (next && !i.dataset.fb && i.src !== next) { i.dataset.fb = '1'; i.src = next; } else if (a.includes('remove()')) i.remove();
  }, true);
}

const CSS = `#orbo-player { position:fixed; inset:0; width:100%; height:100%; border:0; z-index:2147483000; display:none; background:transparent; }
html.playing, html.playing body { background:transparent !important; } html.playing body > * { visibility:hidden !important; } html.playing body > #orbo-player { display:block; visibility:visible !important; }`;
/** The web view refuses page notifications (Windows) or has none (Mac, Linux): the same interface over the system's own. Off until the person turns it on, as in a browser. */
class Notice {
  static get permission() { return localStorage.getItem('orbo.desk.notify') === '1' ? 'granted' : 'default'; }
  static async requestPermission() { localStorage.setItem('orbo.desk.notify', '1'); return 'granted'; }
  onclick: unknown = null; constructor(title: string, o?: { body?: string; data?: { href?: string } }) { void invoke('notify', { title, body: o?.body ?? '', href: o?.data?.href }).catch((e) => console.warn('[orbo] notify', e)); } close() { /* the system removes it */ }
}
export async function initDesktop() {
  // the offline copy (store.ts) may still hold Cinesense links with the address before 24/12/2026: only the host changes
  { const c = localStorage.getItem('orbo.profiles'), was = '"https://cinesense-eta.vercel.app'; if (c?.includes(was)) try { localStorage.setItem('orbo.profiles', c.split(was).join('"' + CINESENSE)); } catch { /* full */ } }
  Object.defineProperty(window, 'Notification', { value: Notice, configurable: true });
  document.head.appendChild(Object.assign(document.createElement('style'), { textContent: CSS }));
  pictureHandlers();
  document.documentElement.classList.add('app-desktop'); (await import('./desk-ui')).initDeskUi();
  addEventListener('keydown', (e) => { if (e.key === 'F11') { e.preventDefault(); void invoke('toggle_fullscreen'); } });
  addEventListener('contextmenu', (e) => { if (!(e.target as HTMLElement).closest?.('input,textarea')) e.preventDefault(); });   // no browser menu (Reload, Save as…)
  addEventListener('click', (e) => { const a = (e.target as HTMLElement).closest?.('a[target=_blank]') as HTMLAnchorElement | null; if (a) { e.preventDefault(); openLink(a.href); } });
  window.open = (u) => { if (u) openLink(new URL(String(u), location.href).href); return null; };
  const back = () => setTimeout(askExternalResume, 400); addEventListener('focus', back);
  try {
    void T().event.listen('player-closed', back); void T().event.listen('auth-link', () => { void takeAuth().then((ok) => { if (ok) { location.hash = '#/'; location.reload(); } }); });
    const l = await invoke<{ id: string; name: string }[]>('players'); desktopPlayers.unshift(...l.map((p): [string, string] => [p.id, p.name]));
    await takeAuth();
  } catch (e) { console.warn('[orbo] desktop bridge', e); }
}
