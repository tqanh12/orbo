// The film screen of the TV apps on a computer: the same screen and rules, plus mouse, window and volume (docs/APP_SPEC.md 19.4).
import '../../tv-common/src/style.css';
import './desk.css';
import { h, toast, tr } from '../../tv-common/src/dom';
import { initKeys, topLayer, layerCount } from '../../tv-common/src/focus';
import { openPlayer, type PlayReq } from '../../tv-common/src/playerui';
import { engine, whenClosed, whenShape } from './engine';
import { castBack, castIcon, castMenu, castOnOpen, casting } from './cast';
import * as data from '../../tv-common/src/data';
import * as debrid from '../../tv-common/src/debrid';

const T = (parent as any).__TAURI__, stage = document.getElementById('stage')!, root = document.documentElement;
/** The 1920x1080 stage keeps its proportions; what a wider or taller window has more is added to the stage. */
const fit = () => { const k = Math.min(innerWidth / 1920, innerHeight / 1080); if (!k) return; stage.style.transform = `scale(${k})`; root.style.setProperty('--w', innerWidth / k + 'px'); root.style.setProperty('--h', innerHeight / k + 'px'); root.style.setProperty('--pz', String(0.55 / Math.min(1, k))); place(); shape(); };   // --pz: popups keep their size in a small window
/** The panels of the TV screen are small popups here, above the button that opened them. */
const POPUP = '.speedp,.panel,.subp'; let opener: HTMLElement | null = null;
function place() {
  const p = document.querySelector<HTMLElement>(POPUP), b = opener?.isConnected ? opener.getBoundingClientRect() : null; if (!p || !b) return;
  const r = p.getBoundingClientRect(), gap = Math.max(12, innerWidth * 0.02), x = Math.max(gap, Math.min(innerWidth - gap - r.width, b.left + b.width / 2 - r.width / 2));
  p.style.left = x * (stage.offsetWidth / stage.getBoundingClientRect().width) + 'px';   // real pixels -> those of the scaled stage. The popup is scaled, not zoomed: older WebKit (Safari, Linux) measures zoomed elements in other pixels than the mouse
}
new MutationObserver((l) => { const pl = stage.querySelector('.pl'); pl?.classList.toggle('pan', !!pl.querySelector('.shd,.subp')); if (l.some((m) => [...m.addedNodes].some((n) => n instanceof HTMLElement && (n.matches(POPUP) || n.querySelector(POPUP))))) place(); }).observe(stage, { childList: true, subtree: true });
/** A picture as wide as the window has no black bars: the zoom button would do nothing, so it is not there. */
function shape() { const a = engine()?.aspect; root.classList.toggle('nofill', !!a && Math.abs(a / (innerWidth / innerHeight) - 1) < 0.01); }
whenShape(shape); fit();
// this page is made while its frame is hidden and has no size; WebKit does not always send `resize` when the frame appears, and then nothing of the player showed or took the mouse
addEventListener('resize', fit); new ResizeObserver(fit).observe(root);

/** Subtitle hosts and film servers rarely let a page read them: ask the app when the page itself may not. */
const native = window.fetch.bind(window);
window.fetch = async (input, init) => {
  const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url, get = !init?.method || init.method === 'GET';
  if (/^https:\/\/(api\.torbox\.app|api\.real-debrid\.com|api\.alldebrid\.com|www\.premiumize\.me)\//.test(url)) {   // the user's debrid service answers apps, not pages
    const b = new Uint8Array(await T.core.invoke('fetch_api', { method: init?.method ?? 'GET', url, auth: new Headers(init?.headers).get('authorization') ?? '', body: String(init?.body ?? '') })), nl = b.indexOf(10);
    return new Response(b.subarray(nl + 1), { status: +new TextDecoder().decode(b.subarray(0, nl)) });
  }
  const own = /^orbo-file:/.test(url), range = new Headers(init?.headers).get('range') ?? '';
  try { if (range || own) throw new TypeError('range'); return await native(input, init); } catch (e) {   // Content-Range is hidden from a page even where it may read the file
    if (!get || !/^(https?|orbo-file):/i.test(url) || init?.signal?.aborted) throw e;
    const b = new Uint8Array(await T.core.invoke('fetch_part', { url, range })), nl = b.indexOf(10), [status, ...cr] = new TextDecoder().decode(b.subarray(0, nl)).split(' ');
    return new Response(b.subarray(nl + 1), { status: +status, headers: cr[0] ? { 'content-range': cr.join(' ') } : {} });
  }
};

const fullscreen = () => { void T.core.invoke('toggle_fullscreen').then((on: boolean) => { full = on; draw(); }).catch(() => {}); };
let full = false, vol = Math.min(100, Math.max(0, +(localStorage.getItem('orbo.volume') ?? 100))), muted = false, volB: HTMLElement | null = null, fsB: HTMLElement | null = null, bar: HTMLInputElement | null = null;
const svg = (d: string) => { const s = h('i.ic'); s.innerHTML = `<svg viewBox="0 0 24 24"><path d="${d}"/></svg>`; return s; };
const ON = 'M4 9v6h4l5 5V4L8 9H4zm12.5 3A4.5 4.5 0 0 0 14 8v8a4.5 4.5 0 0 0 2.5-4zM14 3.2v2.1a7 7 0 0 1 0 13.4v2.1a9 9 0 0 0 0-17.6z', OFF = 'M4 9v6h4l5 5V4L8 9H4zm17 .4L19.6 8 17 10.600 14.400 8 13 9.400 15.600 12 13 14.600 14.400 16 17 13.400 19.600 16 21 14.600 18.400 12z', IN = 'M5 5h6v2H7v4H5V5zm8 12h4v-4h2v6h-6v-2z', OUT = 'M9 5h2v6H5V9h4V5zm4 8h6v2h-4v4h-2v-6z';
function draw() { volB?.replaceChildren(svg(muted || !vol ? OFF : ON)); fsB?.replaceChildren(svg(full ? OUT : IN)); if (bar) { bar.value = String(muted ? 0 : vol); bar.style.setProperty('--v', bar.value + '%'); } }
function setVol(v: number, say = false) { vol = Math.max(0, Math.min(100, Math.round(v))); muted = false; localStorage.setItem('orbo.volume', String(vol)); engine()?.volume(vol); draw(); if (say) toast(`${tr('Âm lượng', 'Volume')} ${vol}%`); }
function mute() { muted = !muted; engine()?.volume(muted ? 0 : vol); draw(); }

/** What a mouse needs and a remote control has: back, volume, full screen. */
function deskBar() {
  let castB: HTMLElement; const pl = document.querySelector<HTMLElement>('.pl'); if (!pl) return; const b = (el: HTMLElement, title: string, f: () => void) => { el.title = title; el.addEventListener('click', (e) => { e.stopPropagation(); f(); }); return el; };
  volB = b(h('div.db'), 'M', mute); fsB = b(h('div.db'), tr('Toàn màn hình (F)', 'Full screen (F)'), fullscreen); bar = document.createElement('input'); bar.type = 'range'; bar.min = '0'; bar.max = '100'; bar.tabIndex = -1; bar.oninput = () => setVol(+bar!.value); bar.onchange = () => bar?.blur();
  const v = h('div.vol', bar, volB); v.addEventListener('click', (e) => e.stopPropagation());
  pl.appendChild(h('div.dk', b(h('div.db.bk', svg('M20 11H7.800l5.600-5.600L12 4l-8 8 8 8 1.400-1.400L7.800 13H20v-2z')), 'Esc', () => leave()), castB = b(h('div.db.cst', castIcon()), tr('Truyền tới TV', 'Cast to TV'), () => castMenu(castB)), v, fsB)); draw();
}
/** The film bar and the speed line: they take a click; a mouse may also drag, which is a row of such clicks. */
let drag: HTMLElement | null = null, dragAt = 0;
const seekTo = (x: number) => drag!.dispatchEvent(new MouseEvent('click', { clientX: Math.max(drag!.getBoundingClientRect().left, Math.min(drag!.getBoundingClientRect().right, x)), bubbles: true }));
addEventListener('mousedown', (e) => { drag = e.button ? null : (e.target as HTMLElement).closest('.seek, .speedp .ln'); if (drag) e.preventDefault(); });
addEventListener('mousemove', (e) => { if (drag && Date.now() - dragAt > 120) { dragAt = Date.now(); seekTo(e.clientX); } });
addEventListener('mouseup', (e) => { if (!drag) return; seekTo(e.clientX); drag = null; const stop = (c: Event) => c.stopPropagation(); addEventListener('click', stop, { capture: true, once: true }); setTimeout(() => removeEventListener('click', stop, true)); });
const leave = () => { const base = layerCount(); for (let i = 0; i < 6 && layerCount() >= base && document.querySelector('.pl'); i++) topLayer()?.back?.(); };

let timer = 0;
stage.addEventListener('click', (e) => { if (!(e.target as HTMLElement).closest('.castbox, .cst') && castBack()) { e.stopPropagation(); return; } if ((e.target as HTMLElement).closest('.castbox, .castov')) return;   // on the film itself: once = pause, twice = full screen (the TV screen, which only knows the first, must not see it)
  const el = e.target as HTMLElement, pl = el.closest('.pl'), btn = el.closest<HTMLElement>('.ib .i');
  if (pl?.querySelector(POPUP)) {   // beside a popup: it closes, and another button or the bar works at once
    if (el.closest(POPUP)) return; const same = btn === opener; topLayer()?.back?.(); if (same || !el.closest('.ib .i, .seek, .dk')) e.stopPropagation(); else if (btn) opener = btn; return;
  }
  if (btn) opener = btn;
  if (!pl || el.closest('.f,.dk,.seek,.skip,.panel,.subp,.speedp,.pmenu')) return; e.stopPropagation();
  if ((pl.querySelector('.load') as HTMLElement).style.display !== 'none') return;
  if (timer) { clearTimeout(timer); timer = 0; fullscreen(); return; } timer = window.setTimeout(() => { timer = 0; const p = engine(); if (p) { if (p.playing()) p.pause(); else p.play(); } }, 230);
}, true);
addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && castBack()) { e.preventDefault(); e.stopImmediatePropagation(); return; }
  if (casting()) { if (e.key === ' ') { void (parent as any).__orboCast.toggle(); } if (e.key !== 'Escape' && e.key !== 'F11' && e.key.toLowerCase() !== 'f') { e.preventDefault(); e.stopImmediatePropagation(); return; } }   // the TV plays: the keys of the film screen would start it here
  if (!document.querySelector(POPUP)) opener = document.querySelector<HTMLElement>('.ib .i.foc');
  if (e.key === 'F11' || (e.key.toLowerCase() === 'f' && !e.ctrlKey)) { e.preventDefault(); if (!e.repeat) fullscreen(); } else if (e.key.toLowerCase() === 'm') mute(); else if (e.key === '+' || e.key === '=') setVol(vol + 5, true); else if (e.key === '-') setVol(vol - 5, true);
  else if (e.key === 'Escape' && full && !document.querySelector('.shd,.subp')) { e.preventDefault(); e.stopImmediatePropagation(); fullscreen(); }   // Esc leaves full screen first, as everywhere on a computer
}, true);
addEventListener('contextmenu', (e) => e.preventDefault());
// the wheel scrolls a list, and is the volume over the film
stage.addEventListener('wheel', (e) => { e.stopImmediatePropagation(); if (!document.querySelector('.shd,.subp')) setVol(vol + (e.deltaY < 0 ? 5 : -5), true); }, { capture: true, passive: true });
initKeys(stage);

(window as any).orboPlay = (req: PlayReq, isFull: boolean, closed: () => void) => {
  full = isFull; whenClosed(() => { if (full) fullscreen(); closed(); }); openPlayer(req); fit(); shape(); deskBar(); castOnOpen(); engine()?.volume(muted ? 0 : vol); window.focus();
};
(window as any).orboTools = { ...data, ...debrid };
(parent as any).__orboPlayerReady?.();
