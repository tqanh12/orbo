// Intro, sign-in and profile picker (APP_SPEC 3.x, 16.2, 16.3).
import * as sb from '@web/supabase';
import { AuthFail } from '@web/supabase';
import { state, pull, select, createProfile, deleteProfile, changeLanguage, persist, MAX_PROFILES, type Profile } from '@web/store';
import { t, lang, setLang, deviceLang, LANGS } from '@web/i18n';
import { avatarChoices } from '@web/util';
import { snapshot } from '@web/top10';
import { withLogo } from '@web/logo';
import { isAdmin } from '@web/ui';
import type { Meta } from '@web/addons';
import { h, clear, css, icon, img, spinner, avatar, ADMIN_AVATAR, tr, toast } from './dom';
import { pushLayer, popLayer, focus, focusable, group, firstIn, type Layer } from './focus';
import { button, line, metahub } from './widgets';
import { pairBox } from './qr';
import { trending, details } from './tmdb';
import { imdbOf, unhidden, sendMaxAge } from './data';
import { confirmExit } from './app';

const stage = () => document.getElementById('stage')!;
const EASE = 'cubic-bezier(.2,.8,.2,1)';
export function intro(): Promise<void> {
  return new Promise((res) => {
    const orb = h('div.o.orb'), halo = h('div.o.halo'), ripple = h('div.o.ripple'), w = h('div.w'), letters = 'ORBO'.split('').map((c) => h('span', c)); letters.forEach((l) => w.appendChild(l));
    const el = h('div.layer.intro', halo, ripple, orb, w); stage().appendChild(el);
    const at = (ms: number, f: () => void) => setTimeout(f, ms), an = (e: HTMLElement, k: Keyframe[], ms: number, easing = 'ease-out') => { try { const a = e.animate(k as any, { duration: ms, easing, fill: 'forwards' }); return a; } catch { Object.assign(e.style, k[k.length - 1]); return null; } };
    at(300, () => an(orb, [{ transform: 'scale(.03)', opacity: 1 }, { transform: 'scale(1)', opacity: 1 }], 1000, EASE));
    at(1200, () => an(ripple, [{ transform: 'scale(1)', opacity: .7 }, { transform: 'scale(2.3)', opacity: 0 }], 1000));
    at(1600, () => an(halo, [{ opacity: 0 }, { opacity: .8 }, { opacity: .35 }], 1400, 'ease-in-out'));
    at(2000, () => { const o = letters[0], x = o.offsetLeft + (o.offsetWidth - 32) / 2 - w.offsetWidth / 2, k = 0.46; an(orb, [{ transform: 'scale(1)' }, { transform: `translateX(${x}px) scale(${k})` }], 900, 'cubic-bezier(.6,0,.2,1)'); an(halo, [{ opacity: .35 }, { opacity: 0 }], 500); });
    [2500, 2680, 2860].forEach((ms, i) => at(ms, () => an(letters[i + 1], [{ opacity: 0, transform: 'translateX(-28px)' }, { opacity: 1, transform: 'none' }], 550)));
    at(4300, () => { el.style.opacity = '0'; }); at(4700, () => { el.remove(); res(); });
  });
}

const errText = (e: unknown) => (e instanceof AuthFail ? t(({ invalid: 'errInvalid', notConfirmed: 'errNotConfirmed', exists: 'errExists', weak: 'errWeak', rate: 'errRate', network: 'errNetwork', other: 'errGeneric' } as const)[e.kind]) : t('errGeneric'));

export function login(done: () => void) {
  const wall = h('div.wall'), left = h('div.l'), right = h('div.r'), el = h('div.layer.bg.login', wall, h('div.shade'), left, right); let stop = () => {}, manual = false;
  void trending().then((l) => { const p = l.map((m) => m.poster).filter(Boolean) as string[]; for (let i = 0; i < 36 && p.length; i++) wall.appendChild(img(p[(i * 5 + (i / 9 | 0)) % p.length])); });
  const layer: Layer = { el, back: () => (manual ? qrView() : confirmExit()) }; stage().appendChild(el); pushLayer(layer);
  const finish = () => { stop(); popLayer(layer); done(); };
  function qrView() {
    manual = false; el.classList.remove('mail'); stop(); clear(left); clear(right);
    const steps = [tr('Quét mã QR bằng camera điện thoại.', 'Scan the QR code with your phone camera.'), tr('Đăng nhập (hoặc xác nhận) tài khoản Orbo trên điện thoại.', 'Sign in to (or confirm) your Orbo account on the phone.'), tr('TV tự đăng nhập, hồ sơ và cài đặt được đồng bộ.', 'The TV signs in by itself; profiles and settings sync.')];
    const b = button(tr('Đăng nhập bằng email và mật khẩu', 'Sign in with email and password'), null, formView);
    for (const x of [h('div.brand', 'ORBO'), h('h1', tr('Đăng nhập bằng điện thoại', 'Sign in with your phone')), ...steps.map((s, i) => h('div.step', h('b', String(i + 1)), h('div', s))), b]) left.appendChild(x);
    const q = pairBox('login', {}, async (p) => { if (!p.token_hash) throw new Error('no token'); try { await sb.tokenHashSignIn(p.token_hash); } catch (e) { throw new Error(errText(e)); } finish(); }); stop = q.stop; right.appendChild(q.el); focus(b);
  }
  function formView() {
    manual = true; stop(); clear(left); clear(right); const err = h('div.err');
    const field = (type: string, ph: string) => { const i = document.createElement('input'); i.className = 'field'; i.type = type; i.placeholder = ph; i.autocomplete = 'off'; return focusable(i, { ok: () => i.focus() }); };
    const em = field('email', t('email')), pw = field('password', t('password')); let running = false;
    const go = button(t('signIn'), null, async () => { if (running) return; if (!em.value.trim() || !pw.value) { focus(em.value.trim() ? pw : em); return; } running = true; err.textContent = '…'; try { await sb.signIn(em.value.trim(), pw.value); pw.value = ''; finish(); } catch (e) { err.textContent = errText(e); } running = false; });
    el.classList.add('mail'); for (const x of [h('h1', tr('Đăng nhập Orbo', 'Sign in to Orbo')), em, pw, go, button(tr('Dùng mã QR', 'Use QR code'), null, qrView), err]) left.appendChild(x); focus(em);
  }
  qrView();
}

/** PIN pad: number keys of the remote work too. Resolves the four digits, or null when Back closes it. */
export function pinPad(title: string, check?: (pin: string) => string | null, who?: Profile): Promise<string | null> {
  return new Promise((res) => {
    let v = ''; const dots = [0, 1, 2, 3].map(() => h('b')), pad = h('div.pad'), head = h('div.pt', title), say = (s: string) => { head.textContent = s || title; head.classList.toggle('bad', !!s); };
    const el = h('div.layer.pinl', h('div.center', who && avatar(who.avatar, 'pa'), head, h('div.pin', ...dots), pad));
    const draw = () => dots.forEach((d, i) => d.classList.toggle('on', i < v.length)), end = (x: string | null) => { popLayer(layer); res(x); };
    const type = (c: string) => { if (c === '⌫') v = v.slice(0, -1); else if (v.length < 4) v += c; say(''); draw(); if (v.length === 4) setTimeout(() => { const bad = check?.(v); if (bad) { v = ''; draw(); say(bad); } else end(v); }, 120); };
    for (const k of ['1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', '⌫']) { const e = h('div.k', k === '⌫' ? icon('back') : k); if (k) focusable(e, { ok: () => type(k) }); else e.style.visibility = 'hidden'; pad.appendChild(e); }
    const layer: Layer = { el, back: () => end(null), key: (k) => { if (!k.up && !k.repeat && /^\d$/.test(k.char)) { type(k.char); return true; } if (!k.up && k.key === 'del' && v) { type('⌫'); return true; } } };
    stage().appendChild(el); pushLayer(layer); focus(pad.children[0] as HTMLElement);
  });
}

export function picker(done: () => void) {
  const art = h('div.art'), cap = h('div.cap'), col = h('div.col'), el = h('div.layer.bg.gate', art, h('div.shade'), cap, col); let seq = 0, timer = 0, on = true;
  const layer: Layer = { el, back: confirmExit, paused: () => { clearTimeout(timer); seq++; } }; stage().appendChild(el); pushLayer(layer);
  /** Art of the focused profile: what it watched or saved, else today's trending titles. */
  async function show(p?: Profile) {
    const my = ++seq; await new Promise((r) => setTimeout(r, 350)); if (my !== seq || !on) return; const was = state.currentID; if (p) state.currentID = p.id;
    const own = p ? unhidden([...(p.history ?? []).map((x) => ({ id: x.imdb, type: x.type, name: x.name })), ...(p.watchlist ?? [])] as Meta[]).filter((m, i, a) => m.id?.startsWith('tt') && a.findIndex((y) => y.id === m.id) === i).slice(0, 8) : []; state.currentID = was;
    const list = own.length ? own : await trending(); let i = Math.floor(Math.random() * Math.max(1, list.length));
    const step = async () => {
      if (my !== seq || !on || !list.length) return; const m = list[i++ % list.length], bg = m.background ?? (await details(m))?.background; if (my !== seq || !on) return;
      if (bg) { const e = new Image(); e.onload = async () => { if (my !== seq) return; art.appendChild(e); requestAnimationFrame(() => requestAnimationFrame(() => e.classList.add('on'))); const old = Array.from(art.children).slice(0, -1); setTimeout(() => old.forEach((x) => x.remove()), 1500);
        const l = await withLogo({ ...m }); if (my !== seq) return; clear(cap); if (l.logo) { const g = img(l.logo); if ((l as any).logoDark) g.style.filter = 'brightness(0) invert(1)'; cap.appendChild(g); } else cap.appendChild(h('b', m.name)); const y = String(m.releaseInfo || m.year || '').slice(0, 4); cap.appendChild(h('small', [t(m.type === 'series' ? 'series' : 'films'), y].filter(Boolean).join(' • '))); }; e.src = bg; }
      timer = window.setTimeout(step, 9000);
    }; clearTimeout(timer); void step();
  }
  async function open(p: Profile) {
    if (p.pin) { const ok = await pinPad(t('enterPin'), (x) => (x === p.pin ? null : t('wrongPin')), p); if (!ok) return; }
    on = false; clearTimeout(timer); await select(p.id); void sendMaxAge(p); popLayer(layer); done();
  }
  function draw(sel?: string) {
    clear(col); col.appendChild(h('div.top', h('div.brand', 'ORBO'), h('h2', t('whoIsWatching')))); const last = sel ?? localStorage.getItem('orbo.last') ?? '', active = (r: HTMLElement) => { list.querySelectorAll('.prow.on').forEach((x) => x !== r && x.classList.remove('on')); r.classList.add('on'); }; let start: HTMLElement | null = null; const avs: HTMLElement[] = [];
    const list = group(h('div'), { move: (d, cur) => { const i = avs.indexOf(cur); if (cur.classList.contains('pen')) { return d === 'right' ? cur.closest('.prow')!.querySelector<HTMLElement>('.pav')! : true; } if (d === 'left') { return cur.closest('.prow')!.querySelector<HTMLElement>('.pen.f') ?? true; } if (d === 'right') return true; return avs[i + (d === 'down' ? 1 : -1)] ?? true; } });
    for (const p of state.profiles) {
      const row = h('div.prow'), pen = focusable(icon('pencil', 'pen'), { ok: () => editor(p, () => draw(p.id)), focus: () => active(row) });
      const av = focusable(h('div.pav', avatar(p.avatar)), { ok: () => void open(p), focus: () => { active(row); void show(p); } });
      row.appendChild(h('div.pb', pen)); row.appendChild(h('div.ab', av)); row.appendChild(h('div.nm', h('span.one', p.name), p.pin ? icon('lock') : null)); list.appendChild(row); avs.push(av); if (p.id === last || !start) start = av;
    }
    if (state.profiles.length < MAX_PROFILES) { const row = h('div.prow'), av = focusable(h('div.pav.add', icon('plus')), { ok: () => create((p) => draw(p?.id)), focus: () => { active(row); void show(); } }); row.appendChild(h('div.pb')); row.appendChild(h('div.ab', av)); row.appendChild(h('div.nm', h('span.one', t('addProfile')))); list.appendChild(row); avs.push(av); start ??= av; }
    col.appendChild(list); focus(start);
  }
  draw();
}

function textField(value: string, ph: string, change: (v: string) => void) { const i = document.createElement('input'); i.className = 'field'; i.value = value; i.placeholder = ph; i.maxLength = 24; i.onblur = () => change(i.value.trim()); return focusable(i, { ok: () => i.focus() }); }
function create(done: (p?: Profile) => void) {
  let name = ''; const f = textField('', t('name'), (v) => { name = v; }); let run = false;
  const save = button(t('create'), null, async () => { name = (f as HTMLInputElement).value.trim(); if (!name) { focus(f); return; } if (run) return; run = true; save.appendChild(spinner('s')); const p = await createProfile(name, lang(), { copyAddons: true }).catch(() => undefined); popLayer(layer); if (!p) toast(t('errGeneric')); done(p); });
  const el = h('div.layer.bg.editor', h('h1.t', t('addProfile')), css(h('div.form', f, h('div.btns', save, button(t('cancel'), null, () => { popLayer(layer); }))), { marginTop: '50px' })), layer: Layer = { el, back: () => popLayer(layer) };
  stage().appendChild(el); pushLayer(layer); focus(f);
}
/** Edit one profile: name, picture, language, PIN, kids limit, delete; signing out only from the picker. */
export function editor(p: Profile, done: () => void, fromPicker = true) {
  const box = h('div.scroll'), el = h('div.layer.bg.editor', h('h1.t', p.name), box), end = () => { popLayer(layer); done(); }, layer: Layer = { el, back: end }; let sure = 0;
  const save = () => persist(p);
  const guard = async () => (!p.pin || (await pinPad(t('enterOldPin'), (x) => (x === p.pin ? null : t('wrongPin')))) !== null);
  function draw(keep = 0) {
    clear(box); const rows: HTMLElement[] = [], put = (e: HTMLElement) => { box.appendChild(e); if (e.classList.contains('f')) rows.push(e); }, again = (e: number) => draw(e);
    const nm = textField(p.name, t('name'), (v) => { if (v && v !== p.name) { p.name = v; (el.firstChild as HTMLElement).textContent = v; save(); } }); put(nm);
    const grid = h('div.avgrid'), pic = (i: number) => { const a = focusable(h('div.pav' + ((p.avatar >= 100 || i >= 100 || p.avatar === ADMIN_AVATAR || i === ADMIN_AVATAR ? p.avatar === i : (p.avatar - i) % 16 === 0) ? '.sel' : ''), avatar(i)), { ok: () => { p.avatar = i; save(); grid.querySelectorAll('.sel').forEach((x) => x.classList.remove('sel')); a.classList.add('sel'); } }); grid.appendChild(a); }; for (const g of avatarChoices(lang())) { if (g.title) { const hd = h('h3', g.title); css(hd, { flexBasis: '100%' }); grid.appendChild(hd); } g.ids.forEach(pic); } if (p.avatar === ADMIN_AVATAR) pic(ADMIN_AVATAR); else void isAdmin(sb.email()).then((x) => { if (x) pic(ADMIN_AVATAR); }); put(group(grid, { enter: () => (grid.querySelector('.sel') as HTMLElement) ?? firstIn(grid) }));
    put(line(t('language'), LANGS.find((l) => l.code === p.language)?.name ?? p.language, null, () => pickLanguage(p.language, async (c) => { if (state.currentID === p.id) await changeLanguage(c); else { p.language = c; save(); } draw(1); })));
    put(line(p.pin ? t('changePin') : t('setPin'), null, null, async () => { if (!(await guard())) return; const a = await pinPad(t('enterNewPin')); if (!a) return; const b = await pinPad(t('confirmPin'), (x) => (x === a ? null : t('wrongPin'))); if (b) { p.pin = b; save(); again(2); } }));
    if (p.pin) put(line(t('removePin'), null, null, async () => { if (await guard()) { p.pin = null; save(); again(2); } }));
    const k = rows.length; put(line(t('kidProfile'), p.kid ? tr('Bật', 'On') : tr('Tắt', 'Off'), null, async () => { if (!(await guard())) return; p.kid = !p.kid; save(); void sendMaxAge(p); again(k); }));
    if (p.kid) put(line(t('kidAge'), t(p.kidMaxAge <= 7 ? 'age7' : p.kidMaxAge <= 12 ? 'age12' : 'age16'), null, async () => { if (!(await guard())) return; p.kidMaxAge = p.kidMaxAge <= 7 ? 12 : p.kidMaxAge <= 12 ? 16 : 7; save(); void sendMaxAge(p); again(k + 1); }));
    if (state.profiles.length > 1) { const d = rows.length; put(line(t('deleteProfile'), sure ? tr('Bấm OK lần nữa để xoá', 'Press OK again to delete') : null, t('deleteProfileNote'), async () => { if (!sure) { sure = 1; again(d); return; } if (!(await guard())) return; const mine = state.currentID === p.id; await deleteProfile(p.id).catch(() => toast(t('errGeneric'))); if (mine) location.reload(); else end(); })); }
    if (fromPicker) put(line(t('signOut'), sb.email(), null, async () => { await sb.signOut(); location.reload(); }));
    focus(rows[Math.min(keep, rows.length - 1)]);
  }
  stage().appendChild(el); pushLayer(layer); draw();
}
export function pickLanguage(cur: string, ok: (code: string) => void) {
  const box = h('div.scroll'), el = h('div.layer.scrim', h('div.side', h('h2', t('language')), box)), layer: Layer = { el, back: () => popLayer(layer) }; let start: HTMLElement | null = null;
  for (const l of LANGS) { const r = line(l.name, l.code === cur ? '✓' : null, null, () => { popLayer(layer); ok(l.code); }); box.appendChild(r); if (l.code === cur) start = r; }
  stage().appendChild(el); pushLayer(layer); focus(start ?? firstIn(box));
}
/** Profiles of the account; keeps asking while the network is down instead of showing an empty picker. */
/** `early` = the account was already asked for while the intro played. */
export async function loadAccount(early?: Promise<unknown> | null): Promise<boolean> {
  const el = h('div.layer.bg', h('div.center', spinner())), layer: Layer = { el, back: confirmExit }; stage().appendChild(el); pushLayer(layer);
  for (let i = 0; ; i++) {
    try { await (!i && early ? early : pull()); void snapshot(); void sb.deviceHello(); popLayer(layer); return true; }
    catch (e) {
      if (!sb.signedIn()) { popLayer(layer); return false; }
      if (i === 1) { const c = el.firstChild as HTMLElement; clear(c); c.appendChild(h('div', t('errNetwork'))); const b = button(tr('Thử lại', 'Try again'), null, () => { wake(); }); c.appendChild(b); focus(b); }
      await new Promise<void>((r) => { wake = r; setTimeout(r, i < 1 ? 1500 : 8000); });
    }
  }
}
let wake = () => {};
export { setLang, deviceLang, imdbOf, metahub };
