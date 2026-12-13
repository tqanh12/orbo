import * as sb from './supabase';
import { esc, $, getJSON } from './util';
import { t } from './i18n';
import { CINEMETA } from './config';
import { avatarUrl, askPin, sheet } from './ui';
import { state, createProfile, select, MAX_PROFILES } from './store';
import { LANGS, deviceLang, setLang } from './i18n';

interface Art { bg: string; poster?: string; logo?: string; name: string }
let artCache: Art[] | null = null;
/** Key art for the login / profile screens from Cinemeta's public top list (one request, cached for the session). */
export async function keyArt(): Promise<Art[]> {
  if (artCache) return artCache;
  const [mv, sr]: any[] = await Promise.all([getJSON(`${CINEMETA}/catalog/movie/top.json`, 6 * 3600_000), getJSON(`${CINEMETA}/catalog/series/top.json`, 6 * 3600_000)]);
  const pick = (d: any) => ((d?.metas ?? []) as any[]).filter((m) => m.background && m.logo).slice(0, 8);
  artCache = [...pick(mv), ...pick(sr)].map((m) => ({ bg: m.background, poster: m.poster, logo: m.logo, name: m.name }));
  return artCache;
}
export function slideshow(arts: Art[], tint = false, onShow?: (a: Art) => void): { el: HTMLElement; stop: () => void } {
  const el = document.createElement('div'); el.className = 'show' + (tint ? ' tint' : '');
  const portrait = false;
  const list = arts.slice().sort(() => Math.random() - 0.5).slice(0, 6);
  const img = (a: Art) => (portrait && a.poster ? a.poster.replace(/\/poster\/(small|medium)\//, '/poster/large/') : a.bg);
  el.innerHTML = list.map((a) => `<div class="slide" style="background-image:url(${esc(img(a))})"></div>`).join('');
  const slides = [...el.querySelectorAll('.slide')] as HTMLElement[];
  let i = 0; const show = () => { slides.forEach((s, k) => s.classList.toggle('on', k === i)); onShow?.(list[i]); i = (i + 1) % slides.length; };
  if (slides.length) show();
  const timer = setInterval(() => slides.length && show(), 7000);
  return { el, stop: () => clearInterval(timer) };
}

/** Login background: columns of small posters drifting slowly. */
export function posterWall(): { el: HTMLElement; stop: () => void } {
  const el = document.createElement('div'); el.className = 'show wall';
  void (async () => {
    const [mv, sr]: any[] = await Promise.all([getJSON(`${CINEMETA}/catalog/movie/top.json`, 6 * 3600_000), getJSON(`${CINEMETA}/catalog/series/top.json`, 6 * 3600_000)]);
    const ps = [...((mv?.metas ?? []) as any[]), ...((sr?.metas ?? []) as any[])].filter((m) => m.poster).map((m) => String(m.poster));
    if (!ps.length) return;
    const cols = innerWidth > 900 ? 7 : 4;
    el.innerHTML = Array.from({ length: cols }, (_, c) => { const mine = ps.filter((_, k) => k % cols === c); const strip = [...mine, ...mine].map((u) => `<img loading="lazy" decoding="async" src="${esc(u.replace(/\/poster\/(medium|large)\//, '/poster/small/'))}" alt="">`).join(''); return `<div class="wcol" style="animation-duration:${70 + (c % 3) * 25}s;animation-direction:${c % 2 ? 'reverse' : 'normal'}">${strip}</div>`; }).join('');
  })();
  return { el, stop: () => {} };
}

const errText = (e: unknown): string => {
  if (e instanceof sb.AuthFail) return ({ invalid: t('wrongPassword'), notConfirmed: t('errNotConfirmed'), exists: t('errExists'), weak: t('errWeak'), rate: t('errRate'), network: t('errNetwork'), other: e.message } as Record<string, string>)[e.kind];
  return t('errGeneric');
};

export function loginView(root: HTMLElement, done: () => void) {
  let mode: 'in' | 'up' = 'in';
  root.innerHTML = '';
  const bg = posterWall(); root.appendChild(bg.el);
  const wrap = document.createElement('div'); wrap.className = 'center'; root.appendChild(wrap);
  const draw = () => {
    wrap.innerHTML = `<form class="card" autocomplete="on">
      <h1>ORBO</h1>
      <button type="button" class="gbtn" id="g"><img src="/googleG.png" alt="">${esc(t('continueGoogle'))}</button>
      <div class="sep">·</div>
      <input class="field" type="email" name="email" autocomplete="email" placeholder="${esc(t('email'))}" required>
      <div class="pw"><input class="field" type="password" name="password" autocomplete="${mode === 'in' ? 'current-password' : 'new-password'}" placeholder="${esc(t('password'))}" required minlength="6"><button type="button" id="eye" aria-label="show"><svg viewBox="0 0 24 24"><path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/></svg></button></div>
      <div class="err" id="err"></div>
      <button class="btn" id="go">${esc(mode === 'in' ? t('signIn') : t('signUp'))}</button>
      <button type="button" class="link" id="sw">${esc(mode === 'in' ? t('signUp') : t('haveAccount'))}</button>
      ${mode === 'in' ? `<button type="button" class="link" id="fp">${esc(t('forgotPassword'))}</button>` : ''}
      <select class="field" id="lg" style="align-self:center">${LANGS.map((l) => `<option value="${l.code}" ${l.code === (document.documentElement.lang || 'en') ? 'selected' : ''}>${esc(l.name)}</option>`).join('')}</select>
    </form>`;
    const f = $('form', wrap) as HTMLFormElement, err = $('#err', wrap)!;
    $('#g', wrap)!.onclick = () => sb.googleSignIn();
    $('#eye', wrap)!.onclick = () => { const i = f.elements.namedItem('password') as HTMLInputElement; i.type = i.type === 'password' ? 'text' : 'password'; };
    $('#sw', wrap)!.onclick = () => { mode = mode === 'in' ? 'up' : 'in'; draw(); };
    ($('#lg', wrap) as HTMLSelectElement).onchange = async (e) => { await setLang((e.target as HTMLSelectElement).value); draw(); };
    const fp = $('#fp', wrap); if (fp) fp.onclick = async () => { const em = (f.elements.namedItem('email') as HTMLInputElement).value; if (!em) return; try { await sb.resetPassword(em); err.textContent = t('resetSent'); } catch (e) { err.textContent = errText(e); } };
    f.onsubmit = async (ev) => {
      ev.preventDefault(); err.textContent = '';
      const em = (f.elements.namedItem('email') as HTMLInputElement).value.trim(), pw = (f.elements.namedItem('password') as HTMLInputElement).value;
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
  const arts = await keyArt();
  let setArt = (_a: Art) => {}; let lastArt: Art | undefined;
  const s = slideshow(arts, false, (a) => { lastArt = a; setArt(a); }); root.appendChild(s.el);
  const wrap = document.createElement('div'); wrap.className = 'picker'; root.appendChild(wrap);
  let manage = false;
  const draw = () => {
    wrap.innerHTML = `<div class="top">ORBO</div>
      <div class="hero-art" id="ha"></div>
      <div><h2>${esc(manage ? t('manage') : t('whoIsWatching'))}</h2>
      <div class="profiles">${state.profiles.map((p) => `<button class="pf" data-id="${esc(p.id)}"><img class="av" src="${avatarUrl(p.avatar)}" alt=""><span>${esc(p.name)}${p.pin ? ' 🔒' : ''}</span></button>`).join('')}
        ${state.profiles.length < MAX_PROFILES ? `<button class="pf" id="add"><div class="add">+</div><span>${esc(t('addProfile'))}</span></button>` : ''}</div>
      <div style="text-align:center;margin-top:14px;display:flex;gap:18px;justify-content:center"><button class="link" id="out">${esc(t('signOut'))}</button></div></div>`;
    setArt = (a) => { const h = $('#ha', wrap); if (h) h.innerHTML = a.logo ? `<img class="logo" src="${esc(a.logo)}" alt="${esc(a.name)}">` : `<h1 style="margin:0;font-weight:300">${esc(a.name)}</h1>`; };
    if (lastArt) setArt(lastArt);
    wrap.querySelectorAll<HTMLElement>('.pf[data-id]').forEach((b) => (b.onclick = async () => {
      const p = state.profiles.find((x) => x.id === b.dataset.id)!;
      if (p.pin && !(await askPin(p.pin))) return;
      await select(p.id); s.stop(); done();
    }));
    const add = $('#add', wrap); if (add) add.onclick = () => newProfile(draw);
    $('#out', wrap)!.onclick = async () => { await sb.signOut(); location.reload(); };
  };
  draw();
  if (!state.profiles.length) newProfile(draw);
}

function newProfile(redraw: () => void) {
  const dl = deviceLang();
  const s = sheet(`<h3>${esc(t('addProfile'))}</h3>
    <input class="field" id="nm" placeholder="${esc(t('name'))}" maxlength="24" style="margin-bottom:10px">
    <select class="field" id="lg" style="width:100%;margin-bottom:10px">${LANGS.map((l) => `<option value="${l.code}" ${l.code === dl ? 'selected' : ''}>${esc(l.name)}</option>`).join('')}</select>
    <label class="item" style="border-radius:12px;background:rgba(255,255,255,.06);margin-bottom:12px"><span>${esc(t('kidProfile'))}</span><input type="checkbox" id="kid"></label>
    <button class="btn" id="ok">${esc(t('create'))}</button>`);
  const nm = s.querySelector('#nm') as HTMLInputElement; nm.focus();
  (s.querySelector('#ok') as HTMLButtonElement).onclick = async (e) => {
    const name = nm.value.trim(); if (!name) return;
    (e.target as HTMLButtonElement).disabled = true;
    await createProfile(name, (s.querySelector('#lg') as HTMLSelectElement).value, { kid: (s.querySelector('#kid') as HTMLInputElement).checked });
    s.remove(); redraw();
  };
}
