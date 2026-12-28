declare const __BUILD__: string;
const BUILD_ID = typeof __BUILD__ === 'string' ? __BUILD__ : 'dev';
import { filterReleased } from './released';
import { $, esc, getJSON, toast, haptic, clearCache, clearRowCache, idbGet, idbSet, cached } from './util';
import { t, lang, LANGS } from './i18n';
import { isLinked, unlink } from './tracking';
import { trackingHtml, bindTracking, openFavorites } from './tracking-ui';
import { makeSortable, confirmBox, I, thumb, posterCard, rowHTML, skeletonRow, sw, sheet, imgUrl, avatarUrl, isAdmin, ADMIN_AVATAR } from './ui';
import { rememberExternal, runtimeSecs } from './extresume';
import { MAX_PROFILES, state, noSource, edit, toggleList, inList, recordWatch, clearProgress, clearProgressFor, rate, changeLanguage, deleteProfile, persist, ensureLink, hiddenIds, isHidden, isWatched, hideTitle, pref, setPref } from './store';
import { notifyHtml, bindNotify } from './notifier';
import { reviewsOf, companiesOf } from './person';
import * as A from './addons';
import * as cine from './cinesense';
import * as sb from './supabase';
import { openDevices, openChangePassword } from './devices';
import { CINESENSE, TMDB_KEY, DESKTOP } from './config';
import { desktopPlayers, playIn, playHere, fetchSub, deskPages, deskHooks, playerTools } from './desktop';
import { kidFilter, minAge, kidTopLike } from './kids';
import { snapshot, top10 } from './top10';
import { isCineRank, rowIsEmpty, noteRow, arrangedKeys, catKey, catalogRows, syncRows, searchCats, needsCine, searchLang, type HomeRow } from './rows';
export { isCineRank, catKey, catalogRows, syncRows, searchCats, needsCine, searchLang } from './rows';
export type { HomeRow } from './rows';
import { withLogo } from './logo';
import { isGlass, glassSkeleton, applyUi, glassHero, makeDots, glassDetail, maybeChooseUi, gIcon, RATE_SOURCES, rateLabel, mdbKey, uiSettingsHTML, bindUiSettings } from './glass';
const kidAge = (p: any): number | null => (p?.kid ? (p.kidMaxAge ?? 12) : null);

type Params = string[];
const enabledCatalogs = (type?: string) => state.addons.flatMap((a) => a.catalogs.filter((c) => !c.searchOnly && !c.requiresExtra && !isCineRank(a, c) && (!type || c.type === type)).map((c) => ({ a, c })));

const catTitle = (a: A.Addon, c: A.CatalogDef) => (c.name || `${a.name} ${c.type}`) + (state.current?.showTypeSuffix ? ` · ${c.type === 'series' ? t('series') : t('films')}` : '');

/** Fills lazy rows only when they come near the viewport, so a Home with many catalogs costs few requests. */
function lazyRows(host: HTMLElement, jobs: { el: HTMLElement; run: () => Promise<string> }[]) {
  const io = new IntersectionObserver((es) => es.forEach(async (e) => {
    if (!e.isIntersecting) return; io.unobserve(e.target);
    const j = jobs.find((x) => x.el === e.target); if (!j) return;
    const html = await j.run(); if (html) j.el.outerHTML = html; else j.el.remove();
  }), { rootMargin: '600px' });
  jobs.forEach((j) => io.observe(j.el)); return io;
}

// ---------------- Home ----------------
let filter: string | null = null;
/** newest entry per title (a series watched over several episodes appears once) */
const uniqHist = <T extends { imdb: string }>(h: T[]): T[] => { const seen = new Set<string>(); return h.filter((x) => !seen.has(x.imdb) && seen.add(x.imdb)); };
/** Prefetch (cache fill) everything that does not depend on the chosen profile: TMDB Top 10, Cinemeta catalogs, first hero art. */
export function warmHome() {
  void snapshot();
  const cats = A.CINEMETA_ADDON.catalogs.filter((c) => !c.searchOnly && !c.requiresExtra).slice(0, 3);
  cats.forEach((c, i) => void A.catalog(A.CINEMETA_ADDON, c).then(async (ms) => {
    if (i !== 0) return;
    for (const m of ms.filter((x) => x.poster).slice(0, 3)) { const h = await A.meta([A.CINEMETA_ADDON], m.type, m.id); [h?.background, h?.logo].forEach((u) => { if (u) new Image().src = imgUrl(u); }); }
  }));
}
/** The tapped profile's own catalogs + Cinesense hero data start loading at once (before PIN / navigation finish). */
export function warmProfile(p: { addons: any[]; cinesenseToken?: string; appKey?: string; language: string }) {
  const cats = (p.addons ?? []).filter((a: any) => a.disabled !== true).flatMap((a: any) => (a.catalogs ?? []).filter((c: any) => !c.searchOnly && !c.requiresExtra && !isCineRank(a, c)).map((c: any) => ({ a, c }))).slice(0, 4);
  cats.forEach(({ a, c }: any, i: number) => void A.catalog(a, c).then((ms) => {
    ms.slice(0, 8).forEach((m) => { if (m.poster) new Image().src = thumb(m.poster); });
    if (i === 0 && p.cinesenseToken && p.appKey) { const hero = ms.filter((m) => m.poster).slice(0, 5); void cine.metas(p.cinesenseToken, p.appKey, hero.map((m) => ({ type: m.type, id: m.id })), p.language); }
  }));
}
/** Textless TMDB backdrop (w1280, CORS-enabled so the subject can be located); null without a TMDB key / match. Cached for a day. */
export async function tmdbBackdrop(imdb: string, type: string): Promise<string | null> {
  if (!TMDB_KEY) return null;
  const hdr = TMDB_KEY.startsWith('eyJ') ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined, key = TMDB_KEY.startsWith('eyJ') ? '' : '&api_key=' + TMDB_KEY;
  try {
    const id = imdb.split(':')[0];
    const f: any = await getJSON(`https://api.themoviedb.org/3/find/${id}?external_source=imdb_id${key}`, 24 * 3600_000, hdr);
    const hit = type === 'series' ? f?.tv_results?.[0] : f?.movie_results?.[0]; if (!hit) return null;
    const im: any = await getJSON(`https://api.themoviedb.org/3/${type === 'series' ? 'tv' : 'movie'}/${hit.id}/images?include_image_language=null${key}`, 24 * 3600_000, hdr);
    const b = ((im?.backdrops ?? []) as any[]).filter((x) => !x.iso_639_1).sort((a, c) => (c.vote_average ?? 0) - (a.vote_average ?? 0))[0] ?? (hit.backdrop_path ? { file_path: hit.backdrop_path } : null);
    return b?.file_path ? 'https://image.tmdb.org/t/p/w1280' + b.file_path : null;
  } catch { return null; }
}
/** Where the subject of a landscape image is (0..1, 0..1), like Focus.point in the app: faces first (the browser's FaceDetector where it exists,
 *  union of the two biggest), else an attention guess; null when the canvas is tainted. */
export async function focalPoint(im: HTMLImageElement): Promise<{ x: number; y: number } | null> {
  const FD = (window as any).FaceDetector;
  if (FD) try {
    const faces: { boundingBox: DOMRectReadOnly }[] = await new FD({ maxDetectedFaces: 4, fastMode: true }).detect(im);
    if (faces.length) {
      const big = faces.map((f) => f.boundingBox).sort((p, q) => q.width * q.height - p.width * p.height).slice(0, 2);
      const l = Math.min(...big.map((r) => r.left)), r = Math.max(...big.map((r) => r.right)), t = Math.min(...big.map((r) => r.top)), b = Math.max(...big.map((r) => r.bottom));
      return { x: (l + r) / 2 / im.naturalWidth, y: (t + b) / 2 / im.naturalHeight };
    }
  } catch { /* unsupported here: fall through to the guess */ }
  return salient(im);
}
/** Attention guess on a small copy: strong contrast (squared, so a figure against the sky beats fine texture such as wires or foliage)
 *  plus skin tones, centre-weighted; kept off the extreme edges. Same idea as Gate.salient on Android. */
function salient(im: HTMLImageElement): { x: number; y: number } | null {
  try {
    const W = 64, H = Math.max(8, Math.round((64 * im.naturalHeight) / im.naturalWidth));
    const c = document.createElement('canvas'); c.width = W; c.height = H;
    const g = c.getContext('2d', { willReadFrequently: true })!; g.drawImage(im, 0, 0, W, H);
    const d = g.getImageData(0, 0, W, H).data;
    const L = new Float32Array(W * H); for (let i = 0; i < W * H; i++) L[i] = d[i * 4] * 0.299 + d[i * 4 + 1] * 0.587 + d[i * 4 + 2] * 0.114;
    let sx = 0, sy = 0, sw = 0;
    for (let y = 1; y < H - 1; y++) for (let x = 1; x < W - 1; x++) {
      const i = y * W + x, r = d[i * 4], gg = d[i * 4 + 1], b = d[i * 4 + 2];
      const e = Math.abs(L[i + 1] - L[i - 1]) + Math.abs(L[i + W] - L[i - W]);
      const skin = r > 95 && gg > 40 && b > 20 && r > gg && r > b && r - Math.min(gg, b) > 15 && Math.abs(r - gg) > 10 ? 1 : 0;
      const dx = x / W - 0.5, dy = y / H - 0.45;
      const w = (e * e + skin * 3600) * (1 - 1.2 * (dx * dx + dy * dy));
      if (w > 0) { sx += w * (x / W); sy += w * (y / H); sw += w; }
    }
    if (sw <= 0) return null;
    return { x: Math.min(0.8, Math.max(0.2, sx / sw)), y: Math.min(0.7, Math.max(0.2, sy / sw)) };
  } catch { return null; }
}
/** CSS background-position that puts the focal point at (centre, targetY) of a `cover`-fitted box, without leaving the image. */
export function coverPosition(iw: number, ih: number, bw: number, bh: number, f: { x: number; y: number }, targetY: number): string {
  const sc = Math.max(bw / iw, bh / ih), sw = iw * sc, sh = ih * sc;
  const ox = Math.min(0, Math.max(bw - sw, bw / 2 - f.x * sw)), oy = Math.min(0, Math.max(bh - sh, bh * targetY - f.y * sh));
  const px = sw > bw ? (ox / (bw - sw)) * 100 : 50, py = sh > bh ? (oy / (bh - sh)) * 100 : 50;
  return `${px.toFixed(1)}% ${py.toFixed(1)}%`;
}
let heroTimer: number | undefined;
async function fillContinue(root: HTMLElement, cont: any[]) {
  for (const h of cont) {
    if (h.type !== 'series') continue;
    const card = root.querySelector<HTMLElement>(`.cw.land .lcard[data-id="${CSS.escape(h.imdb)}"]`); if (!card) continue;
    const parts = String(h.videoID).split(':'); const sn = +parts[parts.length - 2], ep = +parts[parts.length - 1];
    if (!sn || !ep) continue;
    const se = card.querySelector('.cwse'); if (se) se.textContent = `S${sn} E${ep}`;
    const m = await A.meta([A.CINEMETA_ADDON], 'series', h.imdb.split(':')[0]).catch(() => null);
    const v = m?.videos?.find((x) => x.season === sn && x.episode === ep); if (!v) continue;
    const epEl = card.querySelector('.cwep'); if (epEl && v.title) epEl.textContent = v.title;
    const img = card.querySelector('img'); if (img && v.thumbnail) img.src = imgUrl(v.thumbnail);
  }
}
export async function homeView(el: HTMLElement) {
  applyPosterScale();
  clearInterval(heroTimer);
  const p = state.current!;
  el.innerHTML = `${isGlass() ? `<div class="hero ghero gload" id="hero"><div class="gsk"><div class="gld"><i class="skel" style="width:56%;height:46px"></i><i class="skel" style="width:42%;height:12px"></i><i class="skel" style="width:90%;height:12px"></i><i class="skel" style="width:70%;height:12px"></i><i class="skel" style="width:60%;height:50px;border-radius:999px;margin-top:6px"></i></div></div></div>` : '<div class="hero" id="hero"></div>'}<div class="rows" id="rows"></div>`;
  const rows = $('#rows', el)!;
  const jobs: { el: HTMLElement; run: () => Promise<string> }[] = [];
  // stored rows show at once (and refresh in the background only when older than ~3h), like the app
  const sig = (p.addons ?? []).map((a: any) => a.id + (a.disabled ? 0 : 1)).join('|');
  const rkey = (title: string) => `row8:${p.id}:${p.language}:${p.onlyReleased === true}:${kidAge(p) ?? ''}:${sig}:${filter ?? ''}:${title}`;
  const hk = `hero7${p.kid ? "K" : ""}:${p.id}:${p.language}:${p.onlyReleased === true}:${((p.heroKeys as string[] | undefined) ?? []).join(",")}:${sig}:${filter ?? ''}`;
  let heroShown = false; let heroGo: () => void = () => undefined;
  const heroReady = new Promise<void>((r) => { heroGo = r; setTimeout(r, 3000); });   // rows below wait for the first hero slide (max 3 s)
  const addRow = (title: string, run: () => Promise<string>) => { const d = document.createElement('div'); d.innerHTML = skeletonRow(title); const s = d.firstElementChild as HTMLElement; rows.appendChild(s); jobs.push({ el: s, run: () => cached(rkey(title), 3 * 3600_000, run) }); };
  const storedHero = p.kid ? undefined : await idbGet<A.Meta[]>(hk);
  if (storedHero?.v?.length) { heroShown = true; heroGo(); void renderHero(storedHero.v); }

  // same rule as the app: genuinely in-progress titles only (over 30 s and under 95% watched, same as the detail page), newest per title, max 15
  const cont = (() => { const seen = new Set<string>(), hidC = hiddenIds(); return (p.history ?? []).filter((h) => { const pr = h.duration > 0 ? Math.min(1, h.position / h.duration) : 0; return !h.completed && h.position > 30 && pr < 0.95 && !hidC.has(h.imdb) && !seen.has(h.imdb) && seen.add(h.imdb); }).slice(0, 15); })();
  const addCont = () => { const land = true; if (cont.length && !filter) rows.insertAdjacentHTML('beforeend', `<section><h2 class="rowtitle">${esc(t('history'))}</h2><div class="strip">${cont.map((h) => `<div class="cw ${land ? 'land' : ''}">${land ? `<a class="card-p lcard" href="#/title/${h.type}/${encodeURIComponent(h.imdb)}" data-id="${esc(h.imdb)}" data-type="${esc(h.type)}" data-name="${esc(h.name)}" data-poster="${esc(h.poster ?? '')}"><img loading="lazy" src="https://images.metahub.space/background/medium/${esc(h.imdb.split(':')[0])}/img" alt="" onerror="this.src='${esc(thumb(h.poster))}'" onload="this.classList.add('ld')"><div class="cwtxt"><small class="cwse"></small><b>${esc(h.name)}</b><span class="cwep"></span></div>${h.duration > 0 ? `<span class="cwleft">${(() => { const m = Math.max(1, Math.round((h.duration - h.position) / 60)); return `${m >= 60 ? Math.floor(m / 60) + tr('g ', 'h ') : ''}${m % 60}${tr('p còn lại', 'm left')}`; })()}</span>` : ''}</a>` : posterCard({ id: h.imdb, type: h.type, name: h.name, poster: h.poster })}<button class="cwdots" data-more aria-label="more"><svg viewBox="0 0 24 24" fill="currentColor" stroke="none"><circle cx="5" cy="12" r="2"/><circle cx="12" cy="12" r="2"/><circle cx="19" cy="12" r="2"/></svg></button><i class="cwplay">${I.play}</i><div class="cwbar"><i style="width:${Math.round((h.position / h.duration) * 100)}%"></i></div><div class="cwact"><a href="#/title/${h.type}/${encodeURIComponent(h.imdb)}" aria-label="info"><svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.7"><circle cx="12" cy="12" r="9.5"/><path d="M12 11v6M12 7.6v.2" stroke-linecap="round"/></svg></a><b></b><button data-more aria-label="more"><svg viewBox="0 0 24 24" width="19" height="19" fill="currentColor"><circle cx="5" cy="12" r="1.8"/><circle cx="12" cy="12" r="1.8"/><circle cx="19" cy="12" r="1.8"/></svg></button></div></div>`).join('')}</div></section>`); };
  const allRows = syncRows(p);
  const catMap = new Map(catalogRows().map((x) => [x.key, x]));
  const keys = arrangedKeys(p, allRows.filter((r) => r.on).map((r) => r.key));
  let shown = 0;
  for (const k of keys) {
    if (k === 'continue') { addCont(); void fillContinue(rows, cont); if (cont.length && !filter) shown++; }
    else if ((k === 'topMovies' || k === 'topSeries')) {
      const kind = k === 'topMovies' ? 'movie' : 'tv';
      if (filter === (kind === 'movie' ? 'series' : 'movie')) continue;
      const kid = !!p.kid; // kid profiles: only the kids Top 10, never the general trending (as in the app)
      const title = kid ? tr(kind === 'movie' ? 'Top 10 phim cho bé' : 'Top 10 series cho bé', kind === 'movie' ? 'Top 10 movies for kids' : 'Top 10 series for kids') : t(kind === 'movie' ? 'top10MoviesToday' : 'top10SeriesToday');
      // same order as the app (Top10Row): load -> released filter -> hidden filter -> first 10
      addRow(title, async () => { const metas = await top10(kind, { kid, maxAge: p.kidMaxAge ?? 12, onlyReleased: p.onlyReleased === true, hidden: hiddenIds() as Set<string> }); return rowHTML(title, metas, { rank: true }); }); shown++;
    } else if (k.startsWith('cat:')) {
      const x = catMap.get(k); if (!x || (filter && x.c.type !== filter)) continue;
      const { a, c } = x;
      if (p.kid && (kidTopLike(catTitle(a, c)) || kidTopLike(c.id))) continue; // kid profiles: no ranking / trending rows
      addRow(catTitle(a, c), async () => { const hid = hiddenIds(); let cl = await A.catalog(a, c); if (p.kid) cl = await kidFilter(cl, p.kidMaxAge ?? 12); const cl2 = cl.filter((m) => !hid.has(m.id)); const metas = a.base.startsWith(CINESENSE) ? cl2 : await filterReleased(cl2); noteRow(p, k, metas.length < 5); return metas.length >= 5 ? rowHTML(catTitle(a, c), metas.slice(0, 30)).replace('<section>', `<section data-cat="${esc(k)}">`) : ''; }); shown++;
    }
  }
  if (!shown) rows.insertAdjacentHTML('beforeend', `<div class="empty">${esc(t('empty'))}</div>`);
  // hero pool like the app: the ★ catalogs (Settings > Catalogs), else the first two enabled catalogs; 10 from each, 8 random unique picks
  void (async () => {
    const hk2: string[] = (p.heroKeys as string[] | undefined) ?? [];
    // hero sources: the ★ rows (Top 10 films / series and addon catalogs); none chosen -> the two Top 10 rows; if those are empty -> the first two enabled catalogs
    const topKeys = (hk2.length ? hk2 : ['topMovies', 'topSeries']).filter((k) => k === 'topMovies' || k === 'topSeries');
    let chosen = [...catMap.values()].filter((x) => hk2.includes(x.key));
    const hid = hiddenIds(); const seenH = new Set<string>();
    const topItems = (await Promise.all(topKeys.map((k) => top10(k === 'topMovies' ? 'movie' : 'tv', { kid: !!p.kid, maxAge: p.kidMaxAge ?? 12, onlyReleased: p.onlyReleased === true, hidden: hid as Set<string> }).catch(() => [] as A.Meta[])))).flatMap((l) => l);
    if (!hk2.length && !topItems.length) { const on = new Set(allRows.filter((r) => r.on).map((r) => r.key)); chosen = [...catMap.values()].filter((x) => on.has(x.key)).slice(0, 2); if (!chosen.length) chosen = [...catMap.values()].slice(0, 2); }
    let raw = (await Promise.all(chosen.map(async ({ a, c }) => { const l = (await A.catalog(a, c)).slice(0, 10); return a.base.startsWith(CINESENSE) ? l : await filterReleased(l); }))).flatMap((l) => l); if (p.kid) raw = await kidFilter(raw, p.kidMaxAge ?? 12);
    const pool = [...topItems, ...raw].filter((m) => m.poster && !hid.has(m.id) && !seenH.has(m.id) && seenH.add(m.id));
    for (let i = pool.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [pool[i], pool[j]] = [pool[j], pool[i]]; }
    if (pool.length) void drawHero(pool.slice(0, 8));
  })();
  void heroReady.then(() => lazyRows(el, jobs));
  el.addEventListener('click', (e) => { const h = (e.target as HTMLElement).closest('section[data-cat] > .rowtitle') as HTMLElement | null; if (h) location.hash = '#/catalog/' + encodeURIComponent((h.parentElement as HTMLElement).dataset.cat!); });
  maybeChooseUi(() => dispatchEvent(new HashChangeEvent('hashchange')));
  // the first catalog loads immediately for the hero
  await heroReady;
  if (jobs[0]) { const first = jobs[0]; const html = await first.run(); if (html) first.el.outerHTML = html; else first.el.remove(); jobs.shift(); }

  async function enrichHeads(items: A.Meta[]): Promise<A.Meta[]> {
    let heads: A.Meta[] = items;
    if (p.cinesenseToken && p.appKey) { const r = await cine.metas(p.cinesenseToken, p.appKey, items.map((m) => ({ type: m.type, id: m.id })), p.language); if (r?.length) heads = items.map((m) => { const c = r.find((x) => x.id === m.id); return c ? { ...m, ...c, fromCinesense: true } : m; }); }
    // Cinemeta heads (logo, background, description) for what Cinesense did not cover
    // fill the gaps only (app: Meta.merged): Cinesense's localized logo / text must not be replaced by Cinemeta's
    heads = await Promise.all(heads.map(async (m) => { if (m.background && m.logo && m.description) return m; const cm = await A.meta([A.CINEMETA_ADDON], m.type, m.id); if (!cm) return m; const r: any = { ...cm }; for (const [k, val] of Object.entries(m)) if (val !== undefined && val !== null && val !== '' && !(Array.isArray(val) && !val.length)) r[k] = val; return r as A.Meta; }));
    heads = await Promise.all(heads.map((m) => withLogo(m))); // same logo choice as the app: readable one first, dark one drawn white
    return heads;
  }
  async function drawHero(items: A.Meta[]) {
    const hero = $('#hero', el); if (!hero || !items.length) return;
    // fast start (Cane 22/12): the FIRST slide is completed and shown at once, the others are completed in the background and added afterwards
    const first = await enrichHeads(items.slice(0, 1)).catch(() => items.slice(0, 1));
    if (!heroShown) { heroShown = true; await renderHero(first); }
    heroGo();
    if (items.length < 2) { if (!p.kid && !first.some((h: any) => h.pending)) void idbSet(hk, first); return; }
    const rest = await enrichHeads(items.slice(1)).catch(() => items.slice(1)); const heads = [...first, ...rest];   // never leave the hero on one slide if the enrichment fails
    if (!p.kid && !heads.some((h: any) => h.pending)) void idbSet(hk, heads); // never keep English text that Cinesense is still translating
    if (!hero.isConnected || hero.dataset.full === '1') return;
    hero.dataset.full = '1'; await renderHero(heads);   // same first slide, now with the others + dots
  }
  async function renderHero(heads: A.Meta[]) {
    const hero = $('#hero', el); if (!hero || !heads.length) return;
    if (isGlass()) { glassHero(hero, heads); return; }
    let i = 0;
    // backdrop + logo of a slide are fetched and decoded together; a slide is shown only when both are ready (or after a short timeout)
    const ready = new Map<number, Promise<void>>();
    // what each slide's job found (textless backdrop, subject); applied whenever its .bg exists — the jobs start before the slides are drawn
    const look = new Map<number, { url?: string; f?: { x: number; y: number }; iw?: number; ih?: number }>();
    const apply = (k: number) => {
      const bg = hero.querySelectorAll<HTMLElement>('.bg')[k], l = look.get(k); if (!bg || !l) return;
      if (l.url && !bg.dataset.u) { bg.dataset.u = '1'; bg.style.backgroundImage = `url(${l.url})`; }
      if (l.f && l.iw && l.ih) { const box = hero.getBoundingClientRect(); bg.style.backgroundPosition = coverPosition(l.iw, l.ih, box.width, box.height, l.f, 0.38); }
    };
    const load = (k: number) => {
      if (!ready.has(k)) {
        const h = heads[k]; const logoU = h.logo ? imgUrl(h.logo) : '';
        const bgJob = (async () => {
          const bgU = (await tmdbBackdrop(h.id, h.type)) ?? imgUrl(h.background || h.poster);
          if (bgU !== imgUrl(h.background || h.poster)) look.set(k, { ...look.get(k), url: bgU }), apply(k);
          // CORS image so the subject can be located (like FocusImage/Vision in the app); without CORS the image still shows, centred
          const im = new Image(); im.crossOrigin = 'anonymous'; im.src = bgU;
          try { await im.decode(); } catch { const im2 = new Image(); im2.src = bgU; await im2.decode().catch(() => undefined); return; }
          const f = await focalPoint(im);
          if (f) look.set(k, { ...look.get(k), f, iw: im.naturalWidth, ih: im.naturalHeight }), apply(k);
        })();
        const logoJob = logoU ? (() => { const im = new Image(); im.src = logoU; return im.decode().catch(() => undefined); })() : Promise.resolve();
        ready.set(k, Promise.race([Promise.all([bgJob, logoJob]).then(() => undefined), new Promise<void>((r) => setTimeout(r, 2500))]));
      }
      return ready.get(k)!;
    };
    heads.forEach((_, k) => void load(k));
    await load(0);
    hero.innerHTML = heads.map((h, n) => `<div class="bg ${n === 0 ? 'on' : ''}" style="background-image:url(${esc(imgUrl(h.background || h.poster))})"></div>`).join('') + '<div class="infoBox"></div>';
    // page dots: the current one is a pill that fills up until the next slide (same clock as the auto-advance)
    const HERO_MS = 7000, dots = makeDots(heads.length);
    if (heads.length > 1) hero.appendChild(dots.el);
    const go = async (n: number) => { const k = (n + heads.length) % heads.length; await load(k); i = k; draw(i); };
    const arm = () => { clearTimeout(heroTimer); heroTimer = window.setTimeout(() => { if (hero.isConnected) void go(i + 1); }, HERO_MS); };
    heads.forEach((_, k) => apply(k));
    const box = $('.infoBox', hero)!;
    const draw = (k: number) => {
      const m = heads[k];
      hero.querySelectorAll('.bg').forEach((bg, n) => bg.classList.toggle('on', n === k));
      box.innerHTML = `<div class="info fresh">${m.logo ? `<img class="logo${m.logoDark ? ' dark' : ''}" src="${esc(imgUrl(m.logo))}" alt="${esc(m.name)}">` : `<h2>${esc(m.name)}</h2>`}
        <div class="meta">${[m.year ?? m.releaseInfo, m.runtime].filter(Boolean).map((x) => `<span>${esc(String(x))}</span>`).join('')}${m.imdbRating && pref('rate_imdb', true) ? `<span class="imdb"><b>IMDb</b>${esc(String(m.imdbRating))}</span>` : ''}</div>${(m.genres ?? []).length ? `<div class="genres">${esc((m.genres ?? []).slice(0, 3).join(' · '))}</div>` : ''}
        <div class="desc">${esc(m.description ?? '')}</div>
        <div class="btns"><a class="cbtn white" href="#/title/${m.type}/${encodeURIComponent(m.id)}">${I.play}${esc(t('play'))}</a><button class="cbtn" id="hl">${inList(p.watchlist, m.id) ? I.check : I.plus}${esc(t('myList'))}</button></div></div>`;
      if (heads.length > 1) { dots.set(k, HERO_MS); arm(); }
      box.querySelector('.info')?.addEventListener('animationend', (e) => (e.currentTarget as HTMLElement).classList.remove('fresh'), { once: true });
      $('#hl', hero)!.onclick = () => { toggleList('watchlist', m as any); draw(k); haptic(); };
    };
    draw(0);
    // click/tap on the hero artwork (not on a button/link/arrow) opens the detail page of the title on screen
    hero.style.cursor = 'pointer';
    hero.addEventListener('click', (e) => {
      if ((e.target as HTMLElement).closest('a,button')) return;
      const m = heads[i]; if (m) location.hash = `#/title/${m.type}/${encodeURIComponent(m.id)}`;
    });
    if (heads.length > 1) {
      // desktop (mouse): arrows on both sides of the hero
      hero.insertAdjacentHTML('beforeend', '<button class="harrow l" aria-label="Previous"><svg viewBox="0 0 24 48" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M17 6 5 24l12 18"/></svg></button><button class="harrow r" aria-label="Next"><svg viewBox="0 0 24 48" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M7 6l12 18L7 42"/></svg></button>');
      hero.querySelector<HTMLElement>('.harrow.l')!.onclick = () => { void go(i - 1); arm(); };
      hero.querySelector<HTMLElement>('.harrow.r')!.onclick = () => { void go(i + 1); arm(); };
      // swipe left/right between titles (vertical scroll stays native)
      let sx = 0, sy = 0, tracking = false;
      hero.addEventListener('touchstart', (e) => { sx = e.touches[0].clientX; sy = e.touches[0].clientY; tracking = true; }, { passive: true });
      hero.addEventListener('touchend', (e) => {
        if (!tracking) return; tracking = false;
        const dx = e.changedTouches[0].clientX - sx, dy = e.changedTouches[0].clientY - sy;
        if (Math.abs(dx) > 45 && Math.abs(dx) > Math.abs(dy) * 1.4) { go(i + (dx < 0 ? 1 : -1)); arm(); haptic(); }
      }, { passive: true });
    }
  }
}
export const homeFilter = { get: () => filter, set: (v: string | null) => { filter = v; } };

// ---------------- Search ----------------
let lastQ = '';
export async function searchView(el: HTMLElement) {
  el.innerHTML = `<div class="page"><h1 class="big sbig">${esc(t('search'))}</h1><div class="searchbox">${I.search}<input id="q" type="search" enterkeyhint="search" placeholder="${esc(t('searchPlaceholder'))}" value="${esc(lastQ)}"><button class="qclr" id="qclr" type="button" aria-label="Clear" ${lastQ ? '' : 'hidden'}>✕</button></div><div id="res"></div></div>`;
  const q = $('#q', el) as HTMLInputElement, res = $('#res', el)!;
  let tm: number | undefined, seq = 0;
  localStorage.removeItem('orbo.recent'); // old list was shared by all profiles
  const recentKey = `orbo.recent.${state.currentID}`;
  const recent = (): string[] => { try { return JSON.parse(localStorage.getItem(recentKey) || '[]'); } catch { return []; } };
  const saveRecent = (term: string) => localStorage.setItem(recentKey, JSON.stringify([term, ...recent().filter((x) => x.toLowerCase() !== term.toLowerCase())].slice(0, 8)));
  let recs: A.Meta[] | null = null;
  const showHome = async () => {
    const my = ++seq;
    const rc = recent();
    res.innerHTML = (rc.length ? `<div class="rec"><div class="rechead"><b>${esc(t('recent'))}</b><button class="v" id="clr">${esc(t('clear'))}</button></div>${rc.map((x) => `<button class="recrow" data-q="${esc(x)}">${I.search}<span>${esc(x)}</span></button>`).join('')}</div>` : '') + `<h3 class="sec">${esc(t('recommended'))}</h3><div id="recl"><div class="spin"></div></div>`;
    res.querySelectorAll<HTMLElement>('.recrow').forEach((b) => (b.onclick = () => { q.value = b.dataset.q!; void run(); }));
    const clr = $('#clr', res); if (clr) clr.onclick = () => { localStorage.removeItem(recentKey); void showHome(); };
    if (DESKTOP && deskHooks.recommended) { void deskHooks.recommended($('#recl', res)!, () => my === seq); return; }
    if (!recs) { const cats = A.CINEMETA_ADDON.catalogs.filter((c) => !c.searchOnly && !c.requiresExtra).slice(0, 2); recs = (await Promise.all(cats.map((c) => A.catalog(A.CINEMETA_ADDON, c)))).flatMap((x) => x.slice(0, 8)); const hid = hiddenIds(); recs = recs.filter((m) => !hid.has(m.id)); }
    if (my !== seq) return;
    $('#recl', res)!.innerHTML = recs.map((m) => `<a class="recitem" href="#/title/${m.type}/${encodeURIComponent(m.id)}"><img loading="lazy" decoding="async" src="${esc(imgUrl(m.background || m.poster))}" alt=""><span><b>${esc(m.name)}</b><small>${esc([(m.year ?? m.releaseInfo), m.type === 'series' ? t('series') : t('films')].filter(Boolean).join(' · '))}</small></span><i class="rplay">${I.play}</i></a>`).join('');
  };
  const wide = () => innerWidth >= 700; // iPad / tablets: live search, three horizontal rows
  const run = async (live = false) => {
    const term = q.value.trim(); lastQ = term; const my = ++seq;
    if (term.length < 2) { void showHome(); return; }
    if (!live) saveRecent(term);
    if (wide()) res.innerHTML = [tr('Kết quả hàng đầu', 'Top results'), t('films'), t('series')].map((x) => skeletonRow(x).replace('class="lazy"', '')).join('');
    else if (!live) res.innerHTML = '<div class="spin"></div>';
    const targets = searchCats(state.current, term).filter((x) => x.on).map(({ a, c }) => ({ a, c }));
    let ftype = 'all', showHidden = false, full = '', pending = targets.length;
    const out: { a: any; c: any; m: A.Meta[] }[] = [];
    // addons answer at different speeds (Cinemeta is fast, Cinesense slower): draw each result set the moment it arrives instead of waiting for all of them
    const build = () => {
    const hid = hiddenIds();
    const isMain = (a: any) => a.id === A.CINEMETA_ADDON.id || a.base?.startsWith(CINESENSE);
    const main = out.filter(({ a }) => isMain(a));
    const other = out.filter(({ a }) => !isMain(a));
    const seen = new Set<string>();
    const take = (list: A.Meta[]) => list.filter((x) => !hid.has(x.id) && !seen.has(x.id) && seen.add(x.id));
    const movies = take(main.filter(({ c }) => c.type !== 'series').flatMap(({ m }) => m).filter((x) => x.poster));
    const series = take(main.filter(({ c }) => c.type === 'series').flatMap(({ m }) => m).filter((x) => x.poster));
    const hidden = take(other.flatMap(({ m }) => m));
    // relevance like the app: exact > starts with > word match > contains; then IMDb rating; then addon order
    const norm = (x: string) => x.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
    const tn = norm(term);
    const score = (n: string) => { const x = norm(n); return x === tn ? 4 : x.startsWith(tn) ? 3 : x.split(/\W+/).includes(tn) ? 2 : x.includes(tn) ? 1 : 0; };
    const inter: A.Meta[] = []; for (let i = 0; i < Math.max(movies.length, series.length); i++) { if (movies[i]) inter.push(movies[i]); if (series[i]) inter.push(series[i]); }
    const ranked = inter.map((m, i) => ({ m, s: score(m.name), r: parseFloat(String(m.imdbRating ?? '')) || 0, i })).sort((l, r) => r.s - l.s || r.r - l.r || l.i - r.i).map((x) => x.m);
    const draw = () => {
      if (wide()) {
        const sets: [string, string, A.Meta[]][] = [['top', tr('Kết quả hàng đầu', 'Top results'), ranked.slice(0, 14)], ['movies', t('films'), movies], ['series', t('series'), series]];
        if (full) {
          const s = sets.find((x) => x[0] === full)!, all = full === 'top' ? ranked : s[2];
          res.innerHTML = `<div class="seeallbar"><button class="back2" id="sb">${I.back}</button><h2 class="rowtitle" style="margin:0;padding:0">${esc(s[1])}</h2></div><div class="grid sgrid">${all.map((m) => posterCard(m, `<span class="tbadge">${esc(m.type === 'series' ? t('series') : t('films'))}</span>`)).join('')}</div>`;
          $('#sb', res)!.onclick = () => { full = ''; draw(); };
          return;
        }
        const rowH = (k: string, title: string, list: A.Meta[]) => list.length ? rowHTML(title, list).replace('<h2 class="rowtitle">', '<div class="rowhead"><h2 class="rowtitle">').replace('</h2>', `</h2><button class="v seeall" data-all="${k}">${esc(tr('Xem tất cả', 'See all'))} ›</button></div>`) : '';
        const skelRow = (title: string) => skeletonRow(title).replace('class="lazy"', '');
        res.innerHTML = (ranked.length || pending ? sets.map(([k, title, list]) => rowH(k, title, list) || (pending ? skelRow(title) : '')).join('') : `<div class="empty">${esc(t('noResults'))}</div>`)
          + `<button class="hlink" id="hid">${esc(t('searchHiddenAddons'))}</button>${showHidden ? (hidden.length ? `<div class="recl">${hidden.map((m) => `<a class="recitem" href="#/title/${m.type}/${encodeURIComponent(m.id)}"><span class="rbg"></span><span><b>${esc(m.name)}</b></span></a>`).join('')}</div>` : `<div class="empty">${esc(t('noResults'))}</div>`) : ''}`;
        $('#hid', res)!.onclick = () => { showHidden = !showHidden; draw(); };
        res.querySelectorAll<HTMLElement>('[data-all]').forEach((b) => (b.onclick = () => { full = b.dataset.all!; window.scrollTo(0, 0); draw(); }));
        return;
      }
      const list = ranked.filter((m) => ftype === 'all' || m.type === ftype);
      res.innerHTML = `<div class="seg sfilter">${[['all', t('all')], ['movie', t('films')], ['series', t('series')]].map(([k, n]) => `<button class="pill ${k === ftype ? 'on' : ''}" data-f="${k}">${esc(n)}</button>`).join('')}</div>
        ${list.length ? `<div class="grid sgrid">${list.map((m) => posterCard(m, `<span class="tbadge">${esc(m.type === 'series' ? t('series') : t('films'))}</span>`)).join('')}</div>` : `<div class="empty">${esc(t('noResults'))}</div>`}
        <button class="hlink" id="hid">${esc(t('searchHiddenAddons'))}</button>
        ${showHidden ? (hidden.length ? `<div class="recl">${hidden.map((m) => `<a class="recitem" href="#/title/${m.type}/${encodeURIComponent(m.id)}"><span class="rbg"></span><span><b>${esc(m.name)}</b></span></a>`).join('')}</div>` : `<div class="empty">${esc(t('noResults'))}</div>`) : ''}`;
      res.querySelectorAll<HTMLElement>('[data-f]').forEach((b) => (b.onclick = () => { ftype = b.dataset.f!; draw(); }));
      $('#hid', res)!.onclick = () => { showHidden = !showHidden; draw(); };
    };

    draw();
    };
    await Promise.all(targets.map(({ a, c }) => A.catalog(a, c, { search: term, lang: searchLang(term) }).catch(() => [] as A.Meta[]).then(async (m0) => {
      const m = state.current?.kid ? await kidFilter(m0, state.current.kidMaxAge ?? 12) : m0;
      pending--; if (my !== seq) return;
      out.push({ a, c, m });
      if (!wide() && pending && !out.some((x) => x.m.length)) return; // phones keep the spinner until something arrives
      build();
    })));
    if (my === seq && !targets.length) build();
  };
  const suggest = async () => {
    const term = q.value.trim(); const my = ++seq;
    if (term.length < 2) { void showHome(); return; }
    const cine = needsCine(term) ? state.addons.find((a) => a.base.startsWith(CINESENSE)) : undefined;
    const src = cine ?? A.CINEMETA_ADDON, cats = src.catalogs.filter((c) => c.searchable);
    const out = (await Promise.all(cats.map((c) => A.catalog(src, c, { search: term, lang: searchLang(term) }).catch(() => [] as A.Meta[])))).flatMap((x) => x.slice(0, 4));
    if (my !== seq) return;
    const hid = hiddenIds(); const seen = new Set<string>();
    const list = (state.current?.kid ? await kidFilter(out, state.current.kidMaxAge ?? 12) : out).filter((m) => !hid.has(m.id) && !seen.has(m.id) && seen.add(m.id));
    res.innerHTML = list.map((m) => `<a class="recitem" href="#/title/${m.type}/${encodeURIComponent(m.id)}"><img loading="lazy" decoding="async" src="${esc(imgUrl(m.background || m.poster))}" alt=""><span><b>${esc(m.name)}</b><small>${esc([(m.year ?? m.releaseInfo), m.type === 'series' ? t('series') : t('films')].filter(Boolean).join(' · '))}</small></span><i class="rplay">${I.play}</i></a>`).join('') +
      `<button class="recrow" id="all" style="padding:12px 16px;font-weight:600">${I.search}<span>${esc(t('showAll').replace('%@', term))}</span></button>`;
    const all = $('#all', res); if (all) all.onclick = () => { q.blur(); void run(); };
  };
  const qclr = $('#qclr', el)!;
  qclr.onclick = () => { q.value = ''; lastQ = ''; qclr.hidden = true; clearTimeout(tm); seq++; void showHome(); q.focus(); };
  q.oninput = () => { qclr.hidden = !q.value; clearTimeout(tm); tm = window.setTimeout(wide() ? () => void run(true) : suggest, wide() ? 150 : 250); };
  q.onkeydown = (e) => { if (e.key === 'Enter') { clearTimeout(tm); q.blur(); if (wide() && q.value.trim().length >= 2) saveRecent(q.value.trim()); void run(true); } };
  if (lastQ) run(); else { void showHome(); q.focus(); }
}

// ---------------- Library ----------------
let libType = 'all';
export function libraryView(el: HTMLElement) {
  const p = state.current!;
  const libSort: string = p.libSort ?? 'added';   // synced with the profile like on iOS/Android (APP_SPEC 9.11)
  let list = ([...(p.watchlist ?? [])] as { id: string; type: string; name: string; poster?: string }[]).filter((x) => libType === 'all' || x.type === libType);
  if (libSort === 'az') list.sort((a, b) => a.name.localeCompare(b.name)); else if (libSort === 'za') list.sort((a, b) => b.name.localeCompare(a.name)); else if (libSort === 'old') list.reverse();
  const seen = new Set<string>(), hidL = hiddenIds(); list = list.filter((x) => !isHidden(hidL, x.id) && !seen.has(x.id) && seen.add(x.id));
  const chips: [string, string][] = [['all', t('all')], ['movie', t('films')], ['series', t('series')]];
  el.innerHTML = `<div class="page lib"><h1 class="big">${esc(t('myList'))}</h1>
    <div class="libbar"><div class="seg">${chips.map(([k, n]) => `<button class="pill ${k === libType ? 'on' : ''}" data-k="${k}">${esc(n)}</button>`).join('')}</div>
    <label class="sortb">${I.sort}<select id="sort">${[['added', t('sortAdded')], ['old', t('sortOld')], ['az', 'A → Z'], ['za', 'Z → A']].map(([k, n]) => `<option value="${k}" ${k === libSort ? 'selected' : ''}>${esc(n)}</option>`).join('')}</select></label></div>
    ${list.length ? `<div class="grid libgrid">${list.map((m) => posterCard(m)).join('')}</div>` : `<div class="empty" style="padding-top:30vh">${esc(t('empty'))}</div>`}</div>`;
  el.querySelectorAll<HTMLElement>('.pill').forEach((b) => (b.onclick = () => { libType = b.dataset.k!; libraryView(el); }));
  ($('#sort', el) as HTMLSelectElement).onchange = (e) => { const v = (e.target as HTMLSelectElement).value; edit((x) => { x.libSort = v; }); libraryView(el); };
}

// ---------------- Profile / Settings / Addons ----------------
const ic = (d: string, fill = false) => `<svg viewBox="0 0 24 24" ${fill ? 'fill="currentColor"' : 'fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"'}>${d}</svg>`;
const IC = {
  person: ic('<circle cx="12" cy="8" r="4" fill="currentColor" stroke="none"/><path d="M4 21c0-4.4 3.6-7 8-7s8 2.6 8 7z" fill="currentColor" stroke="none"/>'),
  card: ic('<rect x="4" y="4" width="16" height="16" rx="3"/><circle cx="12" cy="10" r="2.6"/><path d="M7 18c.8-2.4 2.6-3.6 5-3.6s4.2 1.2 5 3.6"/>'),
  two: ic('<circle cx="9" cy="8.5" r="3.3" fill="currentColor" stroke="none"/><circle cx="17" cy="9.5" r="2.6" fill="currentColor" stroke="none"/><path d="M2.5 20c0-3.6 2.8-6 6.5-6s6.5 2.4 6.5 6zM16 14.4c3 0 5.5 1.8 5.5 5.2H17.5" fill="currentColor" stroke="none"/>'),
  safari: ic('<circle cx="12" cy="12" r="9.5"/><path d="M15.8 8.2l-2.2 5.4-5.4 2.2 2.2-5.4z" fill="currentColor"/>'),
  palette: ic('<path d="M12 3a9 9 0 1 0 0 18c1.3 0 1.8-.9 1.4-1.9-.4-1 .2-2.1 1.4-2.1H17a4 4 0 0 0 4-4C21 6.6 17 3 12 3z"/><circle cx="7.8" cy="11.5" r="1.1" fill="currentColor"/><circle cx="10.5" cy="7.6" r="1.1" fill="currentColor"/><circle cx="15.2" cy="7.8" r="1.1" fill="currentColor"/>'),
  play: ic('<path d="M7 4l13 8-13 8z"/>', true),
  sync: ic('<path d="M20 11a8 8 0 0 0-14-4.5L4 9M4 13a8 8 0 0 0 14 4.5l2-2.5M4 4v5h5M20 20v-5h-5"/>'),
  bell: ic('<path d="M6 9a6 6 0 0 1 12 0c0 6 2.5 7.5 2.5 7.5h-17S6 15 6 9zM10 20a2 2 0 0 0 4 0" fill="currentColor"/>'),
  gear: ic('<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>'),
  puzzle: ic('<rect x="3.5" y="3.5" width="7" height="7" rx="2"/><rect x="13.5" y="3.5" width="7" height="7" rx="2"/><rect x="3.5" y="13.5" width="7" height="7" rx="2"/><rect x="13.5" y="13.5" width="7" height="7" rx="2"/>'),
  clock: ic('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'),
  eyeoff: ic('<path d="M3 3l18 18M10.6 6.2A9 9 0 0 1 12 6c5 0 8.5 4.5 9.5 6a14 14 0 0 1-3 3.3M6.5 7.6A14 14 0 0 0 2.5 12C3.5 13.5 7 18 12 18c1.4 0 2.6-.3 3.7-.8"/>'),
  out: ic('<path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 16l-4-4 4-4M6 12h11"/>'),
  down: ic('<circle cx="12" cy="12" r="9.5"/><path d="M12 7v8m-3.5-3.2L12 15.3l3.5-3.5"/>'),
  info: ic('<circle cx="12" cy="12" r="9.5"/><path d="M12 11v6M12 7.6v.2"/>'),
};

export function profileView(el: HTMLElement, params: string[] = []) {
  const p = state.current!;
  if (p.kid) { el.innerHTML = `<div class="page prof"><div class="me"><img src="${avatarUrl(p.avatar)}" alt=""><b>${esc(p.name)}</b><small>${esc(t('kidProfile'))}</small><a class="swlink" id="sw" href="#/">${esc(t('switchProfile'))}</a></div></div>`; return; }
  if (params[0] === 'history' || params[0] === 'hidden') {
    const hist = params[0] === 'history'; if (DESKTOP && hist && deskHooks.history) { deskHooks.history(el); return; }
    const items: any[] = hist ? (p.history ?? []) : (p.hidden ?? []);
    const fmt = (n: number) => new Date(n).toLocaleDateString(lang(), { day: 'numeric', month: 'short', year: 'numeric' });
    el.innerHTML = `<div class="page"><button class="backlink" id="pb">‹ ${esc(t('profile'))}</button><h3 class="sec">${esc(hist ? tr('Lịch sử xem', 'Watch history') : t('hiddenTitles'))}</h3>
      ${items.length ? `<div class="list">${items.map((h, i) => `<div class="item"><a href="#/title/${esc(h.type)}/${encodeURIComponent(hist ? h.imdb : h.id)}" style="display:flex;align-items:center;gap:12px;flex:1;min-width:0;color:inherit;text-decoration:none"><img src="${esc(thumb(h.poster))}" alt="" style="width:36px;height:54px;border-radius:5px;object-fit:cover;background:#1b1b2a"><span style="min-width:0"><span style="display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(h.name)}</span>${hist ? `<small>${esc(fmt(h.watchedAt))}</small>` : ''}</span></a>${hist ? '' : `<button class="v" data-uh="${i}">${esc(t('unhide'))}</button>`}</div>`).join('')}</div>` : `<div class="empty">${esc(hist ? t('empty') : t('noHidden'))}</div>`}</div>`;
    $('#pb', el)!.onclick = () => { location.hash = '#/profile'; };
    el.querySelectorAll<HTMLElement>('[data-uh]').forEach((b) => (b.onclick = () => { edit((x) => x.hidden.splice(+b.dataset.uh!, 1)); void clearRowCache(); profileView(el, params); }));
    return;
  }
  const nLinked = (['trakt', 'simkl', 'mdblist'] as const).filter((s) => isLinked(s)).length;
  const row = (ico: string, title: string, sub: string, attrs: string, cls = '') => `<a class="srow ${cls}" ${attrs}><span class="sic">${ico}</span><span class="stx"><span class="stt">${esc(title)}</span><span class="sst">${esc(sub)}</span></span><svg class="chev" viewBox="0 0 8 14" width="8" height="14"><path d="M1 1l6 6-6 6" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></a>`;
  el.innerHTML = `<div class="page prof">${isGlass() ? `<h1 class="big gbigt">${esc(t('profile'))}</h1>` : ''}<div class="me"><img src="${avatarUrl(p.avatar)}" alt=""><b>${esc(p.name)}</b><small>${esc(sb.email())}</small><a class="swlink" id="sw" href="#/">${esc(t('switchProfile'))}</a></div>
    <div class="sgroup">${row(IC.gear, t('settings'), tr('Hồ sơ, giao diện, phát video, theo dõi', 'Profile, appearance, playback, tracking'), 'href="#/settings"')}
      ${row(IC.puzzle, t('addons'), tr(`${state.addons.length - 1} addon · nguồn phim, phụ đề, danh mục`, `${state.addons.length - 1} addon${state.addons.length - 1 === 1 ? "" : "s"} · sources, subtitles, catalogs`), 'href="#/addons"')}
      ${row(IC.sync, tr('Theo dõi và đồng bộ', 'Tracking and sync'), tr(`Đã kết nối ${nLinked}/3 · Trakt, Simkl, MDBList`, `${nLinked}/3 connected · Trakt, Simkl, MDBList`), 'href="#/settings/tracking"')}</div>
    <div class="sgroup">${row(IC.clock, tr('Lịch sử xem', 'Watch history'), tr(`${(p.history ?? []).length} mục`, `${(p.history ?? []).length} items`), 'href="#/profile/history"')}
      ${row(IC.eyeoff, t('hiddenTitles'), `${(p.hidden ?? []).length}`, 'href="#/profile/hidden"')}</div>
    <div class="sgroup">${row(IC.out, t('signOut'), sb.email() || '', 'href="#/" id="out"', 'dangerrow')}</div>
    <p class="empty" style="font-size:12px;padding:18px 20px 6px">${esc(t('installHint'))}</p><p style="text-align:right;font-size:10px;opacity:.45;margin:0;padding:0 6px 4px">v${BUILD_ID}</p></div>`;
  $('#sw', el)!.onclick = (e) => { e.preventDefault(); sessionStorage.removeItem('orbo.cur'); state.currentID = ''; location.hash = '#/'; location.reload(); };
  $('#out', el)!.onclick = async (e) => { e.preventDefault(); await sb.signOut(); sessionStorage.clear(); location.hash = '#/'; location.reload(); };
}

const ANDROID = /android/i.test(navigator.userAgent);
// iOS apps use URL schemes; on Android a VIEW intent opens the system chooser (VLC, MX Player, Just Player, ...).
export const PLAYERS: [string, string][] = DESKTOP ? desktopPlayers : ANDROID
  ? [['intent', 'Android'], ['browser', 'Browser']]
  : [['outplayer', 'Outplayer'], ['vlc', 'VLC'], ['infuse', 'Infuse'], ['browser', 'Browser']];
/** Switches of the desktop app's own player, shared with the phones and TVs. */
const OWN = ['autoNext', 'autoSkipIntro', 'downmixStereo'];
export const getPlayer = () => { const v = localStorage.getItem('orbo.player'); return v && PLAYERS.some(([k]) => k === v) ? v : PLAYERS[0][0]; };

export function applyPosterScale() { applyUi(); document.body.classList.toggle('stitles', pref('showTitles', false)); const sc = state.current?.posterScale ?? 1.2; document.documentElement.style.setProperty('--poster', innerWidth >= 900 ? `${Math.round(170 * sc / 1.2 * (document.documentElement.classList.contains('desk') ? 1.25 : 1))}px` : `${Math.round(100 * sc)}px`); }
const subPrio = (): string[] => { const p = state.current!; const l = p.preferredSubs?.length ? p.preferredSubs : [p.primarySub, p.secondarySub].filter(Boolean) as string[]; return [...new Set(l)].filter((c) => c && c !== 'unknown'); };
const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
export function settingsView(el: HTMLElement, params: string[] = []) {
  const p = state.current!;
  if (p.kid) { location.hash = '#/profile'; return; }
  const sub = params[0] ?? '';
  if (DESKTOP && deskPages[sub]) { deskPages[sub](el); return; }
  if (!['account', 'profile', 'content', 'appearance', 'playback', 'tracking', 'notifications', 'advanced', 'about', 'catalogs', 'searchsrc'].includes(sub)) {
    type Row = [string, string, string, string];
    const groups: Row[][] = [
      [['account', IC.person, t('account'), sb.email() || t('accountSub')], ['profile', IC.card, t('profile'), t('profileSub')]],
      [['content', IC.safari, t('contentDiscovery'), tr('Addon, nguồn ngoài, danh mục, tìm kiếm, bộ lọc', 'Addons, external sources, catalogs, search, filters')], ['appearance', IC.palette, tr('Giao diện', 'Appearance'), tr('Cỡ poster, kiểu thẻ, điểm đánh giá', 'Poster size, card style, ratings')], ['playback', IC.play, t('playback'), t('playbackSub')]],
      [['tracking', IC.sync, tr('Theo dõi và đồng bộ', 'Tracking and sync'), t('trackingSub')]],
      [['advanced', IC.down, tr('Bộ nhớ', 'Storage'), tr('Xoá bộ nhớ đệm, đặt lại trang chủ', 'Clear cache, reset home')], ['about', IC.info, t('about'), '']],
    ];
    el.innerHTML = `<div class="page">${isGlass() ? `<h1 class="big gbigt">${esc(t('settings'))}</h1>` : ''}<div class="sethead"><img src="${avatarUrl(p.avatar)}" alt=""><div><b>${esc(p.name)}</b><a class="swlink" id="swl" href="#/">${esc(t('switchProfile'))}</a>${p.kid ? `<small>${esc(t('kidProfile'))}</small>` : ''}</div></div>
      ${groups.map((g) => `<div class="sgroup">${g.map(([k, i, n, d]) => `<a class="srow" href="#/settings/${k}" data-k="${k}"><span class="sic">${i}</span><span class="stx"><span class="stt">${esc(n)}</span>${d ? `<span class="sst">${esc(d)}</span>` : ''}</span><svg class="chev" viewBox="0 0 8 14" width="8" height="14"><path d="M1 1l6 6-6 6" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></a>`).join('')}</div>`).join('')}</div>`;
    $('#swl', el)!.onclick = (e) => { e.preventDefault(); sessionStorage.removeItem('orbo.cur'); state.currentID = ''; location.hash = '#/'; location.reload(); };
    return;
  }
  const draw = () => {
    const show = (g: string) => (g === sub ? '' : 'style="display:none"');
    el.innerHTML = `<div class="page"><button class="backlink" id="sb">‹ ${esc(['catalogs', 'searchsrc'].includes(sub) ? t('contentDiscovery') : t('settings'))}</button><div data-g="profile" ${show('profile')}>
      <div class="avtop"><img src="${avatarUrl(p.avatar)}" alt=""><button class="epedit" id="av">✎ ${esc(t('edit'))}</button></div>
      <div class="list">
      <label class="item namerow"><span>${esc(t('name'))}</span><input id="nm" value="${esc(p.name)}" maxlength="24" placeholder="${esc(t('name'))}"></label>
      <button class="item" id="pin"><span>${esc(p.pin ? t('changePin') : t('setPin'))}</span>${p.pin ? `<span class="v" id="rmpin">${esc(t('removePin'))}</span>` : ''}</button>
      <button class="item" id="kid"><span>${esc(t('kidProfile'))}</span>${sw(!!p.kid)}</button>${p.kid ? `<div class="item"><span>${esc(t('kidAge'))}</span><select class="field" id="kage">${[[7, 'age7'], [12, 'age12'], [16, 'age16']].map(([n, k]) => `<option value="${n}" ${(p.kidMaxAge ?? 12) === n ? 'selected' : ''}>${esc(t(k as string))}</option>`).join('')}</select></div>` : ''}</div>
      <h3 class="sec">${esc(t('language'))}</h3><div class="list">
      <div class="item"><span>${esc(t('language'))}</span><select class="field" id="lg">${LANGS.map((l) => `<option value="${l.code}" ${l.code === p.language ? 'selected' : ''}>${esc(l.name)}</option>`).join('')}</select></div></div>
      </div><div data-g="playback" ${show('playback')}><h3 class="sec">${esc(t('externalPlayer'))}</h3><div class="list">
      <button class="item" id="plrow"><span>${esc(t('externalPlayer'))}<small>${esc(t('externalHint'))}</small></span><span class="v">${esc(PLAYERS.find(([k]) => k === getPlayer())?.[1] ?? '')} ›</span></button></div>${DESKTOP && getPlayer() === 'orbo' ? `<h3 class="sec">Orbo</h3><div class="list">${OWN.map((k) => `<button class="item" data-own="${k}"><span>${esc(k === 'downmixStereo' ? tr('Trộn âm thanh về stereo', 'Mix audio down to stereo') : t(k))}</span>${sw(pref(k, false))}</button>`).join('')}</div>` : ''}
      <h3 class="sec">${esc(tr('Nguồn', 'Sources'))}</h3><div class="list"><button class="item" id="odb"><span>${esc(tr('Chỉ hiện link debrid', 'Only debrid links'))}<small>${esc(tr('Bật: danh sách nguồn chỉ giữ link qua dịch vụ debrid (TorBox, Real-Debrid...). Tắt: hiện mọi nguồn.', 'On: the stream list keeps only links that go through a debrid service (TorBox, Real-Debrid…). Off: show every source.'))}</small></span>${sw(p.stream?.onlyDebrid === true)}</button></div>
      <h3 class="sec">${esc(tr('Phụ đề', 'Subtitles'))}</h3><div class="list"><button class="item" id="hss"><span>${esc(tr('Ẩn file phụ đề khỏi danh sách luồng', 'Hide subtitle files from the stream list'))}<small>${esc(tr('Một số addon trả cả file .srt như một luồng. Bật: ẩn chúng (vẫn dùng làm phụ đề).', 'Some addons return .srt files as streams. On: hide them (still used as subtitles).'))}</small></span>${sw(pref('hideSubStreams', true))}</button><button class="item" id="ask"><span>${esc(tr('Đề xuất phụ đề khi phát phim', 'Suggest subtitles when playing'))}<small>${esc(tr('Tự động tải file phụ đề về để chọn trong trình phát.', 'Downloads the subtitle file so you can pick it in the player.'))}<br>${esc(tr('* Với VLC: tự phát kèm phụ đề, không cần tải.', '* With VLC: plays with the subtitle automatically, no download needed.'))}</small></span>${sw(localStorage.getItem('orbo.askSub') !== '0')}</button></div>
      <h3 class="sec">${esc(t('subPriority'))}</h3><p class="note">${esc(t('subOrderDesc'))}</p><div class="list" id="slist">${subPrio().map((c, i) => `<div class="item" data-i="${i}"><span class="ahandle" aria-hidden="true">≡</span><span class="lbl">${i + 1}  ${esc(LANGS.find((l) => l.code === c)?.name ?? c)}</span><span class="acts"><button data-sx="${i}" class="v">✕</button></span></div>`).join('')}<div class="item"><span>${esc(t('addLanguage'))}</span><select class="field" id="sadd" style="width:0;height:0;opacity:0;position:absolute;pointer-events:none"><option value=""></option>${LANGS.filter((l) => !subPrio().includes(l.code)).map((l) => `<option value="${l.code}">${esc(l.name)}</option>`).join('')}</select></div></div>
      <div class="list" style="margin-top:12px"><button class="item" id="opref"><span>${esc(t('onlyPreferredSubs'))}<small>${esc(tr('Bảng chọn phụ đề chỉ hiện sub rời và các ngôn ngữ ưu tiên ở trên, theo đúng thứ tự.', 'The subtitle picker only lists loose subs and the preferred languages above, in that order.'))}</small></span>${sw(state.current?.onlyPreferredSubs === true)}</button></div>
      </div><div data-g="content" ${show('content')}><div class="list" style="margin-bottom:6px"><a class="item" href="#/addons" style="text-decoration:none;color:inherit"><span>${esc(t('addons'))}</span><span class="v">›</span></a><a class="item" href="#/settings/catalogs" style="text-decoration:none;color:inherit"><span>${esc(t('catalogs'))}</span><span class="v">›</span></a><a class="item" href="#/settings/searchsrc" style="text-decoration:none;color:inherit"><span>${esc(t('searchSources'))}</span><span class="v">›</span></a></div><h3 class="sec">${esc(t('contentFilters'))}</h3><div class="list">
      <button class="item" id="rel"><span>${esc(t('onlyReleased'))}<small>${esc(t('onlyReleasedDesc'))}</small></span>${sw(p.onlyReleased === true)}</button></div>
      <h3 class="sec">Cinesense</h3><div class="list">
      <div class="item"><span>${esc(p.cinesenseToken ? t('cinesenseLinked') : t('cinesenseMissing'))}</span>${p.cinesenseToken ? '' : `<button class="btn small" id="relink">${esc(t('retryLink'))}</button>`}</div></div>
      ${(p.hidden ?? []).length ? `<h3 class="sec">${esc(t('hiddenTitles'))}</h3><div class="list">${(p.hidden as any[]).map((h, i) => `<div class="item"><span>${esc(h.name)}</span><button class="v" data-uh="${i}">${esc(t('unhide'))}</button></div>`).join('')}</div>` : ''}
      </div><div data-g="account" ${show('account')}><div class="list">
      <div class="item"><span>${esc(t('email'))}</span><span class="v">${esc(sb.email() || '-')}</span></div>
      <div class="item"><span>Sync</span><span class="v">Supabase</span></div>
      <div class="item"><span>${esc(t('profile'))}</span><span class="v">${state.profiles.length}/${MAX_PROFILES}</span></div></div>
      <div class="list" style="margin-top:12px"><button class="item" id="devs"><span>${esc(tr('Thiết bị đã đăng nhập', 'Signed-in devices'))}</span><span class="v">›</span></button><button class="item" id="pwc"><span>${esc(tr('Đổi mật khẩu', 'Change password'))}</span><span class="v">›</span></button></div>
      <div class="list" style="margin-top:12px"><button class="item danger" id="so"><span>${esc(t('signOut'))}</span></button></div>
      </div><div data-g="appearance" ${show('appearance')}>

      <h3 class="sec">${esc(t('posterSize'))}</h3><div class="seg3" id="psz">${[[1.05, 'S'], [1.2, 'M'], [1.4, 'L']].map(([v, n]) => `<button data-v="${v}" class="${(p.posterScale ?? 1.2) === v ? 'on' : ''}">${n}</button>`).join('')}</div>
      <div class="list" style="margin-top:14px">
        <button class="item" id="stt"><span>${esc(t('showTitles'))}</span>${sw(pref('showTitles', false))}</button>
        <button class="item" id="sts"><span>${esc(t('showType'))}</span>${sw(!!p.showTypeSuffix)}</button></div>
      <h3 class="sec">${esc(t('ratingsShown'))}</h3><div class="list"><button class="item" data-rt="imdb"><span>IMDb</span>${sw(pref('rate_imdb', true))}</button></div>
      <h3 class="sec">${esc(tr('Nguồn cần key MDBList', 'Sources that need an MDBList key'))}</h3><div class="list"><div class="item"><input class="field" id="mdbk" type="password" autocomplete="new-password" value="${esc(mdbKey())}" placeholder="MDBList API key" autocapitalize="none" autocorrect="off" style="flex:1;min-width:0"><span id="mdbs" class="v"></span></div>
      ${RATE_SOURCES.map(([k, n]) => `<button class="item" data-rt="${k}" style="${mdbKey() ? "" : "opacity:.4"}">${rateLabel(k, k === 'tomatoesaudience' ? '🍿 RT audience' : n)}${sw(pref('rate_' + k, false))}</button>`).join('')}</div>
      <p class="note">${esc(tr('Các nguồn này cần API key MDBList miễn phí của bạn (mdblist.com). Không có key thì ẩn.', 'These sources need your free MDBList API key (mdblist.com). Without a key they stay hidden.'))}</p>
      </div><div data-g="catalogs" ${show('catalogs')}>
      <p class="note">${esc(t('catalogsHeader'))}</p><div class="list" id="rowlist">${syncRows(p).map((r, i, all) => { const c = catalogRows().find((x) => x.key === r.key); const lbl = r.key === 'continue' ? t('history') : r.key === 'topMovies' ? t('top10MoviesToday') : r.key === 'topSeries' ? t('top10SeriesToday') : r.key.startsWith('cat:') ? (c ? catTitle(c.a, c.c) + ' · ' + c.a.name : r.key) : r.key.startsWith('prov:') || r.key.startsWith('netflix') ? '' : r.key; return lbl ? `<div class="item" data-i="${i}"><span class="ahandle" aria-hidden="true">≡</span><span class="lbl">${esc(lbl)}${r.on && rowIsEmpty(p, r.key) ? `<small class="emptyrow">${esc(tr('Đang trống nên chưa hiện ở trang chủ', 'Empty for now, so not on Home'))}</small>` : ''}</span><span class="acts">${r.key.startsWith('cat:') || r.key === 'topMovies' || r.key === 'topSeries' ? `<button data-hero="${esc(r.key)}" class="v" style="color:${((p.heroKeys ?? []).length ? (p.heroKeys ?? []).includes(r.key) : r.key.startsWith('top')) ? '#ffd60a' : '#888'}">${((p.heroKeys ?? []).length ? (p.heroKeys ?? []).includes(r.key) : r.key.startsWith('top')) ? '★' : '☆'}</button>` : ''}<button data-ron="${i}">${sw(r.on)}</button></span></div>` : ''; }).join('')}</div>
      <p class="note">${esc(t('heroNote'))}</p>
      </div><div data-g="searchsrc" ${show('searchsrc')}><p class="note">${esc(t('searchSourcesNote'))}</p><div class="list" id="qlist">${searchCats(p).map((x, i) => `<div class="item" data-i="${i}"><span class="ahandle" aria-hidden="true">≡</span><span class="lbl">${esc(x.a.name)}<small>${esc(x.c.type)} · ${esc(x.c.name ?? x.c.id)}</small></span><span class="acts"><button data-qon="${i}">${sw(x.on)}</button></span></div>`).join('') || `<div class="empty">${esc(t('empty'))}</div>`}</div>
      </div><div data-g="tracking" ${show('tracking')}>${trackingHtml()}</div><div data-g="notifications" ${show('notifications')}>${notifyHtml()}
      </div><div data-g="about" ${show('about')}><div class="list"><div class="item"><span>Orbo</span><span class="v">${DESKTOP ? (/Mac/.test(navigator.userAgent) ? 'Mac' : 'Windows') : 'web'} (${BUILD_ID})</span></div><div class="item"><span>${esc(t('player'))}</span><span class="v">${esc(PLAYERS.find(([k]) => k === getPlayer())?.[1] ?? '')}</span></div><a class="item" href="https://github.com/tqanh12/orbo" target="_blank" rel="noopener" style="text-decoration:none;color:inherit"><span>GitHub</span><span class="v">›</span></a></div></div><div data-g="advanced" ${show('advanced')}><h3 class="sec"> </h3><div class="list">
      <button class="item" id="cc"><span>${esc(t('clearCache'))}</span></button>
      <button class="item danger" id="del"><span>${esc(t('deleteProfile'))}<small>${esc(t('deleteProfileNote'))}</small></span></button></div></div></div>`;
    $('#sb', el)!.onclick = () => { location.hash = ['catalogs', 'searchsrc'].includes(sub) ? '#/settings/content' : '#/settings'; };
    const qsave = (f: (l: { key: string; on: boolean }[]) => void) => { edit((x) => { const l = searchCats(x).map((c) => ({ key: c.key, on: c.on })); f(l); x.searchRows = l; }); draw(); };
    { const ql = $('#qlist', el); if (ql) makeSortable(ql, '.item[data-i]', (order) => qsave((l) => { const n = order.map((i) => l[i]); l.splice(0, l.length, ...n); })); }
    el.querySelectorAll<HTMLElement>('[data-qon]').forEach((b) => (b.onclick = () => qsave((l) => { const i = +b.dataset.qon!; l[i].on = !l[i].on; })));

    const subSave = (f: (l: string[]) => void) => { edit((x) => { const l = [...subPrio()]; f(l); x.preferredSubs = l; x.primarySub = l[0] ?? ''; x.secondarySub = l[1] ?? null; }); draw(); };
    { const sl = $('#slist', el); if (sl) makeSortable(sl, '.item[data-i]', (order) => subSave((l) => { const n = order.map((i) => l[i]); l.splice(0, l.length, ...n); })); }
    el.querySelectorAll<HTMLElement>('[data-sx]').forEach((b) => (b.onclick = () => subSave((l) => { l.splice(+b.dataset.sx!, 1); })));
    const sadd = $('#sadd', el) as HTMLSelectElement | null; if (sadd) { const row = sadd.closest('.item') as HTMLElement; row.style.cursor = 'pointer'; row.onclick = (e) => { if (e.target !== sadd) sadd.click(); }; row.querySelector('span')!.insertAdjacentHTML('afterend', '<span class="v">+</span>'); } if (sadd) sadd.onchange = () => { if (sadd.value) subSave((l) => { l.push(sadd.value); }); };
    const sauto = $('#sauto', el); if (sauto) sauto.onclick = () => { edit((x) => { x.autoSubs = x.autoSubs === false; }); draw(); };
    const sloose = $('#sloose', el); if (sloose) sloose.onclick = () => { edit((x) => { x.preferLooseSubs = x.preferLooseSubs === false; }); draw(); };
    const smode = $('#smode', el) as HTMLSelectElement | null; if (smode) smode.onchange = () => { edit((x) => { x.stream = { ...(x.stream ?? {}), mode: smode.value }; }); draw(); };
    const sre = $('#sre', el) as HTMLInputElement | null; if (sre) sre.onchange = () => edit((x) => { x.stream = { ...(x.stream ?? {}), regex: sre.value }; });
    const ssc = $('#sscope', el) as HTMLSelectElement | null; if (ssc) ssc.onchange = () => edit((x) => { x.stream = { ...(x.stream ?? {}), scope: ssc.value }; });

    bindUiSettings(el, draw);
    const ps = $('#psz', el); if (ps) ps.querySelectorAll<HTMLElement>('[data-v]').forEach((b) => (b.onclick = () => { edit((x) => { x.posterScale = +b.dataset.v!; }); applyPosterScale(); draw(); }));
    el.querySelectorAll<HTMLElement>('[data-rt]').forEach((b) => (b.onclick = () => { const k = 'rate_' + b.dataset.rt; setPref(k, !pref(k, b.dataset.rt === 'imdb')); b.querySelector('.sw')?.classList.toggle('on', pref(k, b.dataset.rt === 'imdb')); }));
    const mk = $('#mdbk', el) as HTMLInputElement | null;
    if (mk) { let tm: any; const chk = () => { const k = mk.value.trim(); setPref('mdblistKey', k); edit((x: any) => { const ts = { ...(x.trackerSecrets ?? {}) }; if (k) ts.mdblist = { ...(ts.mdblist ?? {}), token: k }; else delete ts.mdblist; x.trackerSecrets = ts; }); if (!k && isLinked('mdblist')) unlink('mdblist'); const s = $('#mdbs', el)!; clearTimeout(tm); if (!k) { s.textContent = ''; return; } s.textContent = '…'; tm = setTimeout(async () => { const ok = await fetch(`https://api.mdblist.com/imdb/movie/tt0111161?apikey=${encodeURIComponent(k)}`).then((r) => r.ok).catch(() => false); s.textContent = ok ? '✓' : '✗'; s.style.color = ok ? '#34c759' : '#ff453a'; el.querySelectorAll<HTMLElement>('[data-rt]:not([data-rt=imdb])').forEach((x) => (x.style.opacity = ok ? '' : '.4')); }, 700); }; mk.oninput = chk; if (mk.value) chk(); }
    const stt = $('#stt', el); if (stt) stt.onclick = () => { setPref('showTitles', !pref('showTitles', false)); applyPosterScale(); draw(); };
    const sts = $('#sts', el); if (sts) sts.onclick = () => { edit((x) => { x.showTypeSuffix = !x.showTypeSuffix; }); void clearRowCache(); draw(); };
    const dv = $('#devs', el); if (dv) dv.onclick = () => openDevices();
    const pwc = $('#pwc', el); if (pwc) pwc.onclick = () => openChangePassword();
    const so = $('#so', el); if (so) so.onclick = async () => { await sb.signOut(); sessionStorage.clear(); location.hash = '#/'; location.reload(); };
    { const rl = $('#rowlist', el); if (rl) makeSortable(rl, '.item[data-i]', (order) => { edit((x) => { const cur = [...(x.homeRows as HomeRow[])]; const slots = [...order].sort((a, b) => a - b); const nr = cur.slice(); slots.forEach((slot, k) => { nr[slot] = cur[order[k]]; }); x.homeRows = nr; (x.prefs ??= {}).rowsCustom = true; }); void clearRowCache(); draw(); }); }
    el.querySelectorAll<HTMLElement>('[data-ron]').forEach((b) => (b.onclick = () => { edit((x) => { const r = [...(x.homeRows as HomeRow[])]; r[+b.dataset.ron!] = { ...r[+b.dataset.ron!], on: !r[+b.dataset.ron!].on }; x.homeRows = r; (x.prefs ??= {}).rowsCustom = true; }); void clearRowCache(); draw(); }));
    el.querySelectorAll<HTMLElement>('[data-hero]').forEach((b) => (b.onclick = () => { edit((x) => { const h = new Set<string>((x.heroKeys ?? []).length ? x.heroKeys : ['topMovies', 'topSeries']); if (!h.delete(b.dataset.hero!)) h.add(b.dataset.hero!); x.heroKeys = [...h]; }); void idbSet(`hero:${p.id}`, null); draw(); }));

    ($('#nm', el) as HTMLInputElement).onchange = (e) => edit((x) => { x.name = (e.target as HTMLInputElement).value.trim() || x.name; });
    $('#av', el)!.onclick = async () => {
      const ids = Array.from({ length: 16 }, (_, k) => 12 + k);
      if (await isAdmin(sb.email())) ids.push(ADMIN_AVATAR);
      const sh = sheet(`<h3>${esc(t('chooseAvatar'))}</h3><div style="display:grid;grid-template-columns:repeat(4,1fr);gap:12px">${ids.map((id) => `<button data-a="${id}"><img src="${avatarUrl(id)}" alt="" style="width:100%;border-radius:50%;border:3px solid ${p.avatar === id ? '#fff' : 'transparent'}"></button>`).join('')}</div>`);
      sh.querySelectorAll<HTMLElement>('[data-a]').forEach((b) => (b.onclick = () => { edit((x) => { x.avatar = +b.dataset.a!; }); (sh as any).close(); draw(); }));
    };
    $('#pin', el)!.onclick = (e) => {
      if (DESKTOP && deskHooks.pin) { deskHooks.pin((e.target as HTMLElement).id === 'rmpin', draw); return; }
      if ((e.target as HTMLElement).id === 'rmpin') { edit((x) => { x.pin = null; }); draw(); return; }
      const sh = sheet(`<h3>${esc(t('setPin'))}</h3><input class="field" inputmode="numeric" maxlength="4" type="password" id="np" style="text-align:center;letter-spacing:.6em;font-size:22px">`);
      const inp = sh.querySelector('#np') as HTMLInputElement; inp.focus();
      inp.oninput = () => { if (inp.value.length === 4 && /^\d{4}$/.test(inp.value)) { edit((x) => { x.pin = inp.value; }); (sh as any).close(); draw(); } };
    };
    $('#kid', el)!.onclick = () => { edit((x) => { x.kid = !x.kid; if (x.cinesenseToken) fetch(`${CINESENSE}/api/${x.cinesenseToken}/save`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ maxAge: x.kid ? x.kidMaxAge : null }) }).catch(() => {}); }); clearCache(); draw(); };
    el.querySelectorAll<HTMLElement>('[data-uh]').forEach((b) => (b.onclick = () => { edit((x) => x.hidden.splice(+b.dataset.uh!, 1)); void clearRowCache(); draw(); }));
    if (sub === 'tracking') void bindTracking(el, draw);
    bindNotify(el, draw);
    const kage = $('#kage', el) as HTMLSelectElement | null; if (kage) kage.onchange = () => { const v = +kage.value; edit((x) => { x.kidMaxAge = v; if (x.cinesenseToken) fetch(`${CINESENSE}/api/${x.cinesenseToken}/save`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ maxAge: v }) }).catch(() => {}); }); clearCache(); void clearRowCache(); draw(); };
    ($('#lg', el) as HTMLSelectElement).onchange = async (e) => { const c = (e.target as HTMLSelectElement).value; await changeLanguage(c, () => { clearCache(); draw(); }); toast(t('done')); };
    el.querySelectorAll<HTMLElement>('[data-own]').forEach((b) => (b.onclick = () => { setPref(b.dataset.own!, !pref(b.dataset.own!, false)); draw(); }));
    $('#plrow', el)!.onclick = () => {
      const s = sheet(`<div class="pickl">${PLAYERS.map(([k, n]) => `<button class="item" data-pk="${k}"><span>${esc(n)}</span>${k === getPlayer() ? '<span class="v">✓</span>' : ''}</button>`).join('')}</div>`);
      s.querySelectorAll<HTMLElement>('[data-pk]').forEach((b) => b.onclick = () => { localStorage.setItem('orbo.player', b.dataset.pk!); (s as any).close(); draw(); });
    };
    const odb = $('#odb', el); if (odb) odb.onclick = () => { edit((x) => { x.stream = { ...(x.stream ?? {}), onlyDebrid: x.stream?.onlyDebrid !== true }; }); draw(); };
    const hss = $('#hss', el); if (hss) hss.onclick = () => { setPref('hideSubStreams', !pref('hideSubStreams', true)); draw(); };
    const opref = $('#opref', el); if (opref) opref.onclick = () => { edit((x) => { x.onlyPreferredSubs = x.onlyPreferredSubs !== true; }); draw(); };
    const ask = $('#ask', el); if (ask) ask.onclick = () => { localStorage.setItem('orbo.askSub', localStorage.getItem('orbo.askSub') === '0' ? '1' : '0'); draw(); };
    $('#rel', el)!.onclick = () => { edit((x) => { x.onlyReleased = x.onlyReleased !== true; if (x.cinesenseToken) cine.saveFlags(x.cinesenseToken, x.onlyReleased); }); draw(); };
    const rl = $('#relink', el); if (rl) rl.onclick = async () => { await ensureLink(p); draw(); };
    $('#cc', el)!.onclick = () => { clearCache(); toast(t('done')); };
    $('#del', el)!.onclick = async () => { if (!await confirmBox(t('deleteProfile') + '?')) return; await deleteProfile(p.id); location.hash = '#/'; location.reload(); };
  };
  draw();
}

export function addonsView(el: HTMLElement) {
  if (state.current?.kid) { location.hash = "#/profile"; return; }
  const p = state.current!;
  const isCs = (a: A.Addon) => a.base.startsWith(CINESENSE);
  const cfg = (a: A.Addon) => isCs(a) ? (p.cinesenseToken ? '#fav' : '') : `${a.base}/configure`;
  const gear = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/></svg>';
  const trash = '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13M10 11v6M14 11v6"/></svg>';
  const draw = () => {
    el.innerHTML = `<div class="page"><button class="backlink" id="ab">‹ ${esc(t('contentDiscovery'))}</button><div class="sgroup addadd"><input class="field" id="u" placeholder="${esc(t('addAddon'))}" autocapitalize="none" autocorrect="off" spellcheck="false"><button class="btn small" id="add">${esc(t('add'))}</button></div><p class="aerr" id="aerr"></p>
      <div class="sgroup" id="alist">${p.addons.map((a, i) => { const url = cfg(a); return `<div class="arow" data-i="${i}"><span class="ahandle" aria-hidden="true">≡</span>${a.logo ? `<img class="alogo" src="${esc(a.logo)}" alt="" data-l="${esc(a.name.slice(0, 1))}" onerror="this.replaceWith(Object.assign(document.createElement('span'),{className:'alogo aph',textContent:this.dataset.l}))">` : `<span class="alogo aph">${esc(a.name.slice(0, 1))}</span>`}
        <span class="atx"><b>${esc(a.name)}</b><span class="ad">${esc(a.about || (a.provides ?? []).join(', '))}</span>${a.about ? `<span class="ap">${esc((a.provides ?? []).join(' · '))}</span>` : ''}</span>
        <span class="aact"><button data-t="${i}" aria-label="toggle">${sw(a.disabled !== true)}</button><span class="aic">${url === '#fav' ? `<button data-fav="1" aria-label="configure">${gear}</button>` : url ? `<a href="${esc(url)}" target="_blank" rel="noopener" aria-label="configure">${gear}</a>` : ''}${a.builtin || a.base.startsWith(CINESENSE) || a.base === A.OPENSUBTITLES.base ? '' : `<button data-r="${i}" aria-label="delete" class="adel">${trash}</button>`}</span></span></div>`; }).join('')}</div>
      <p class="sfoot">${esc(t('addonOrderNote'))}</p></div>`;
    el.querySelectorAll<HTMLElement>('[data-t]').forEach((b) => (b.onclick = () => { edit((x) => { const a = x.addons[+b.dataset.t!]; a.disabled = a.disabled === true ? null : true; }); draw(); }));
    $('#ab', el)!.onclick = () => { location.hash = '#/settings/content'; };
    el.querySelectorAll<HTMLElement>('[data-fav]').forEach((b) => (b.onclick = () => void openFavorites()));
    el.querySelectorAll<HTMLElement>('[data-r]').forEach((b) => (b.onclick = () => { edit((x) => x.addons.splice(+b.dataset.r!, 1)); draw(); }));
    makeSortable($('#alist', el)!, '.arow', (order) => { edit((x) => { x.addons = order.map((k) => x.addons[k]); }); draw(); });
    $('#add', el)!.onclick = async () => {
      const u = ($('#u', el) as HTMLInputElement).value; if (!u.trim()) return;
      try { const a = await A.loadAddon(u); edit((x) => { x.addons = x.addons.filter((y) => y.base !== a.base); x.addons.push(a); }); toast(t('addonAdded')); draw(); } catch (e) { $('#aerr', el)!.textContent = t('addonFail'); }
    };
  };
  draw();
}

// ---------------- Detail ----------------
/** Detail pages already opened this session (meta with logo + TMDB info); also kept in IndexedDB ('d:' key) across reloads. */
const detailMem = new Map<string, { m: any; info: any }>();
export async function detailView(el: HTMLElement, [type, rawId]: Params) {
  const id = decodeURIComponent(rawId), p = state.current!;
  el.innerHTML = `<button class="back" id="bk">${I.back}</button><div class="dhero skel" style="border-radius:0;background-color:rgba(120,130,200,.16)"></div><div class="dbody" style="margin-top:14px"><div class="skel" style="height:30px;width:55%"></div><div class="skel" style="height:14px;width:35%;margin-top:14px"></div><div class="skel" style="height:46px;border-radius:999px;margin-top:18px"></div><div class="skel" style="height:12px;margin-top:20px"></div><div class="skel" style="height:12px;width:92%;margin-top:9px"></div><div class="skel" style="height:12px;width:70%;margin-top:9px"></div></div>`;
  if (isGlass()) el.innerHTML = glassSkeleton(id, I.back);
  $('#bk', el)!.onclick = () => (history.length > 1 ? history.back() : (location.hash = '#/home'));
  // pages opened before draw at once from the detail cache (meta + logo + TMDB info), then refresh quietly in the background
  const ck = `${type}:${id}:${lang()}:${p.kid ? 'k' : ''}`;
  const hit = p.kid ? null : (detailMem.get(ck) ?? (await idbGet<{ m: any; info: any }>('d5:' + ck))?.v ?? null);
  let m = (hit?.m as Awaited<ReturnType<typeof A.meta>> | undefined) ?? await A.meta(state.addons, type, id);
  if (!m) { el.innerHTML = `<button class="back" id="bk">${I.back}</button><div class="empty" style="padding-top:40vh">${esc(t('empty'))}</div>`; $('#bk', el)!.onclick = () => history.back(); return; }
  if (p.kid) { const a = await minAge(m.id, m.type); if (a === null || a > (p.kidMaxAge ?? 12)) { el.innerHTML = `<button class="back" id="bk">${I.back}</button><div class="empty" style="padding-top:40vh">${esc(t('blockedKid'))}</div>`; $('#bk', el)!.onclick = () => (history.length > 1 ? history.back() : (location.hash = '#/home')); return; } }
  if (!hit) m = await withLogo(m);
  const isSeries = m.type === 'series';
  const vids = (m.videos ?? []).filter((v) => v.season != null && v.episode != null).sort((a, b) => a.season! - b.season! || a.episode! - b.episode!);
  const seasons = [...new Set(vids.map((v) => v.season!))].filter((s) => s > 0).concat(vids.some((v) => v.season === 0) ? [0] : []);
  const doneIds = new Set((p.history ?? []).filter((h) => h.completed).map((h) => h.videoID));
  // Play target (spec 5.1.4): last watched episode of this show; resume it if unfinished, else the episode after it; no history = S1E1
  const pickNext = () => {
    const mains = vids.filter((v) => v.season! > 0);
    const last = (p.history ?? []).filter((h) => h.imdb === m!.id.split(':')[0] && h.videoID !== m!.id).sort((a, b) => b.watchedAt - a.watchedAt)[0];
    const i = last ? mains.findIndex((v) => v.id === last.videoID) : -1;
    return i < 0 ? (mains[0] ?? vids[0]) : last!.completed && i + 1 < mains.length ? mains[i + 1] : mains[i];
  };
  let nextUnwatched = pickNext();
  let season = nextUnwatched?.season ?? seasons[0] ?? 1;
  let more = false;
  let tab = isSeries && seasons.length ? 'episodes' : 'details';
  let info: { tagline: string; genres: string[]; cast: any[]; crew: any[]; trailers: any[]; similar: any[]; companies?: any[]; reviews?: any[] } | null = hit?.info ?? null;
  const save = () => { const v = { m, info }; detailMem.set(ck, v); if (detailMem.size > 40) detailMem.delete(detailMem.keys().next().value!); void idbSet('d5:' + ck, v); };
  const tabsList = (): [string, string][] => {
    const o: [string, string][] = [];
    if (isSeries && seasons.length) o.push(['episodes', t('episodes')]);
    o.push(['details', t('detailsTab')]);
    if (info?.trailers.length) o.push(['trailers', t('trailers')]);
    if (info?.similar.length) o.push(['similar', t('moreLikeThis')]);
    return o;
  };
  // TMDB details (cast, crew, trailers, similar), same fields the app shows
  const loadInfo = async (quiet = false) => {
    if (!TMDB_KEY) { info = { tagline: '', genres: [], cast: [], crew: [], trailers: [], similar: [] }; save(); if (!quiet) draw(); return; }
    const hdr = TMDB_KEY.startsWith('eyJ') ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined, key = TMDB_KEY.startsWith('eyJ') ? '' : '&api_key=' + TMDB_KEY;
    const g = (path: string, q = '') => getJSON(`https://api.themoviedb.org/3${path}?language=${lang()}${q}${key}`, 12 * 3600_000, hdr) as Promise<any>;
    try {
      const f: any = await getJSON(`https://api.themoviedb.org/3/find/${m.id.split(':')[0]}?external_source=imdb_id${key}`, 24 * 3600_000, hdr);
      const hit = isSeries ? f?.tv_results?.[0] : f?.movie_results?.[0]; const kind = isSeries ? 'tv' : 'movie';
      if (!hit) { info = { tagline: '', genres: [], cast: [], crew: [], trailers: [], similar: [] }; save(); if (!quiet) draw(); return; }
      const [d, rec] = await Promise.all([g(`/${kind}/${hit.id}`, `&append_to_response=credits,videos,reviews&include_video_language=${lang()},en,null`), g(`/${kind}/${hit.id}/recommendations`)]);
      const img = (x: string | null) => (x ? 'https://image.tmdb.org/t/p/w185' + x : '');
      const sim = await Promise.all(((rec?.results ?? []) as any[]).slice(0, 18).map(async (x) => { const e: any = await getJSON(`https://api.themoviedb.org/3/${kind}/${x.id}/external_ids?${key.slice(1)}`, 7 * 24 * 3600_000, hdr); return e?.imdb_id && x.poster_path ? { id: e.imdb_id, type: isSeries ? 'series' : 'movie', name: x.title ?? x.name, poster: 'https://image.tmdb.org/t/p/w342' + x.poster_path } : null; }));
      info = {
        tagline: d?.tagline ?? '', genres: (d?.genres ?? []).map((x: any) => x.name),
        cast: (d?.credits?.cast ?? []).slice(0, 24).map((c: any) => ({ id: c.id, name: c.name, role: c.character ?? '', photo: img(c.profile_path) })),
        crew: (d?.credits?.crew ?? []).filter((c: any) => ['Director', 'Writer', 'Screenplay', 'Creator'].includes(c.job)).slice(0, 8).map((c: any) => ({ id: c.id, name: c.name, role: c.job, photo: img(c.profile_path) })),
        trailers: (d?.videos?.results ?? []).filter((v: any) => v.site === 'YouTube' && v.key).sort((a: any, b: any) => +(a.type !== 'Trailer') - +(b.type !== 'Trailer')).slice(0, 10).map((v: any) => ({ key: v.key, name: v.name, official: !!v.official })),
        companies: companiesOf(d), reviews: reviewsOf(d),
        similar: (p.kid ? await kidFilter(sim.filter(Boolean) as any, p.kidMaxAge ?? 12) : sim.filter(Boolean)).filter((x: any) => !isHidden(hiddenIds(), x.id)),
      };
    } catch { info = { tagline: '', genres: [], cast: [], crew: [], trailers: [], similar: [] }; }
    if (!tabsList().some(([k]) => k === tab)) tab = tabsList()[0][0];
    save(); if (!quiet) draw();
  };
  // episode runtimes: TMDB season data when a key is set, else the show's typical runtime
  const eprt = new Map<string, number>(); const loadedSeasons = new Set<number>();
  const epStill = new Map<string, string>(), epOv = new Map<string, string>(); // TMDB season data: sharper stills + summaries Cinemeta lacks (Orbo Glass)
  const showRt = parseInt(m.runtime ?? '', 10) || 0;
  const loadRt = async (sn: number) => {
    if (!TMDB_KEY || !isSeries || loadedSeasons.has(sn)) return; loadedSeasons.add(sn);
    const hdr = TMDB_KEY.startsWith('eyJ') ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined, key = TMDB_KEY.startsWith('eyJ') ? '' : '&api_key=' + TMDB_KEY;
    const f: any = await getJSON(`https://api.themoviedb.org/3/find/${m.id.split(':')[0]}?external_source=imdb_id${key}`, 24 * 3600_000, hdr);
    const tid = f?.tv_results?.[0]?.id; if (!tid) return;
    const d: any = await getJSON(`https://api.themoviedb.org/3/tv/${tid}/season/${sn}?language=${lang()}${key}`, 24 * 3600_000, hdr);
    ((d?.episodes ?? []) as any[]).forEach((e) => { const k = `${sn}:${e.episode_number}`; if (e.runtime) eprt.set(k, e.runtime); if (e.still_path) epStill.set(k, 'https://image.tmdb.org/t/p/w780' + e.still_path); if (e.overview) epOv.set(k, e.overview); });
    if (eprt.size || epStill.size) draw();
  };

  const toggleEp = (v: string) => { recordWatch(m, v, !doneIds.has(v)); if (doneIds.has(v)) doneIds.delete(v); else doneIds.add(v); haptic(); draw(); };
    // long-press an episode: options sheet (mark watched / unwatched, see sources)
    const epMenu = (vid: string) => {
      const v = vids.find((x) => x.id === vid); if (!v) return;
      const done = doneIds.has(vid);
      const ic = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${d}</svg>`;
      const rows: [string, string, string][] = [['w', ic('<circle cx="12" cy="12" r="9.5"/><path d="M8 12.5l3 3 5-6"/>'), done ? tr('Bỏ đánh dấu đã xem', 'Mark as unwatched') : t('markWatched')], ['s', ic('<circle cx="12" cy="12" r="9.5"/><path d="M10 8.5l6 3.5-6 3.5z" fill="currentColor"/>'), tr('Xem nguồn phát', 'See sources')]];
      if ((p.history ?? []).some((h) => h.videoID === vid && !h.completed)) rows.push(['c', ic('<circle cx="12" cy="12" r="9.5"/><path d="M9 9l6 6M15 9l-6 6"/>'), tr('Xóa tiến độ xem', 'Remove watch progress')]);
      const sh = sheet(`<div class="cmhead"><h3>${esc(`S${v.season}E${v.episode}${v.title ? ' · ' + v.title : ''}`)}</h3><button class="cmx" aria-label="close"><svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round"><path d="M6 6l12 12M18 6L6 18"/></svg></button></div>${rows.map(([k, i, l]) => `<button class="item cmrow" data-a="${k}"><span class="cmic">${i}</span><span>${esc(l)}</span></button>`).join('')}`);
      sh.classList.add('cmscrim'); placeMenu(sh);
      sh.querySelector<HTMLElement>('.cmx')!.onclick = () => (sh as any).close();
      sh.querySelectorAll<HTMLElement>('[data-a]').forEach((b) => (b.onclick = () => { const k = b.dataset.a; (sh as any).close(); if (k === 'w') toggleEp(vid); else if (k === 'c') { clearProgress(vid); haptic(); draw(); } else void openStreams(m, vid, vid, true); }));
    };
    const openRate = (btn: HTMLElement) => {
      // small floating menu right at the Rate button (like the app's Menu): Not for me / I like this / Love this!
      document.querySelector('.ratepop')?.remove();
      const rc = btn.getBoundingClientRect();
      const pop = document.createElement('div'); pop.className = 'ratepop';
      pop.innerHTML = `<div class="rpscrim"></div><div class="rpmenu">${[[1, gIcon('down'), t('dislike')], [2, gIcon('up'), t('like')], [3, gIcon('heart'), t('love')]].map(([n, ic, l]) => `<button data-r="${n}"><span class="rpi">${ic}</span><span>${esc(String(l))}</span></button>`).join('')}</div>`;
      document.body.appendChild(pop);
      const menu = pop.querySelector('.rpmenu') as HTMLElement, mh = menu.offsetHeight, mw = menu.offsetWidth;
      const above = rc.top - mh - 8 >= 70;
      menu.style.left = `${Math.max(12, Math.min(innerWidth - mw - 12, rc.left))}px`;
      menu.style.top = `${above ? rc.top - mh - 8 : rc.bottom + 8}px`;
      menu.style.transformOrigin = above ? 'bottom left' : 'top left';
      const close = () => pop.remove();
      pop.querySelector('.rpscrim')!.addEventListener('click', close);
      pop.querySelectorAll<HTMLElement>('[data-r]').forEach((b) => (b.onclick = () => { close(); { const n = +b.dataset.r!, cur = p.ratings?.[m.id] ?? 0, v = cur === n ? 0 : n; rate(m, v); if (v > 0 && !isSeries) doneIds.add(m.id); haptic(); draw(); } }));
    };
  rtLookup = (vid) => { const pr = vid.split(':'); return pr.length >= 3 ? (eprt.get(`${+pr[pr.length - 2]}:${+pr[pr.length - 1]}`) ?? showRt) : (parseInt(m.runtime ?? '', 10) || 0); };
  const drawGlass = () => { glassDetail(el, {
    m, isSeries, vids, seasons, season, doneIds, next: nextUnwatched, info, more,
    rt: (v) => eprt.get(`${v.season}:${v.episode}`) ?? showRt,
    still: (v) => epStill.get(`${v.season}:${v.episode}`), overview: (v) => v.overview || epOv.get(`${v.season}:${v.episode}`),
    progress: (v) => { const hi = (p.history ?? []).find((h) => h.videoID === v.id); return hi && !hi.completed && hi.duration > 0 ? Math.min(1, hi.position / hi.duration) : 0; },
    onBack: () => { if (history.length > 1) history.back(); else location.hash = '#/home'; },
    onPlay: () => openStreams(m, isSeries ? nextUnwatched?.id ?? m.id : m.id, isSeries ? (nextUnwatched?.id ?? m.id) : m.id),
    onEp: (vid) => openStreams(m, vid, vid), onEpMenu: (vid) => epMenu(vid),
    onPlayMenu: (x, y) => {   // long-press / right-click on Play / Resume: remove the watch progress (not counted as watched)
      if (!(p.history ?? []).some((h) => h.imdb === m.id && !h.completed)) return;
      setMenuAt(x, y);
      const sh = sheet(`<button class="item cmrow" data-a="p"><span class="cmic"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9.5"/><path d="M9 9l6 6M15 9l-6 6"/></svg></span><span>${esc(tr('Xóa tiến độ xem', 'Remove watch progress'))}</span></button>`);
      sh.classList.add('cmscrim'); placeMenu(sh);
      sh.querySelector<HTMLElement>('[data-a]')!.onclick = () => { (sh as any).close(); clearProgressFor(m.id); haptic(); draw(); };
    },
    onSeason: (sn) => { season = sn; void loadRt(sn); draw(); }, onMore: () => { more = !more; draw(); },
    onList: () => { toggleList('watchlist', m as any); haptic(); draw(); }, onRate: (b) => openRate(b),
  }); if (DESKTOP) { const v = isSeries ? nextUnwatched?.id ?? m.id : m.id, b = document.createElement('button'); b.className = 'gplus gsrc'; b.title = t('streams'); b.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M9 7h11M9 12h11M9 17h11M4.500 7h.1M4.500 12h.1M4.500 17h.1"/></svg>'; b.onclick = () => openStreams(m, v, v, true); el.querySelector('.gbtns')?.appendChild(b); deskHooks.corner?.(el); if (!p.kid) deskHooks.decorate?.(el, v, (x) => openStreams(m, x, x, 'download')); } };
  const draw = () => {
    const r = p.ratings?.[m.id] ?? 0;
    if (isGlass()) { drawGlass(); void loadRt(season); return; }
    el.innerHTML = `<button class="back" id="bk">${I.back}</button>
      <div class="dhero" style="background-image:url(${esc(imgUrl(m.background || m.poster))})">${m.logo ? `<img class="logo${m.logoDark ? ' dark' : ''}" src="${esc(imgUrl(m.logo))}" alt="${esc(m.name)}">` : `<h1>${esc(m.name)}</h1>`}</div>
      <div class="dbody">
        <div class="chips">${[m.year ?? m.releaseInfo, m.runtime].filter(Boolean).map((x) => `<span>${esc(String(x))}</span>`).join('')}${m.imdbRating && pref('rate_imdb', true) ? `<span class="imdb"><b>IMDb</b>${esc(String(m.imdbRating))}</span>` : ''}</div>
        ${(info?.genres ?? m.genres ?? []).length ? `<div class="gen">${esc((info?.genres ?? m.genres ?? []).join(' · '))}</div>` : ''}
        <button class="cbtn white full" id="play">${I.play}${esc(t('play'))}${isSeries && nextUnwatched ? ` S${nextUnwatched.season}E${nextUnwatched.episode}` : ''}</button>
        ${m.description ? `<div class="desc ${more ? '' : 'clamp'}" id="desc">${esc(m.description)}</div>${(m.description.length > 150) ? `<button class="link" id="more" style="align-self:flex-start">${esc(more ? t('showLess') : t('showMore'))}</button>` : ''}` : ''}
        ${m.cast?.length ? `<div class="castline">${esc(t('cast'))}: ${esc(m.cast.slice(0, 6).join(', '))}</div>` : ''}
        <div class="vact">
          <button id="wl" class="${inList(p.watchlist, m.id) ? 'on' : ''}">${inList(p.watchlist, m.id) ? I.check : I.plus}<span>${esc(t('myList'))}</span></button>
          <button id="rate" class="${r === 3 ? 'love' : ''}">${r === 3 ? gIcon('heart') : r === 2 ? gIcon('up') : r === 1 ? gIcon('down') : gIcon('up')}<span>${esc(t('rate'))}</span></button>
          ${isSeries ? '' : `<button id="seen" class="${doneIds.has(m.id) ? 'on' : ''}">${I.eye}<span>${esc(t('markWatched'))}</span></button>`}
        </div>
        <div class="dtabs">${tabsList().map(([k, l]) => `<button class="${tab === k ? 'on' : ''}" data-tab="${k}">${esc(l)}<i></i></button>`).join('')}</div>
        ${tab === 'episodes' ? `<select class="seasel" id="seasel">${seasons.map((s) => `<option value="${s}" ${s === season ? 'selected' : ''}>${s === 0 ? esc(t('specials')) : esc(t('season')) + ' ' + s}</option>`).join('')}</select>
          <div class="eps">${vids.filter((v) => v.season === season).map((v) => { const rt = eprt.get(`${v.season}:${v.episode}`) ?? showRt; const hi = (p.history ?? []).find((h) => h.videoID === v.id); const pr = hi && !hi.completed && hi.duration > 0 ? Math.min(1, hi.position / hi.duration) : 0; return `<div class="ep ${doneIds.has(v.id) ? 'done' : ''}" data-v="${esc(v.id)}" role="button"><div class="epr"><div class="thw">${v.thumbnail ? `<img loading="lazy" src="${esc(imgUrl(v.thumbnail))}" alt="">` : '<div class="th"></div>'}<i class="eplay">${I.play}</i>${pr > 0.01 ? `<div class="epbar"><i style="width:${pr * 100}%"></i></div>` : ''}<button class="ck ${doneIds.has(v.id) ? 'on' : ''}" data-w="${esc(v.id)}">${I.check}</button></div><span><b>${v.episode}. ${esc(v.title ?? '')}</b>${rt ? `<em class="rt">${rt} ${esc(t('min'))}</em>` : ''}</span></div>${v.overview ? `<small>${esc(v.overview)}</small>` : ''}</div>`; }).join('')}</div>` : ''}
        ${tab === 'details' ? `<div class="dtl">${info?.tagline ? `<p class="tag">${esc(info.tagline)}</p>` : ''}${info?.cast?.length ? `<h4>${esc(t('castTitle'))}</h4><div class="people">${info.cast.map((c: any) => `<div><span class="ph">${c.photo ? `<img loading="lazy" src="${esc(c.photo)}" alt="">` : ''}</span><b>${esc(c.name)}</b><small>${esc(c.role)}</small></div>`).join('')}</div>` : ''}${info?.crew?.length ? `<h4>${esc(t('crew'))}</h4><div class="people">${info.crew.map((c: any) => `<div><span class="ph">${c.photo ? `<img loading="lazy" src="${esc(c.photo)}" alt="">` : ''}</span><b>${esc(c.name)}</b><small>${esc(c.role)}</small></div>`).join('')}</div>` : ''}${!info ? '<div class="spin"></div>' : ''}</div>` : ''}
        ${tab === 'trailers' ? `<div class="trl">${(info?.trailers ?? []).map((x: any) => `<a href="https://www.youtube.com/watch?v=${esc(x.key)}" target="_blank" rel="noopener"><span class="tth"><img loading="lazy" src="https://img.youtube.com/vi/${esc(x.key)}/hqdefault.jpg" alt=""><i>${I.play}</i></span><b>${esc(x.name)}</b></a>`).join('')}</div>` : ''}
        ${tab === 'similar' ? `<div class="grid sim">${(info?.similar ?? []).map((x: any) => posterCard(x)).join('')}</div>` : ''}
        <div style="height:30px"></div>
      </div>`;
    $('#bk', el)!.onclick = () => (history.length > 1 ? history.back() : (location.hash = '#/home'));
    $('#wl', el)!.onclick = () => { toggleList('watchlist', m as any); haptic(); draw(); };
    const setRate = (n: number) => () => { const v = r === n ? 0 : n; rate(m, v); if (v > 0 && !isSeries) doneIds.add(m.id); haptic(); draw(); };
    $('#rate', el)!.onclick = (ev) => openRate(ev.currentTarget as HTMLElement);
    const seen = $('#seen', el); if (seen) seen.onclick = () => { recordWatch(m, m.id, !doneIds.has(m.id)); if (doneIds.has(m.id)) doneIds.delete(m.id); else doneIds.add(m.id); draw(); };
    const mo = $('#more', el); if (mo) mo.onclick = () => { more = !more; draw(); };
    $('#play', el)!.onclick = () => openStreams(m, isSeries ? nextUnwatched?.id ?? m.id : m.id, isSeries ? (nextUnwatched?.id ?? m.id) : m.id);
    el.querySelectorAll<HTMLElement>('[data-tab]').forEach((b) => (b.onclick = () => { tab = b.dataset.tab!; draw(); }));
    const ss = $('#seasel', el) as HTMLSelectElement | null; if (ss) ss.onchange = () => { season = +ss.value; draw(); };
    el.querySelectorAll<HTMLElement>('[data-v]').forEach((b) => (b.onclick = (e) => { if ((e.target as HTMLElement).closest('[data-w]')) return; openStreams(m, b.dataset.v!, b.dataset.v!); }));
    void loadRt(season);
    el.querySelectorAll<HTMLElement>('[data-w]').forEach((b) => (b.onclick = () => toggleEp(b.dataset.w!)));
    el.querySelectorAll<HTMLElement>('.ep[data-v]').forEach((row) => {
      let tm: number | undefined, fired = false;
      row.addEventListener('touchstart', () => { fired = false; tm = window.setTimeout(() => { fired = true; haptic(); epMenu(row.dataset.v!); }, 500); }, { passive: true });
      ['touchend', 'touchmove', 'touchcancel'].forEach((ev) => row.addEventListener(ev, () => clearTimeout(tm), { passive: true }));
      row.addEventListener('click', (e) => { if (fired) { e.stopImmediatePropagation(); e.preventDefault(); fired = false; } }, true);
      row.addEventListener('contextmenu', (e) => { e.preventDefault(); epMenu(row.dataset.v!); });
    });
  };
  // the external-player prompt (extresume.ts) changed the history: refresh progress bars, the Play label and the next episode in place
  const onHist = () => {
    if (!el.isConnected) { window.removeEventListener('orbo-hist', onHist); return; }
    doneIds.clear(); for (const h of p.history ?? []) if (h.completed) doneIds.add(h.videoID);
    nextUnwatched = pickNext();
    draw();
  };
  window.addEventListener('orbo-hist', onHist);
  draw();
  if (!hit) { save(); void loadInfo(); return; }
  // cached: refresh meta + info for next time without redrawing what is on screen (no jump)
  void (async () => {
    const fm = await A.meta(state.addons, type, id);
    await loadInfo(!!hit.info?.reviews); // fresh TMDB info into the cache; redraw only if the cache had none yet
    if (fm) { const v = { m: await withLogo(fm), info }; detailMem.set(ck, v); void idbSet('d5:' + ck, v); } // fresh meta for next open
  })();
}

/** Saves the subtitle under its original name (browser download), so it can be picked from Files inside the player. */
async function downloadSub(sub: A.Sub): Promise<void> {
  try {
    const r = await fetch(sub.url); if (!r.ok) return;
    const blob = await r.blob();
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = sub.name || A.fileOf(sub.url);
    document.body.appendChild(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 10000);
  } catch { /* host without CORS: skip, VLC still gets the link */ }
}

function playerURL(kind: string, u: string, sub?: string, start = 0): string {
  const e = encodeURIComponent(u);
  switch (kind) {
    case 'vlc': return `vlc-x-callback://x-callback-url/stream?url=${e}${sub ? '&sub=' + encodeURIComponent(sub) : ''}`;
    case 'infuse': return `infuse://x-callback-url/play?url=${e}${start > 0 ? '&position=' + Math.round(start) : ''}`;   // documented by Firecore: `position` = start/resume point in seconds
    case 'intent': return u.replace(/^(https?):\/\//i, (_m, sc) => `intent://`) + `#Intent;scheme=${/^https/i.test(u) ? 'https' : 'http'};action=android.intent.action.VIEW;type=video/*;end`;
    case 'outplayer': return start > 0 ? `outplayer://x-callback-url/play?url=${e}&position=${Math.round(start)}` : `outplayer://${u}`;   // Outplayer 2024.9+: x-callback-url play accepts `position` (unit assumed seconds like Infuse; not confirmed in docs)
    default: return u;
  }
}

let rtLookup: (vid: string) => number = () => 0;   // minutes for a video id of the detail page that is open (TMDB episode runtime, else the show's)
async function openStreams(m: A.Meta, videoID: string, streamID: string, manual: boolean | 'download' = false) {
  if (DESKTOP && !manual && deskHooks.saved?.(m, videoID)) return;
  if (DESKTOP) { const p = await playerTools(), h = (state.current?.history ?? []).find((x) => x.videoID === videoID), pf = (state.current?.stream ?? {}) as Record<string, any>, own = getPlayer() === 'orbo', scope = pf.scope ?? 'all';
    const u = !manual && pf.reuseLast && own ? p.lastLink(videoID) : undefined; if (u) { void playHere({ meta: m, vid: videoID, url: u, start: h && h.duration > 0 && h.position / h.duration < 0.95 ? h.position : 0, streams: [], stream: null, fallback: true }); return; }
    if (!manual && (pf.mode ?? 'highest') !== 'manual' && (scope === 'all' || (scope === 'series') === (m.type === 'series'))) autoPick = true; }
  const s = sheet(`<h3>${esc(t('streams'))}</h3><div class="spin"></div>`);
  const auto = DESKTOP && autoPick; autoPick = false; const desk = DESKTOP ? await playerTools() : null;
  if (auto) s.querySelector('h3')!.textContent = tr('Đang tìm nguồn…', 'Finding a source…');
  const list = desk ? await desk.collect(m, streamID, auto ? state.current?.stream?.timeout ?? 3 : 25) : await A.streams(state.addons, m.type, streamID, parseInt(/(19|20)\d{2}/.exec(m.year ?? m.releaseInfo ?? '')?.[0] ?? '') || null, m.name);
  // temporary: no subtitle download / auto-pick on play (Cane is testing plain playback in the external players)
  const hideSubs = pref('hideSubStreams', true);
  const onlyDebrid = state.current?.stream?.onlyDebrid === true;   // profile toggle "Only debrid links" (default off)
  const imdb = m.id.split(':')[0];
  const picks = () => (state.current?.seriesPicks ?? {}) as Record<string, A.SeriesPick>;
  if (desk && !s.isConnected) return;   // closed while searching
  const playable = desk ? desk.order(list.filter((x) => x.playable || !hideSubs), undefined, desk.seriesPick(m)) : A.pickFirst(list.filter((x) => (x.playable || (!hideSubs && !!x.url && /^https?:/i.test(x.url) && !x.infoHash)) && (!onlyDebrid || A.isDebrid(x))).sort((a, b) => A.streamScore(b) - A.streamScore(a)),
    m.type === 'series' ? picks()[imdb] : null);
  const save = DESKTOP && manual === 'download' ? (st: A.Stream) => { (s as any).close(); deskHooks.download?.(m, videoID, st); } : null;
  if (save && playable.filter((x) => x.playable).length === 1) { save(playable.find((x) => x.playable)!); return; }
  const launch = (st: A.Stream, sub?: string) => {
    // resume point of an unfinished title, sent to players that accept it (Infuse)
    const hh = (state.current?.history ?? []).find((x) => x.videoID === videoID);
    const startSecs = hh && !hh.completed && hh.position > 30 && hh.duration > 0 && hh.position / hh.duration < 0.95 ? hh.position : 0;
    recordWatch(m, videoID, false);
    // remember the source for this series (same JSON as the apps; 100 series kept)
    if (m.type === 'series' && /^tt\d+$/.test(imdb)) edit((p) => {
      const all = { ...((p.seriesPicks ?? {}) as Record<string, A.SeriesPick>) };
      all[imdb] = A.makePick(st, all[imdb]);
      const keys = Object.keys(all);
      if (keys.length > 100) delete all[keys.reduce((a, b) => (all[a].at <= all[b].at ? a : b))];
      p.seriesPicks = all;
    });
    if (getPlayer() !== 'browser') { const rtm = rtLookup(videoID); rememberExternal(m, videoID, rtm > 0 ? rtm * 60 : runtimeSecs(m.runtime, m.type === 'series')); }
    if (DESKTOP && getPlayer() !== 'browser') { (s as any).close(); void playIn(getPlayer(), st.url!, sub, startSecs, m.name); return; }
    const url = playerURL(getPlayer(), st.url!, sub, startSecs);
    if (getPlayer() === 'browser') window.open(url, '_blank', 'noopener'); else location.href = url;
  };
  /** VLC only: the player cannot be given a subtitle after the fact, so the user picks ONE here and it travels in the play link. */
  const pickSub = async (st: A.Stream) => {
    const sheetEl = s.querySelector('.sheet') as HTMLElement;
    sheetEl.innerHTML = `<h3>${esc(tr('Chọn phụ đề', 'Choose subtitles'))}</h3><div class="spin"></div>`;
    type Opt = { label: string; sub: string; url: string; name: string };
    const loose = A.looseSubs(list, st);
    const prepare = async (o: Opt) => {
      sheetEl.innerHTML = `<h3>${esc(tr('Đang chuẩn bị sub…', 'Preparing subtitle…'))}</h3><div class="spin"></div>`;
      let link = DESKTOP ? await fetchSub(o.url, o.name, getPlayer() !== 'vlc') : '';
      if (!DESKTOP) try { const r = await fetch('/s', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ u: o.url, name: o.name, raw: getPlayer() !== 'vlc' }) }); if (r.ok) link = (await r.json()).url; } catch { /* fall through */ }
      if (!link) { toast(tr('Không tải được sub, phát không kèm sub', 'Could not fetch the subtitle, playing without it')); launch(st); return; }
      if (DESKTOP || getPlayer() === 'vlc') { launch(st, link); return; }
      // Outplayer / Infuse cannot take a subtitle link: hand the (cleaned) file to iOS first, then open the player right away
      const base = (A.fileNameOf(st) || o.label || 'subtitle').replace(/\.[a-z0-9]{2,4}$/i, '').replace(/[\\/:*?"<>|\u0000-\u001f]/g, '').replace(/\s+/g, ' ').trim().slice(0, 120) || 'subtitle';
      const ext = (link.match(/\.(srt|vtt|ass|ssa|sub)$/i)?.[1] ?? 'srt').toLowerCase();
      const fname = `${base}.${ext}`;
      try {
        const blob = await (await fetch(link)).blob();
        const file = new File([blob], fname, { type: ext === 'vtt' ? 'text/vtt' : 'application/x-subrip' });
        let done = false;
        if ((navigator as any).canShare?.({ files: [file] })) {
          try { await navigator.share({ files: [file], title: fname }); done = true; } catch (e: any) { if (e?.name === 'AbortError') done = true; }
        }
        if (!done) {
          const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = fname; document.body.appendChild(a); a.click(); a.remove();
          toast(tr('Đã tải sub: ', 'Subtitle saved: ') + fname);
          await new Promise((r) => setTimeout(r, 1200));
          setTimeout(() => URL.revokeObjectURL(a.href), 10000);
        }
      } catch { toast(tr('Không lưu được sub, mở phim không kèm sub', 'Could not save the subtitle, opening without it')); }
      launch(st);
    };
    if (localStorage.getItem('orbo.askSub') === '0') {
      if ((DESKTOP || getPlayer() === 'vlc') && loose.length && (loose.length === 1 || (loose[0].match ?? 0) > 0)) void prepare({ label: '', sub: '', url: loose[0].url, name: 'sub_1' });
      else launch(st);
      return;
    }
    const prio = subPrio();
    const onlyPref = state.current?.onlyPreferredSubs === true;
    const addons = await A.subtitles(state.addons, m.type, streamID, { filename: A.fileNameOf(st), videoSize: st.videoSize ? String(st.videoSize) : '', videoHash: st.videoHash ?? '' }).catch(() => [] as A.Sub[]);
    const isDual = (x: A.Sub) => /dual/i.test(x.addon);
    // iOS rule: when the addon already lists named loose subs, its id-only copies (release name as "language") are dropped
    const pool = loose.length ? addons.filter((x) => !(x.addon === st.addon && A.isUnknownLang(x.lang))) : addons;
    const langName = (l: string) => LANGS.find((y) => A.subMatches(l, y.code))?.name ?? l;
    const codeOf = (x: A.Sub) => prio.find((c) => A.subMatches(x.lang, c)) ?? LANGS.find((l) => A.subMatches(x.lang, l.code))?.code ?? '';
    type Group = { title: string; items: Opt[] };
    const groups: Group[] = [{ title: tr('Sub rời', 'Loose subtitles'), items: loose.map((x, i) => ({ label: x.name || A.fileOf(x.url), sub: x.addon, url: x.url, name: `sub_${i + 1}` })) }];
    const byCode = new Map<string, Group>();
    const grp = (code: string) => { let g = byCode.get(code); if (!g) { g = { title: code ? langName(code) : tr('Khác', 'Other'), items: [] }; byCode.set(code, g); } return g; };
    prio.forEach((c) => grp(c));
    // dual-subtitle addons first inside their language, then the rest of that language
    [...pool.filter(isDual), ...pool.filter((x) => !isDual(x))].forEach((x, n) => {
      let code = A.isUnknownLang(x.lang) && !isDual(x) ? '' : codeOf(x);
      if (onlyPref && prio.length && !prio.includes(code)) { if (isDual(x) && prio.length) code = prio[0]; else return; }
      const g = grp(code);
      if (g.items.length >= 14) return;
      g.items.push(isDual(x)
        ? { label: x.addon, sub: langName(x.lang), url: x.url, name: `dual_${g.items.length + 1}` }
        : { label: code ? x.addon : (x.lang.length > 28 ? x.lang.slice(0, 28) + '…' : x.lang), sub: code ? langName(x.lang) : x.addon, url: x.url, name: `${(code || 'sub').toUpperCase()}_${n + 1}` });
    });
    groups.push(...byCode.values());
    const shown = groups.filter((g) => g.items.length);
    const opts: Opt[] = shown.flatMap((g) => g.items);
    if (!opts.length) { launch(st); return; }
    let k = 0;
    sheetEl.innerHTML = `<h3>${esc(tr('Chọn phụ đề', 'Choose subtitles'))}</h3><div class="pickl"><button class="item" data-o="-1"><span>${esc(tr('Không thêm sub', 'No extra subtitle'))}</span></button>${shown.map((g) => `<button class="item gh" data-gh><span>${esc(g.title)} (${g.items.length})</span><span class="v gch">›</span></button><div class="gl" hidden>${g.items.map((o) => `<button class="item" data-o="${k++}"><span>${esc(o.label)}<small>${esc(o.sub)}</small></span></button>`).join('')}</div>`).join('')}</div>`;
    sheetEl.querySelectorAll<HTMLElement>('[data-gh]').forEach((h) => (h.onclick = () => { const l = h.nextElementSibling as HTMLElement; l.hidden = !l.hidden; h.classList.toggle('open', !l.hidden); }));
    sheetEl.querySelectorAll<HTMLElement>('[data-o]').forEach((b) => (b.onclick = async () => {
      const o = opts[+b.dataset.o!];
      if (!o) { launch(st); return; }
      await prepare(o);
    }));
  };
  /** Desktop's own player finds subtitles, saves the place and remembers the source itself. */
  const here = (st: A.Stream) => { const h = (state.current?.history ?? []).find((x) => x.videoID === videoID); (s as any).close(); void playHere({ meta: m, vid: videoID, url: st.url!, start: h && h.duration > 0 && h.position / h.duration < 0.95 ? h.position : 0, streams: playable.filter((x) => x.playable), stream: st, fallback: state.current?.stream?.fallback !== false }); };
  const choose = async (st: A.Stream) => { if (save) { save(st); return; } if (DESKTOP && getPlayer() === 'orbo') { here(st); return; }
    if (desk?.isPlaceholder(st.url ?? '')) { const u = await desk.resolve(st.url!, streamID); if (!u) { toast(tr('Nguồn này chưa sẵn sàng, chọn nguồn khác', 'This source is not ready, pick another')); return; } st = { ...st, url: u }; }
    if (['vlc', 'outplayer', 'infuse', 'mpv', 'iina', 'potplayer'].includes(getPlayer())) void pickSub(st); else launch(st); };
  const draw = () => {
    const sheetEl = s.querySelector('.sheet') as HTMLElement;
    sheetEl.innerHTML = `<h3>${esc(t('streams'))}</h3>
      ${playable.length ? playable.map((x, i) => `<div class="st"><button data-i="${i}" style="text-align:left"><span class="tr"><b>${esc(x.name)}</b><span class="q">${esc(A.qualityLabel(x))}</span></span><small>${esc(x.detail)}</small><small style="color:var(--light)">${esc(x.addon)}</small></button></div>`).join('') : `<div class="empty">${esc(list.length ? t('noPlayable') : noSource())}</div>`}`;
    sheetEl.querySelectorAll<HTMLElement>('[data-i]').forEach((b) => (b.onclick = () => choose(playable[+b.dataset.i!])));
    // long-press (or right-click) a stream copies its link
    sheetEl.querySelectorAll<HTMLElement>('[data-i]').forEach((b) => {
      const copy = async () => { const u = playable[+b.dataset.i!].url!; try { await navigator.clipboard.writeText(u); toast(t('copied')); haptic(); } catch { prompt('URL', u); } };
      let tm: number | undefined, fired = false;
      b.addEventListener('touchstart', () => { fired = false; tm = window.setTimeout(() => { fired = true; void copy(); }, 550); }, { passive: true });
      ['touchend', 'touchmove', 'touchcancel'].forEach((ev) => b.addEventListener(ev, () => clearTimeout(tm), { passive: true }));
      b.addEventListener('click', (e) => { if (fired) { e.stopImmediatePropagation(); e.preventDefault(); fired = false; } }, true);
      b.addEventListener('contextmenu', (e) => { e.preventDefault(); void copy(); });
    });
  };
  draw();
  if (auto && playable[0]?.url) void choose(playable[0]);
}
let autoPick = false;

/** Where the long-press / right-click happened: context menus open right there (like a native context menu), not centred on the screen. */
let menuAt: { x: number; y: number } | null = null;
export function setMenuAt(x: number, y: number) { menuAt = { x, y }; }
function placeMenu(s: HTMLElement) {
  const at = menuAt; menuAt = null; if (!at) return;
  s.classList.add('cmpop');
  const sh = s.querySelector<HTMLElement>('.sheet'); if (!sh) return;
  const w = sh.offsetWidth, h = sh.offsetHeight, pad = 10;
  const left = Math.min(Math.max(pad, at.x), innerWidth - w - pad);
  const top = at.y + h + pad > innerHeight ? Math.max(pad, at.y - h) : at.y;
  sh.style.left = left + 'px'; sh.style.top = top + 'px';
}

/** Long-press (touch) or right-click on a poster: add/remove from list, mark watched, hide - same three actions as the iOS app. */
export function posterMenu(card: HTMLElement, refresh: () => void) {
  const m = { id: card.dataset.id!, type: card.dataset.type!, name: card.dataset.name ?? '', poster: card.dataset.poster || undefined };
  const inL = inList(state.current?.watchlist, m.id), watched = isWatched(m.id);
  const ic = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${d}</svg>`;
  const rows: [string, string, string, string][] = [
    ['list', inL ? ic('<circle cx="12" cy="12" r="9.5"/><path d="M8 12h8"/>') : ic('<circle cx="12" cy="12" r="9.5"/><path d="M8 12h8M12 8v8"/>'), inL ? t('removeFromList') : t('addToList'), ''],
    ...(!watched ? [['seen', ic('<circle cx="12" cy="12" r="9.5"/><path d="M8 12.5l3 3 5-6"/>'), t('markWatched'), ''] as [string, string, string, string]] : []),
    ['hide', ic('<path d="M3 12s3.6-6.5 9-6.5S21 12 21 12s-3.6 6.5-9 6.5S3 12 3 12zM4 4l16 16"/>'), t('hideTitle'), 'danger'],
  ];
  const s = sheet(`${rows.map(([k, i, l, c]) => `<button class="item cmrow ${c}" data-a="${k}"><span class="cmic">${i}</span><span>${esc(l)}</span></button>`).join('')}`);
  s.classList.add('cmscrim'); placeMenu(s);
  s.querySelectorAll<HTMLElement>('[data-a]').forEach((b) => (b.onclick = () => {
    const a = b.dataset.a;
    if (a === 'list') toggleList('watchlist', m as any); else if (a === 'seen') recordWatch(m as any, m.id, true); else hideTitle(m);
    (s as any).close(); haptic(); if (a === 'hide') { void clearRowCache().then(refresh); }
  }));
}

/** Continue-watching options (the "…" button and long-press share it): Details, My List, Mark as watched, Rate (3 choices), Remove from row. */
export function contMenu(cw: HTMLElement, refresh: () => void) {
  const a = cw.matches?.('.card-p[data-id]') ? cw : cw.querySelector<HTMLElement>('.card-p[data-id]'); if (!a) return;
  const m = { id: a.dataset.id!, type: a.dataset.type!, name: a.dataset.name ?? '', poster: a.dataset.poster || undefined };
  const h = (state.current?.history ?? []).find((x) => x.imdb === m.id && !x.completed);
  const se = h && h.videoID.includes(':') ? h.videoID.split(':').slice(1) : [];
  const ic = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${d}</svg>`;
  const inL = inList(state.current?.watchlist, m.id);
  const main: [string, string, string][] = [
    ['d', ic('<circle cx="12" cy="12" r="9.5"/><path d="M12 11v6M12 7.6v.2"/>'), t('details')],
    ['l', ic(inL ? '<circle cx="12" cy="12" r="9.5"/><path d="M8 12h8"/>' : '<circle cx="12" cy="12" r="9.5"/><path d="M8 12h8M12 8v8"/>'), inL ? t('removeFromList') : t('addToList')],
    ['w', ic('<circle cx="12" cy="12" r="9.5"/><path d="M8 12.5l3 3 5-6"/>'), t('markWatched')],
    ['r', I.star, t('rate')],
    ...(h ? [['p', ic('<path d="M3.500 12a8.500 8.500 0 1 0 2.500-6M3.500 4v4.500H8"/>'), tr('Xóa tiến độ xem', 'Remove watch progress')] as [string, string, string]] : []),
    ['x', ic('<circle cx="12" cy="12" r="9.5"/><path d="M9 9l6 6M15 9l-6 6"/>'), t('removeRow')],
    ['h', ic('<path d="M3 12s3.6-6.5 9-6.5S21 12 21 12s-3.6 6.5-9 6.5S3 12 3 12zM4 4l16 16"/>'), t('hideTitle')],
  ];
  const rates: [string, string, string][] = [['1', gIcon('down'), t('dislike')], ['2', gIcon('up'), t('like')], ['3', gIcon('heart'), t('love')]];
  const body = (rows: [string, string, string][]) => rows.map(([k, i, l]) => `<button class="item cmrow${k === 'h' ? ' danger' : ''}" data-a="${k}"><span class="cmic">${i}</span><span>${esc(l)}</span></button>`).join('');
  const s = sheet(`<div id="cmb">${body(main)}</div>`);
  s.classList.add('cmscrim');
  if (isGlass()) placeMenu(s); // Orbo Glass: a frosted pop-up at the ⋯ button / finger, not a bottom sheet
  const wire = () => s.querySelectorAll<HTMLElement>('[data-a]').forEach((b) => (b.onclick = () => {
    const k = b.dataset.a!;
    if (k === 'r') { s.querySelector('#cmb')!.innerHTML = body(rates); wire(); return; }
    (s as any).close(); haptic();
    if (k === 'd') location.hash = `#/title/${m.type}/${encodeURIComponent(m.id)}`;
    else if (k === 'l') { toggleList('watchlist', m as any); refresh(); }
    else if (k === 'w') { recordWatch(m as any, h?.videoID ?? m.id, true); edit((p) => { for (const x of p.history ?? []) if (x.imdb === m.id) x.completed = true; }); refresh(); }
    else if (k === 'h') { hideTitle(m as any); refresh(); }
    else if (k === 'p') { clearProgressFor(m.id); refresh(); }
    else if (k === 'x') { edit((p) => { for (const x of p.history ?? []) if (x.imdb === m.id) x.completed = true; }); refresh(); }
    else { rate(m as any, Number(k)); refresh(); }
  }));
  wire();
}

/** Tap a catalog row's title on Home: the whole catalog as a poster grid (more pages load while scrolling). */
export async function catalogView(el: HTMLElement, params: string[]) {
  const p = state.current!, key = decodeURIComponent(params[0] ?? '');
  const x = catalogRows().find((r) => r.key === key);
  if (!x) { location.hash = '#/home'; return; }
  const { a, c } = x, hid = hiddenIds();
  el.innerHTML = `<div class="page catpage"><div class="seeallbar"><button class="back2" id="cb" aria-label="back">${I.back}</button><h1 class="rowtitle catt">${esc(catTitle(a, c))}</h1></div><div class="grid sgrid" id="cg"></div><div class="spin" id="cs"></div></div>`;
  $('#cb', el)!.onclick = () => { if (history.length > 1) history.back(); else location.hash = '#/home'; };
  const grid = $('#cg', el)!, spin = $('#cs', el)!;
  const seen = new Set<string>(); let skip = 0, done = false, busy = false, pages = 0;
  const more = async () => {
    if (done || busy || !el.isConnected) return; busy = true;
    try {
      let l = await A.catalog(a, c, { skip });
      if (p.kid) l = await kidFilter(l, p.kidMaxAge ?? 12);
      const raw = l.length; l = l.filter((m) => !hid.has(m.id) && !seen.has(m.id));
      if (!a.base.startsWith(CINESENSE)) l = await filterReleased(l);
      l.forEach((m) => seen.add(m.id));
      grid.insertAdjacentHTML('beforeend', l.map((m) => posterCard(m)).join(''));
      skip += raw; pages++;
      if (!raw || !l.length && pages > 1 || pages >= 12) done = true;
    } catch { done = true; }
    busy = false;
    if (done) spin.remove();
  };
  await more();
  const io = new IntersectionObserver((en) => { if (en[0].isIntersecting) void more().then(() => { if (!done && spin.getBoundingClientRect().top < innerHeight + 400) void more(); }); }, { rootMargin: '600px' });
  io.observe(spin);
  if (!grid.children.length) { spin.remove(); grid.insertAdjacentHTML('afterend', `<div class="empty">${esc(t('empty'))}</div>`); }
}
