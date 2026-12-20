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
let zoomFrom: { el: HTMLElement; src: string; t: number } | null = null;
let zoomAnim: Animation | null = null;
const EASE = 'cubic-bezier(.32,.72,0,1)';
const zoomOK = () => isGlass() && innerWidth < 700 && !matchMedia('(prefers-reduced-motion: reduce)').matches;
addEventListener('click', (e) => {
  if (!zoomOK()) return;
  const card = (e.target as HTMLElement).closest?.('a.card-p[href^="#/title/"]') as HTMLElement | null; if (!card) return;
  const img = card.querySelector('img');
  zoomFrom = { el: card, src: img?.currentSrc || img?.src || '', t: Date.now() };
}, true);
/** Keyframes that map the full-screen detail onto the poster's box (scale by width, clip the bottom to the poster's height). */
function boxFrames(r: DOMRect) {
  const s = r.width / innerWidth, h = r.height / s;
  return [
    { transform: `translate(${r.left}px,${r.top}px) scale(${s})`, clipPath: `inset(0px 0px ${Math.max(0, innerHeight - h)}px 0px round ${14 / s}px)` },
    { transform: 'translate(0px,0px) scale(1)', clipPath: `inset(0px 0px 0px 0px round 0px)` },
  ];
}
function ghostLayer(dv: HTMLElement, src: string) {
  const g = document.createElement('div'); g.className = 'zghost';
  g.style.cssText = `position:absolute;left:0;right:0;top:${dv.scrollTop}px;height:${innerHeight}px;z-index:50;pointer-events:none;background:#000 url("${src.replace(/"/g, '%22')}") center top/cover no-repeat;`;
  dv.appendChild(g); return g;
}
addEventListener('hashchange', () => {
  const z = zoomFrom; if (!z || Date.now() - z.t > 1500 || !location.hash.startsWith('#/title/')) return;
  requestAnimationFrame(() => {
    const dv = document.getElementById('dview'); if (!dv || !dv.classList.contains('on') || !z.el.isConnected) return;
    const r = z.el.getBoundingClientRect();
    zoomAnim?.cancel(); dv.style.transformOrigin = '0 0';
    const ghost = z.src ? ghostLayer(dv, z.src) : null;
    z.el.style.visibility = 'hidden';
    zoomAnim = dv.animate(boxFrames(r), { duration: 520, easing: EASE });
    ghost?.animate([{ opacity: 1 }, { opacity: 1, offset: 0.55 }, { opacity: 0 }], { duration: 520, fill: 'forwards' });
    zoomAnim.onfinish = () => { ghost?.remove(); z.el.style.visibility = ''; zoomAnim = null; };
  });
});
/** Back button: shrink into the poster it came from (when that poster is still on the page under the detail), then go back. */
function zoomBack(done: () => void) {
  const z = zoomFrom, dv = document.getElementById('dview');
  if (!z || !zoomOK() || !dv || !z.el.isConnected) { done(); return; }
  const r = z.el.getBoundingClientRect();
  if (r.bottom < 0 || r.top > innerHeight) { done(); return; }
  zoomAnim?.cancel(); dv.style.transformOrigin = '0 0';
  const ghost = z.src ? ghostLayer(dv, z.src) : null;
  ghost?.animate([{ opacity: 0 }, { opacity: 1, offset: 0.4 }, { opacity: 1 }], { duration: 420, fill: 'forwards' });
  z.el.style.visibility = 'hidden';
  const a = dv.animate(boxFrames(r).reverse(), { duration: 420, easing: EASE, fill: 'forwards' });
  a.onfinish = () => { done(); setTimeout(() => { a.cancel(); ghost?.remove(); z.el.style.visibility = ''; }, 60); zoomFrom = null; };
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
const SLIDE_MS = 8000, SLIDE_TRAILER_MS = 30000;
export function glassHero(hero: HTMLElement, heads: A.Meta[]) {
  clearTimeout(gTimer);
  const p = state.current!;
  const n = heads.length;
  hero.className = 'hero ghero';
  const meta = (m: A.Meta) => [m.type === 'series' ? tr('Phim bộ', 'TV Show') : tr('Phim', 'Movie'), ...(m.genres ?? []).slice(0, 2)].map(esc).join(' · ');
  const slide = (m: A.Meta, k: number) => `<div class="gslide" data-k="${k}"><div class="gart" style="background-image:url(${esc(imgUrl(m.background || m.poster))})"></div><div class="gblur"></div><div class="gshade"></div>
    <div class="ginfo">${m.logo ? `<img class="logo${m.logoDark ? ' dark' : ''}" src="${esc(imgUrl(m.logo))}" alt="${esc(m.name)}">` : `<h2>${esc(m.name)}</h2>`}
    <div class="gmeta">${meta(m)}${m.imdbRating ? ` <span class="gbadge">IMDb ${esc(String(m.imdbRating))}</span>` : ''}</div>
    ${m.description ? `<div class="gdesc">${esc(m.description)}</div>` : ''}
    <div class="gbtns"><a class="gplay" href="#/title/${m.type}/${encodeURIComponent(m.id)}">${I.play}<span>${esc(tr('Phát', 'Play'))}</span></a><button class="gplus" data-l="${k}" aria-label="My List">${inList(p.watchlist, m.id) ? I.check : I.plus}</button></div></div></div>`;
  // one copy of the first slide at the end: the loop goes forward into it and then jumps back to the real first one without anyone seeing
  hero.innerHTML = `<div class="gtrack">${heads.map(slide).join('')}${n > 1 ? slide(heads[0], 0).replace('class="gslide"', 'class="gslide clone"') : ''}</div><button class="gmute hidden" aria-label="sound">${muteIcon(true)}</button>`;
  const track = hero.querySelector<HTMLElement>('.gtrack')!;
  const slides = [...track.querySelectorAll<HTMLElement>('.gslide')];
  const dots = makeDots(n, 'gdots'); if (n > 1) hero.appendChild(dots.el);
  const mute = hero.querySelector<HTMLElement>('.gmute')!;
  let muted = true;
  // portrait art without text, per title (falls back to the landscape picture, cropped)
  heads.forEach((m, k) => void portraitArt(m.id, m.type).then((u) => {
    if (!u) return; const im = new Image(); im.src = u;
    im.decode().then(() => slides.filter((s) => +s.dataset.k! === k).forEach((s) => { const a = s.querySelector<HTMLElement>('.gart')!; a.style.backgroundImage = `url(${u})`; a.classList.add('portrait'); })).catch(() => undefined);
  }));
  hero.querySelectorAll<HTMLElement>('.gplus').forEach((b) => (b.onclick = (e) => {
    e.stopPropagation(); const m = heads[+b.dataset.l!]; toggleList('watchlist', m as any); haptic();
    hero.querySelectorAll<HTMLElement>(`.gplus[data-l="${b.dataset.l}"]`).forEach((x) => (x.innerHTML = inList(p.watchlist, m.id) ? I.check : I.plus));
  }));
  hero.addEventListener('click', (e) => {
    if ((e.target as HTMLElement).closest('a,button')) return;
    const m = heads[cur]; if (m) location.hash = `#/title/${m.type}/${encodeURIComponent(m.id)}`;
  });
  let cur = 0, stop: (() => void) | null = null, trailerTm: number | undefined;
  const dur = () => (glassTrailer() ? SLIDE_TRAILER_MS : SLIDE_MS);
  const show = (k: number) => {
    cur = k; dots.set(k, n > 1 ? dur() : 0);
    clearTimeout(gTimer); if (n > 1) gTimer = window.setTimeout(next, dur());
    stop?.(); stop = null; clearTimeout(trailerTm); mute.classList.add('hidden');
    if (glassTrailer()) trailerTm = window.setTimeout(async () => {
      const m = heads[k]; const key = await trailerKey(m.id, m.type); if (!key || cur !== k || !hero.isConnected) return;
      const art = slides[k].querySelector<HTMLElement>('.gart')!;
      stop = playCropped(art, key, (on) => { mute.classList.toggle('hidden', !on); slides[k].classList.toggle('playing', on); if (on && !muted) setTimeout(() => ytCommand(art, 'unMute'), 300); });
    }, 3000);
  };
  const go = (k: number) => track.scrollTo({ left: k * track.clientWidth, behavior: 'smooth' });
  // dots switch the moment the picture starts to move (not when the scroll has settled)
  const next = () => { if (!hero.isConnected) return; const k = cur + 1; show(k >= n ? 0 : k); go(k); };
  mute.onclick = (e) => { e.stopPropagation(); muted = !muted; mute.innerHTML = muteIcon(muted); ytCommand(slides[cur].querySelector('.gart')!, muted ? 'mute' : 'unMute'); };
  // the finger moves the slides itself (native scroll snapping); the page is read when the scroll settles
  let st: number | undefined;
  let raf = 0;
  const look = () => {
    raf = 0; const w = track.clientWidth; if (!w) return; const sl = track.scrollLeft;
    slides.forEach((sd, i) => {
      const off = i * w - sl, d = Math.min(1, Math.abs(off) / w); if (d >= 1) return;
      const art = sd.querySelector<HTMLElement>('.gart')!, info = sd.querySelector<HTMLElement>('.ginfo')!;
      art.style.transform = d > 0.002 ? `translate3d(${(-off * 0.35).toFixed(1)}px,var(--py,0px),0) scale(${(1 + d * 0.06).toFixed(3)})` : '';
      art.style.filter = d > 0.002 ? `blur(${(d * 16).toFixed(1)}px)` : '';
      info.style.opacity = d > 0.002 ? String(Math.max(0, 1 - d * 1.6)) : '';
    });
  };
  track.addEventListener('scroll', () => {
    if (!raf) raf = requestAnimationFrame(look);
    const w = track.clientWidth; if (!w) return;
    // live: the dot follows the finger as soon as the next picture covers half the screen
    const live = Math.round(track.scrollLeft / w) % n;
    if (live !== cur) { show(live); haptic(); }
    clearTimeout(st);
    st = window.setTimeout(() => { if (Math.round(track.scrollLeft / w) >= n) track.scrollTo({ left: 0, behavior: 'instant' as ScrollBehavior }); }, 120); // the clone of slide 1
  }, { passive: true });
  // a finger on the hero restarts the clock when it lets go (like a page control being touched)
  track.addEventListener('touchstart', () => clearTimeout(gTimer), { passive: true });
  track.addEventListener('touchend', () => { clearTimeout(gTimer); if (n > 1) { dots.set(cur, dur()); gTimer = window.setTimeout(next, dur()); } }, { passive: true });
  // scrolling the page up: the picture moves up slower than the text (parallax)
  const para = () => {
    if (!hero.isConnected) { removeEventListener('scroll', para); return; }
    const y = Math.max(0, scrollY); if (y > hero.offsetHeight + 50) return;
    hero.style.setProperty('--py', (y * 0.45).toFixed(1) + 'px');
  };
  addEventListener('scroll', para, { passive: true }); para();
  show(0);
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
  const { m, isSeries, info } = c, p = state.current!;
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
    <div class="gdart" id="gart" style="background-image:url(${esc(imgUrl(m.background || m.poster))})"></div>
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
  sc._gscroll = () => { const a = el.querySelector<HTMLElement>('#gart'); if (!a) return; const y = scroller.scrollTop; a.style.transform = y < 0 ? `translateY(${y}px) scale(${1 + -y / a.clientHeight})` : `translate3d(0,${(y * 0.5).toFixed(1)}px,0)`; };
  scroller.addEventListener('scroll', sc._gscroll, { passive: true });
  // portrait art without text; then (test switch) the cropped trailer after a moment
  void portraitArt(m.id, m.type).then((u) => { if (!u) return; const im = new Image(); im.src = u; im.decode().then(() => { art.style.backgroundImage = `url(${u})`; art.classList.add('portrait'); }).catch(() => undefined); });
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
