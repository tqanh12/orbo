import './style.css';
import * as sb from './supabase';
import { $ } from './util';
import { boot, state, pull, select } from './store';
import { t, setLang } from './i18n';
import { I } from './ui';
import { loginView, pickerView } from './auth-views';
import { posterMenu, homeView, homeFilter, searchView, libraryView, profileView, settingsView, addonsView, detailView } from './views';

const app = $('#app')!;

function intro(): Promise<void> {
  if (sessionStorage.getItem('orbo.intro')) return Promise.resolve();
  sessionStorage.setItem('orbo.intro', '1');
  const el = document.createElement('div'); el.id = 'intro'; el.innerHTML = '<div class="orb"></div><div class="word">ORBO</div>';
  document.body.appendChild(el);
  return new Promise((res) => setTimeout(() => { el.classList.add('out'); setTimeout(() => el.remove(), 800); res(); }, 2300));
}

type Route = { name: string; params: string[] };
function route(): Route {
  const h = location.hash.replace(/^#\/?/, '').split('/');
  return { name: h[0] || 'home', params: h.slice(1) };
}

function shell() {
  app.innerHTML = `<div class="shell"><header class="bar" id="bar"><div class="row1"><div class="left" style="display:flex;align-items:center"><span class="brand">ORBO</span><nav class="desknav" id="dn"></nav></div><div class="acts"></div></div><div class="pills" id="pills"></div></header><main id="view"></main>
    <nav class="tabs" id="tabs">${[['home', I.home, 'home'], ['library', I.lib, 'library'], ['search', I.search, 'search'], ['profile', I.user, 'profile']].map(([k, ic, l]) => `<a class="tab" data-k="${k}" href="#/${k}">${ic}<span>${t(l)}</span></a>`).join('')}</nav></div>`;
  $('#dn')!.innerHTML = ['home', 'library', 'search', 'profile'].map((k) => `<a data-k="${k}" href="#/${k}">${t(k)}</a>`).join('');
}

let lastY = 0;
function bindScroll() {
  const bar = $('#bar')!;
  addEventListener('scroll', () => {
    const y = scrollY, d = y - lastY; lastY = y;
    bar.classList.toggle('solid', y > 60);
    if (y <= 10 || d < -6) bar.classList.remove('pillsHidden'); else if (d > 6) bar.classList.add('pillsHidden');
    bar.style.transform = d > 6 && y > 120 && route().name !== 'home' ? 'translateY(-110%)' : '';
    if (d < -6 || y <= 120) bar.style.transform = '';
  }, { passive: true });
}

async function render() {
  const r = route(), view = $('#view'); if (!view || !state.current) return;
  document.querySelectorAll('.scrim').forEach((x) => x.remove());
  window.scrollTo(0, 0); lastY = 0;
  const bar = $('#bar')!; bar.style.transform = ''; bar.classList.remove('solid', 'pillsHidden');
  const detail = r.name === 'title';
  bar.classList.toggle('hidden', detail); $('#tabs')!.classList.toggle('hidden', detail);
  document.querySelectorAll('.tab,.desknav a').forEach((a) => a.classList.toggle('on', (a as HTMLElement).dataset.k === r.name));
  const pills = $('#pills')!;
  if (r.name === 'home') {
    pills.innerHTML = [['series', t('series')], ['movie', t('films')]].map(([k, n]) => `<button class="pill ${homeFilter.get() === k ? 'on' : ''}" data-f="${k}">${n}</button>`).join('');
    pills.querySelectorAll<HTMLElement>('.pill').forEach((b) => (b.onclick = () => { homeFilter.set(homeFilter.get() === b.dataset.f ? null : b.dataset.f!); render(); }));
  } else pills.innerHTML = '';
  const map: Record<string, (el: HTMLElement, p: string[]) => unknown> = {
    home: (el) => homeView(el), search: (el) => searchView(el), library: (el) => libraryView(el), profile: (el) => profileView(el),
    settings: (el) => settingsView(el), addons: (el) => addonsView(el), title: (el, p) => detailView(el, p),
  };
  view.innerHTML = '';
  await (map[r.name] ?? map.home)(view, r.params);
}

async function start() {
  await boot();
  if (import.meta.env.DEV && location.search.includes('demo')) { // dev-only: skip auth, local profile (not shipped in production builds)
    const { OPENSUBTITLES } = await import('./addons');
    state.profiles = [{ id: 'DEMO', name: 'Demo', language: 'en', primarySub: 'en', preferredSubs: ['en'], addons: [OPENSUBTITLES], watchlist: [], favorites: [], history: [], pending: [], ratings: {}, avatar: 14, kid: false, kidMaxAge: 12, onlyReleased: true }];
    if (location.search.includes('demo=login')) { loginView(app, () => {}); return; }
    if (location.search.includes('demo=picker')) { await pickerView(app, () => {}); return; }
    await select('DEMO'); sessionStorage.setItem('orbo.intro', '1');
    shell(); bindScroll(); if (!location.hash || location.hash === '#/') location.hash = '#/home'; addEventListener('hashchange', render); render(); return;
  }
  if (!sb.configured()) { app.innerHTML = `<div class="center"><div class="card"><h1>ORBO</h1><p class="err">${t('setupMissing')}</p></div></div>`; return; }
  const linkType = await sb.adoptFromHash();
  const introDone = intro();
  let ok = sb.signedIn();
  if (ok) ok = (await sb.token()) !== null;
  if (ok) { try { await pull(); } catch { /* offline: pick again later */ } }
  await introDone;
  const afterLogin = async () => { await pull(); gate(); };
  const gate = async () => {
    const cur = state.current; // restored from sessionStorage (same tab) after a reload
    if (cur) { await select(cur.id); enter(); } else await pickerView(app, enter);
  };
  const enter = () => {
    shell(); bindScroll();
    if (!location.hash || location.hash === '#/') location.hash = '#/home';
    addEventListener('hashchange', render); render();
  };
  if (!ok) loginView(app, afterLogin); else { void linkType; await gate(); }
}
start();

if ('serviceWorker' in navigator && import.meta.env.PROD) addEventListener('load', () => navigator.serviceWorker.register('/sw.js').catch(() => {}));

// long-press / right-click on any poster opens the 3-option menu
{
  let timer: number | undefined, fired = false, sx = 0, sy = 0;
  const card = (e: Event) => (e.target as HTMLElement).closest?.('.card-p[data-id]') as HTMLElement | null;
  const refresh = () => dispatchEvent(new HashChangeEvent('hashchange'));
  addEventListener('touchstart', (e) => { const c = card(e); if (!c) return; fired = false; sx = e.touches[0].clientX; sy = e.touches[0].clientY; timer = window.setTimeout(() => { fired = true; try { navigator.vibrate?.(10); } catch { /* ignore */ } posterMenu(c, refresh); }, 500); }, { passive: true });
  addEventListener('touchmove', (e) => { if (Math.abs(e.touches[0].clientX - sx) > 8 || Math.abs(e.touches[0].clientY - sy) > 8) clearTimeout(timer); }, { passive: true });
  addEventListener('touchend', () => clearTimeout(timer), { passive: true });
  addEventListener('touchcancel', () => clearTimeout(timer), { passive: true });
  addEventListener('contextmenu', (e) => { const c = card(e); if (!c) return; e.preventDefault(); if (!fired) posterMenu(c, refresh); fired = false; });
  addEventListener('click', (e) => { if (fired && card(e)) { e.preventDefault(); e.stopPropagation(); fired = false; } }, true);
}
