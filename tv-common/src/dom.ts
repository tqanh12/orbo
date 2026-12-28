import { lang } from '@web/i18n';
import { webAvatarUrl } from '@web/util';
export const ADMIN_AVATAR = 28;   // as in web/src/ui.ts, which the desktop player's build (window.__orbo) does not carry
import { ICONS } from './icons';
import { DE } from './de';
/** Texts outside the shared tables. German comes from de.ts; texts with a value in them pass it themselves. Other languages read English. */
export const tr = (vi: string, en: string, de?: string) => { const l = lang(); return l === 'vi' ? vi : l === 'de' ? de ?? DE[en] ?? en : en; };
/** "3 seasons": the shared tables only have the word for one. */
const SEASONS: Record<string, string[]> = { en: ['season', 'seasons'], vi: ['mùa'], de: ['Staffel', 'Staffeln'], fr: ['saison', 'saisons'], es: ['temporada', 'temporadas'], it: ['stagione', 'stagioni'], pt: ['temporada', 'temporadas'], nl: ['seizoen', 'seizoenen'], pl: ['sezon', 'sezony', 'sezonów'], tr: ['sezon'], ru: ['сезон', 'сезона', 'сезонов'], ja: ['シーズン'], ko: ['시즌'], zh: ['季'], th: ['ซีซัน'], id: ['musim'], ar: ['موسم', 'مواسم', 'موسمًا'], hi: ['सीज़न'] };
export function seasonCount(n: number): string {
  const l = lang(), w = SEASONS[l] ?? SEASONS.en, d = n % 10, teen = n % 100 > 10 && n % 100 < 20;
  const i = l === 'ru' ? (teen || d > 4 || !d ? 2 : d === 1 ? 0 : 1) : l === 'pl' ? (n === 1 ? 0 : !teen && d > 1 && d < 5 ? 1 : 2) : l === 'ar' ? (n === 1 ? 0 : n < 11 ? 1 : 2) : n === 1 ? 0 : 1;
  return `${n} ${w[Math.min(i, w.length - 1)]}`;
}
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
/** Profile picture. The one of the admin account is a character of someone else: it must not be inside a store package, so it comes from Orbo's own website. */
export const avatar = (i: number, cls = '') => { const own = `mascots/m${(((i - 12) % 16) + 16) % 16}.jpg`; if (i >= 100) return img(webAvatarUrl(i), cls, own); return i === ADMIN_AVATAR ? img('https://orbo-tv.pages.dev/mascots/m16.jpg', cls, own) : img(own, cls); };
let toastTimer = 0;
export function toast(msg: string) {
  let t = document.getElementById('tvtoast'); if (!t) { t = h('div'); t.id = 'tvtoast'; document.getElementById('stage')!.appendChild(t); }
  t.textContent = msg; t.classList.add('on'); clearTimeout(toastTimer); toastTimer = window.setTimeout(() => t!.classList.remove('on'), 3500);
}
