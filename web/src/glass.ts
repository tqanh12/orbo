/** "Orbo Glass": a second web UI to test (20/12), styled after a big-poster streaming home on iPhone.
 *  Chosen per profile (pref webUi = 'orbo' | 'glass'); the classic UI stays the default. Phone portrait first. */
import { esc, getJSON, haptic } from './util';
import './glass.css';
import { lang } from './i18n';
import { I, imgUrl, posterCard, sheet } from './ui';
import { state, pref, setPref, inList, toggleList } from './store';
import { TMDB_KEY } from './config';
import type * as A from './addons';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
export const isGlass = () => pref<string>('webUi', 'orbo') === 'glass';
/** Test switch: play the (landscape) trailer cropped to portrait inside the big poster. */
export const glassTrailer = () => pref('glassTrailer', false);
export function applyUi() { document.documentElement.classList.toggle('glass', !!state.current && isGlass()); requestAnimationFrame(syncTabBlob); }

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
const zoomOK = () => isGlass() && innerWidth < 700 && !matchMedia('(prefers-reduced-motion: reduce)').matches;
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
export function seedArt(id: string): string | null {
  const z = zoomFrom;
  return artMemo.get(id) ?? (z && z.id === id && Date.now() - z.t < 20000 && z.src ? z.src : null);
}
/** Loading state of the Glass detail page: the art (seedArt) + grey bars where logo / buttons / text will be. */
export function glassSkeleton(id: string, back: string): string {
  const a = seedArt(id);
  return `<div class="gd gsk"><button class="gcirc gback" id="bk" aria-label="back">${back}</button>
    <div class="gdart${a ? ' portrait' : ''}" style="${a ? `background-image:url(${a.replace(/[()"]/g, encodeURIComponent)})` : ''}"></div>
    <div class="gdhead"><div class="gblur"></div><div class="gdin"><i class="skel" style="width:52%;height:44px"></i><i class="skel" style="width:40%;height:12px"></i>
    <div class="gbtns"><i class="skel" style="flex:1;height:50px;border-radius:999px"></i><i class="skel" style="width:50px;height:50px;border-radius:50%"></i></div>
    <i class="skel" style="width:100%;height:12px"></i><i class="skel" style="width:86%;height:12px"></i></div></div></div>`;
}
const veil = () => { const v = document.createElement('div'); v.style.cssText = 'position:fixed;inset:0;z-index:199;background:#000;pointer-events:none;'; document.body.appendChild(v); return v; };
addEventListener('hashchange', () => {
  const z = zoomFrom; if (!z || Date.now() - z.t > 1500 || !location.hash.startsWith('#/title/') || !z.el.isConnected || !z.src) return;
  const r = z.el.getBoundingClientRect();
  const g = ghost(z.src, r), v = veil();
  z.el.style.visibility = 'hidden';
  // black comes in fast behind the growing poster (hides the page swap); the poster lands exactly on the detail page's art, then
  // poster + black fade together and the page (its loading state, or the real page when cached) is already there with the same picture
  v.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 140, easing: 'ease-out', fill: 'forwards' });
  const a = g.animate([{ transform: 'none', borderRadius: '14px' }, { transform: artT(r), borderRadius: '0px' }], { duration: 380, easing: EASE, fill: 'forwards' });
  a.onfinish = () => {
    z.el.style.visibility = '';
    g.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, easing: 'ease-out', fill: 'forwards' }).onfinish = () => g.remove();
    v.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 160, easing: 'ease-out', fill: 'forwards' }).onfinish = () => v.remove();
  };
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
async function tmdbId(imdb: string, type: string): Promise<{ id: number; kind: string; poster?: string } | null> {
  if (!TMDB_KEY) return null;
  const f: any = await getJSON(`https://api.themoviedb.org/3/find/${imdb.split(':')[0]}?external_source=imdb_id${tmdbKey()}`, 24 * 3600_000, tmdbHdr()).catch(() => null);
  const hit = type === 'series' ? f?.tv_results?.[0] : f?.movie_results?.[0];
  return hit ? { id: hit.id, kind: type === 'series' ? 'tv' : 'movie', poster: hit.poster_path } : null;
}
/** Portrait key art WITHOUT text (the logo is drawn on top), best voted; else the normal poster. Cached a day. */
export async function portraitArt(imdb: string, type: string): Promise<string | null> {
  const t = await tmdbId(imdb, type); if (!t) return null;
  const im: any = await getJSON(`https://api.themoviedb.org/3/${t.kind}/${t.id}/images?include_image_language=null${tmdbKey()}`, 24 * 3600_000, tmdbHdr()).catch(() => null);
  const p = ((im?.posters ?? []) as any[]).filter((x) => !x.iso_639_1).sort((a, b) => (b.vote_average ?? 0) - (a.vote_average ?? 0) || (b.width ?? 0) - (a.width ?? 0))[0];
  return p?.file_path ? 'https://image.tmdb.org/t/p/w780' + p.file_path : null;
}
/** First YouTube trailer (profile language, then English). */
export async function trailerKey(imdb: string, type: string): Promise<string | null> {
  const t = await tmdbId(imdb, type); if (!t) return null;
  const v: any = await getJSON(`https://api.themoviedb.org/3/${t.kind}/${t.id}/videos?include_video_language=${lang()},en,null${tmdbKey()}`, 24 * 3600_000, tmdbHdr()).catch(() => null);
  const all = ((v?.results ?? []) as any[]).filter((x) => x.site === 'YouTube');
  return (all.find((x) => x.type === 'Trailer' && x.official) ?? all.find((x) => x.type === 'Trailer') ?? all.find((x) => x.type === 'Teaser'))?.key ?? null;
}

/** A muted YouTube trailer cropped to fill a portrait box (test). Returns a stop function. */
export function playCropped(box: HTMLElement, key: string, onState?: (playing: boolean) => void): () => void {
  const wrap = document.createElement('div'); wrap.className = 'gtrl';
  const src = `https://www.youtube-nocookie.com/embed/${encodeURIComponent(key)}?autoplay=1&mute=1&controls=0&playsinline=1&loop=1&playlist=${encodeURIComponent(key)}&modestbranding=1&rel=0&iv_load_policy=3&disablekb=1&fs=0&enablejsapi=1&vq=hd1080`;
  wrap.innerHTML = `<iframe src="${src}" allow="autoplay; encrypted-media" title="trailer" tabindex="-1"></iframe>`;
  box.appendChild(wrap);
  const fr = wrap.querySelector('iframe')!;
  const fit = () => { const h = box.clientHeight, w = box.clientWidth; const fh = Math.max(h, (w * 9) / 16), fw = (fh * 16) / 9; fr.style.width = fw + 'px'; fr.style.height = fh + 'px'; };
  fit(); const ro = new ResizeObserver(fit); ro.observe(box);
  // YouTube shows its title bar / spinner for a moment: reveal only after it had time to start
  const tm = window.setTimeout(() => { wrap.classList.add('on'); onState?.(true); }, 2600);
  return () => { clearTimeout(tm); ro.disconnect(); wrap.classList.remove('on'); onState?.(false); setTimeout(() => wrap.remove(), 450); };
}
export function ytCommand(box: HTMLElement, func: string) {
  box.querySelectorAll('iframe').forEach((f) => f.contentWindow?.postMessage(JSON.stringify({ event: 'command', func, args: [] }), '*'));
}
const muteIcon = (muted: boolean) => muted
  ? '<svg viewBox="0 0 24 24"><path d="M4 9h4l5-4v14l-5-4H4z" fill="currentColor" stroke="none"/><path d="M17 9l4 6M21 9l-4 6"/></svg>'
  : '<svg viewBox="0 0 24 24"><path d="M4 9h4l5-4v14l-5-4H4z" fill="currentColor" stroke="none"/><path d="M16.5 8.5a5 5 0 0 1 0 7M19 6a8.5 8.5 0 0 1 0 12"/></svg>';

// ---------------- Home hero ----------------
let gTimer: number | undefined;
const SLIDE_MS = 8000, SLIDE_TRAILER_MS = 30000, NUDGE = 46; // the next picture waits under the current one, NUDGE px to the side
/** Stacked pages (not side by side): the next picture lies under the current one, shifted a little to the side. Swiping moves the current
 *  picture away and fades it out while the next one slides to the centre and fades in; logo, text and buttons don't move, they fade out
 *  in place and the new ones fade in once the change is done. The picture layer scrolls up slower than the page (parallax). */
export function glassHero(hero: HTMLElement, heads: A.Meta[]) {
  clearTimeout(gTimer);
  const p = state.current!;
  const n = heads.length;
  hero.className = 'hero ghero';
  const meta = (m: A.Meta) => [m.type === 'series' ? tr('Phim bộ', 'TV Show') : tr('Phim', 'Movie'), ...(m.genres ?? []).slice(0, 2)].map(esc).join(' · ');
  hero.innerHTML = `<div class="gpics">${heads.map((m, k) => `<div class="gart" data-k="${k}" style="background-image:url(${esc(imgUrl(m.background || m.poster))})"></div>`).join('')}</div>
    <div class="gblur"></div><div class="gshade"></div>
    <div class="ginfos">${heads.map((m, k) => `<div class="ginfo" data-k="${k}">${m.logo ? `<img class="logo${m.logoDark ? ' dark' : ''}" src="${esc(imgUrl(m.logo))}" alt="${esc(m.name)}">` : `<h2>${esc(m.name)}</h2>`}
      <div class="gmeta">${meta(m)}${m.imdbRating ? ` <span class="gbadge">IMDb ${esc(String(m.imdbRating))}</span>` : ''}</div>
      ${m.description ? `<div class="gdesc">${esc(m.description)}</div>` : ''}
      <div class="gbtns"><a class="gplay" href="#/title/${m.type}/${encodeURIComponent(m.id)}">${I.play}<span>${esc(tr('Phát', 'Play'))}</span></a><button class="gplus" data-l="${k}" aria-label="My List">${inList(p.watchlist, m.id) ? I.check : I.plus}</button></div></div>`).join('')}</div>
    <button class="gmute hidden" aria-label="sound">${muteIcon(true)}</button>`;
  const arts = [...hero.querySelectorAll<HTMLElement>('.gart')], infos = [...hero.querySelectorAll<HTMLElement>('.ginfo')];
  const dots = makeDots(n, 'gdots'); if (n > 1) hero.appendChild(dots.el);
  const mute = hero.querySelector<HTMLElement>('.gmute')!;
  let muted = true, cur = 0, busy = false;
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
  let stop: (() => void) | null = null, trailerTm: number | undefined;
  const dur = () => (glassTrailer() ? SLIDE_TRAILER_MS : SLIDE_MS);
  const arm = () => { clearTimeout(gTimer); if (n > 1) gTimer = window.setTimeout(() => { if (hero.isConnected) go(cur + 1, 1); }, dur()); };
  const startTrailer = (k: number) => {
    stop?.(); stop = null; clearTimeout(trailerTm); mute.classList.add('hidden'); hero.classList.remove('playing');
    if (!glassTrailer()) return;
    trailerTm = window.setTimeout(async () => {
      const m = heads[k]; const key = await trailerKey(m.id, m.type); if (!key || cur !== k || !hero.isConnected) return;
      stop = playCropped(arts[k], key, (on) => { mute.classList.toggle('hidden', !on); hero.classList.toggle('playing', on); if (on && !muted) setTimeout(() => ytCommand(arts[k], 'unMute'), 300); });
    }, 3000);
  };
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
    setTimeout(() => { cur = nk; rest(cur); busy = false; arm(); startTrailer(cur); }, ms);
  };
  const back = (from: number) => { // swipe not far enough: everything returns
    const ms = 320; busy = true;
    arts.forEach((a) => { a.style.transition = `transform ${ms}ms ease, opacity ${ms}ms ease`; });
    arts.forEach((a, i) => { if (i === cur) { a.style.opacity = '1'; a.style.transform = ''; } else a.style.opacity = '0'; });
    showInfo(cur, true); void from;
    setTimeout(() => { rest(cur); busy = false; arm(); }, ms);
  };
  // the finger: horizontal moves page, vertical scrolls the page as usual
  let sx = 0, sy = 0, st = 0, lock: '' | 'x' | 'y' = '', t = 0, dir = 1;
  hero.addEventListener('touchstart', (e) => { if (busy || n < 2) return; sx = e.touches[0].clientX; sy = e.touches[0].clientY; st = Date.now(); lock = ''; t = 0; clearTimeout(gTimer); }, { passive: true });
  hero.addEventListener('touchmove', (e) => {
    if (busy || n < 2) return;
    const dx = e.touches[0].clientX - sx, dy = e.touches[0].clientY - sy;
    if (!lock && (Math.abs(dx) > 8 || Math.abs(dy) > 8)) lock = Math.abs(dx) > Math.abs(dy) ? 'x' : 'y';
    if (lock !== 'x') return;
    e.preventDefault();
    dir = dx < 0 ? 1 : -1; t = Math.min(1, Math.abs(dx) / (hero.clientWidth * 0.75));
    paint(t, (cur + dir + n) % n, dir);
  }, { passive: false });
  hero.addEventListener('touchend', (e) => {
    if (lock !== 'x') { if (!busy) arm(); return; }
    const dx = e.changedTouches[0].clientX - sx, fast = Math.abs(dx) / Math.max(1, Date.now() - st) > 0.45;
    if (t > 0.28 || (fast && Math.abs(dx) > 30)) { haptic(); go(cur + dir, dir, t); } else back(t);
    lock = '';
  }, { passive: true });
  hero.addEventListener('click', (e) => {
    if ((e.target as HTMLElement).closest('a,button') || busy) return;
    const m = heads[cur]; if (m) location.hash = `#/title/${m.type}/${encodeURIComponent(m.id)}`;
  });
  mute.onclick = (e) => { e.stopPropagation(); muted = !muted; mute.innerHTML = muteIcon(muted); ytCommand(arts[cur], muted ? 'mute' : 'unMute'); };
  // picture layer scrolls up slower than the page (CSS scroll timeline where Safari has it, else a scroll listener)
  if (!CSS.supports?.('animation-timeline: scroll()')) {
    const pics = hero.querySelector<HTMLElement>('.gpics')!;
    const para = () => { if (!hero.isConnected) { removeEventListener('scroll', para); return; } const y = Math.max(0, scrollY); if (y < hero.offsetHeight + 50) pics.style.transform = `translate3d(0,${(y * 0.45).toFixed(1)}px,0)`; };
    addEventListener('scroll', para, { passive: true }); para();
  }
  rest(0); showInfo(0, false); dots.set(0, n > 1 ? dur() : 0); arm(); startTrailer(0);
}

// ---------------- detail page ----------------
export type GlassCtx = {
  m: A.Meta; isSeries: boolean; vids: A.Video[]; seasons: number[]; season: number; doneIds: Set<string>; next?: A.Video;
  info: { tagline: string; genres: string[]; cast: any[]; crew: any[]; trailers: any[]; similar: any[] } | null;
  rt: (v: A.Video) => number; still: (v: A.Video) => string | undefined; overview: (v: A.Video) => string | undefined; progress: (v: A.Video) => number; more: boolean;
  onBack: () => void; onPlay: () => void; onEp: (vid: string) => void; onEpMenu: (vid: string) => void; onSeason: (s: number) => void; onMore: () => void; onList: () => void; onRate: (btn: HTMLElement) => void;
};
let detailStop: (() => void) | null = null;
const fmtMin = (min: number) => (min >= 60 ? `${Math.floor(min / 60)}${tr('g', 'h')} ${min % 60 ? (min % 60) + tr('p', 'm') : ''}`.trim() : `${min}${tr('p', 'm')}`);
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
  const playLbl = isSeries && nx ? `${tr('Phát', 'Play')} S${nx.season}, ${tr('T', 'E')}${nx.episode}` : tr('Phát', 'Play');
  const epCard = (v: A.Video) => {
    const rt = c.rt(v), pr = c.progress(v), done = c.doneIds.has(v.id), ov = c.overview(v);
    const pic = c.still(v) ?? (v.thumbnail ? imgUrl(v.thumbnail) : '');
    return `<div class="gep ${done ? 'done' : ''}" data-v="${esc(v.id)}" role="button"><div class="gepimg">${pic ? `<img loading="lazy" src="${esc(pic)}" alt="">` : ''}</div><div class="gepblur">${pic ? `<img loading="lazy" src="${esc(pic)}" alt="">` : ''}</div>
      <div class="geptx"><small>${esc(tr('TẬP', 'EPISODE'))} ${v.episode}</small><b>${esc(v.title || `${tr('Tập', 'Episode')} ${v.episode}`)}</b><p>${esc(ov ?? '')}</p>
      <div class="gepft"><span>${done ? I.check : I.play}${rt ? esc(fmtMin(rt)) : ''}</span>${pr > 0.01 ? `<i class="gepbar"><i style="width:${pr * 100}%"></i></i>` : ''}<button class="gepmore" data-em="${esc(v.id)}" aria-label="more">•••</button></div></div></div>`;
  };
  const row = (title: string, key: string, body: string, cls = '') => body ? `<section class="gsec"><h3>${esc(title)}<span class="chev">›</span></h3><div class="gstrip ${cls}" data-row="${key}">${body}</div></section>` : '';
  el.innerHTML = `<div class="gd"><button class="gcirc gback" id="bk" aria-label="back">${I.back}</button>
    <div class="gdart${seed ? ' portrait' : ''}" id="gart" style="background-image:url(${esc(seed ?? imgUrl(m.background || m.poster))})"></div>
    <div class="gdhead"><div class="gblur"></div><div class="gdin">
      ${m.logo ? `<img class="logo${m.logoDark ? ' dark' : ''}" src="${esc(imgUrl(m.logo))}" alt="${esc(m.name)}">` : `<h1>${esc(m.name)}</h1>`}
      <div class="gmeta">${line}</div>
      <div class="gbtns"><button class="gplay wide" id="play">${I.play}<span>${esc(playLbl)}</span></button><button class="gplus" id="wl" aria-label="My List">${inList(p.watchlist, m.id) ? I.check : I.plus}</button></div>
      ${m.description ? (m.description.length < 80 ? `<div class="gdesc2 open short"><span>${esc(m.description)}</span></div>` : `<div class="gdesc2 ${c.more ? 'open' : ''}" id="more"><span>${esc(m.description)}</span><button class="gmore">${esc(c.more ? tr('ẨN', 'LESS') : tr('THÊM', 'MORE'))}</button></div>`) : ''}
      <div class="gfacts">${facts}${m.imdbRating ? ` <span class="gbadge">IMDb ${esc(String(m.imdbRating))}</span>` : ''}<button class="gbadge rate" id="rate">${rated === 3 ? I.heart : rated === 1 ? I.thumbDown : I.thumbUp}</button></div>
    </div></div>
    <div class="gdbody">
      ${isSeries && c.seasons.length ? `<section class="gsec"><h3 class="gseason">${esc(c.season === 0 ? tr('Đặc biệt', 'Specials') : `${tr('Mùa', 'Season')} ${c.season}`)}${c.seasons.length > 1 ? `<span class="chev down">⌄</span><select id="seasel">${c.seasons.map((s) => `<option value="${s}" ${s === c.season ? 'selected' : ''}>${s === 0 ? esc(tr('Đặc biệt', 'Specials')) : `${esc(tr('Mùa', 'Season'))} ${s}`}</option>`).join('')}</select>` : ''}</h3>
        <div class="gstrip geps" data-row="eps${c.season}">${c.vids.filter((v) => v.season === c.season).map(epCard).join('')}</div></section>` : ''}
      ${row(tr('Trailer', 'Trailers'), 'trl', trailerOrder(info?.trailers ?? []).map((x: any) => `<button class="gtrlcard" data-yt="${esc(x.key)}"><img loading="lazy" src="https://i.ytimg.com/vi/${esc(x.key)}/hq720.jpg" onerror="this.onerror=null;this.src='https://i.ytimg.com/vi/${esc(x.key)}/mqdefault.jpg'" alt=""><span class="gtt"><b>${esc(x.name)}</b><small>${I.play}</small></span></button>`).join(''), 'wide')}
      ${row(tr('Liên quan', 'Related'), 'sim', (info?.similar ?? []).map((x: any) => posterCard(x)).join(''))}
      ${row(tr('Diễn viên và đoàn phim', 'Cast & Crew'), 'cast', [...(info?.cast ?? []), ...(info?.crew ?? [])].map((x: any) => `<div class="gperson"><span class="ph">${x.photo ? `<img loading="lazy" src="${esc(x.photo)}" alt="">` : ''}</span><b>${esc(x.name)}</b><small>${esc(x.role)}</small></div>`).join(''))}
      ${!info ? '<div class="spin"></div>' : ''}
      <div style="height:60px"></div>
    </div></div>`;
  scroller.scrollTop = keepY;
  el.querySelectorAll<HTMLElement>('[data-row]').forEach((r) => { const x = keepX.get(r.dataset.row!); if (x != null) r.scrollLeft = x; });
  // first draw of a series: the next episode to watch is the first card on screen
  if (isSeries && nx && !keepX.has(`eps${c.season}`)) { const card = el.querySelector<HTMLElement>(`.gep[data-v="${CSS.escape(nx.id)}"]`); const strip = card?.parentElement; if (card && strip) strip.scrollLeft = card.offsetLeft - strip.offsetLeft - 16; }
  $q(el, '#bk').onclick = () => zoomBack(c.onBack);
  $q(el, '#play').onclick = c.onPlay;
  $q(el, '#wl').onclick = c.onList;
  $q(el, '#rate').onclick = (e) => c.onRate(e.currentTarget as HTMLElement);
  const mo = el.querySelector<HTMLElement>('#more'); if (mo) mo.onclick = c.onMore;
  const ss = el.querySelector<HTMLSelectElement>('#seasel'); if (ss) ss.onchange = () => c.onSeason(+ss.value);
  el.querySelectorAll<HTMLElement>('.gep[data-v]').forEach((b) => (b.onclick = (e) => { if ((e.target as HTMLElement).closest('[data-em]')) return; c.onEp(b.dataset.v!); }));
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
  void portraitArt(m.id, m.type).then((u) => { if (!u) return; const im = new Image(); im.src = u; im.decode().then(() => { artMemo.set(m.id, u); if (art.style.backgroundImage.includes(u)) return; art.style.backgroundImage = `url(${u})`; art.classList.add('portrait'); }).catch(() => undefined); });
  detailStop?.(); detailStop = null;
  if (glassTrailer() && !(el as any)._gtrl) {
    (el as any)._gtrl = true;
    const k = info?.trailers?.[0]?.key;
    const start = async () => { const key = k ?? await trailerKey(m.id, m.type); const a = el.querySelector<HTMLElement>('#gart'); if (!key || !a || !a.isConnected) return; detailStop = playCropped(a, key); };
    window.setTimeout(start, 2500);
  }
}
/** Official trailers first (TMDB lists them in upload order), then other trailers. */
function trailerOrder(l: any[]): any[] {
  const score = (x: any) => (/official trailer/i.test(x.name) ? 0 : x.official ? 1 : /trailer/i.test(x.name) ? 2 : 3);
  return [...l].sort((a, b) => score(a) - score(b));
}
export function stopDetailTrailer() { detailStop?.(); detailStop = null; }
function $q(el: HTMLElement, s: string) { return el.querySelector<HTMLElement>(s)!; }

/** Trailer card tapped: plays inside the page (16:9, sound on). */
export function openTrailer(key: string) {
  const s = sheet(`<div class="gtrlplay"><iframe src="https://www.youtube-nocookie.com/embed/${encodeURIComponent(key)}?autoplay=1&playsinline=1&rel=0&modestbranding=1" allow="autoplay; encrypted-media; fullscreen" allowfullscreen title="trailer"></iframe></div>`);
  s.classList.add('gtrlscrim');
}

// ---------------- choosing the UI ----------------
const choiceHTML = (cur: string) => `<div class="uich">
  <button data-ui="orbo" class="${cur === 'orbo' ? 'on' : ''}"><span class="uimk classic"><i></i><i></i><i></i></span><b>Orbo</b><small>${esc(tr('Giao diện hiện tại', 'Current look'))}</small></button>
  <button data-ui="glass" class="${cur === 'glass' ? 'on' : ''}"><span class="uimk glassmk"><i></i><i></i><i></i></span><b>Orbo Glass</b><small>${esc(tr('Poster lớn, viền kính (thử nghiệm)', 'Big posters, glass edges (test)'))}</small></button></div>`;
/** First time on Home: pick the look once (changeable in Settings > Appearance). */
export function maybeChooseUi(onPick: () => void) {
  if (!state.current || state.current.id === 'DEMO' && !location.search.includes('choose')) return;
  if (pref<string | null>('webUi', null) !== null) return;
  const s = sheet(`<h3>${esc(tr('Chọn giao diện', 'Choose a look'))}</h3>${choiceHTML('orbo')}<p class="note" style="margin:10px 0 0">${esc(tr('Đổi lại bất cứ lúc nào trong Cài đặt › Giao diện.', 'Change it any time in Settings › Appearance.'))}</p>`, () => { if (pref<string | null>('webUi', null) === null) setPref('webUi', 'orbo'); });
  s.querySelectorAll<HTMLElement>('[data-ui]').forEach((b) => (b.onclick = () => { setPref('webUi', b.dataset.ui); applyUi(); (s as any).close(); onPick(); }));
}
export function uiSettingsHTML(): string {
  return `<h3 class="sec">${esc(tr('Kiểu giao diện', 'Look'))}</h3>${choiceHTML(isGlass() ? 'glass' : 'orbo')}
    ${isGlass() ? `<div class="list" style="margin-top:12px"><button class="item" id="gtr"><span>${esc(tr('Thử trailer dọc', 'Try portrait trailers'))}<small>${esc(tr('Phát trailer ngang cắt thành dọc trong poster lớn (hơi mờ vì phóng to). Chỉ để thử.', 'Plays the landscape trailer cropped to portrait inside the big poster (softer, it is zoomed). Test only.'))}</small></span><span class="sw ${glassTrailer() ? 'on' : ''}"></span></button></div>` : ''}`;
}
export function bindUiSettings(el: HTMLElement, redraw: () => void) {
  el.querySelectorAll<HTMLElement>('.uich [data-ui]').forEach((b) => (b.onclick = () => { setPref('webUi', b.dataset.ui); applyUi(); haptic(); redraw(); }));
  const g = el.querySelector<HTMLElement>('#gtr'); if (g) g.onclick = () => { setPref('glassTrailer', !glassTrailer()); redraw(); };
}

// ---------------- Search: genre tiles (3 columns, tinted art, name bottom-left) ----------------
/** Cinemeta genre id, Vietnamese name, English name, tint hue. Kept in sync with Cinemeta's genre list. */
export const GLASS_GENRES: [string, string, string, number][] = [
  ['Action', 'Hành động', 'Action', 22], ['Sci-Fi', 'Khoa học viễn tưởng', 'Sci-Fi', 195], ['Comedy', 'Hài', 'Comedy', 140],
  ['Drama', 'Chính kịch', 'Drama', 215], ['Romance', 'Lãng mạn', 'Romance', 335], ['Thriller', 'Giật gân', 'Thriller', 0],
  ['Animation', 'Hoạt hình', 'Animation', 45], ['Family', 'Gia đình', 'Kids & Family', 95], ['Documentary', 'Tài liệu', 'Documentary', 205],
  ['Adventure', 'Phiêu lưu', 'Adventure', 30], ['Fantasy', 'Kỳ ảo', 'Fantasy', 275], ['Crime', 'Hình sự', 'Crime', 355],
  ['Mystery', 'Bí ẩn', 'Mystery', 250], ['Horror', 'Kinh dị', 'Horror', 5], ['History', 'Lịch sử', 'History', 35],
  ['War', 'Chiến tranh', 'War', 70], ['Sport', 'Thể thao', 'Sport', 160], ['Biography', 'Tiểu sử', 'Biography', 185], ['Western', 'Miền Tây', 'Western', 25],
];
export const genreName = (g: string) => { const x = GLASS_GENRES.find((y) => y[0] === g); return x ? tr(x[1], x[2]) : g; };
let tileArt: Map<string, string> | null = null; // genre -> picture, kept for the session (no refetch per visit)
/** Fills `box` with the tiles; each tile's picture is the most popular title of that genre not already used by an earlier tile
 *  (textless portrait art when TMDB has one). `onPick(genre)` opens the genre. */
export function glassGenreTiles(box: HTMLElement, hidden: Set<string>, onPick: (g: string) => void) {
  box.className = 'ggenres';
  box.innerHTML = GLASS_GENRES.map(([g, , , h]) => `<button class="gtile" data-g="${esc(g)}" style="--h:${h}"><i class="gtimg"${tileArt?.get(g) ? ` style="background-image:url(${tileArt.get(g)})"` : ''}></i><i class="gttint"></i><b>${esc(genreName(g))}</b></button>`).join('');
  box.querySelectorAll<HTMLElement>('.gtile').forEach((b) => (b.onclick = () => { haptic(); onPick(b.dataset.g!); }));
  if (tileArt) return;
  tileArt = new Map();
  void (async () => {
    const Ad = await import('./addons');
    const c = Ad.CINEMETA_ADDON.catalogs[0];
    const lists = await Promise.all(GLASS_GENRES.map(([g]) => Ad.catalog(Ad.CINEMETA_ADDON, c, { genre: g }).catch(() => [] as A.Meta[])));
    const used = new Set<string>();
    GLASS_GENRES.forEach(([g], i) => {
      const m = lists[i].find((x) => x.poster && !used.has(x.id) && !hidden.has(x.id)); if (!m) return; used.add(m.id);
      const set = (u: string) => { tileArt!.set(g, u); const el = document.querySelector<HTMLElement>(`.gtile[data-g="${g}"] .gtimg`); if (el) el.style.backgroundImage = `url(${u})`; };
      set(imgUrl(m.poster!));
      void portraitArt(m.id, 'movie').then((u) => { if (!u) return; const im = new Image(); im.src = u.replace('/w780/', '/w342/'); im.decode().then(() => set(im.src)).catch(() => undefined); });
    });
  })();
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
