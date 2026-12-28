import { esc, avatarChoices, webAvatarUrl } from './util';
import { t, lang } from './i18n';
import type { Meta } from './addons';
import { DESKTOP } from './config';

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
const bundled = (i: number) => (i === ADMIN_AVATAR ? '/mascots/m16.jpg' : `/mascots/m${(((i - 12) % 16) + 16) % 16}.jpg`);
export const avatarUrl = (i: number) => (i < 100 ? bundled(i) : webAvatarUrl(i));
/** The picker sheet: one titled block per group. */
export function pickAvatar(selected: number, admin: boolean, onPick: (id: number) => void) {
  const groups = avatarChoices(lang());
  if (admin) groups.push({ title: '', ids: [ADMIN_AVATAR] });
  const sh = sheet(`<h3>${esc(t('chooseAvatar'))}</h3>${groups.map((g) => `${g.title ? `<h4 style="margin:14px 0 8px">${esc(g.title)}</h4>` : ''}<div style="display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin-bottom:12px">${g.ids.map((id) => `<button data-a="${id}"><img loading="lazy" src="${avatarUrl(id)}" alt="" style="width:100%;aspect-ratio:1;border-radius:50%;border:3px solid ${selected === id ? '#fff' : 'transparent'}"></button>`).join('')}</div>`).join('')}`);
  sh.querySelectorAll<HTMLElement>('[data-a]').forEach((b) => (b.onclick = () => { (sh as any).close(); onPick(+b.dataset.a!); }));
}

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

export function sheet(html: string, onClose?: () => void): HTMLElement {
  const s = document.createElement('div'); s.className = 'scrim';
  s.innerHTML = `<div class="sheet">${html}</div>`;
  const close = () => { s.remove(); onClose?.(); };
  s.addEventListener('click', (e) => { if (e.target === s) close(); });
  (s as any).close = close;
  document.body.appendChild(s); return s;
}
/** Yes/no question. The desktop app draws it itself: the Mac's web view has no confirm() and would always answer "no". */
export function confirmBox(q: string): Promise<boolean> {
  if (!DESKTOP) return Promise.resolve(confirm(q));
  return new Promise((res) => {
    const s = sheet(`<h3>${esc(q)}</h3><div class="extbtns"><button class="cbtn full" id="cb-no">${esc(t('cancel'))}</button><button class="cbtn white full" id="cb-yes">OK</button></div>`, () => res(false));
    s.style.zIndex = '200';
    (s.querySelector('#cb-no') as HTMLElement).onclick = () => (s as any).close(); (s.querySelector('#cb-yes') as HTMLElement).onclick = () => { s.remove(); res(true); };
  });
}
/** iOS PinGate: the account's password shows the PIN. Desktop app only. */
function forgotPin(s: HTMLElement, pin: string) {
  const b = document.createElement('button'); b.type = 'button'; b.className = 'link'; b.id = 'fpin'; b.textContent = t('forgotPin'); s.querySelector('#pe')!.after(b);
  b.onclick = () => {
    const f = document.createElement('form'); f.innerHTML = `<p class="note" style="margin:0 0 12px">${esc(t('forgotPinDesc'))}</p><input class="field" type="password" id="fpw" autocomplete="current-password" placeholder="${esc(t('password'))}"><div class="err" id="fpe"></div><button class="btn">${esc(t('showPin'))}</button>`; b.replaceWith(f);
    const i = f.querySelector<HTMLInputElement>('#fpw')!; i.focus();
    f.onsubmit = async (e) => {
      e.preventDefault(); if (!i.value) return; const go = f.querySelector('button')!; go.disabled = true;
      try { const sb = await import('./supabase'); await sb.signIn(sb.email(), i.value); f.innerHTML = `<p id="pinis" style="text-align:center;font-size:40px;letter-spacing:.3em;margin:6px 0">${esc(pin)}</p>`; s.querySelector<HTMLElement>('#pin')!.focus(); } catch (x) { f.querySelector('#fpe')!.textContent = t((x as { kind?: string }).kind === 'network' ? 'errNetwork' : 'wrongPassword'); go.disabled = false; }
    };
  };
}
export function askPin(expected: string): Promise<boolean> {
  return new Promise((res) => {
    const s = sheet(`<h3>${esc(t('enterPin'))}</h3><input class="field" inputmode="numeric" maxlength="4" type="password" id="pin" style="text-align:center;letter-spacing:.6em;font-size:22px"><div class="err" id="pe"></div>`, () => res(false));
    const inp = s.querySelector('#pin') as HTMLInputElement; inp.focus(); if (DESKTOP) forgotPin(s, expected);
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
