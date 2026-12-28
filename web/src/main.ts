import { askExternalResume } from './extresume';
import './style.css';
try { localStorage.removeItem('orbo.accent'); } catch { /* app colour option removed 18/12 */ }
import * as sb from './supabase';
import { $, esc, haptic, trimMemory } from './util';
import { boot, state, pull, pullOrSaved, select, refreshOnForeground } from './store';
import { t, setLang } from './i18n';
import { I, sheet } from './ui';
import { DESKTOP } from './config';
import { deskPages } from './desktop';
import { pendingTrakt } from './tracking';
import { pullTrackers } from './trackers';
import { personView } from './person';
import { scan, openNotices, unseen } from './notifier';
import { loginView, pickerView, preloadArt } from './auth-views';
import { logoInfo } from './logo';
import { applyPosterScale, warmHome, warmProfile, posterMenu, contMenu, setMenuAt, homeView, homeFilter, searchView, libraryView, profileView, settingsView, addonsView, detailView, catalogView } from './views';

const app = $('#app')!;

function intro(): Promise<void> {
  if (sessionStorage.getItem('orbo.intro')) return Promise.resolve();
  sessionStorage.setItem('orbo.intro', '1');
  void document.fonts?.load('100 96px OrboThin', 'ORBO'); // thin face for browsers without SF (Windows/Android): same ultra-light look as the app
  const el = document.createElement('div'); el.id = 'intro';
  el.innerHTML = `<div class="cv"><div class="ripple"></div><div class="orbw"><div class="glow"></div><div class="ball"></div><div class="rim"></div></div>
    <div class="wordrow"><span class="slot"></span><span class="lt">R</span><span class="lt">B</span><span class="lt">O</span></div></div>`;
  document.body.appendChild(el);
  const cv = el.querySelector<HTMLElement>('.cv')!;
  const fit = () => { cv.style.transform = `translate(-50%,-50%) scale(${Math.min(innerWidth * 0.96 / 600, innerHeight / 300, 1)})`; };
  fit(); addEventListener('resize', fit);
  const orbw = el.querySelector<HTMLElement>('.orbw')!, ripple = el.querySelector<HTMLElement>('.ripple')!, glow = el.querySelector<HTMLElement>('.glow')!;
  const slot = el.querySelector<HTMLElement>('.slot')!, lts = [...el.querySelectorAll<HTMLElement>('.lt')];
  const row = el.querySelector<HTMLElement>('.wordrow')!;
  const f = { fill: 'forwards' as const };
  orbw.animate([{ transform: 'scale(.03)' }, { transform: 'scale(1)' }], { delay: 300, duration: 1000, easing: 'cubic-bezier(.2,.8,.2,1)', ...f });
  orbw.animate([{ opacity: 0 }, { opacity: 1 }], { delay: 300, duration: 150, easing: 'ease-out', ...f });
  orbw.style.opacity = '0';
  glow.animate([{ opacity: 1 }, { opacity: .55 }], { delay: 1600, duration: 1300, direction: 'alternate', iterations: Infinity, easing: 'ease-in-out' });
  ripple.animate([{ transform: 'scale(1)', opacity: .7 }, { transform: 'scale(2.3)', opacity: 0 }], { delay: 1200, duration: 1000, easing: 'ease-out', ...f });
  // measure the real slot position (viewport rects, after fonts are ready) right before the orb moves, so Safari's own layout decides
  setTimeout(() => {
    const k = Math.min(innerWidth * 0.96 / 600, innerHeight / 300, 1);
    const o = orbw.getBoundingClientRect(), r = slot.getBoundingClientRect(); // orb is at scale 1 here
    const dx = ((r.left + r.width / 2) - (o.left + o.width / 2)) / k, dy = ((r.top + r.height / 2) - (o.top + o.height / 2)) / k;
    orbw.animate([{ transform: 'translate(0,0) scale(1)' }, { transform: `translate(${dx}px,${dy}px) scale(.514)` }], { duration: 900, easing: 'cubic-bezier(.6,0,.2,1)', ...f });
  }, 2000);
  lts.forEach((l, i) => l.animate([{ opacity: 0, transform: 'translateX(-14px)' }, { opacity: 1, transform: 'none' }], { delay: 2500 + i * 180, duration: 550, easing: 'ease-out', ...f }));
  lts.forEach((l) => (l.style.opacity = '0'));
  document.documentElement.classList.add('introOn');
  return new Promise((res) => { setTimeout(() => el.classList.add('out'), 4300); setTimeout(() => { el.remove(); document.documentElement.classList.remove('introOn'); res(); }, 4700); });
}

// we restore scroll ourselves (render()); the browser's own restore on back would paint the detail page at the old Home offset for a frame = the flash
try { history.scrollRestoration = 'manual'; } catch { /* ignore */ }

/** Diagnostic page (#/brandtest): the ORBO wordmark rendered 9 ways, to find which one is crisp on a real iPhone. */
function brandTest(): string {
  const v = (n: string, style: string, extra = '') => `<div style="display:flex;align-items:center;gap:14px;margin:0 0 18px"><span style="width:22px;color:#8FA6FF;font-size:13px">${n}</span><span style="color:#fff;font-size:22px;letter-spacing:.3em;font-family:-apple-system,system-ui,sans-serif;${style}">ORBO</span>${extra}</div>`;
  const svg = `<svg width="110" height="30" viewBox="0 0 110 30"><text x="0" y="23" fill="#fff" font-size="22" letter-spacing="6.6" font-family="-apple-system,system-ui,sans-serif" font-weight="300">ORBO</text></svg>`;
  const path = `<svg width="110" height="30" viewBox="0 0 110 30" fill="none" stroke="#fff" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><circle cx="9.5" cy="15" r="7.5"/><path d="M30 22V8h6a4.2 4.2 0 0 1 0 8.4H30M36 16.4l5 5.6"/><path d="M52 8v14h7a3.6 3.6 0 0 0 0-7.2H52M52 8h6a3.4 3.4 0 0 1 0 7"/><circle cx="90" cy="15" r="7.5"/></svg>`;
  return `<div class="page" style="padding-top:96px;background:#02030D"><p style="color:#8FA6FF;font-size:14px;margin:0 0 20px">Take a screenshot and tell me which numbers look sharp.</p>
    ${v('1', 'font-weight:300')}${v('2', 'font-weight:400')}${v('3', 'font-weight:200')}${v('4', 'font-weight:300;letter-spacing:0')}${v('5', 'font-weight:300;-webkit-font-smoothing:subpixel-antialiased;text-rendering:optimizeLegibility')}
    ${v('6', 'font-weight:300;transform:translateZ(0)')}${v('7', 'font-weight:300;will-change:transform')}
    <div style="display:flex;align-items:center;gap:14px;margin:0 0 18px"><span style="width:22px;color:#8FA6FF;font-size:13px">8</span>${svg}</div>
    <div style="display:flex;align-items:center;gap:14px;margin:0 0 18px"><span style="width:22px;color:#8FA6FF;font-size:13px">9</span>${path}</div>
    ${[['A fixed top', 'position:fixed;top:calc(var(--safe-t) + 8px);left:150px'], ['B fixed 100px', 'position:fixed;top:100px;left:150px'], ['C fixed 200px', 'position:fixed;top:200px;left:150px'], ['D absolute top', 'position:absolute;top:calc(var(--safe-t) + 8px);left:290px']].map(([n, st]) => `<div style="${st};z-index:40;display:flex;gap:8px;align-items:center"><span style="color:#8FA6FF;font-size:11px">${n}</span><span style="color:#fff;font-size:22px;letter-spacing:4px;font-weight:300">ORBO</span></div>`).join('')}
    <div style="position:fixed;left:16px;bottom:120px;display:flex;gap:14px;align-items:center"><span style="width:22px;color:#8FA6FF;font-size:13px">10</span><span style="color:#fff;font-size:22px;letter-spacing:.3em;font-weight:300;font-family:-apple-system,system-ui,sans-serif">ORBO</span><span style="color:#8FA6FF;font-size:12px">(fixed)</span></div></div>`;
}

type Route = { name: string; params: string[] };
function route(): Route {
  const h = location.hash.replace(/^#\/?/, '').split('/');
  return { name: h[0] || 'home', params: h.slice(1) };
}

function shell() {
  app.innerHTML = `<div class="shell"><div class="barglass" id="bglass"></div><span class="brandfix" id="bf">ORBO</span><header class="bar" id="bar"><div class="row1"><div class="left" style="display:flex;align-items:center"><span class="brand" style="visibility:hidden">ORBO</span><nav class="desknav" id="dn"></nav></div><button class="bell" id="bell" aria-label="${esc(t('notifications'))}">${I.bell}</button></div><div class="pills" id="pills"></div></header><main id="view"></main><div id="dview"></div>
    <nav class="tabs" id="tabs">${[['home', I.home, 'home'], ['library', I.lib, 'library'], ['search', I.search, 'search'], ['profile', I.user, 'profile']].map(([k, ic, l]) => `<a class="tab" data-k="${k}" href="#/${k}">${ic}<span>${t(l)}</span></a>`).join('')}</nav></div>`;
  $('#bell')!.onclick = openNotices; $('#bell')!.classList.toggle('new', unseen());
  $('#dn')!.innerHTML = ['home', 'library', 'search', 'profile'].map((k) => `<a data-k="${k}" href="#/${k}">${t(k)}</a>`).join('');
}

// iOS home-screen apps report dvh/lvh about one safe-area short (a dark strip under the intro and profile picker): size full-screen screens from the real innerHeight instead
/** iOS home-screen app: innerHeight can stop short of the physical screen bottom (a dark band under the picker/intro, seen on device); the full-screen
 *  screens use the screen's own height there. Other browsers keep innerHeight. */
const fullH = () => ((navigator as any).standalone === true && innerWidth < 700 ? Math.max(innerHeight, innerHeight > innerWidth ? screen.height : screen.width) : innerHeight);
function setVh() { document.documentElement.style.setProperty('--vh', fullH() + 'px'); setTabTop(); }
/** The tab bar is positioned from the TOP (innerHeight - its height - gap), not with `bottom`: in iOS home-screen mode the layout viewport's bottom edge
 *  moves by tens of points when a page changes (short pages), and a bottom-anchored fixed bar jumped with it; the top edge never does. */
let safeBPx = -1;
function setTabTop() {
  const t = document.getElementById('tabs'); if (!t) return;
  if (safeBPx < 0) { const d = document.createElement('div'); d.style.cssText = 'position:absolute;visibility:hidden;padding-bottom:env(safe-area-inset-bottom)'; document.body.appendChild(d); safeBPx = parseFloat(getComputedStyle(d).paddingBottom) || 0; d.remove(); }
  const h = t.offsetHeight || 62, gap = Math.max(8, safeBPx - 14);
  t.style.top = Math.round(innerHeight - h - gap) + 'px'; t.style.bottom = 'auto';
}
setVh(); addEventListener('resize', setVh); addEventListener('orientationchange', setVh); visualViewport?.addEventListener('resize', setVh);
let lastY = 0;
/** Glass header + ORBO wordmark exist only on Home (phones/iPad portrait). Other tabs drop it and their page title moves up to the wordmark's spot. Applies at every width (from 700px the tabs are the floating capsule, the bar holds no navigation). */
/** Desktop browser (wide + mouse): Netflix-PC layout, top navigation on every page. Never true on iPad/iPhone (touch = pointer:coarse). */
const deskMq = matchMedia(DESKTOP ? 'all' : '(min-width:1280px) and (pointer:fine) and (hover:hover)');
const syncDesk = () => document.documentElement.classList.toggle('desk', deskMq.matches);
syncDesk(); deskMq.addEventListener?.('change', () => { syncDesk(); setBarHidden(!barVisible()); });
const barVisible = () => route().name === 'home' || deskMq.matches;
function setBarHidden(h: boolean) {
  $('#bar')?.classList.toggle('hidden', h); $('#bf')?.classList.toggle('hidden', h); $('#bglass')?.classList.toggle('hidden', h);
  document.body.classList.toggle('nohdr', !barVisible());
}
function setBo(y: number) { document.documentElement.style.setProperty('--bo', String(Math.min(1, Math.max(0, y / 120)))); }
function syncBar() { const bar = $('#bar'); if (!bar) return; const y = scrollY; bar.classList.toggle('solid', y > 60); bar.classList.toggle('glassOn', y > 2); setBo(y); }
let curY = 0; // scroll position of the page on screen (saved when leaving it)
/** The ORBO wordmark is drawn by its own fixed element outside the header (the in-header copy is only a placeholder): on a home-screen iOS app text inside the header rendered soft, a standalone fixed element renders crisp. */
function syncBrand() {
  const bar = $('#bar'), ph = bar?.querySelector<HTMLElement>('.brand'), bf = $('#bf'); if (!bar || !ph || !bf) return;
  if (scrollY < 0) return; // rubber band at the top: keep the wordmark where it was, the bounce must not drag it along
  if (!bar.style.transform) { const r = ph.getBoundingClientRect(); bf.style.left = r.left + 'px'; bf.style.top = r.top + 'px'; }
  bf.style.transform = bar.style.transform;
}
function bindScroll() {
  const bar = $('#bar')!, glass = $('#bglass')!;
  new ResizeObserver(() => { document.documentElement.style.setProperty('--bh', bar.offsetHeight + 'px'); syncBrand(); }).observe(bar);
  addEventListener('resize', syncBrand); syncBrand();
  addEventListener('scroll', () => {
    const y = scrollY, d = y - lastY; lastY = y; curY = y;
    bar.classList.toggle('solid', y > 60); bar.classList.toggle('glassOn', y > 2); setBo(y);
    // Search/Library/Profile: the header (and the ORBO wordmark) stays perfectly still. Only Home collapses its pills on scroll.
    if (route().name !== 'home') { bar.classList.remove('pillsHidden'); bar.style.transform = ''; }
    else {
      if (y <= 10 || d < -6) bar.classList.remove('pillsHidden'); else if (d > 6) bar.classList.add('pillsHidden');
      bar.style.transform = '';
    }
    glass.style.transform = bar.style.transform; syncBrand();
  }, { passive: true });
}

// Pages of the tab routes stay alive while a detail page is open, so going back restores the page and scroll position (no reload).
let overlayOpen = false, underKey = '';
const kept = new Map<string, { f: DocumentFragment; y: number }>();
const KEEP = new Set(['home', 'search', 'library']);
/** Pages that open above the page they came from. */
const OVER = new Set(['title', 'person', 'company']);
const over = (el: HTMLElement, r: Route) => (r.name === 'title' ? detailView(el, r.params) : personView(el, r.name === 'company', r.params[0]));
let curKey = '';
async function render() {
  if (state.current) applyPosterScale();
  const r = route(), view = $('#view'); if (!view || !state.current) return;
  document.querySelectorAll('.scrim').forEach((x) => x.remove());
  const key = location.hash || '#/home', same = key === curKey;
  // Detail pages open as an overlay ABOVE the page they were opened from (Home/Search/Library stay in the DOM untouched):
  // going back just hides the overlay - nothing is re-attached, re-decoded or re-scrolled, so nothing can flash.
  const dview = $('#dview');
  if (dview && !OVER.has(r.name) && overlayOpen) {
    dview.innerHTML = ''; dview.classList.remove('on'); overlayOpen = false;
    if (key === underKey) { curKey = key; setBarHidden(!barVisible()); $('#tabs')!.classList.remove('hidden'); syncBar(); return; }
    kept.clear(); underKey = '';
  }
  if (dview && OVER.has(r.name) && (overlayOpen || DESKTOP || (curKey && KEEP.has(curKey.replace(/^#\/?/, '').split('/')[0] || 'home') && view.childNodes.length))) {
    if (!overlayOpen) underKey = curKey;
    overlayOpen = true; curKey = key;
    dview.classList.add('on'); dview.scrollTop = 0; dview.innerHTML = '<div id="dcard"></div>';
    // wide screens: the detail page is a centred card over the blurred Home, so the bars stay (blurred) behind it
    if (innerWidth < 700) { setBarHidden(true); $('#tabs')!.classList.add('hidden'); }
    dview.onclick = (e) => { if (e.target === dview && innerWidth >= 700) history.back(); };
    await over($('#dcard')!, r);
    return;
  }
  if (!same && curKey && KEEP.has(curKey.replace(/^#\/?/, '').split('/')[0] || 'home') && view.childNodes.length) {
    const f = document.createDocumentFragment(); while (view.firstChild) f.appendChild(view.firstChild); if (kept.size >= 6) kept.delete(kept.keys().next().value!); kept.set(curKey, { f, y: curY });
  }
  if (['settings', 'addons', 'profile'].includes(r.name)) kept.clear(); // these change data the kept pages were built from
  const back = !same && kept.get(key);
  curKey = key;
  if (back) {
    kept.delete(key); view.innerHTML = ''; view.appendChild(back.f);
    const bar0 = $('#bar')!; bar0.style.transform = ''; bar0.classList.remove('pillsHidden'); bar0.classList.toggle('solid', back.y > 60); setBo(back.y);
    setBarHidden(!barVisible()); $('#tabs')!.classList.remove('hidden');
    document.querySelectorAll('.tab,.desknav a').forEach((a) => a.classList.toggle('on', (a as HTMLElement).dataset.k === r.name));
    const pills0 = $('#pills')!;
    if (r.name === 'home') { pills0.innerHTML = [['series', t('series')], ['movie', t('films')]].map(([k, n]) => `<button class="pill ${homeFilter.get() === k ? 'on' : ''}" data-f="${k}">${n}</button>`).join(''); pills0.querySelectorAll<HTMLElement>('.pill').forEach((b) => (b.onclick = () => { homeFilter.set(homeFilter.get() === b.dataset.f ? null : b.dataset.f!); render(); })); } else pills0.innerHTML = '';
    window.scrollTo(0, back.y); lastY = back.y; curY = back.y; syncBar();   // right away (forces layout): no frame is painted at the top first
    requestAnimationFrame(() => { if (Math.abs(scrollY - back.y) > 2) window.scrollTo(0, back.y); syncBar(); });
    return;
  }
  window.scrollTo(0, 0); lastY = 0; curY = 0; setTabTop();
  const bar = $('#bar')!; bar.style.transform = ''; setBo(0); bar.classList.remove('solid', 'pillsHidden');
  const detail = OVER.has(r.name);
  setBarHidden(detail || !barVisible()); $('#tabs')!.classList.toggle('hidden', detail); setTabTop();
  document.querySelectorAll('.tab,.desknav a').forEach((a) => a.classList.toggle('on', (a as HTMLElement).dataset.k === r.name));
  const pills = $('#pills')!;
  if (r.name === 'home') {
    pills.innerHTML = [['series', t('series')], ['movie', t('films')]].map(([k, n]) => `<button class="pill ${homeFilter.get() === k ? 'on' : ''}" data-f="${k}">${n}</button>`).join('');
    pills.querySelectorAll<HTMLElement>('.pill').forEach((b) => (b.onclick = () => { homeFilter.set(homeFilter.get() === b.dataset.f ? null : b.dataset.f!); render(); }));
  } else pills.innerHTML = '';
  const map: Record<string, (el: HTMLElement, p: string[]) => unknown> = {
    home: (el) => homeView(el), search: (el) => searchView(el), library: (el) => libraryView(el), profile: (el, p) => profileView(el, p),
    brandtest: (el) => { el.innerHTML = brandTest(); }, settings: (el, p) => settingsView(el, p), addons: (el) => addonsView(el), title: (el) => over(el, r), person: (el) => over(el, r), company: (el) => over(el, r), catalog: (el, p) => catalogView(el, p),
  };
  view.innerHTML = '';
  await (map[r.name] ?? (DESKTOP && !state.current.kid ? deskPages[r.name] : undefined) ?? map.home)(view, r.params);
}

// the moment a finger lands on a poster, its detail data starts loading (cached for 7 days), so the page opens already filled
const touched = new Set<string>();
addEventListener('touchstart', (e) => {
  const c = (e.target as HTMLElement | null)?.closest?.('.card-p') as HTMLElement | null; if (!c || !c.dataset.id || touched.has(c.dataset.id)) return;
  touched.add(c.dataset.id); void import('./addons').then((A) => A.meta(state.addons, c.dataset.type!, c.dataset.id!));
}, { passive: true });

async function start() {
  if (DESKTOP) await (await import('./desktop')).initDesktop();
  await boot();
  if (import.meta.env.DEV && location.search.includes('demo')) { // dev-only: skip auth, local profile (not shipped in production builds)
    const { OPENSUBTITLES } = await import('./addons');
    state.profiles = [{ id: 'DEMO', name: 'Demo', language: 'en', primarySub: 'en', preferredSubs: ['en'], addons: [OPENSUBTITLES], watchlist: [], favorites: [], history: [], pending: [], ratings: {}, avatar: 14, kid: false, kidMaxAge: 12, onlyReleased: true }];
    if (location.search.includes('demo=login')) { loginView(app, () => {}); return; }
    if (location.search.includes('demo=picker')) { await pickerView(app, () => {}); return; }
    await select('DEMO'); sessionStorage.setItem('orbo.intro', '1');
    shell(); bindScroll(); setTabTop(); if (!location.hash || location.hash === '#/') location.hash = '#/home'; addEventListener('hashchange', onHash); render(); return;
  }
  if (!sb.configured()) { app.innerHTML = `<div class="center"><div class="card"><h1>ORBO</h1><p class="err">${t('setupMissing')}</p></div></div>`; return; }
  const linkType = await sb.adoptFromHash();
  const introDone = intro();
  // everything that does not depend on the chosen profile loads while the intro plays
  void preloadArt(); warmHome();
  let ok = sb.signedIn();
  if (ok) ok = (await sb.token()) !== null;
  if (ok) await pullOrSaved(() => { if (state.current) { applyPosterScale(); dispatchEvent(new HashChangeEvent('hashchange')); } });
  if (ok) { const last = state.profiles.find((x) => x.id === localStorage.getItem('orbo.last')); if (last) warmProfile(last as any); }
  await introDone;
  const afterLogin = async () => { await pull(); gate(); };
  const gate = async () => {
    const cur = state.current; // restored from sessionStorage (same tab) after a reload
    if (cur) { await select(cur.id); enter(); } else await pickerView(app, enter);
  };
  const enter = () => {
    shell(); bindScroll(); setTabTop();
    if (pendingTrakt) location.hash = '#/settings/tracking'; else if (!location.hash || location.hash === '#/') location.hash = '#/home';
    addEventListener('hashchange', onHash); render();
    void syncTrackers(); setTimeout(() => void scan(), 8000);
  };
  if (!ok) loginView(app, afterLogin); else { void linkType; await gate(); }
}
start();

addEventListener('orbo-notif', () => $('#bell')?.classList.toggle('new', unseen()));
/** Trakt / Simkl -> Continue watching (throttled 15 min per service); Home redraws only when history changed. */
// the detail page is built only after the poster zoom has finished (smooth zoom; its data is prefetched on touchstart)
function onHash() { if (document.querySelector('.zghost')) setTimeout(render, 380); else render(); }   // nothing heavy runs on the main thread while the poster zoom (380 ms, compositor only) is playing
async function syncTrackers() { if (state.current && state.current.id !== 'DEMO' && (await pullTrackers()) && location.hash.startsWith('#/home')) dispatchEvent(new HashChangeEvent('hashchange')); }
document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') setTimeout(askExternalResume, 400); else trimMemory(); });
setTimeout(askExternalResume, 2500);
document.addEventListener('visibilitychange', async () => {
  if (document.visibilityState !== 'visible') return;
  // changes made on another device (add-on order, settings…) show without a reload (APP_SPEC 9.11)
  if (state.current && state.current.id !== 'DEMO' && await refreshOnForeground().catch(() => false)) { applyPosterScale(); dispatchEvent(new HashChangeEvent('hashchange')); }
  void syncTrackers(); setTimeout(() => void scan(), 8000);
});

declare const __BUILD__: string;
// a home-screen app resumed from the background keeps running its old JS: when a newer build is live, reload once
if (import.meta.env.PROD) document.addEventListener('visibilitychange', async () => {
  if (document.visibilityState !== 'visible') return;
  try { const r = await fetch('/version.json?' + Date.now(), { cache: 'no-store' }); const j = await r.json(); if (j.build && j.build !== __BUILD__) location.reload(); } catch {}
});
if ('serviceWorker' in navigator && import.meta.env.PROD && !DESKTOP) addEventListener('load', () => navigator.serviceWorker.register('/sw.js').catch(() => {}));

// long-press / right-click on any poster opens the 3-option menu
{
  let timer: number | undefined, fired = false, sx = 0, sy = 0;
  const card = (e: Event) => (e.target as HTMLElement).closest?.('.card-p[data-id]') as HTMLElement | null;
  const refresh = () => dispatchEvent(new HashChangeEvent('hashchange'));
  addEventListener('touchstart', (e) => { const c = card(e); if (!c) return; fired = false; sx = e.touches[0].clientX; sy = e.touches[0].clientY; timer = window.setTimeout(() => { fired = true; setMenuAt(sx, sy); try { navigator.vibrate?.(10); } catch { /* ignore */ } if (c.closest('.cw')) contMenu(c, refresh); else posterMenu(c, refresh); }, 500); }, { passive: true });
  addEventListener('touchmove', (e) => { if (Math.abs(e.touches[0].clientX - sx) > 8 || Math.abs(e.touches[0].clientY - sy) > 8) clearTimeout(timer); }, { passive: true });
  addEventListener('touchend', () => clearTimeout(timer), { passive: true });
  addEventListener('touchcancel', () => clearTimeout(timer), { passive: true });
  addEventListener('click', (e) => { const b = (e.target as HTMLElement).closest?.('.cwact [data-more], .cwdots[data-more]') as HTMLElement | null; if (!b) return; e.preventDefault(); e.stopPropagation(); if (b.matches('.cwdots')) { const r = b.getBoundingClientRect(); setMenuAt(r.right - 250, r.bottom + 6); } contMenu(b.closest('.cw') as HTMLElement, refresh); });
  addEventListener('contextmenu', (e) => { const c = card(e); if (!c) return; e.preventDefault(); if (!fired) { setMenuAt((e as MouseEvent).clientX, (e as MouseEvent).clientY); if (c.closest('.cw')) contMenu(c, refresh); else posterMenu(c, refresh); } fired = false; });
  addEventListener('click', (e) => { if (fired && card(e)) { e.preventDefault(); e.stopPropagation(); fired = false; } }, true);
}

// Native <select> pickers render as a huge blurred oval on iPad (home-screen mode). Replace them with our own sheet everywhere.
{
  const stop = (e: Event) => { const s = (e.target as HTMLElement).closest?.('select'); if (s) e.preventDefault(); };
  document.addEventListener('mousedown', stop, true);
  document.addEventListener('touchstart', stop, { capture: true, passive: false });
  document.addEventListener('click', (e) => {
    // Any settings row that holds a select opens it from anywhere on the row (the select itself is a tiny target).
    const row = (e.target as HTMLElement).closest?.('.item, .nplang, .npplus');
    const sel = ((e.target as HTMLElement).closest?.('select') ?? row?.querySelector('select')) as HTMLSelectElement | null; if (!sel) return;
    e.preventDefault(); e.stopPropagation(); sel.blur();
    const opts = [...sel.options].filter((o) => o.value !== '' || o.text !== '');
    const s = sheet(`<div class="pickl">${opts.map((o, i) => `<button class="item" data-i="${i}"><span>${esc(o.text)}</span>${o.index === sel.selectedIndex ? '<span class="v">✓</span>' : ''}</button>`).join('')}</div>`);
    s.querySelectorAll<HTMLElement>('[data-i]').forEach((b) => b.onclick = () => { sel.selectedIndex = opts[+b.dataset.i!].index; sel.dispatchEvent(new Event('change', { bubbles: true })); (s as any).close(); });
  }, true);
}

addEventListener('keydown', (e) => { if (e.key === 'Escape' && innerWidth >= 700 && document.querySelector('#dview.on') && !document.querySelector('.scrim')) history.back(); });

/** Desktop (mouse) only: ‹ › buttons on every horizontal row, since scrollbars are hidden and a wheel only scrolls vertically. */
function rowArrows() {
  if (!document.documentElement.classList.contains('desk')) return;
  document.querySelectorAll<HTMLElement>(DESKTOP ? 'section > .strip, section > .gstrip, section > .gelist' : 'section > .strip').forEach((strip) => {
    const sec = strip.parentElement as HTMLElement; if (sec.dataset.arrows) return; sec.dataset.arrows = '1';
    const mk = (cls: string, path: string) => { const b = document.createElement('button'); b.className = 'rarrow ' + cls; b.setAttribute('aria-label', cls === 'l' ? 'Previous' : 'Next'); b.innerHTML = `<svg viewBox="0 0 24 48" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="${path}"/></svg>`; sec.appendChild(b); return b; };
    const l = mk('l', 'M17 6 5 24l12 18'), r = mk('r', 'M7 6l12 18L7 42');
    const upd = () => { l.classList.toggle('off', strip.scrollLeft < 8); r.classList.toggle('off', strip.scrollLeft + strip.clientWidth >= strip.scrollWidth - 8); };
    const go = (dir: number) => strip.scrollBy({ left: dir * Math.max(300, strip.clientWidth * 0.85), behavior: 'smooth' });
    l.onclick = () => go(-1); r.onclick = () => go(1);
    // click-and-drag with the mouse (touch keeps its native swipe)
    let down = false, moved = false, sx = 0, sl = 0;
    strip.addEventListener('mousedown', (e) => { if (e.button !== 0) return; down = true; moved = false; sx = e.clientX; sl = strip.scrollLeft; });
    addEventListener('mousemove', (e) => { if (!down) return; const dx = e.clientX - sx; if (!moved && Math.abs(dx) > 5) { moved = true; strip.classList.add('dragging'); } if (moved) { strip.scrollLeft = sl - dx; e.preventDefault(); } });
    addEventListener('mouseup', () => { if (!down) return; down = false; if (moved) { strip.classList.remove('dragging'); const stop = (ev: Event) => { ev.preventDefault(); ev.stopPropagation(); }; strip.addEventListener('click', stop, { capture: true, once: true }); setTimeout(() => strip.removeEventListener('click', stop, true), 0); } });
    strip.addEventListener('dragstart', (e) => e.preventDefault());
    strip.addEventListener('scroll', upd, { passive: true }); new ResizeObserver(upd).observe(strip); upd();
  });
}
new MutationObserver(() => rowArrows()).observe(document.getElementById('app') ?? document.body, { childList: true, subtree: true });
rowArrows();

// a title logo that fails to load shows the title as text instead of an empty or broken box
document.addEventListener('error', (e) => {
  const t = e.target;
  if (t instanceof HTMLImageElement && t.classList.contains('logo')) { const h = document.createElement('h2'); h.textContent = t.alt; t.replaceWith(h); }
}, true);
// TEMPORARY diagnostic (remove next deploy): which logo file the title page really draws, to find the white-block bug on iPad.
// Tap the green line: 1st tap = draw the ORIGINAL file with no processing, 2nd = processed but without the white tint, 3rd = normal.
{
  let mode = 0, last: HTMLImageElement | null = null, drawn = '';
  const bar = () => { let d = document.getElementById('logodiag'); if (!d) { d = document.createElement('div'); d.id = 'logodiag'; d.style.cssText = 'position:fixed;left:6px;bottom:90px;z-index:99999;font:10px monospace;color:#0f0;background:rgba(0,0,0,.8);padding:4px 6px;max-width:90vw;word-break:break-all'; document.body.appendChild(d); } return d; };
  const show = () => { const t = last; if (!t) return; const info = logoInfo.get(drawn); const r = t.getBoundingClientRect();
    bar().textContent = `[${['normal', 'ORIGINAL file', 'no white tint'][mode]}] ${(info?.src ?? 'no info, ' + drawn.slice(0, 30)).slice(-72)} dark=${info?.dark} nat ${t.naturalWidth}x${t.naturalHeight} shown ${Math.round(r.width)}x${Math.round(r.height)} data ${drawn.length} (tap to switch)`; };
  document.addEventListener('load', (e) => {
    const t = e.target; if (!(t instanceof HTMLImageElement) || !t.classList.contains('logo')) return;
    if (t !== last || (mode === 0 && t.src !== drawn)) { last = t; drawn = t.src; mode = 0; }
    show();
  }, true);
  document.addEventListener('click', (e) => {
    const d = document.getElementById('logodiag'); if (!d || e.target !== d) return;
    const t = last; if (!t) return; mode = (mode + 1) % 3; const info = logoInfo.get(drawn);
    if (mode === 1 && info) { t.classList.remove('dark'); t.src = info.src; } else if (mode === 2) { t.classList.remove('dark'); if (t.src !== drawn) t.src = drawn; } else { if (t.src !== drawn) t.src = drawn; if (info?.dark) t.classList.add('dark'); }
    setTimeout(show, 400);
  }, true);
}
