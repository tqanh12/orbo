import * as sb from './supabase';
import { esc, $, getJSON, cached } from './util';
import { t } from './i18n';
import { CINEMETA, TMDB_KEY, GOOGLE_WEB_CLIENT_ID, CINESENSE, DESKTOP } from './config';
import { avatarUrl, askPin, confirmBox, sheet, sw, isAdmin, ADMIN_AVATAR } from './ui';
import { state, createProfile, select, MAX_PROFILES, edit, changeLanguage, deleteProfile } from './store';
import { warmHome, warmProfile } from './views';
import { tone } from './logo';
import { LANGS, deviceLang, setLang, lang } from './i18n';
const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);

interface Art { bg: string; poster?: string; logo?: string; logos?: string[]; name: string; textless?: boolean; kind?: string; year?: string; ids?: string[] }
let artCache: Art[] | null = null;
/** Key art for the login / profile screens from Cinemeta's public top list (one request, cached for the session). */
/** Key art set, stored for 12 h (instant on later visits; refreshed in the background when older). */
export async function keyArt(): Promise<Art[]> {
  if (artCache) return artCache;
  artCache = await cached('art:v4:' + lang().slice(0, 2), 12 * 3600_000, buildArt);
  return artCache ?? [];
}
/** Fetch the first pictures and logos ahead of time (during the intro) so the next screen shows them at once. */
export async function preloadArt() {
  const arts = await keyArt();
  const portrait = innerWidth < innerHeight;
  arts.slice(0, 4).forEach((a) => { [portrait && a.textless && a.poster ? a.poster : sharp(a.bg), a.logo].forEach((u) => { if (u) new Image().src = u; }); });
}
/** Backdrop at a size that stays sharp on this screen: w1280 is upscaled (and blurry) on a PC / retina window, so use TMDB's original there. */
function sharp(u: string): string {
  return innerWidth * (devicePixelRatio || 1) > 1100 ? u.replace('/t/p/w1280/', '/t/p/original/') : u;
}
function tmdbAuth() {
  const bearer = TMDB_KEY.startsWith('eyJ');
  return { key: bearer ? '' : 'api_key=' + TMDB_KEY, hdr: bearer ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined };
}
/** One slide's art: images + the IMDb id in a single TMDB request (titles hidden on a profile are left out of the picker, APP_SPEC 6.6). */
async function artFor(kind: string, id: number, name?: string, date?: string, lng?: string): Promise<Art | null> {
  const L = lng ?? lang().slice(0, 2); const { key, hdr } = tmdbAuth();
  const det: any = await getJSON(`https://api.themoviedb.org/3/${kind}/${id}?append_to_response=images,external_ids&include_image_language=${L},en,null&${key}`, 12 * 3600_000, hdr);
  const im: any = det?.images;
  const ids = [`tmdb:${id}`, `tmdb:${kind}:${id}`, det?.imdb_id ?? det?.external_ids?.imdb_id].filter(Boolean) as string[];
  const best = (l: any[] | undefined, nullLang: boolean) => (l ?? []).filter((i) => (nullLang ? !i.iso_639_1 : i.iso_639_1 === 'en')).sort((p, q) => Number((q.width ?? 0) >= 1920) - Number((p.width ?? 0) >= 1920) || (q.vote_average ?? 0) - (p.vote_average ?? 0))[0];
  // logo: profile language (2-letter code) first, then en, then none (app: Tmdb logos); no logo at all -> the title as bold text
  // like the app (iOS PR 313): try the profile language, then English, then no language, then any other; the first that LOADS is used, text only when none does
  const logoList = (l: any[] | undefined): string[] => { const rank = (i: any) => (i.iso_639_1 === L ? 0 : i.iso_639_1 === 'en' ? 1 : !i.iso_639_1 ? 2 : 3); return [...(l ?? [])].sort((p, q) => rank(p) - rank(q) || (q.vote_average ?? 0) - (p.vote_average ?? 0)).map((i) => 'https://image.tmdb.org/t/p/w500' + i.file_path).slice(0, 6); };
  const bestLogo = (l: any[] | undefined) => logoList(l)[0];
  const poster = best(im?.posters, true), back = best(im?.backdrops, true) ?? (im?.backdrops ?? [])[0], logo = bestLogo(im?.logos);
  if (!poster && !back) return null;
  return { bg: 'https://image.tmdb.org/t/p/w1280' + (back ?? poster).file_path, poster: poster ? 'https://image.tmdb.org/t/p/w780' + poster.file_path : undefined, logo, logos: logoList(im?.logos), name: name ?? det?.title ?? det?.name ?? '', ids, textless: !!poster, kind: kind === 'tv' ? 'series' : 'movie', year: String(date ?? det?.release_date ?? det?.first_air_date ?? '').slice(0, 4) };
}
async function buildArt(): Promise<Art[]> {
  // like the app: trending titles with TEXTLESS art (portrait poster on phones, backdrop on wide screens) + the title logo; never horror (genre 27, Cane 18/12)
  if (TMDB_KEY) {
    try {
      const { key, hdr } = tmdbAuth();
      const tr: any = await getJSON(`https://api.themoviedb.org/3/trending/all/day?${key}`, 6 * 3600_000, hdr);
      const items = ((tr?.results ?? []) as any[]).filter((x) => (x.media_type === 'movie' || x.media_type === 'tv') && !(x.genre_ids ?? []).includes(27)).slice(0, 10);
      const arts = (await Promise.all(items.map((x) => artFor(x.media_type, x.id, x.title ?? x.name, x.release_date ?? x.first_air_date)))).filter((a): a is Art => !!a);
      if (arts.length) return arts;
    } catch { /* fall back to Cinemeta */ }
  }
  const [mv, sr]: any[] = await Promise.all([getJSON(`${CINEMETA}/catalog/movie/top.json`, 6 * 3600_000), getJSON(`${CINEMETA}/catalog/series/top.json`, 6 * 3600_000)]);
  const pick = (d: any) => ((d?.metas ?? []) as any[]).filter((m) => m.background && m.logo).slice(0, 8);
  return [...pick(mv), ...pick(sr)].map((m) => ({ bg: m.background, poster: m.poster, logo: m.logo, name: m.name, ids: [m.id], kind: m.type, year: String(m.year ?? m.releaseInfo ?? '').slice(0, 4) }));
}
/**
 * Per-profile key art (APP_SPEC 3.6, Cane 18/12): titles the profile watched lately / saved in My List + TMDB recommendations of the
 * two most recent. Fewer than 3 -> null (the generic set is used). TMDB only, stored 12 h per profile.
 */
async function profileArt(p: any): Promise<Art[] | null> {
  if (!TMDB_KEY || !p) return null;
  const PL = String(p.language || lang()).slice(0, 2);   // the profile's own language (Cane 18/12)
  return cached('art:p:' + p.id + ':' + PL, 12 * 3600_000, async () => {
    const { key, hdr } = tmdbAuth();
    const hid = new Set<string>((p.hidden ?? []).map((h: any) => String(h.id)));
    const recent = [...(p.history ?? [])].sort((a: any, b: any) => b.watchedAt - a.watchedAt).map((h: any) => String(h.imdb));
    const seeds = [...new Set([...recent, ...(p.watchlist ?? []).map((w: any) => String(w.id))])].filter((x) => x.startsWith('tt') && !hid.has(x)).slice(0, 6);
    const found = (await Promise.all(seeds.map(async (tt) => {
      const f: any = await getJSON(`https://api.themoviedb.org/3/find/${tt}?external_source=imdb_id&${key}`, 7 * 86400_000, hdr);
      const m = f?.movie_results?.[0], v = f?.tv_results?.[0];
      return m ? { k: 'movie', id: m.id as number } : v ? { k: 'tv', id: v.id as number } : null;
    }))).filter((x): x is { k: string; id: number } => !!x);
    const related = (await Promise.all(found.slice(0, 2).map(async (x) => {
      const r: any = await getJSON(`https://api.themoviedb.org/3/${x.k}/${x.id}/recommendations?${key}`, 12 * 3600_000, hdr);
      return ((r?.results ?? []) as any[]).filter((y) => !(y.genre_ids ?? []).includes(27)).slice(0, 4).map((y) => ({ k: x.k, id: y.id as number }));
    }))).flat();
    const pool = [...found.slice(0, 4), ...related.filter((r) => !found.some((f) => f.id === r.id)).slice(0, 4)].filter((x, i, a) => a.findIndex((y) => y.id === x.id) === i);
    if (pool.length < 3) return null;
    const arts = (await Promise.all(pool.map((x) => artFor(x.k, x.id, undefined, undefined, PL)))).filter((a): a is Art => !!a && !(a.ids ?? []).some((i) => hid.has(i)));
    if (arts.length < 3) throw new Error('too few slides');   // not stored (iOS PR 343): the generic set is used and the next visit tries again
    return arts;
  }).catch(() => null);
}
export function slideshow(arts: Art[], tint = false, onShow?: (a: Art) => void): { el: HTMLElement; stop: () => void; done: Promise<number> } {
  const el = document.createElement('div'); el.className = 'show' + (tint ? ' tint' : '');
  const portrait = innerWidth < innerHeight;
  const list = arts.slice().sort(() => Math.random() - 0.5).slice(0, 6);
  const img = (a: Art) => (portrait && a.textless && a.poster ? a.poster : sharp(a.bg));
  // fast start (Cane 22/12): only the FIRST slide's picture + logo load now; the next ones load one after another in the background
  el.innerHTML = list.map((a, k) => `<div class="slide"${k === 0 ? ` style="background-image:url(${esc(img(a))})"` : ''}><i class="refl"></i></div>`).join('');
  const slides = [...el.querySelectorAll('.slide')] as HTMLElement[];
  // the outgoing slide keeps its zoom running ('out') while it fades, so it never snaps back to scale(1) before the next poster
  // a slide is shown only once its picture AND its logo are loaded, so the title never arrives after its poster (Cane 18/12)
  const load = (u?: string) => (u ? new Promise<void>((res) => { const im = new Image(); im.onload = im.onerror = () => res(); im.src = u; }) : Promise.resolve());
  const ready = list.map(() => false);
  // first logo that actually loads (language fallbacks); none -> a.logo stays undefined and the title shows as text
  const pickLogo = async (a: Art): Promise<boolean> => { for (const u of a.logos?.length ? a.logos : a.logo ? [a.logo] : []) { const ok = await new Promise<boolean>((res) => { const im = new Image(); im.onload = () => res(true); im.onerror = () => res(false); im.src = u; }); if (ok) { a.logo = u; return true; } } const had = !!(a.logos?.length || a.logo); a.logo = undefined; return !had; };   // false = the title has logos but none loads -> the slide is dropped (iOS PR 343)
  const dead = list.map(() => false);
  let finish!: (n: number) => void; const done = new Promise<number>((r) => { finish = r; });   // resolves with how many slides survived
  const prime = async (k: number) => {
    const a = list[k]; if (!a) return;
    if (k > 0) slides[k].style.backgroundImage = `url(${img(a)})`;
    const [, ok] = await Promise.all([load(img(a)), pickLogo(a)]);
    if (ok) { ready[k] = true; if (!started) show(); } else { dead[k] = true; slides[k].remove(); }
    if (k + 1 < list.length) void prime(k + 1);   // the next picture only starts once this one is in
    else finish(dead.filter((d) => !d).length);
  };
  void prime(0);
  let started = false;
  let i = 0; const show = () => {
    for (let t = 0; t < list.length && dead[i]; t++) i = (i + 1) % list.length;   // dropped slides are skipped
    if (!ready[i]) return;   // next one still loading: keep the current slide a little longer
    started = true;
    const prev = slides.find((s) => s.classList.contains('on'));
    slides.forEach((s) => s.classList.remove('out'));
    if (prev && prev !== slides[i]) { prev.classList.remove('on'); prev.classList.add('out'); }
    const cur = slides[i];
    if (!cur.classList.contains('on')) { cur.style.animation = 'none'; void cur.offsetWidth; cur.style.animation = ''; cur.classList.add('on'); }
    onShow?.(list[i]); i = (i + 1) % slides.length;
  };
  const timer = setInterval(() => slides.length && started && show(), 7000);
  return { el, stop: () => clearInterval(timer), done };
}

/** Login background: columns of small posters drifting slowly. */
export function posterWall(): { el: HTMLElement; stop: () => void } {
  // Same wall as the iOS app (PosterWall.swift): 4/6 tilted columns (-8deg, x1.15, blur 3), 14px gaps, radius 14, columns drift in opposite directions (80s / 95s)
  const el = document.createElement('div'); el.className = 'show wall';
  void (async () => {
    const [mv, sr]: any[] = await Promise.all([getJSON(`${CINEMETA}/catalog/movie/top.json`, 6 * 3600_000), getJSON(`${CINEMETA}/catalog/series/top.json`, 6 * 3600_000)]);
    let ps = [...((mv?.metas ?? []) as any[]), ...((sr?.metas ?? []) as any[])].filter((m) => m.poster).map((m) => String(m.poster).replace(/\/poster\/(small|large)\//, '/poster/medium/'));
    if (!ps.length) return;
    ps = ps.sort(() => Math.random() - 0.5);
    const cols = innerWidth < 640 ? 4 : 6, perCol = 8;
    const colHtml = (c: number) => { const imgs = Array.from({ length: perCol }, (_, i) => `<img decoding="async" src="${esc(ps[(c * 3 + i) % ps.length])}" alt="">`).join(''); return `<div class="wcol ${c % 2 ? 'ev' : ''}">${imgs}${imgs}</div>`; };
    el.innerHTML = `<div class="wtilt">${Array.from({ length: cols }, (_, c) => colHtml(c)).join('')}</div>`;
    requestAnimationFrame(() => el.classList.add('on'));
  })();
  return { el, stop: () => {} };
}

export const errText = (e: unknown): string => {
  if (e instanceof sb.AuthFail) return ({ invalid: t('wrongPassword'), notConfirmed: t('errNotConfirmed'), exists: t('errExists'), weak: t('errWeak'), rate: t('errRate'), network: t('errNetwork'), other: e.message } as Record<string, string>)[e.kind];
  return t('errGeneric');
};

let gsi: Promise<void> | null = null;
const loadGsi = () => (gsi ??= new Promise<void>((res, rej) => { const s = document.createElement('script'); s.src = 'https://accounts.google.com/gsi/client'; s.async = true; s.onload = () => res(); s.onerror = () => rej(new Error('gsi')); document.head.appendChild(s); }));
/** Replaces our fallback Google button with Google's own (GIS) button: sign-in happens in a popup on Google's domain and the consent screen shows this site, not the Supabase address. */
async function mountGoogle(fallback: HTMLElement, fail: (e?: unknown) => void, ok: () => void) {
  try {
    await loadGsi();
    const g = (window as any).google?.accounts?.id; if (!g) return;
    const raw = crypto.getRandomValues(new Uint8Array(16)).reduce((s, b) => s + b.toString(16).padStart(2, '0'), '');
    const hashed = [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(raw)))].map((b) => b.toString(16).padStart(2, '0')).join('');
    g.initialize({ client_id: GOOGLE_WEB_CLIENT_ID, nonce: hashed, ux_mode: 'popup', callback: async (r: { credential?: string }) => { try { fail(); await sb.googleIdSignIn(r.credential ?? '', raw); ok(); } catch (e) { fail(e); } } });
    const fw = fallback.getBoundingClientRect().width; // same width as the Sign in button above
    const box = document.createElement('div'); box.className = 'gisbox'; fallback.replaceWith(box);
    g.renderButton(box, { type: 'standard', theme: 'filled_black', size: 'large', shape: 'pill', text: 'continue_with', logo_alignment: 'left', locale: lang(), width: Math.min(400, Math.max(200, Math.round(fw || 300))) });
  } catch { /* script blocked/offline: the redirect button stays */ }
}
export function loginView(root: HTMLElement, done: () => void) {
  let mode: 'in' | 'up' = 'in';
  root.innerHTML = '';
  const bg = posterWall(); root.appendChild(bg.el);
  const wrap = document.createElement('div'); wrap.className = 'center'; root.appendChild(wrap);
  const draw = () => {
    let lost = ''; try { const l = JSON.parse(localStorage.getItem('orbo.sessionLost') || 'null'); if (l && Date.now() - l.t < 24 * 3600_000) lost = `<p style="margin:0 0 10px;font-size:11px;opacity:.5;text-align:center">${l.dead ? 'Session ended by the server' : 'Session kept after a refresh error'}: ${esc(String(l.why))}</p>`; } catch { /* ignore */ }
    wrap.innerHTML = `<form class="card" autocomplete="on">
      <h1>ORBO</h1>${lost}
      <input class="field" type="email" name="email" autocomplete="email" placeholder="${esc(t('email'))}" required>
      <div class="pw"><input class="field" type="password" name="password" autocomplete="${mode === 'in' ? 'current-password' : 'new-password'}" placeholder="${esc(t('password'))}" required minlength="6"><button type="button" id="eye" aria-label="show"><svg viewBox="0 0 24 24"><path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/></svg></button></div>
      ${DESKTOP && mode === 'up' ? `<input class="field" type="password" name="again" autocomplete="new-password" placeholder="${esc(t('confirmPassword'))}" required>` : ''}
      <div class="err" id="err"></div>
      <button class="btn" id="go">${esc(mode === 'in' ? t('signIn') : t('signUp'))}</button>
      <button type="button" class="gbtn dark" id="g"><img src="/googleG.png" alt="">${esc(t('continueGoogle'))}</button>
      ${mode === 'in' ? `<button type="button" class="link" id="fp">${esc(t('forgotPassword'))}</button>` : ''}
      <button type="button" class="link" id="sw">${esc(mode === 'in' ? t('noAccount') : t('haveAccount'))}</button>
    </form>`;
    const f = $('form', wrap) as HTMLFormElement, err = $('#err', wrap)!;
    $('#g', wrap)!.onclick = () => { if (DESKTOP) void import('./desktop').then((d) => d.googleInBrowser()); else sb.googleSignIn(); }; // fallback: redirect through Supabase (shows its address on Google's screen)
    if (GOOGLE_WEB_CLIENT_ID && !DESKTOP) void mountGoogle($('#g', wrap)!, (e) => { err.textContent = e ? errText(e) : ''; }, () => { bg.stop(); done(); });
    $('#eye', wrap)!.onclick = () => { const i = f.elements.namedItem('password') as HTMLInputElement; i.type = i.type === 'password' ? 'text' : 'password'; };
    $('#sw', wrap)!.onclick = () => { mode = mode === 'in' ? 'up' : 'in'; draw(); };
    const fp = $('#fp', wrap); if (fp) fp.onclick = async () => { const em = (f.elements.namedItem('email') as HTMLInputElement).value; if (!em) return; try { await sb.resetPassword(em); err.textContent = t('resetSent'); } catch (e) { err.textContent = errText(e); } };
    f.onsubmit = async (ev) => {
      ev.preventDefault(); err.textContent = '';
      const em = (f.elements.namedItem('email') as HTMLInputElement).value.trim(), pw = (f.elements.namedItem('password') as HTMLInputElement).value;
      const again = f.elements.namedItem('again') as HTMLInputElement | null; if (again && again.value !== pw) { err.textContent = t('passwordsDiffer'); return; }
      const btn = $('#go', wrap) as HTMLButtonElement; btn.disabled = true;
      try {
        if (mode === 'in') await sb.signIn(em, pw); else if (!(await sb.signUp(em, pw))) { err.textContent = t('confirmSent'); btn.disabled = false; return; }
        bg.stop(); done();
      } catch (e) { err.textContent = errText(e); btn.disabled = false; }
    };
  };
  draw();
}

export async function pickerView(root: HTMLElement, done: () => void) {
  root.innerHTML = '';
  warmHome();
  // titles hidden on any profile of the account never show here
  const hid = new Set<string>(state.profiles.flatMap((p: any) => (p.hidden ?? []).flatMap((h: any) => [h.id, String(h.id).split(':')[0]])));
  // the profile last used on this device gets its own set; none (or too little history) -> the generic set
  const lastP = state.profiles.find((p: any) => p.id === localStorage.getItem('orbo.last'));
  if (lastP?.language) await setLang(lastP.language); // the picker speaks the language of the profile used last (not the device's)
  const mine = await profileArt(lastP);
  const arts = (mine ?? await keyArt()).filter((a) => !(a.ids ?? []).some((i) => hid.has(i)));
  let setArt = (_a: Art, _instant?: boolean) => {}; let lastArt: Art | undefined;
  let s = slideshow(arts, false, (a) => { lastArt = a; setArt(a); }); s.el.classList.add('pickerbg'); root.appendChild(s.el);
  // fewer than 3 slides survived (iOS PR 343): rebuild with the generic set, at most 3 times, 5 s apart
  void (async () => {
    for (let n = 0; n < 3 && (await s.done) < 3; n++) {
      await new Promise((r) => setTimeout(r, 5000));
      if (!s.el.isConnected) return;
      const fresh = (await keyArt()).filter((a) => !(a.ids ?? []).some((i) => hid.has(i)));
      s.stop(); const old = s.el;
      s = slideshow(fresh, false, (a) => { lastArt = a; setArt(a); }); s.el.classList.add('pickerbg'); old.replaceWith(s.el);
    }
  })();
  const wrap = document.createElement('div'); wrap.className = 'picker'; root.appendChild(wrap);
  let manage = false;
  const draw = () => {
    wrap.innerHTML = `<div class="top">ORBO</div>
      <div class="hero-art" id="ha"></div>
      <div class="panel"><h2>${esc(t('chooseProfile'))}</h2>
      <div class="profiles">${state.profiles.map((p) => `<button class="pf" data-id="${esc(p.id)}"><span class="sq"><img src="${avatarUrl(p.avatar)}" alt="">${manage ? '<i class="bdg">✎</i>' : p.pin ? '<i class="bdg">🔒</i>' : ''}</span><span>${esc(p.name)}</span></button>`).join('')}
        ${state.profiles.length < MAX_PROFILES ? `<button class="pf" id="add"><span class="sq plus">+</span><span>${esc(t('addProfile'))}</span></button>` : ''}
        <button class="pf" id="edit"><span class="sq editsq">${manage ? '✓' : '✎'}</span><span>${esc(manage ? t('done') : t('edit'))}</span></button></div>
      </div><button class="link so" id="out">${esc(t('signOut'))}</button>`;
    // title layers cross-fade on the slide's own 1.6 s, in step with the picture (Cane 18/12)
    setArt = (a, instant = false) => {
      const h = $('#ha', wrap); if (!h) return;
      const ly = document.createElement('div'); ly.className = 'ttl';
      ly.innerHTML = (a.logo ? `<img class="logo" src="${esc(a.logo)}" alt="${esc(a.name)}">` : `<h1 style="margin:0;font-weight:700;text-align:center;text-shadow:0 2px 12px rgba(0,0,0,.6)">${esc(a.name)}</h1>`) + `<div class="sub">${esc([a.kind ? (a.kind === 'series' ? t('series') : t('films')) : '', a.year].filter(Boolean).join('  ·  '))}</div>`;
      if (a.logo) { const im = ly.querySelector('img.logo'); void tone(a.logo).then((r) => { if (r.dark && im) im.classList.add('dark'); }); }
      const old = [...h.querySelectorAll<HTMLElement>('.ttl')];
      if (instant) { old.forEach((o) => o.remove()); h.appendChild(ly); return; }
      ly.style.opacity = '0'; h.appendChild(ly); void ly.offsetWidth; ly.style.opacity = '1';
      old.forEach((o) => { o.style.opacity = '0'; setTimeout(() => o.remove(), 1700); });
    };
    if (lastArt) setArt(lastArt, true);
    $('#edit', wrap)!.onclick = () => { manage = !manage; draw(); };
    wrap.querySelectorAll<HTMLElement>('.pf[data-id]').forEach((b) => (b.onclick = async () => {
      const p = state.profiles.find((x) => x.id === b.dataset.id)!;
      warmProfile(p as any);
      if (manage) { void editProfile(p.id, draw); return; }
      if (p.pin && !(await askPin(p.pin))) return;
      await select(p.id); s.stop(); done();
    }));
    const add = $('#add', wrap); if (add) add.onclick = () => newProfile(draw);
    $('#out', wrap)!.onclick = async () => { await sb.signOut(); location.reload(); };
  };
  draw();
  if (!state.profiles.length) newProfile(draw);
}

/** 4-digit PIN flow: (old PIN when changing) -> new PIN -> repeat. */
export function pinFlow(existing: string | null): Promise<string | null> {
  return new Promise(async (res) => {
    if (existing && !(await askPin(existing))) { res(null); return; }
    let first = '';
    const s = sheet(`<h3 id="pt">${esc(t('enterNewPin'))}</h3><input class="field" inputmode="numeric" maxlength="4" type="password" id="pin" style="text-align:center;letter-spacing:.6em;font-size:22px"><div class="err" id="pe"></div>`, () => res(null));
    const inp = s.querySelector('#pin') as HTMLInputElement; inp.focus();
    inp.addEventListener('input', () => {
      inp.value = inp.value.replace(/\D/g, '').slice(0, 4);
      if (inp.value.length !== 4) return;
      if (!first) { first = inp.value; inp.value = ''; (s.querySelector('#pt') as HTMLElement).textContent = t('confirmPin'); }
      else if (inp.value === first) { s.remove(); res(first); }
      else { first = ''; inp.value = ''; (s.querySelector('#pt') as HTMLElement).textContent = t('enterNewPin'); (s.querySelector('#pe') as HTMLElement).textContent = t('wrongPin'); }
    });
  });
}

/** Add profile page, same order as the app's NewProfileSheet: avatar, name, language, subtitle languages, kid, PIN, Create. */
async function newProfile(redraw: () => void) {
  const admin = await isAdmin(sb.email());
  const ids = Array.from({ length: 16 }, (_, k) => 12 + k); if (admin) ids.push(ADMIN_AVATAR);
  const st = { avatar: ids[Math.floor(Math.random() * 16)], lang: deviceLang(), subs: [] as string[], kid: false, age: 12, pin: '', busy: false, copy: false };
  const root = document.createElement('div'); root.className = 'np'; document.body.appendChild(root);
  const close = () => { root.remove(); };
  const langName = (c: string) => LANGS.find((l) => l.code === c)?.name ?? c;
  let name = '';
  const draw = () => {
    root.innerHTML = `<div class="nphead"><button id="npc">${esc(t('cancel'))}</button><b>${esc(t('addProfile'))}</b><span></span></div>
    <div class="npbody">
      <button class="npav" id="npa" aria-label="${esc(t('chooseAvatar'))}"><img src="${avatarUrl(st.avatar)}" alt=""><i>✎</i></button>
      <input class="npname" id="npn" placeholder="${esc(t('name'))}" maxlength="24" value="${esc(name)}">
      <div class="npcard"><h4>${esc(t('language'))}</h4><label class="nplang"><span>${esc(langName(st.lang))}</span><svg viewBox="0 0 10 16" width="9" height="14" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M2 6l3-3 3 3M2 10l3 3 3-3"/></svg><select id="npl">${LANGS.map((l) => `<option value="${l.code}" ${l.code === st.lang ? 'selected' : ''}>${esc(l.name)}</option>`).join('')}</select></label></div>
      <div class="npcard"><h4>${esc(t('subLanguage'))}</h4><p>${esc(t('subOrderDesc'))}</p>
        ${st.subs.map((c, i) => `<div class="npsub"><b>${i + 1}</b><span>${esc(langName(c))}</span><button data-rm="${i}" aria-label="remove">✕</button></div>`).join('')}
        ${st.subs.length < LANGS.length ? `<label class="npplus"><span>+</span><select id="nps"><option value=""></option>${LANGS.filter((l) => !st.subs.includes(l.code)).map((l) => `<option value="${l.code}">${esc(l.name)}</option>`).join('')}</select></label>` : ''}</div>
      <div class="npcard"><h4>${esc(t('kidProfile'))}</h4><button class="nprow" id="npk"><span>${esc(t('kidProfile'))}</span>${sw(st.kid)}</button>
        ${st.kid ? `<div class="npseg">${[[7, 'age7'], [12, 'age12'], [16, 'age16']].map(([n, k]) => `<button data-age="${n}" class="${st.age === n ? 'on' : ''}">${esc(t(k as string))}</button>`).join('')}</div>` : ''}</div>
      ${state.profiles[0] ? `<div class="npcard"><button class="nprow" id="npcp"><span>${esc(tr('Sao chép add-on từ ' + state.profiles[0].name, 'Copy add-ons from ' + state.profiles[0].name))}</span><span class="npchk${st.copy ? ' on' : ''}">${st.copy ? '✓' : ''}</span></button></div>` : ''}
      <div class="npcard"><h4>${esc(t('setPin'))}</h4>${st.pin.length === 4 ? `<div class="nprow"><span>🔒 ${esc(t('pinSet'))}</span><button class="npchg" id="npp">${esc(t('change'))}</button></div>` : `<button class="npwide" id="npp">🔒 ${esc(t('setPin'))}</button>`}</div>
      <button class="npcreate" id="npok" ${name.trim() && !st.busy ? '' : 'disabled'}>${esc(t('create'))}</button>
    </div>`;
    $('#npc', root)!.onclick = close;
    $('#npa', root)!.onclick = () => {
      const sh = sheet(`<h3>${esc(t('chooseAvatar'))}</h3><div style="display:grid;grid-template-columns:repeat(4,1fr);gap:12px">${ids.map((id) => `<button data-a="${id}"><img src="${avatarUrl(id)}" alt="" style="width:100%;border-radius:50%;border:3px solid ${st.avatar === id ? '#fff' : 'transparent'}"></button>`).join('')}</div>`);
      sh.querySelectorAll<HTMLElement>('[data-a]').forEach((b) => (b.onclick = () => { st.avatar = +b.dataset.a!; (sh as any).close(); draw(); }));
    };
    const nm = $('#npn', root) as HTMLInputElement;
    nm.oninput = () => { name = nm.value; ($('#npok', root) as HTMLButtonElement).disabled = !name.trim() || st.busy; };
    ($('#npl', root) as HTMLSelectElement).onchange = (e) => { st.lang = (e.target as HTMLSelectElement).value; draw(); };
    const ns = $('#nps', root) as HTMLSelectElement | null; if (ns) ns.onchange = () => { if (ns.value) { st.subs.push(ns.value); draw(); } };
    root.querySelectorAll<HTMLElement>('[data-rm]').forEach((b) => (b.onclick = () => { st.subs.splice(+b.dataset.rm!, 1); draw(); }));
    $('#npk', root)!.onclick = () => { st.kid = !st.kid; draw(); };
    const cp = $('#npcp', root); if (cp) cp.onclick = () => { st.copy = !st.copy; draw(); };
    root.querySelectorAll<HTMLElement>('[data-age]').forEach((b) => (b.onclick = () => { st.age = +b.dataset.age!; draw(); }));
    $('#npp', root)!.onclick = async () => { const p = await pinFlow(st.pin.length === 4 ? st.pin : null); if (p) st.pin = p; draw(); };
    $('#npok', root)!.onclick = async () => {
      if (!name.trim() || st.busy) return; st.busy = true; draw();
      await createProfile(name.trim(), st.lang, { avatar: st.avatar, kid: st.kid, kidMaxAge: st.age, pin: st.pin.length === 4 ? st.pin : undefined, subs: st.subs.length ? st.subs : undefined, copyAddons: st.copy });
      close(); redraw();
    };
  };
  draw();
}


/** Edit a profile on top of the picker (app: ProfileSettingsView standalone sheet, Done button). Does not enter the profile. */
async function editProfile(id: string, redraw: () => void) {
  const prev = state.currentID; state.currentID = id; // store.edit() works on the current profile; restored on close
  const p = state.profiles.find((x) => x.id === id)!;
  const admin = await isAdmin(sb.email());
  const ids = Array.from({ length: 16 }, (_, k) => 12 + k); if (admin) ids.push(ADMIN_AVATAR);
  const root = document.createElement('div'); root.className = 'np'; document.body.appendChild(root);
  const close = () => { root.remove(); state.currentID = prev; redraw(); };
  const langName = (c: string) => LANGS.find((l) => l.code === c)?.name ?? c;
  const draw = () => {
    root.innerHTML = `<div class="nphead"><span></span><b></b><button id="epd" style="justify-self:end;padding:8px 18px;border-radius:999px;background:rgba(255,255,255,.14);color:#fff;font-weight:600">${esc(t('done'))}</button></div>
    <div class="npbody">
      <h1 style="margin:0;font-size:34px">${esc(p.name)}</h1>
      <div class="epav"><img src="${avatarUrl(p.avatar)}" alt=""><button class="epedit" id="epa">✎ ${esc(t('edit'))}</button></div>
      <div class="npcard">${p.pin ? `<div class="nprow"><span>🔒 ${esc(t('pinSet'))}</span><span><button class="npchg" id="epp">${esc(t('change'))}</button> <button class="npchg" id="eprm">${esc(t('removePin'))}</button></span></div>` : `<button class="npwide" id="epp" style="color:var(--light)">🔒 ${esc(t('setPin'))}</button>`}</div>
      <p class="note" style="margin:-8px 4px 0;font-size:13px;color:rgba(223,230,255,.6)">${esc(t('pinNote'))}</p>
      <div class="npcard"><input class="npname" id="epn" value="${esc(p.name)}" maxlength="24" style="text-align:left;font-size:17px;font-weight:400;background:none;padding:4px 0">
        <label class="nplang" style="border-top:.5px solid rgba(255,255,255,.14);padding-top:12px"><span>${esc(t('language'))}</span><span style="margin-left:auto;color:rgba(223,230,255,.6)">${esc(langName(p.language))} ›</span><select id="epl">${LANGS.map((l) => `<option value="${l.code}" ${l.code === p.language ? 'selected' : ''}>${esc(l.name)}</option>`).join('')}</select></label></div>
      <div class="npcard"><h4>${esc(t('kidProfile'))}</h4><button class="nprow" id="epk"><span>${esc(t('kidProfile'))}</span>${sw(!!p.kid)}</button>
        ${p.kid ? `<div class="npseg">${[[7, 'age7'], [12, 'age12'], [16, 'age16']].map(([n, k]) => `<button data-age="${n}" class="${(p.kidMaxAge ?? 12) === n ? 'on' : ''}">${esc(t(k as string))}</button>`).join('')}</div>` : ''}</div>
      <button class="npwide" id="epx" style="color:#ff453a;text-align:left;padding:16px">${esc(t('deleteProfile'))}</button>
    </div>`;
    const sendAge = (x: any) => { if (x.cinesenseToken) fetch(`${CINESENSE}/api/${x.cinesenseToken}/save`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ maxAge: x.kid ? x.kidMaxAge : null }) }).catch(() => {}); };
    $('#epd', root)!.onclick = close;
    $('#epa', root)!.onclick = () => {
      const sh = sheet(`<h3>${esc(t('chooseAvatar'))}</h3><div style="display:grid;grid-template-columns:repeat(4,1fr);gap:12px">${ids.map((i) => `<button data-a="${i}"><img src="${avatarUrl(i)}" alt="" style="width:100%;border-radius:50%;border:3px solid ${p.avatar === i ? '#fff' : 'transparent'}"></button>`).join('')}</div>`);
      sh.querySelectorAll<HTMLElement>('[data-a]').forEach((b) => (b.onclick = () => { edit((x) => { x.avatar = +b.dataset.a!; }); (sh as any).close(); draw(); }));
    };
    $('#epp', root)!.onclick = async () => { const n = await pinFlow(p.pin ?? null); if (n) edit((x) => { x.pin = n; }); draw(); };
    const rm = $('#eprm', root); if (rm) rm.onclick = async () => { if (p.pin && !(await askPin(p.pin))) return; edit((x) => { x.pin = null; }); draw(); };
    ($('#epn', root) as HTMLInputElement).onchange = (e) => { edit((x) => { x.name = (e.target as HTMLInputElement).value.trim() || x.name; }); draw(); };
    ($('#epl', root) as HTMLSelectElement).onchange = async (e) => { await changeLanguage((e.target as HTMLSelectElement).value, draw); draw(); };
    $('#epk', root)!.onclick = () => { edit((x) => { x.kid = !x.kid; sendAge(x); }); draw(); };
    root.querySelectorAll<HTMLElement>('[data-age]').forEach((b) => (b.onclick = () => { edit((x) => { x.kidMaxAge = +b.dataset.age!; sendAge(x); }); draw(); }));
    $('#epx', root)!.onclick = async () => { if (!await confirmBox(t('deleteProfile') + '?')) return; root.remove(); await deleteProfile(id); state.currentID = prev === id ? '' : prev; redraw(); };
  };
  draw();
}
