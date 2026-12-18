import { spring, reduceMotion, liveTranslate, Tracker, rubberband, project } from './motion';
import { esc } from './util';
import { t } from './i18n';
import type { Meta } from './addons';

const svg = (p: string) => `<svg viewBox="0 0 24 24">${p}</svg>`;
export const I = {
  home: svg('<path d="M3 11l9-8 9 8v10a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>'),
  lib: svg('<path d="M4 4h4v16H4zM10 4h4v16h-4zM16 6l4 1-3 13-4-1z"/>'),
  search: svg('<circle cx="11" cy="11" r="7"/><path d="M21 21l-4.3-4.3"/>'),
  user: svg('<circle cx="12" cy="8" r="4"/><path d="M4 21c0-4 4-6 8-6s8 2 8 6"/>'),
  play: '<svg viewBox="0 0 24 24" style="fill:currentColor;stroke:none"><path d="M7 4l13 8-13 8z"/></svg>',
  plus: svg('<path d="M12 5v14M5 12h14"/>'),
  check: svg('<path d="M5 12l5 5 9-10"/>'),
  sort: svg('<path d="M8 4v16M8 4 4.5 7.5M8 4l3.5 3.5M16 20V4m0 16-3.5-3.5M16 20l3.5-3.5"/>'),
  bell: svg('<path d="M6 9a6 6 0 0 1 12 0c0 6 2.5 7.5 2.5 7.5h-17S6 15 6 9zM10 20a2 2 0 0 0 4 0"/>'),
  heart: svg('<path d="M12 21s-8-5.5-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 10c0 5.5-8 11-8 11z"/>'),
  back: svg('<path d="M15 5l-7 7 7 7"/>'),
  eye: svg('<path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>'),
  thumbUp: svg('<path d="M7 11v9H4v-9zM7 11l4-8a2 2 0 0 1 2 2v4h5.5a2 2 0 0 1 2 2.3l-1.2 6.5a2 2 0 0 1-2 1.7H7"/>'),
  thumbDown: svg('<path d="M7 13V4H4v9zM7 13l4 8a2 2 0 0 0 2-2v-4h5.5a2 2 0 0 0 2-2.3L19.3 6.2a2 2 0 0 0-2-1.7H7"/>'),
  star: svg('<path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1L3.2 9.5l6.1-.9z"/>'),
  up: svg('<path d="M7 11l5-6 5 6M12 5v14"/>'),
  down: svg('<path d="M17 13l-5 6-5-6M12 19V5"/>'),
  gear: svg('<circle cx="12" cy="12" r="3"/><path d="M19 12a7 7 0 0 0-.1-1.2l2-1.6-2-3.4-2.4 1a7 7 0 0 0-2-1.2L14 3h-4l-.5 2.6a7 7 0 0 0-2 1.2l-2.4-1-2 3.4 2 1.6A7 7 0 0 0 5 12c0 .4 0 .8.1 1.2l-2 1.6 2 3.4 2.4-1a7 7 0 0 0 2 1.2L10 21h4l.5-2.6a7 7 0 0 0 2-1.2l2.4 1 2-3.4-2-1.6c.1-.4.1-.8.1-1.2z"/>'),
};

export const imgUrl = (u?: string | null) => (u ? u.replace(/^http:/, 'https:') : '');
export const thumb = (u?: string | null) => imgUrl(u).replace(/\/poster\/(big|large|medium)\//, '/poster/small/');
export const ADMIN_AVATAR = 28; // admin-only picture (m16.jpg), offered only to the admin account
const ADMIN_HASH = '16b5f3a1f6daac1eb30349326f7408807f995c94d3763651055af909d34e0c21';
export async function isAdmin(email: string): Promise<boolean> {
  if (!email || !crypto?.subtle) return false;
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode('orbo-admin:' + email.toLowerCase()));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('') === ADMIN_HASH;
}
export const avatarUrl = (i: number) => (i === ADMIN_AVATAR ? '/mascots/m16.jpg' : `/mascots/m${(((i - 12) % 16) + 16) % 16}.jpg`);

export function posterCard(m: { id: string; type: string; name: string; poster?: string | null }, extra = '', rank?: number): string {
  const href = `#/title/${m.type}/${encodeURIComponent(m.id)}`;
  return `<a class="card-p" href="${href}" data-id="${esc(m.id)}" data-type="${esc(m.type)}" data-name="${esc(m.name)}" data-poster="${esc(m.poster ?? '')}">${(() => { const imdb = /^tt\d+/.test(m.id) ? m.id.split(':')[0] : ''; const fb = imdb ? `https://images.metahub.space/poster/medium/${imdb}/img` : ''; const src = m.poster ? thumb(m.poster) : fb; return src ? `<img loading="lazy" decoding="async" src="${esc(src)}" alt="" onload="this.classList.add('ld');this.parentNode.classList.add('has')" onerror="${fb ? `if(!this.dataset.fb&&this.src!=='${fb}'){this.dataset.fb=1;this.src='${fb}'}else{this.remove()}` : 'this.remove()'}">` : ''; })()}<span class="nm">${esc(m.name)}</span>${extra}</a>`;
}
export function rowHTML(title: string, metas: Meta[], opts: { rank?: boolean } = {}): string {
  if (!metas.length) return '';
  return `<section><h2 class="rowtitle">${esc(title)}</h2><div class="strip">${metas.map((m, i) => opts.rank ? `<div class="tk ${i >= 9 ? 'two' : ''}"><span class="rank">${i + 1}</span>${posterCard(m)}</div>` : posterCard(m)).join('')}</div></section>`;
}
export function skeletonRow(title: string): string {
  return `<section class="lazy"><h2 class="rowtitle">${esc(title)}</h2><div class="strip">${'<div class="card-p skel"></div>'.repeat(8)}</div></section>`;
}
export function sw(on: boolean): string { return `<span class="sw ${on ? 'on' : ''}"></span>`; }

/** Sheets move like the app's: spring in from where they live (bottom sheet from the bottom edge, modal card scales up in place,
 * context menu grows out of the touch point), leave along the same path, and on phones follow the finger 1:1 when dragged down
 * (rubber-band upwards, flick velocity projected to decide close vs. snap back, velocity handed to the spring). APP_SPEC 1.3.1. */
export function sheet(html: string, onClose?: () => void): HTMLElement {
  const s = document.createElement('div'); s.className = 'scrim';
  s.innerHTML = `<div class="sheet">${html}</div>`;
  const sh = s.firstElementChild as HTMLElement;
  let closing = false;
  const mode = () => (s.classList.contains('cmpop') ? 'pop' : innerWidth >= 700 ? 'card' : 'bottom');
  const anim = (el: HTMLElement, kf: Keyframe[], o: { damping?: number; response?: number; velocity?: number } = {}) => {
    el.getAnimations().forEach((a) => { a.commitStyles?.(); a.cancel(); });
    if (reduceMotion()) return el.animate(kf.map((k) => ({ opacity: k.opacity ?? 1 })), { duration: 200, easing: 'ease', fill: 'forwards' });
    const sp = spring(o); return el.animate(kf, { duration: sp.duration, easing: sp.easing, fill: 'forwards' });
  };
  // the dimming scrim fades its own colour (not its opacity, which would also fade the sheet inside it)
  let rgb = '0,0,0', alpha = 0.55;
  const tint = (p: number) => `rgba(${rgb},${(alpha * Math.max(0, Math.min(1, p))).toFixed(3)})`;
  const scrimIn = (to: number, ms = 220) => { s.getAnimations().forEach((a) => { a.commitStyles?.(); a.cancel(); }); return s.animate([{ backgroundColor: getComputedStyle(s).backgroundColor }, { backgroundColor: tint(to) }], { duration: ms, easing: 'ease-out', fill: 'forwards' }); };
  const open = () => {
    const c = getComputedStyle(s).backgroundColor.match(/[\d.]+/g);
    if (c) { rgb = c.slice(0, 3).join(','); alpha = c[3] !== undefined ? +c[3] : 1; }
    s.style.backgroundColor = tint(0); scrimIn(1);
    const m = mode();
    if (m === 'bottom') anim(sh, [{ transform: `translateY(${sh.offsetHeight + 24}px)` }, { transform: 'translateY(0)' }], { damping: 1, response: 0.38 });
    else if (m === 'card') anim(sh, [{ transform: 'scale(.94)', opacity: 0 }, { transform: 'scale(1)', opacity: 1 }], { damping: 1, response: 0.34 });
    else anim(sh, [{ transform: 'scale(.8)', opacity: 0 }, { transform: 'scale(1)', opacity: 1 }], { damping: 1, response: 0.3 });
  };
  const close = (velocity = 0) => {
    if (closing) return; closing = true; s.classList.add('closing');
    onClose?.();
    const m = mode(); let a: Animation;
    if (m === 'bottom') {
      const y = liveTranslate(sh).y, end = sh.offsetHeight + 24;
      a = anim(sh, [{ transform: `translateY(${y}px)` }, { transform: `translateY(${end}px)` }], { damping: 1, response: 0.32, velocity: velocity / Math.max(1, end - y) });
    } else a = anim(sh, [{ transform: getComputedStyle(sh).transform === 'none' ? 'scale(1)' : getComputedStyle(sh).transform, opacity: getComputedStyle(sh).opacity }, { transform: m === 'pop' ? 'scale(.85)' : 'scale(.96)', opacity: 0 }], { damping: 1, response: 0.24 });
    scrimIn(0, 200);
    const done = () => s.remove();
    a.finished.then(done, done); setTimeout(done, 900);
  };
  s.addEventListener('click', (e) => { if (e.target === s) close(); });
  (s as any).close = () => close();

  // drag down to dismiss (phones, bottom sheet only); scrolling inside the sheet still works until it is at its top
  let sy = 0, sx = 0, base = 0, dragging = false, decided = false; const tr = new Tracker();
  sh.addEventListener('touchstart', (e) => {
    if (closing || mode() !== 'bottom' || e.touches.length > 1) return;
    sx = e.touches[0].clientX; sy = e.touches[0].clientY; decided = false; dragging = false;
  }, { passive: true });
  sh.addEventListener('touchmove', (e) => {
    if (closing || mode() !== 'bottom') return;
    const x = e.touches[0].clientX, y = e.touches[0].clientY, dy = y - sy;
    if (!decided) {
      if (Math.abs(dy) < 10 && Math.abs(x - sx) < 10) return; // hysteresis before committing to a direction
      decided = true;
      const inner = (e.target as HTMLElement).closest('.pickl, .sheet') as HTMLElement | null;
      dragging = dy > 0 && Math.abs(dy) > Math.abs(x - sx) && (!inner || inner.scrollTop <= 0) && sh.scrollTop <= 0;
      if (dragging) { base = liveTranslate(sh).y; [sh, s].forEach((el) => el.getAnimations().forEach((a) => { a.commitStyles?.(); a.cancel(); })); sy = y; }
    }
    if (!dragging) return;
    e.preventDefault(); tr.add(x, y);
    const d = y - sy + base, h = sh.offsetHeight;
    sh.style.transform = `translateY(${d >= 0 ? d : rubberband(d, h)}px)`; // 1:1 down, resistance up
    s.style.backgroundColor = tint(1 - Math.max(0, d) / h);
  }, { passive: false });
  const release = () => {
    if (!dragging) return; dragging = false;
    const v = tr.velocity().y, y = liveTranslate(sh).y, h = sh.offsetHeight;
    if (y + project(v) > h * 0.45) { close(Math.max(0, v)); return; }
    anim(sh, [{ transform: `translateY(${y}px)` }, { transform: 'translateY(0)' }], { damping: y > 0 && v < -300 ? 0.85 : 1, response: 0.32, velocity: y > 0 ? -v / Math.max(1, y) : 0 });
    scrimIn(1, 200);
  };
  sh.addEventListener('touchend', release); sh.addEventListener('touchcancel', release);

  document.body.appendChild(s);
  queueMicrotask(open); // after the caller has added .cmpop / positioned the menu
  return s;
}
export function askPin(expected: string): Promise<boolean> {
  return new Promise((res) => {
    const s = sheet(`<h3>${esc(t('enterPin'))}</h3><input class="field" inputmode="numeric" maxlength="4" type="password" id="pin" style="text-align:center;letter-spacing:.6em;font-size:22px"><div class="err" id="pe"></div>`, () => res(false));
    const inp = s.querySelector('#pin') as HTMLInputElement; inp.focus();
    inp.addEventListener('input', () => {
      if (inp.value.length === 4) { if (inp.value === expected) { s.remove(); res(true); } else { inp.value = ''; (s.querySelector('#pe') as HTMLElement).textContent = t('wrongPin'); } }
    });
  });
}

/** Drag-to-reorder with a ≡ handle (.ahandle). Rows need data-i; window-level pointer listeners so moving the row in the DOM never drops the drag (iOS Safari). done() gets the data-i values in their new order. */
export function makeSortable(list: HTMLElement, rowSel: string, done: (order: number[]) => void) {
  list.querySelectorAll<HTMLElement>('.ahandle').forEach((h) => {
    h.style.touchAction = 'none';
    h.addEventListener('pointerdown', (e: PointerEvent) => {
      e.preventDefault();
      const row = h.closest(rowSel) as HTMLElement; if (!row) return;
      const before = [...list.querySelectorAll<HTMLElement>(rowSel)].map((r) => +r.dataset.i!);
      row.classList.add('drag');
      const mv = (ev: PointerEvent) => {
        ev.preventDefault();
        const rows = [...list.querySelectorAll<HTMLElement>(rowSel)];
        for (const r of rows) {
          if (r === row) continue;
          const b = r.getBoundingClientRect();
          if (ev.clientY > b.top && ev.clientY < b.bottom) { const after = rows.indexOf(r) > rows.indexOf(row); list.insertBefore(row, after ? r.nextSibling : r); break; }
        }
      };
      const up = () => {
        removeEventListener('pointermove', mv); removeEventListener('pointerup', up); removeEventListener('pointercancel', up);
        row.classList.remove('drag');
        const order = [...list.querySelectorAll<HTMLElement>(rowSel)].map((r) => +r.dataset.i!);
        if (order.some((v, k) => v !== before[k])) done(order);
      };
      addEventListener('pointermove', mv, { passive: false }); addEventListener('pointerup', up); addEventListener('pointercancel', up);
    });
  });
}
