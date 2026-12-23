import { lang } from '@web/i18n';
export const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
type Kid = Node | string | null | undefined | false;
/** h('div.a.b', 'text', child…) */
export function h(sel: string, ...kids: Kid[]): HTMLElement {
  const [tag, ...cls] = sel.split('.');
  const e = document.createElement(tag || 'div'); if (cls.length) e.className = cls.join(' ');
  add(e, ...kids); return e;
}
export function add(e: HTMLElement, ...kids: Kid[]) { for (const k of kids) if (k) e.appendChild(typeof k === 'string' ? document.createTextNode(k) : k); return e; }
export function clear(e: HTMLElement) { while (e.firstChild) e.removeChild(e.firstChild); return e; }
export function css(e: HTMLElement, s: Partial<CSSStyleDeclaration>) { Object.assign(e.style, s); return e; }
export function icon(name: keyof typeof ICONS, cls = ''): HTMLElement { const s = document.createElement('i'); s.className = 'ic ' + cls; s.innerHTML = `<svg viewBox="0 0 24 24">${ICONS[name]}</svg>`; return s; }
const f = (d: string) => `<path fill="currentColor" stroke="none" d="${d}"/>`, l = (d: string) => `<path d="${d}"/>`;
const ICONS = {
  search: '<circle cx="11" cy="11" r="7"/><path d="M21 21l-4.5-4.5"/>', home: l('M3 11l9-8 9 8v10h-6v-7H9v7H3z'),
  film: l('M4 4h16v16H4zM8 4v16M16 4v16M4 9h4M4 15h4M16 9h4M16 15h4'), tv: l('M3 6h18v12H3zM8 21h8'), list: l('M6 3h12v18l-6-4-6 4z'),
  gear: '<circle cx="12" cy="12" r="3"/><path d="M19 12a7 7 0 0 0-.1-1.2l2-1.6-2-3.4-2.4 1a7 7 0 0 0-2-1.2L14 3h-4l-.5 2.6a7 7 0 0 0-2 1.2l-2.4-1-2 3.4 2 1.6a7 7 0 0 0 0 2.4l-2 1.6 2 3.4 2.4-1a7 7 0 0 0 2 1.2L10 21h4l.5-2.6a7 7 0 0 0 2-1.2l2.4 1 2-3.4-2-1.6c.1-.4.1-.8.1-1.2z"/>',
  play: f('M7 4l13 8-13 8z'), pause: f('M6 4h4v16H6zM14 4h4v16h-4z'), info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/>',
  plus: l('M12 5v14M5 12h14'), minus: l('M5 12h14'), check: l('M5 12l5 5 9-10'), restart: l('M4 12a8 8 0 1 0 3-6.2M4 4v4h4'), trailer: l('M3 7h13v10H3zM16 10l5-3v10l-5-3'),
  down: l('M7 13V4H4v9zM7 13l4 8a2 2 0 0 0 2-2v-4h5.5a2 2 0 0 0 2-2.3L19.3 6.2a2 2 0 0 0-2-1.7H7'), up: l('M7 11v9H4v-9zM7 11l4-8a2 2 0 0 1 2 2v4h5.5a2 2 0 0 1 2 2.3l-1.2 6.5a2 2 0 0 1-2 1.7H7'),
  love: l('M12 21s-8-5.5-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 10c0 5.5-8 11-8 11z'), lock: l('M6 11h12v10H6zM8 11V8a4 4 0 0 1 8 0v3'), pencil: l('M4 20l1-4L16 5l3 3L8 19z'),
  back: l('M20 5H9l-7 7 7 7h11zM12 9l5 6M17 9l-5 6'), space: l('M4 10v5h16v-5'), next: f('M5 4l11 8-11 8zM17 4h3v16h-3z'), cc: l('M3 5h18v14H3zM10 10a2.5 2.5 0 1 0 0 4M17 10a2.5 2.5 0 1 0 0 4'),
  audio: l('M4 9v6h4l5 4V5L8 9zM16 9a4 4 0 0 1 0 6M18.5 6.5a8 8 0 0 1 0 11'), cloud: l('M7 18a4 4 0 0 1 0-8 6 6 0 0 1 11-1 4.5 4.5 0 0 1 0 9z'), speed: l('M4 17a9 9 0 1 1 16 0M12 14l4-5'),
  fill: l('M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5'), layers: l('M12 3l9 5-9 5-9-5zM3 13l9 5 9-5'), exit: l('M14 4H5v16h9M10 12h11M17 8l4 4-4 4'), ff: f('M3 5l9 7-9 7zM12 5l9 7-9 7z'), rew: f('M21 5l-9 7 9 7zM12 5l-9 7 9 7z'),
};
export const spinner = (cls = '') => h('div.spin' + (cls ? '.' + cls : ''));
/** Image that fades in once decoded; falls back to `fb`, then disappears (the name under it stays). */
export function img(src: string | null | undefined, cls = '', fb?: string | null): HTMLImageElement {
  const e = document.createElement('img'); e.className = cls; e.alt = '';
  let list = [src, fb].filter((x): x is string => !!x).map((u) => u.replace(/^http:/, 'https:'));
  e.onload = () => e.classList.add('ld');
  e.onerror = () => { list = list.slice(1); if (list[0]) e.src = list[0]; else e.remove(); };
  if (list[0]) e.src = list[0]; return e;
}
export const clock = (s: number) => { const v = Math.max(0, Math.floor(s || 0)), p = (n: number) => String(n).padStart(2, '0'); return v >= 3600 ? `${Math.floor(v / 3600)}:${p(Math.floor(v / 60) % 60)}:${p(v % 60)}` : `${Math.floor(v / 60)}:${p(v % 60)}`; };
export const avatar = (i: number) => `mascots/m${(((i - 12) % 16) + 16) % 16}.jpg`;
let toastTimer = 0;
export function toast(msg: string) {
  let t = document.getElementById('tvtoast'); if (!t) { t = h('div'); t.id = 'tvtoast'; document.getElementById('stage')!.appendChild(t); }
  t.textContent = msg; t.classList.add('on'); clearTimeout(toastTimer); toastTimer = window.setTimeout(() => t!.classList.remove('on'), 3500);
}
