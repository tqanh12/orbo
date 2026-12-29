/** "Orbo Glass": a second web UI to test (20/12), styled after a big-poster streaming home on iPhone.
 *  Chosen per profile (pref webUi = 'orbo' | 'glass'); the classic UI stays the default. Phone portrait first. */
import { esc, getJSON, haptic } from './util';
import './glass.css';
import { t, lang } from './i18n';
import { I, imgUrl, posterCard, sheet } from './ui';
import { DESKTOP } from './config';
import { focalPoint, coverPosition } from './views';
import { openLink } from './desktop';
import { links } from './tracking';
import { trimmed } from './logo';
import { personCard, companyCard, reviewCard, bindReviews } from './person';
import { state, pref, setPref, inList, toggleList } from './store';
import { TMDB_KEY } from './config';
import type * as A from './addons';

const tl = t;
const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
/** Orbo Glass is THE web UI since 21/12 (the classic UI was replaced). */
export const isGlass = () => true;
export function applyUi() { document.documentElement.classList.toggle('glass', !!state.current && isGlass()); requestAnimationFrame(syncTabBlob); }

// ---------------- rating icons (filled, rounded, SF-Symbols-like; the classic UI keeps its line icons) ----------------
const UP = '<path d="M2.5 10.2h3.6v10.6H2.5z"/><path d="M7.6 10.6 11.2 3.4c.3-.6.9-.9 1.5-.8 1.3.2 2 1.4 1.8 2.6L13.9 9h5.2c1.5 0 2.6 1.4 2.3 2.8l-1.4 7c-.2 1-1.1 1.7-2.1 1.7H7.6z"/>';
const G_ICON = {
  up: `<svg viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width=".8" stroke-linejoin="round">${UP}</svg>`,
  down: `<svg viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width=".8" stroke-linejoin="round"><g transform="translate(0 24) scale(1 -1)">${UP}</g></svg>`,
  heart: '<svg viewBox="0 0 24 24" fill="currentColor" stroke="currentColor" stroke-width=".8" stroke-linejoin="round"><path d="M12 20.8c-.3 0-.6-.1-.8-.3C6.400 16.700 3 13.700 3 9.900 3 7.400 4.900 5.500 7.300 5.500c1.800 0 3.500 1 4.700 2.700 1.200-1.700 2.900-2.700 4.700-2.700 2.400 0 4.300 1.900 4.300 4.400 0 3.800-3.400 6.800-8.200 10.600-.2.200-.5.300-.8.300z"/></svg>',
};
export const gIcon = (k: 'up' | 'down' | 'heart') => (isGlass() ? G_ICON[k] : k === 'up' ? I.thumbUp : k === 'down' ? I.thumbDown : I.heart);

// ---------------- liquid-glass tab bar: one glass blob that slides to the current tab ----------------
function syncTabBlob() {
  const tabs = document.getElementById('tabs'); if (!tabs) return;
  let blob = tabs.querySelector<HTMLElement>('.tabblob');
  if (!blob) { blob = document.createElement('i'); blob.className = 'tabblob'; tabs.prepend(blob); if (getComputedStyle(tabs).position === 'static') tabs.style.position = 'fixed'; }
  const on = tabs.querySelector<HTMLElement>('.tab.on'); if (!on) { blob.style.opacity = '0'; return; }
  blob.style.opacity = '1'; blob.style.width = on.offsetWidth + 'px'; blob.style.transform = `translateX(${on.offsetLeft}px)`;
}
addEventListener('hashchange', () => requestAnimationFrame(() => requestAnimationFrame(syncTabBlob)));
addEventListener('resize', () => requestAnimationFrame(syncTabBlob));

// ---------------- poster -> detail zoom (grows from the tapped poster, shrinks back into it on Back) ----------------
let zoomFrom: { el: HTMLElement; src: string; t: number; id: string } | null = null;
const EASE = 'cubic-bezier(.32,.72,0,1)';
const zoomOK = () => isGlass() && (innerWidth < 700 || !document.documentElement.classList.contains('desk')) && !matchMedia('(prefers-reduced-motion: reduce)').matches;
addEventListener('click', (e) => {
  if (!zoomOK()) return;
  const card = (e.target as HTMLElement).closest?.('a.card-p[href^="#/title/"]') as HTMLElement | null; if (!card) return;
  const img = card.querySelector('img');
  zoomFrom = { el: card, src: img?.currentSrc || img?.src || '', t: Date.now(), id: decodeURIComponent(card.getAttribute('href')!.split('/').pop() || '') };
}, true);
/** A copy of the poster, fixed on top of everything. Only transform / opacity are animated (they run on the compositor, so the zoom
 *  stays smooth while the detail page is being built underneath). */
function ghost(src: string, r: DOMRect) {
  const g = document.createElement('div'); g.className = 'zghost';
  g.style.cssText = `position:fixed;z-index:200;left:${r.left}px;top:${r.top}px;width:${r.width}px;height:${r.height}px;border-radius:14px;overflow:hidden;pointer-events:none;transform-origin:0 0;will-change:transform,opacity;background:#000 url("${src.replace(/"/g, '%22')}") center/cover no-repeat;`;
  document.body.appendChild(g); return g;
}
/** Transform that makes the poster box cover the whole screen (keeps its 2:3 shape, centred, overflow off-screen). */
function coverT(r: DOMRect) {
  const s = Math.max(innerWidth / r.width, innerHeight / r.height);
  return `translate(${((innerWidth - r.width * s) / 2 - r.left).toFixed(1)}px,${((innerHeight - r.height * s) / 2 - r.top).toFixed(1)}px) scale(${s.toFixed(4)})`;
}
/** Transform that puts the poster box exactly where the detail page's art sits (full width, top, art height, centred like
 *  background-size:cover + position center top), so the zoom ends on the same picture the page shows underneath. */
const artH = () => (parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--vh')) || innerHeight) * 0.9 - 57;
function artT(r: DOMRect) {
  const h = artH(), s = Math.max(innerWidth / r.width, h / r.height);
  return `translate(${((innerWidth - r.width * s) / 2 - r.left).toFixed(1)}px,${(-r.top).toFixed(1)}px) scale(${s.toFixed(4)})`;
}
/** Picture the detail page should start with: the textless portrait if we already know it, else the tapped poster (same image the zoom
 *  ends on, so nothing flips), else nothing (page uses its backdrop). */
const artMemo = new Map<string, string>();
/** Finger lands on a poster: fetch + decode its textless art now, so the detail page usually has it ready when it opens. */
addEventListener('touchstart', (e) => {
  if (!isGlass()) return;
  const c = (e.target as HTMLElement | null)?.closest?.('.card-p') as HTMLElement | null; const id = c?.dataset.id;
  if (!id || artMemo.has(id)) return;
  void portraitArt(id, c!.dataset.type || 'movie').then((u) => { if (!u) return; const im = new Image(); im.src = u; im.decode().then(() => { if (artMemo.size >= 150) artMemo.delete(artMemo.keys().next().value!); artMemo.set(id, u); }).catch(() => undefined); });
}, { passive: true });
export function seedArt(id: string): string | null {
  const z = zoomFrom;
  void z; return artMemo.get(id) ?? null;
}
/** Loading state of the Glass detail page: the art (seedArt) + grey bars where logo / buttons / text will be. */
export function glassSkeleton(id: string, back: string): string {
  void id;
  const bar = (w: string, h: number, r = 8) => `<i class="skel" style="width:${w};height:${h}px;border-radius:${r}px"></i>`;
  return `<div class="gd gsk"><button class="gcirc gback" id="bk" aria-label="back">${back}</button>
    <div class="gdart skel"></div>
    <div class="gdhead"><div class="gdin">${bar('52%', 44)}${bar('40%', 12)}
    <div class="gbtns" style="width:100%">${bar('100%', 50, 999).replace('width:100%', 'flex:1;width:auto')}${bar('50px', 50, 999)}</div>
    ${bar('100%', 12)}${bar('86%', 12)}</div></div>
    <div class="gdbody"><section class="gsec">${bar('36%', 22).replace('<i ', '<i style="margin:0 20px 12px;display:block" ').replace('style="margin:0 20px 12px;display:block" class="skel" style="', 'class="skel" style="margin:0 20px 12px;')}<div class="gstrip">${'<i class="skel" style="width:min(68vw,300px);aspect-ratio:1/1.02;border-radius:16px"></i>'.repeat(3)}</div></section></div></div>`;
}
/** The opening animation: a black page grows out of the poster while the poster picture fades away at once (it never gets big, so no blurry
 *  enlarged picture is ever seen). What the eye lands on is the detail page's loading state. Compositor-only (transform / opacity). */
addEventListener('hashchange', () => {
  const z = zoomFrom; if (!z || Date.now() - z.t > 1500 || !location.hash.startsWith('#/title/') || !z.el.isConnected || !z.src) return;
  const r = z.el.getBoundingClientRect();
  const D = 380;
  // everything animated here is transform / opacity only (compositor): a grey box scales from the poster to the full screen, the grey page layout fades in on top of it
  // lightest possible zoom: ONE full-screen grey layer, rasterised once, scaled up from the poster's rectangle (transform only, no border-radius, no
  // animated children); the real grey page layout is faded in only when the zoom has finished, and nothing else runs on the main thread meanwhile
  document.documentElement.classList.add('zooming');   // pauses every CSS animation of the page underneath (dot fill, shimmer...) while the zoom runs
  const page = document.createElement('div');
  page.style.cssText = 'position:fixed;z-index:199;left:0;top:0;width:100vw;height:100vh;background:#202024;pointer-events:none;transform-origin:0 0;will-change:transform;backface-visibility:hidden;';
  const sk = document.createElement('div');
  sk.className = 'zsk';
  sk.style.cssText = 'position:fixed;inset:0;z-index:199;background:#000;overflow:hidden;pointer-events:none;opacity:0;';
  sk.innerHTML = glassSkeleton('', I.back);
  document.body.append(page, sk);
  const g = ghost(z.src, r);
  z.el.style.visibility = 'hidden';
  const sx = r.width / innerWidth, sy = r.height / innerHeight;
  page.animate([{ transform: `translate3d(${r.left}px,${r.top}px,0) scale(${sx.toFixed(4)},${sy.toFixed(4)})` }, { transform: 'translate3d(0,0,0) scale(1,1)' }], { duration: D, easing: EASE, fill: 'forwards' });
  sk.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 120, delay: D - 40, easing: 'ease-out', fill: 'forwards' });
  const out = [{ opacity: 1 }, { opacity: 0 }], oo = { duration: 200, delay: D + 120, easing: 'ease-out', fill: 'forwards' } as const;
  page.animate(out, oo); sk.animate(out, { ...oo, composite: 'replace' });
  g.style.zIndex = '200';
  g.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 140, easing: 'ease-out', fill: 'forwards' });
  setTimeout(() => { z.el.style.visibility = ''; g.remove(); page.remove(); sk.remove(); document.documentElement.classList.remove('zooming'); }, D + 420);
});
/** Back button: the page darkens into the poster picture, which shrinks back into its own spot on the page below. */
function zoomBack(done: () => void) {
  const z = zoomFrom;
  if (!z || !zoomOK() || !z.el.isConnected || !z.src) { done(); return; }
  const r0 = z.el.getBoundingClientRect();
  if (r0.bottom < 0 || r0.top > innerHeight) { done(); return; }
  const g = ghost(z.src, r0);
  const sc = document.querySelector('#dview') as HTMLElement | null, top = (sc?.scrollTop ?? scrollY) < 8;
  const from = (r: DOMRect) => (top ? artT(r) : coverT(r));
  g.style.transform = from(r0); g.style.opacity = '0';
  g.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 180, easing: 'ease-out', fill: 'forwards' }).onfinish = () => {
    done(); z.el.style.visibility = 'hidden';
    requestAnimationFrame(() => {
      const r = z.el.getBoundingClientRect();
      const a = g.animate([{ transform: from(r0), borderRadius: '0px' }, { transform: `translate(${r.left - r0.left}px,${r.top - r0.top}px)`, borderRadius: '14px' }], { duration: 420, easing: EASE, fill: 'forwards' });
      a.onfinish = () => { z.el.style.visibility = ''; g.remove(); zoomFrom = null; };
    });
  };
}

// ---------------- page dots with a running timer (used by BOTH UIs) ----------------
/** Dots under the hero: the current one is a pill whose white fill runs left to right while the slide is on screen (the auto-advance clock);
 *  at most 7 dots are visible, the two at a cut-off end get smaller, and the row slides along as the page changes. */
export function makeDots(n: number, cls = '') {
  const el = document.createElement('div'); el.className = 'pdots ' + cls;
  el.innerHTML = Array.from({ length: n }, () => '<i><b></b></i>').join('');
  const dots = [...el.children] as HTMLElement[];
  const VIS = 7;
  const set = (k: number, ms: number) => {
    const start = Math.max(0, Math.min(k - 3, n - VIS)), end = Math.min(n - 1, start + VIS - 1);
    dots.forEach((d, i) => {
      let size = i < start || i > end ? 'gone' : '';
      if (!size && start > 0 && i === start) size = 'xs'; else if (!size && start > 0 && i === start + 1) size = 'sm';
      if (!size && end < n - 1 && i === end) size = 'xs'; else if (!size && end < n - 1 && i === end - 1) size = 'sm';
      d.className = (i === k ? 'on ' : '') + size;
      const b = d.firstElementChild as HTMLElement;
      if (i === k) {
        // restart the fill: a fresh element, so the animation always starts from empty
        const nb = document.createElement('b'); d.replaceChild(nb, b);
        if (ms > 0) nb.style.animation = `pfill ${ms}ms linear forwards`; else nb.style.width = '100%';
      } else b.style.animation = '';
    });
  };
  return { el, set };
}

// ---------------- TMDB helpers (art without text, trailer) ----------------
const tmdbHdr = () => (TMDB_KEY.startsWith('eyJ') ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined);
const tmdbKey = () => (TMDB_KEY.startsWith('eyJ') ? '' : '&api_key=' + TMDB_KEY);
async function tmdbId(imdb: string, type: string): Promise<{ id: number; kind: string; poster?: string; backdrop?: string } | null> {
  if (!TMDB_KEY) return null;
  const f: any = await getJSON(`https://api.themoviedb.org/3/find/${imdb.split(':')[0]}?external_source=imdb_id${tmdbKey()}`, 24 * 3600_000, tmdbHdr()).catch(() => null);
  const hit = type === 'series' ? f?.tv_results?.[0] : f?.movie_results?.[0];
  return hit ? { id: hit.id, kind: type === 'series' ? 'tv' : 'movie', poster: hit.poster_path, backdrop: hit.backdrop_path } : null;
}
/** TMDB's own main backdrop (w1280): the picture the iOS / Android apps and Cinesense's catalogs carry for a title opened from a TMDB row. */
async function tmdbMainBackdrop(imdb: string, type: string): Promise<string | null> {
  if (!TMDB_KEY) return null;
  // not through tmdbId(): that answer is cached for a day on this device, and TMDB re-ranks a title's pictures (Doomsday's main backdrop changed from the cast shot to the Doom hall); 30 min = one fetch per visit, no long-lived copy
  const f: any = await getJSON(`https://api.themoviedb.org/3/find/${imdb.split(':')[0]}?external_source=imdb_id${tmdbKey()}`, 30 * 60_000, tmdbHdr()).catch(() => null);
  const hit = type === 'series' ? f?.tv_results?.[0] : f?.movie_results?.[0];
  return hit?.backdrop_path ? 'https://image.tmdb.org/t/p/w1280' + hit.backdrop_path : null;
}
/** Portrait key art WITHOUT text (the logo is drawn on top), best voted; else the normal poster. Cached a day. */
export async function portraitArt(imdb: string, type: string): Promise<string | null> {
  if (innerWidth >= 700) return null; // iPad / PC: the wide backdrop is sharper than a stretched portrait poster
  const t = await tmdbId(imdb, type); if (!t) return null;
  const im: any = await getJSON(`https://api.themoviedb.org/3/${t.kind}/${t.id}/images?include_image_language=null${tmdbKey()}`, 24 * 3600_000, tmdbHdr()).catch(() => null);
  const p = ((im?.posters ?? []) as any[]).filter((x) => !x.iso_639_1).sort((a, b) => (b.vote_average ?? 0) - (a.vote_average ?? 0) || (b.width ?? 0) - (a.width ?? 0))[0];
  return p?.file_path ? 'https://image.tmdb.org/t/p/w780' + p.file_path : null;
}
// ---------------- Home hero ----------------
let gTimer: number | undefined, gOff: AbortController | undefined;
const SLIDE_MS = 8000, NUDGE = 46; // the next picture waits under the current one, NUDGE px to the side
/** Stacked pages (not side by side): the next picture lies under the current one, shifted a little to the side. Swiping moves the current
 *  picture away and fades it out while the next one slides to the centre and fades in; logo, text and buttons don't move, they fade out
 *  in place and the new ones fade in once the change is done. The picture layer scrolls up slower than the page (parallax). */
export function glassHero(hero: HTMLElement, heads: A.Meta[]) {
  clearTimeout(gTimer);
  gOff?.abort(); const { signal } = (gOff = new AbortController());   // Home draws the same element again (stored, first slide, all slides): without this one click opened a title page per drawing
  const p = state.current!;
  const n = heads.length;
  hero.className = 'hero ghero';
  const meta = (m: A.Meta) => [m.type === 'series' ? tr('Phim bộ', 'TV Show') : tr('Phim', 'Movie'), ...(m.genres ?? []).slice(0, 2)].map(esc).join(' · ');
  hero.innerHTML = `<div class="gpics">${heads.map((m, k) => `<div class="gart" data-k="${k}" style="background-image:url(${esc(imgUrl(m.background || m.poster))})"></div>`).join('')}</div>
    <div class="gblur"></div><div class="gshade"></div>
    <div class="ginfos">${heads.map((m, k) => `<div class="ginfo" data-k="${k}">${m.logo ? `<img class="logo${m.logoDark ? ' dark' : ''}" src="${esc(imgUrl(m.logo))}" alt="${esc(m.name)}">` : `<h2>${esc(m.name)}</h2>`}
      <div class="gmeta">${meta(m)}${m.imdbRating && pref('rate_imdb', true) ? ` <span class="gbadge imdb"><b>IMDb</b> ${esc(String(m.imdbRating))}</span>` : ''}</div>
      ${m.description ? `<div class="gdesc">${esc(m.description)}</div>` : ''}
      <div class="gbtns"><a class="gplay" href="#/title/${m.type}/${encodeURIComponent(m.id)}">${I.play}<span>${esc(tl('play'))}</span></a><button class="gplus" data-l="${k}" aria-label="My List">${inList(p.watchlist, m.id) ? I.check : I.plus}</button></div></div>`).join('')}</div>`;
  const arts = [...hero.querySelectorAll<HTMLElement>('.gart')], infos = [...hero.querySelectorAll<HTMLElement>('.ginfo')];
  const dots = makeDots(n, 'gdots'); if (n > 1) hero.appendChild(dots.el);
  let cur = 0, busy = false;
  heads.forEach((m, k) => void portraitArt(m.id, m.type).then((u) => {
    if (!u) return; const im = new Image(); im.src = u;
    im.decode().then(() => { artMemo.set(m.id, u); arts[k].style.backgroundImage = `url(${u})`; arts[k].classList.add('portrait'); }).catch(() => undefined);
  }));
  hero.querySelectorAll<HTMLElement>('.gplus').forEach((b) => (b.onclick = (e) => {
    e.stopPropagation(); const m = heads[+b.dataset.l!]; toggleList('watchlist', m as any); haptic();
    b.innerHTML = inList(p.watchlist, m.id) ? I.check : I.plus;
  }));
  // resting state: only the current page is visible
  const rest = (k: number) => arts.forEach((a, i) => { a.style.transition = 'none'; a.style.transform = ''; a.style.opacity = i === k ? '1' : '0'; a.style.zIndex = i === k ? '2' : '1'; });
  const showInfo = (k: number, fade: boolean) => infos.forEach((f, i) => { f.style.transition = fade ? 'opacity .45s ease' : 'none'; f.style.opacity = i === k ? '1' : '0'; f.style.pointerEvents = i === k ? 'auto' : 'none'; });
  /** Draw a swipe in progress: t = 0..1 of the way to page `nk`, dir = +1 (next, comes from the right) / -1 (previous, from the left). */
  const paint = (t: number, nk: number, dir: number) => {
    arts.forEach((a, i) => {
      a.style.transition = 'none';
      if (i === cur) { a.style.zIndex = '2'; a.style.opacity = String(Math.max(0, 1 - t * 2.2)); a.style.transform = `translate3d(${(-dir * t * 0.38 * hero.clientWidth).toFixed(1)}px,0,0)`; }
      else if (i === nk) { a.style.zIndex = '1'; a.style.opacity = String(Math.min(1, t * 1.15)); a.style.transform = `translate3d(${(dir * (1 - t) * NUDGE).toFixed(1)}px,0,0)`; }
      else { a.style.opacity = '0'; }
    });
    infos.forEach((f, i) => { f.style.transition = 'none'; f.style.opacity = i === cur ? String(Math.max(0, 1 - t * 8)) : '0'; }); // old logo/text gone as soon as the swipe starts
  };
  const dur = () => SLIDE_MS;
  const arm = () => { clearTimeout(gTimer); if (n > 1) gTimer = window.setTimeout(() => { if (hero.isConnected) go(cur + 1, 1); else away(); }, dur()); };
  const away = () => { gTimer = window.setTimeout(() => { if (!hero.isConnected) away(); else { dots.set(cur, dur()); arm(); } }, 500); };   // another page is open: Home comes back as the same element, so wait for it instead of stopping for good
  /** Finish a change to page k (from wherever the swipe left it): the dot switches right away, the pictures glide, the new text fades in. */
  const go = (k: number, dir: number, from = 0) => {
    if (n < 2 || busy) return;
    const nk = (k + n) % n; busy = true;
    dots.set(nk, dur());
    if (from === 0) paint(0, nk, dir);
    void hero.offsetWidth; // apply the start state before the transition
    const ms = 520, ease = 'cubic-bezier(.32,.72,0,1)';
    arts[cur].style.transition = `transform ${ms}ms ${ease}, opacity 200ms ease-out`; // old picture is gone quickly
    arts[nk].style.transition = `transform ${ms}ms ${ease}, opacity ${ms}ms ease`;
    arts[cur].style.opacity = '0'; arts[cur].style.transform = `translate3d(${(-dir * 0.38 * hero.clientWidth).toFixed(1)}px,0,0)`;
    arts[nk].style.opacity = '1'; arts[nk].style.transform = 'translate3d(0,0,0)';
    // text: old out at once, new in right away (on release / at the auto change), not after the pictures settle
    infos.forEach((f, i) => { f.style.transition = i === nk ? 'opacity .22s ease-out' : 'opacity .1s linear'; f.style.opacity = i === nk ? '1' : '0'; f.style.pointerEvents = i === nk ? 'auto' : 'none'; });
    setTimeout(() => { cur = nk; rest(cur); busy = false; arm(); }, ms);
  };
  const back = (from: number) => { // swipe not far enough: everything returns
    const ms = 320; busy = true;
    arts.forEach((a) => { a.style.transition = `transform ${ms}ms ease, opacity ${ms}ms ease`; });
    arts.forEach((a, i) => { if (i === cur) { a.style.opacity = '1'; a.style.transform = ''; } else a.style.opacity = '0'; });
    showInfo(cur, true); void from;
    setTimeout(() => { rest(cur); busy = false; arm(); }, ms);
  };
  // the finger: horizontal moves page, vertical scrolls the page as usual
  let sx = 0, sy = 0, st = 0, lock: '' | 'x' | 'y' = '', t = 0, dir = 1, swipedAt = 0;
  hero.addEventListener('touchstart', (e) => { if (busy || n < 2) return; sx = e.touches[0].clientX; sy = e.touches[0].clientY; st = Date.now(); lock = ''; t = 0; clearTimeout(gTimer); }, { passive: true, signal });
  hero.addEventListener('touchmove', (e) => {
    if (busy || n < 2) return;
    const dx = e.touches[0].clientX - sx, dy = e.touches[0].clientY - sy;
    if (!lock && (Math.abs(dx) > 8 || Math.abs(dy) > 8)) lock = Math.abs(dx) > Math.abs(dy) ? 'x' : 'y';
    if (lock !== 'x') return;
    e.preventDefault();
    dir = dx < 0 ? 1 : -1; t = Math.min(1, Math.abs(dx) / (hero.clientWidth * 0.75));
    paint(t, (cur + dir + n) % n, dir);
  }, { passive: false, signal });
  hero.addEventListener('touchend', (e) => {
    if (lock !== 'x') { if (!busy) arm(); return; }
    swipedAt = Date.now();
    const dx = e.changedTouches[0].clientX - sx, fast = Math.abs(dx) / Math.max(1, Date.now() - st) > 0.45;
    if (t > 0.28 || (fast && Math.abs(dx) > 30)) { haptic(); go(cur + dir, dir, t); } else back(t);
    lock = '';
  }, { passive: true, signal });
  if (n > 1) for (const [c, label, d, step] of [['l', 'Previous', 'M17 6 5 24l12 18', -1], ['r', 'Next', 'M7 6l12 18L7 42', 1]] as const) {   // mouse only (html.desk, see .harrow)
    const b = document.createElement('button'); b.className = 'harrow ' + c; b.setAttribute('aria-label', label); b.innerHTML = `<svg viewBox="0 0 24 48" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="${d}"/></svg>`;
    b.onclick = () => { if (!busy) { clearTimeout(gTimer); go(cur + step, step); } }; hero.appendChild(b);
  }
  hero.addEventListener('click', (e) => {
    if ((e.target as HTMLElement).closest('a,button') || busy || Date.now() - swipedAt < 500) return; // a swipe must never end as a tap on the poster
    const m = heads[cur]; if (m) location.hash = `#/title/${m.type}/${encodeURIComponent(m.id)}`;
  }, { signal });
  // picture layer scrolls up slower than the page (CSS scroll timeline where Safari has it, else a scroll listener)
  if (!CSS.supports?.('animation-timeline: scroll()')) {
    const pics = hero.querySelector<HTMLElement>('.gpics')!;
    const para = () => { if (!hero.isConnected) { removeEventListener('scroll', para); return; } const y = Math.max(0, scrollY); if (y < hero.offsetHeight + 50) pics.style.transform = `translate3d(0,${(y * 0.45).toFixed(1)}px,0)`; };
    addEventListener('scroll', para, { passive: true, signal }); para();
  }
  // pulling down past the top (pull to refresh): the picture stretches with the finger, no black above it (like the Apple TV app)
  const pics2 = hero.querySelector<HTMLElement>('.gpics')!, infosEl = hero.querySelector<HTMLElement>('.ginfos')!, dotsEl = (hero.querySelector<HTMLElement>('.pdots') ?? document.createElement('i')) as HTMLElement;
  const stretch = () => {
    if (!hero.isConnected) { removeEventListener('scroll', stretch); return; }
    const y = scrollY;
    if (y < 0) { pics2.style.transformOrigin = 'top center'; pics2.style.translate = `0 ${y}px`; pics2.style.scale = String(1 + -y / hero.offsetHeight); infosEl.style.transform = dotsEl.style.transform = `translate3d(0,${(-y * 0.35).toFixed(1)}px,0)`; }
    else if (pics2.style.scale) { pics2.style.translate = ''; pics2.style.scale = ''; infosEl.style.transform = dotsEl.style.transform = ''; }
  };
  addEventListener('scroll', stretch, { passive: true, signal });
  rest(0); showInfo(0, false); dots.set(0, n > 1 ? dur() : 0); arm();
}

// ---------------- detail page ----------------
export type GlassCtx = {
  m: A.Meta; isSeries: boolean; vids: A.Video[]; seasons: number[]; season: number; doneIds: Set<string>; next?: A.Video;
  info: { tagline: string; genres: string[]; cast: any[]; crew: any[]; trailers: any[]; similar: any[]; companies?: any[]; reviews?: any[] } | null;
  rt: (v: A.Video) => number; still: (v: A.Video) => string | undefined; overview: (v: A.Video) => string | undefined; progress: (v: A.Video) => number; more: boolean;
  onBack: () => void; onPlay: () => void; onEp: (vid: string) => void; onEpMenu: (vid: string) => void; onPlayMenu: (x: number, y: number) => void; onSeason: (s: number) => void; onMore: () => void; onList: () => void; onRate: (btn: HTMLElement) => void;
};
const fmtMin = (min: number) => (min >= 60 ? `${Math.floor(min / 60)}${tr('g', 'h')} ${min % 60 ? (min % 60) + tr('p', 'm') : ''}`.trim() : `${min}${tr('p', 'm')}`);
declare const __BUILD__: string;
/** TEMPORARY diagnostics line (remove next deploy): lets the logo / picture choice be read off a screenshot. */
function dbg(el: HTMLElement, t: string) { let d = el.querySelector<HTMLElement>('#dbg'); if (!d) { d = document.createElement('div'); d.id = 'dbg'; d.style.cssText = 'position:fixed;left:0;right:0;bottom:0;z-index:99;background:#000c;color:#0f0;font:11px monospace;padding:2px 6px;pointer-events:none;word-break:break-all'; el.appendChild(d); } d.textContent += ' | ' + t; }
export function glassDetail(el: HTMLElement, c: GlassCtx) {
  const { m, isSeries, info } = c, p = state.current!, seed = seedArt(m.id);
  const scroller = (el.closest('#dview') as HTMLElement) ?? document.scrollingElement as HTMLElement;
  const keepY = scroller.scrollTop, keepX = new Map<string, number>();
  el.querySelectorAll<HTMLElement>('[data-row]').forEach((r) => keepX.set(r.dataset.row!, r.scrollLeft));
  const rated = p.ratings?.[m.id] ?? 0;
  const genres = (info?.genres?.length ? info.genres : m.genres ?? []).slice(0, 2);
  const line = [isSeries ? tr('Phim bộ', 'TV Show') : tr('Phim', 'Movie'), ...genres].map(esc).join(' · ');
  const facts = [m.year ?? m.releaseInfo, m.runtime].filter(Boolean).map((x) => esc(String(x))).join(' · ');
  const nx = c.next;
  const hx = (p.history ?? []).find((h) => h.videoID === (isSeries ? nx?.id : m.id) && !h.completed && h.position > 30 && (h.duration <= 0 || h.position / h.duration < 0.95));
  const resumeMin = hx ? ` · ${Math.floor(hx.position / 60)}${tr('p', 'm')}` : '';
  const playLbl = isSeries && nx ? `${hx ? tr('Tiếp tục', 'Resume') : t('play')} S${nx.season}, ${tr('T', 'E')}${nx.episode}${resumeMin}` : `${hx ? tr('Tiếp tục', 'Resume') : t('play')}${resumeMin}`;
  const epCard = (v: A.Video) => {
    const rt = c.rt(v), pr = c.progress(v), done = c.doneIds.has(v.id), ov = c.overview(v);
    const pic = c.still(v) ?? (v.thumbnail ? imgUrl(v.thumbnail) : '');
    return `<div class="gep ${done ? 'done' : ''}" data-v="${esc(v.id)}" role="button"><div class="gepimg">${pic ? `<img loading="lazy" src="${esc(pic)}" alt="">` : ''}${pr > 0.01 ? `<i class="gepbar"><i style="width:${pr * 100}%"></i></i>` : ''}${done ? `<i class="gepck">${I.check}</i>` : ''}</div>
      <div class="geptx"><small>${esc(tr('TẬP', 'EPISODE'))} ${v.episode}</small><b>${esc(v.title || `${tr('Tập', 'Episode')} ${v.episode}`)}</b>
      <div class="gepft"><span>${I.play}${rt ? esc(fmtMin(rt)) : ''}</span><button class="gepmore" data-em="${esc(v.id)}" aria-label="more">•••</button></div></div><div class="gepw"><p class="gepov">${esc(ov ?? '')}</p><button class="gepexp" hidden>${esc(tr('THÊM', 'MORE'))}</button></div></div>`;
  };
  const row = (title: string, key: string, body: string, cls = '') => body ? `<section class="gsec"><h3>${esc(title)}<span class="chev">›</span></h3><div class="gstrip ${cls}" data-row="${key}">${body}</div></section>` : '';
  el.innerHTML = `<div class="gd"><button class="gcirc gback" id="bk" aria-label="back">${I.back}</button>
    <div class="gdart${seed ? ' portrait' : ''}" id="gart" style="${seed ? `background-image:url(${esc(seed)})` : 'opacity:0'}"></div>
    <div class="gdhead"><div class="gblur"></div><div class="gdin">
      ${m.logo ? `<span class="logowrap"><img class="logo${m.logoDark ? ' dark' : ''}" src="${esc(imgUrl(m.logo))}" alt="${esc(m.name)}"></span>` : `<h1>${esc(m.name)}</h1>`}
      <div class="gmeta">${line}</div>
      <div class="gbtns"><button class="gplay wide" id="play">${I.play}<span>${esc(playLbl)}</span></button><button class="gplus" id="wl" aria-label="My List">${inList(p.watchlist, m.id) ? I.check : I.plus}</button></div>
      ${m.description ? (m.description.length < 80 ? `<div class="gdesc2 open short"><span>${esc(m.description)}</span></div>` : `<div class="gdesc2 ${c.more ? 'open' : ''}" id="more"><span>${esc(m.description)}</span><button class="gmore">${esc(c.more ? tr('ẨN', 'LESS') : tr('THÊM', 'MORE'))}</button></div>`) : ''}
      <div class="gfacts">${facts}${m.imdbRating && pref('rate_imdb', true) ? ` <span class="gbadge imdb"><b>IMDb</b> ${esc(String(m.imdbRating))}</span>` : ''}<span id="xrate" class="xrate"></span><button class="gbadge rate" id="rate">${rated === 3 ? gIcon('heart') : rated === 1 ? gIcon('down') : gIcon('up')}</button></div>
    </div></div>
    <div class="gdbody">
      ${isSeries && c.seasons.length ? `<section class="gsec"><h3 class="gseason" id="seabtn" role="button">${esc(c.season === 0 ? tr('Đặc biệt', 'Specials') : `${t('season')} ${c.season}`)}${c.seasons.length > 1 ? `<span class="chev down">⌄</span>` : ''}</h3>
        <div class="gelist" data-row="eps${c.season}">${c.vids.filter((v) => v.season === c.season).map(epCard).join('')}</div></section>` : ''}
      ${row(tr('Trailer', 'Trailers'), 'trl', trailerOrder(info?.trailers ?? []).map((x: any) => `<button class="gtrlcard" data-yt="${esc(x.key)}"><img loading="lazy" src="https://i.ytimg.com/vi/${esc(x.key)}/hq720.jpg" onerror="this.onerror=null;this.src='https://i.ytimg.com/vi/${esc(x.key)}/mqdefault.jpg'" alt=""><span class="gtt"><b>${esc(x.name)}</b><small>${I.play}</small></span></button>`).join(''), 'wide')}
      ${row(t('moreLikeThis'), 'sim', (info?.similar ?? []).map((x: any) => posterCard(x)).join(''))}
      ${info?.tagline ? `<p class="gtag">${esc(info.tagline)}</p>` : ''}
      ${row(tr('Diễn viên và đoàn phim', 'Cast & Crew'), 'cast', [...(info?.cast ?? []), ...(info?.crew ?? [])].map(personCard).join(''))}
      ${row(t('production'), 'comp', (info?.companies ?? []).map(companyCard).join(''))}
      ${info?.reviews?.length ? `<section class="gsec"><h3>${esc(t('reviews'))}${info.reviews.length > 1 ? `<button class="gall" id="allrev">${esc(tr('Xem tất cả', 'See all'))}</button>` : ''}</h3><div class="gstrip" data-row="rev">${info.reviews.map((r: any, i: number) => reviewCard(r, i)).join('')}</div></section>` : ''}
      ${!info ? '<div class="spin"></div>' : ''}
      <div style="height:60px"></div>
    </div></div>`;
  scroller.scrollTop = keepY;
  el.querySelectorAll<HTMLElement>('[data-row]').forEach((r) => { const x = keepX.get(r.dataset.row!); if (x != null) r.scrollLeft = x; });
  if (isSeries && nx && !keepX.has(`eps${c.season}`)) { const card = el.querySelector<HTMLElement>(`.gep[data-v="${CSS.escape(nx.id)}"]`); const strip = card?.parentElement; if (card && strip) strip.scrollLeft = DESKTOP ? strip.scrollLeft + card.getBoundingClientRect().left - strip.getBoundingClientRect().left - parseFloat(getComputedStyle(strip).paddingLeft) : card.offsetLeft - strip.offsetLeft - 16; }
  // episode summaries: two lines + "…"; MORE opens the card downwards (animated), LESS closes it
  requestAnimationFrame(() => el.querySelectorAll<HTMLElement>('.gepw').forEach((w) => {
    const p = w.querySelector<HTMLElement>('.gepov')!, b = w.querySelector<HTMLButtonElement>('.gepexp')!;
    if (p.scrollHeight <= p.clientHeight + 1) return;
    b.hidden = false;
    b.onclick = (e) => {
      e.stopPropagation();
      const open = p.classList.contains('open'), lh = parseFloat(getComputedStyle(p).lineHeight) || 19;
      p.style.overflow = 'hidden'; p.style.transition = 'none';
      const from = p.offsetHeight;
      if (!open) p.classList.add('open');
      const to = open ? lh * 2 : p.scrollHeight;
      p.style.height = from + 'px'; void p.offsetHeight;
      p.style.transition = 'height .38s cubic-bezier(.32,.72,0,1)'; p.style.height = to + 'px';
      b.textContent = open ? tr('THÊM', 'MORE') : tr('ẨN', 'LESS');
      b.classList.toggle('on', !open);
      window.setTimeout(() => { if (open) p.classList.remove('open'); p.style.height = ''; p.style.transition = ''; p.style.overflow = ''; }, 400);
      haptic();
    };
  }));
  $q(el, '#bk').onclick = () => zoomBack(c.onBack);
  bindReviews(el, info?.reviews ?? []);
  $q(el, '#play').onclick = c.onPlay;
  if (matchMedia('(min-width:700px)').matches && !document.documentElement.classList.contains('desk')) {   // tablet: pulling the page down at the top stretches the picture a little (rubber band)
    const sc = (el.closest('#dcard') as HTMLElement | null) ?? el, art = el.querySelector<HTMLElement>('.gdart'); let y0 = 0, pull = 0, on = false;
    if (art) {
      sc.addEventListener('touchstart', (e) => { on = sc.scrollTop <= 0; if (on) { y0 = e.touches[0].clientY; pull = 0; } }, { passive: true });
      sc.addEventListener('touchmove', (e) => {
        if (!on) return; const dy = e.touches[0].clientY - y0;
        if (dy > 0 && sc.scrollTop <= 0) { pull = Math.min(150, dy * 0.45); art.style.transition = 'none'; art.style.transformOrigin = '50% 0'; art.style.transform = `scale(${1 + pull / 420})`; if (e.cancelable) e.preventDefault(); }
        else if (pull) { pull = 0; art.style.transform = ''; }
      }, { passive: false });
      const end = () => { on = false; if (pull) { pull = 0; art.style.transition = 'transform .38s cubic-bezier(.2,.8,.2,1)'; art.style.transform = ''; } };
      sc.addEventListener('touchend', end, { passive: true }); sc.addEventListener('touchcancel', end, { passive: true });
    }
  }
  { const pb = $q(el, '#play'); let tm: number | undefined, fired = false, sx = 0, sy = 0;   // long-press / right-click on Play or Resume: options (remove watch progress)
    pb.addEventListener('touchstart', (e) => { fired = false; sx = e.touches[0].clientX; sy = e.touches[0].clientY; tm = window.setTimeout(() => { fired = true; c.onPlayMenu(sx, sy); }, 500); }, { passive: true });
    pb.addEventListener('touchmove', () => clearTimeout(tm), { passive: true }); pb.addEventListener('touchend', () => clearTimeout(tm), { passive: true });
    pb.addEventListener('contextmenu', (e) => { e.preventDefault(); c.onPlayMenu((e as MouseEvent).clientX, (e as MouseEvent).clientY); });
    pb.addEventListener('click', (e) => { if (fired) { e.stopImmediatePropagation(); e.preventDefault(); fired = false; } }, true); }
  $q(el, '#wl').onclick = c.onList;
  void fillRatings(el, m.id, isSeries);
  $q(el, '#rate').onclick = (e) => c.onRate(e.currentTarget as HTMLElement);
  const mo = el.querySelector<HTMLElement>('#more'); if (mo) mo.onclick = c.onMore;
  const sb = el.querySelector<HTMLElement>('#seabtn');
  if (sb && c.seasons.length > 1) sb.onclick = () => {
    const r = sb.getBoundingClientRect(), name = (s: number) => (s === 0 ? tr('Đặc biệt', 'Specials') : `${t('season')} ${s}`);
    const menu = sheet(c.seasons.map((s) => `<button class="gsm" data-s="${s}"><span>${esc(name(s))}</span>${s === c.season ? '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.5l4.5 4.5L19 7"/></svg>' : ''}</button>`).join(''));
    menu.classList.add('cmpop', 'gseamenu');
    const sh = menu.querySelector<HTMLElement>('.sheet')!;
    sh.style.left = Math.max(10, Math.min(r.left, innerWidth - sh.offsetWidth - 10)) + 'px'; sh.style.top = Math.min(r.bottom + 6, innerHeight - sh.offsetHeight - 10) + 'px';
    menu.querySelectorAll<HTMLElement>('[data-s]').forEach((b) => (b.onclick = () => { haptic(); (menu as any).close(); if (+b.dataset.s! !== c.season) c.onSeason(+b.dataset.s!); }));
  };
  // the blur patch behind the logo only shows once the logo has loaded; a logo that fails to load falls back to the title (no stray blur spot)
  { const lw = el.querySelector<HTMLElement>('.logowrap'), li = lw?.querySelector('img');
    if (lw && li) { const ok = () => {
        if (!li.dataset.t) {   // a logo can come untrimmed (TMDB pads them with transparent margins; the 2.5 s limit of withLogo or the cached page may have skipped the cut): cut it here, then size it by what is visible, as the iOS app does
          li.dataset.t = '1'; void trimmed(li.currentSrc || li.src).then((u) => { if (u && u !== li.src) li.src = u; else ok(); }); return;
        }
        if (matchMedia('(min-width:700px)').matches && !document.documentElement.classList.contains('desk') && li.naturalWidth > 0) {   // tablet: every logo is scaled to fit one box (280x110, same box as the iOS app), small ones are enlarged; the blur patch follows the logo's size
          const s = Math.min(280 / li.naturalWidth, 110 / li.naturalHeight), w = Math.round(li.naturalWidth * s), h = Math.round(li.naturalHeight * s);
          li.style.cssText += `;width:${w}px;height:${h}px;max-width:none;max-height:none`;
          lw.style.setProperty('--px', `${Math.round(w * 0.3 + 20)}px`); lw.style.setProperty('--pt', `${Math.round(h * 0.3 + 20)}px`); lw.style.setProperty('--pb', `${Math.round(h * 0.4 + 80)}px`);   // Android's patch (Detail.kt): ellipse 1.6w+40 x 1.7h+100 centred 0.05h+30 below the logo's centre
        }
        lw.classList.add('ok');
        { const r = li.getBoundingClientRect(); dbg(el, `logo ${li.src.startsWith('data:') ? 'data' : li.src.slice(-30)} nat:${li.naturalWidth}x${li.naturalHeight} shown:${Math.round(r.width)}x${Math.round(r.height)} w${innerWidth} cls:${li.className}`); }
      }; li.addEventListener('load', ok); if (li.complete && li.naturalWidth) ok(); li.addEventListener('error', () => { const h = document.createElement('h1'); h.textContent = m.name; lw.replaceWith(h); }); } }
  el.querySelectorAll<HTMLElement>('.gep[data-v]').forEach((b) => (b.onclick = (e) => { if ((e.target as HTMLElement).closest('[data-em],.gepexp')) return; c.onEp(b.dataset.v!); }));
  // press and hold anywhere on an episode card = its options (same menu as the ⋯ button)
  el.querySelectorAll<HTMLElement>('.gep[data-v]').forEach((b) => {
    let tm = 0, x0 = 0, y0 = 0, fired = false;
    const stop = () => clearTimeout(tm);
    b.addEventListener('touchstart', (e) => { fired = false; x0 = e.touches[0].clientX; y0 = e.touches[0].clientY; tm = window.setTimeout(() => { fired = true; haptic(); c.onEpMenu(b.dataset.v!); }, 450); }, { passive: true });
    b.addEventListener('touchmove', (e) => { if (Math.abs(e.touches[0].clientX - x0) > 8 || Math.abs(e.touches[0].clientY - y0) > 8) stop(); }, { passive: true });
    b.addEventListener('touchend', stop, { passive: true }); b.addEventListener('touchcancel', stop, { passive: true });
    b.addEventListener('click', (e) => { if (fired) { e.stopImmediatePropagation(); e.preventDefault(); fired = false; } }, true);
    b.addEventListener('contextmenu', (e) => { e.preventDefault(); if (!fired) c.onEpMenu(b.dataset.v!); });
  });
  el.querySelectorAll<HTMLElement>('[data-em]').forEach((b) => (b.onclick = (e) => { e.stopPropagation(); c.onEpMenu(b.dataset.em!); }));
  el.querySelectorAll<HTMLElement>('[data-yt]').forEach((b) => (b.onclick = () => openTrailer(b.dataset.yt!)));

  // the art stays put while the page scrolls over it; pulling down past the top makes it bigger (no black gap)
  const art = $q(el, '#gart');
  const sc = scroller as any;
  if (sc._gscroll) scroller.removeEventListener('scroll', sc._gscroll);
  const timeline = !!CSS.supports?.('animation-timeline: scroll()');
  sc._gscroll = () => {
    const a = el.querySelector<HTMLElement>('#gart'); if (!a) return; const y = scroller.scrollTop;
    if (y < 0) { a.style.translate = `0 ${y}px`; a.style.scale = String(1 + -y / a.clientHeight); a.style.transformOrigin = 'top center'; }
    else { a.style.translate = ''; a.style.scale = ''; if (!timeline) a.style.transform = `translate3d(0,${(y * 0.5).toFixed(1)}px,0)`; }
  };
  scroller.addEventListener('scroll', sc._gscroll, { passive: true });
  // portrait art without text; then (test switch) the cropped trailer after a moment
  const showArt = (u: string, portrait: boolean) => {
    if (art.style.backgroundImage.includes(u)) return;
    art.style.backgroundImage = `url(${u})`; art.classList.toggle('portrait', portrait);
    if (art.style.opacity === '0') { art.style.transition = 'opacity .3s ease'; art.style.opacity = '1'; }
  };
  // iPad / PC width (Apple TV style): landscape backdrop across the full width, subject placed by focalPoint (same as Android/iOS)
  if (matchMedia('(min-width:700px)').matches && !document.documentElement.classList.contains('desk')) {
    void (async () => {
      // same picture as the iOS app (Meta.bgURL: the title's own background, else metahub's, else the poster; metahub /medium/ -> /big/), not TMDB's best-voted backdrop: that one showed a different picture (faces cut)
      const hi = (x: string) => x.replace('/medium/', '/big/').replace('/small/', '/big/'), imdb0 = m.id.split(':')[0];
      const u = (await tmdbMainBackdrop(m.id, m.type)) ?? imgUrl(m.background ? hi(m.background) : /^tt\d+$/.test(imdb0) ? `https://images.metahub.space/background/medium/${imdb0}/img` : m.poster || ''); if (!u) return;
      art.classList.remove('portrait'); art.classList.add('wide'); art.style.backgroundImage = `url(${u})`;
      dbg(el, `b${__BUILD__} key:${!!TMDB_KEY} bd:${u.slice(-40)} m.bg:${(m.background || '').slice(-30)} cine:${!!m.fromCinesense}`);
      const show = () => { art.style.transition = 'opacity .25s ease'; art.style.opacity = '1'; };   // shown only once the subject position is known: no jump
      const im = new Image(); im.crossOrigin = 'anonymous'; im.src = u;
      try { await im.decode(); } catch { show(); return; }
      const f = await focalPoint(im); const box = art.getBoundingClientRect();
      // brightness of the picture behind the text (bottom left): the brighter, the stronger the scrim; the logo goes white when its own brightness is close
      const rgbOf = (src: CanvasImageSource, sx: number, sy: number, sw: number, sh: number, alphaOnly: boolean): [number, number, number] | null => {
        try {
          const c = document.createElement('canvas'); c.width = 24; c.height = 12; const g = c.getContext('2d', { willReadFrequently: true })!;
          g.drawImage(src, sx, sy, sw, sh, 0, 0, 24, 12); const d = g.getImageData(0, 0, 24, 12).data; let r = 0, gg = 0, b = 0, n = 0;
          for (let i = 0; i < 288; i++) { const a = d[i * 4 + 3] / 255; if (alphaOnly && a < 0.5) continue; r += d[i * 4] / 255; gg += d[i * 4 + 1] / 255; b += d[i * 4 + 2] / 255; n++; }
          return n ? [r / n, gg / n, b / n] : null;
        } catch { return null; }
      };
      const bg = rgbOf(im, im.naturalWidth * 0.05, im.naturalHeight * 0.45, im.naturalWidth * 0.45, im.naturalHeight * 0.55, false);
      if (bg) {
        art.style.setProperty('--scrim', Math.min(0.62, Math.max(0.18, 0.12 + (0.299 * bg[0] + 0.587 * bg[1] + 0.114 * bg[2]) * 0.85)).toFixed(2));
        const lg = el.querySelector<HTMLImageElement>('.gdin img.logo');
        if (lg) { const li = new Image(); li.crossOrigin = 'anonymous'; li.src = lg.src; try { await li.decode(); const ll = rgbOf(li, 0, 0, li.naturalWidth, li.naturalHeight, true); const bl = 0.299 * bg[0] + 0.587 * bg[1] + 0.114 * bg[2], eff = bl * (1 - Math.min(0.62, Math.max(0.18, 0.12 + bl * 0.85)) * 0.9); if (eff >= 0.35) lg.classList.remove('dark');   // a dark logo stays as it is on a bright picture
          if (ll) { const df = Math.abs(0.299 * ll[0] + 0.587 * ll[1] + 0.114 * ll[2] - eff); if (df < 0.45) lg.classList.add('halo'); } } catch { /* logo not readable here: keep its own colours */ } }
      }
      if (!f || !box.width) { show(); return; }
      art.style.backgroundPosition = coverPosition(im.naturalWidth, im.naturalHeight, box.width, box.height, f, 0.38);
      show();
    })();
    return;
  }
  if (!seed) void portraitArt(m.id, m.type).then((u) => {
    const fb = imgUrl(m.background || m.poster || ''), src = u ?? fb; if (!src) return;
    const im = new Image(); im.src = src;
    im.decode().then(() => { if (u) artMemo.set(m.id, u); showArt(src, !!u); }).catch(() => showArt(src, !!u));
  });
}
/** Official trailers first (TMDB lists them in upload order), then other trailers. */
function trailerOrder(l: any[]): any[] {
  const score = (x: any) => (/official trailer/i.test(x.name) ? 0 : x.official ? 1 : /trailer/i.test(x.name) ? 2 : 3);
  return [...l].sort((a, b) => score(a) - score(b));
}
function $q(el: HTMLElement, s: string) { return el.querySelector<HTMLElement>(s)!; }

/** Trailer card tapped: plays inside the page (16:9, sound on). */
export function openTrailer(key: string) {
  if (DESKTOP && /Mac/.test(navigator.userAgent)) { openLink('https://www.youtube.com/watch?v=' + encodeURIComponent(key)); return; }   // YouTube refuses pages without a web address (tauri://)
  const f = document.createElement('div'); f.className = 'gtrlfull';
  f.innerHTML = `<iframe src="https://www.youtube-nocookie.com/embed/${encodeURIComponent(key)}?autoplay=1&playsinline=1&rel=0&modestbranding=1&fs=1" allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen title="trailer"></iframe>
    <button class="gcirc gtrlx" aria-label="close"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M6 6l12 12M18 6L6 18"/></svg></button>`;
  document.body.appendChild(f);
  f.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 200, easing: 'ease-out' });
  f.querySelector<HTMLElement>('.gtrlx')!.onclick = () => { haptic(); const a = f.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, fill: 'forwards' }); a.onfinish = () => f.remove(); };
}

// ---------------- choosing the UI ----------------
const choiceHTML = (cur: string) => `<div class="uich">
  <button data-ui="orbo" class="${cur === 'orbo' ? 'on' : ''}"><span class="uimk classic"><i></i><i></i><i></i></span><b>Orbo</b><small>${esc(tr('Giao diện hiện tại', 'Current look'))}</small></button>
  <button data-ui="glass" class="${cur === 'glass' ? 'on' : ''}"><span class="uimk glassmk"><i></i><i></i><i></i></span><b>Orbo Glass</b><small>${esc(tr('Poster lớn, viền kính (thử nghiệm)', 'Big posters, glass edges (test)'))}</small></button></div>`;
/** First time on Home: pick the look once (changeable in Settings > Appearance). */
export function maybeChooseUi(onPick: () => void) {
  if (!state.current || state.current.id === 'DEMO' && !location.search.includes('choose')) return;
  return; // the look is no longer chosen: Glass only
  if (pref<string | null>('webUi', null) !== null) return;
  const s = sheet(`<h3>${esc(tr('Chọn giao diện', 'Choose a look'))}</h3>${choiceHTML('orbo')}<p class="note" style="margin:10px 0 0">${esc(tr('Đổi lại bất cứ lúc nào trong Cài đặt › Giao diện.', 'Change it any time in Settings › Appearance.'))}</p>`, () => { if (pref<string | null>('webUi', null) === null) setPref('webUi', 'orbo'); });
  s.querySelectorAll<HTMLElement>('[data-ui]').forEach((b) => (b.onclick = () => { setPref('webUi', b.dataset.ui); applyUi(); (s as any).close(); onPick(); }));
}
export function uiSettingsHTML(): string {
  return `<h3 class="sec">${esc(tr('Kiểu giao diện', 'Look'))}</h3>${choiceHTML(isGlass() ? 'glass' : 'orbo')}`;
}
export function bindUiSettings(el: HTMLElement, redraw: () => void) {
  el.querySelectorAll<HTMLElement>('.uich [data-ui]').forEach((b) => (b.onclick = () => { setPref('webUi', b.dataset.ui); applyUi(); haptic(); redraw(); }));
}

// ---------------- large title -> small title in a glass bar when scrolled (Library, Settings…) ----------------
let gnav: HTMLElement | null = null;
function syncNav() {
  if (!isGlass()) { gnav?.classList.remove('on'); return; }
  const h = document.querySelector<HTMLElement>('#view h1.big:not(.sbig)');
  if (!gnav) { gnav = document.createElement('div'); gnav.className = 'gnavbar'; gnav.innerHTML = '<b></b>'; document.body.appendChild(gnav); }
  const show = !!h && h.getBoundingClientRect().bottom < (parseFloat(getComputedStyle(gnav).paddingTop) || 0) + 30;
  if (h) gnav.querySelector('b')!.textContent = h.textContent;
  gnav.classList.toggle('on', show);
}
addEventListener('scroll', syncNav, { passive: true });
addEventListener('hashchange', () => requestAnimationFrame(syncNav));


// ---- extra ratings from MDBList (same as iOS/Android: only the enabled `rate_*` ones, needs the MDBList key, 24 h cache) ----
export const RATE_SOURCES: [string, string][] = [['tomatoes', '🍅 RT'], ['tomatoesaudience', '🍿'], ['metacritic', 'MC'], ['trakt', 'Trakt'], ['letterboxd', 'LB'], ['tmdb', 'TMDB']];
/** Desktop app: the sources' own logos and full names. Windows draws the emoji of the phone app in its own style, so they did not look like the originals. */
const RATE_NAMES: Record<string, string> = { tomatoes: 'Rotten Tomatoes', tomatoesaudience: 'Rotten Tomatoes Audience', metacritic: 'Metacritic', trakt: 'Trakt', letterboxd: 'Letterboxd', tmdb: 'TMDB' };
const rateLogo = (k: string) => (k === 'tmdb' ? '<i class="rl tm">TMDB</i>' : `<img class="rl" src="${k === 'trakt' ? '/trackers/trakt.png' : `/ratings/${k === 'tomatoesaudience' ? 'audience' : k}.svg`}" alt="${RATE_NAMES[k]}">`);
export const rateLabel = (k: string, n: string) => (DESKTOP ? `<span class="rln">${rateLogo(k)}${k === 'tmdb' ? 'The Movie Database' : RATE_NAMES[k]}</span>` : `<span>${esc(n)}</span>`);
export function mdbKey(): string { return String(links().mdblist?.access || (state.current as any)?.trackerSecrets?.mdblist?.token || pref<string>('mdblistKey', '') || '').trim(); }
async function fillRatings(el: HTMLElement, imdb: string, series: boolean) {
  const key = mdbKey(); const wanted = RATE_SOURCES.filter(([k]) => pref(`rate_${k}`, false));
  const box = el.querySelector<HTMLElement>('#xrate'); if (!key || !wanted.length || !box || !/^tt\d+/.test(imdb)) return;
  const j: any = await getJSON(`https://api.mdblist.com/imdb/${series ? 'show' : 'movie'}/${imdb.split(':')[0]}?apikey=${encodeURIComponent(key)}`, 24 * 3600_000).catch(() => null);
  const arr: any[] = j?.ratings; if (!Array.isArray(arr)) return;
  box.outerHTML = wanted.map(([k, n]) => {
    const v = Number(arr.find((r) => r.source === k)?.value); if (!(v > 0)) return '';
    const s = k === 'letterboxd' || k === 'tmdb' ? v.toFixed(1) : `${Math.round(v)}${k === 'metacritic' ? '' : '%'}`;
    return DESKTOP ? `<span class="gbadge xr lg" title="${RATE_NAMES[k]}">${rateLogo(k)} ${s}</span>` : `<span class="gbadge xr"><b>${esc(n)}</b> ${s}</span>`;
  }).join('');
}
