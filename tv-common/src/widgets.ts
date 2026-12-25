import { h, add, icon, img, spinner, css } from './dom';
import { focusable, group, focused, type Dir } from './focus';
import type { Meta } from '@web/addons';
import { pref } from '@web/store';

type IconName = Parameters<typeof icon>[0];
export const button = (label: string, ic: IconName | null, ok: () => void, extra: { focus?: () => void; blur?: () => void } = {}) =>
  focusable(h(label ? 'div.btn' : 'div.btn.round', ic && icon(ic), label && h('span', label)), { ok, ...extra });
/** IMDb score of a title; nothing when it has none or the profile's IMDb switch is off (the phone's `rate_imdb`). */
export const imdb = (m: Meta) => (m.imdbRating && pref('rate_imdb', true) ? h('span.rt', h('span.imdb', 'IMDb'), String(m.imdbRating)) : null);
/** Settings-style row: label, note, value. */
export const line = (label: string, value: string | null, sub: string | null, ok: () => void) =>
  focusable(h('div.sr', h('div', label, sub && h('small', sub)), value !== null && h('em.one', value)), { ok });
/** Row of a player panel: white when chosen, white frame around it when focused. */
export const prow = (label: string, sub: string | null, on: boolean, ok: () => void) => focusable(h('div.pr' + (on ? '.on' : ''), h('div', label, sub && h('small', sub)), on && icon('check')), { ok });
export const switchBox = (on: boolean, ok: () => void) => focusable(h('div.sw' + (on ? '.on' : ''), document.createElement('i')), { ok });
export const metahub = (id: string) => (id.startsWith('tt') ? `https://images.metahub.space/poster/medium/${id.split(':')[0]}/img` : null);
/** Poster; the picture is only asked for when `show()` runs (near the focus). */
export function card(m: Meta, o: { ok: () => void; focus?: () => void; blur?: () => void; badge?: string | null; progress?: number }): HTMLElement & { show: () => void } {
  const e = h('div.card', h('div.nm', m.name)) as HTMLElement & { show: () => void }; let shown = false;
  e.show = () => { if (shown) return; shown = true; const src = m.poster?.replace('/poster/small/', '/poster/medium/'); if (src || metahub(m.id)) e.insertBefore(img(src, '', metahub(m.id)), e.childNodes[1] ?? null); };
  if (o.badge) e.appendChild(h('div.bdg', o.badge)); if (o.progress) { const i = document.createElement('i'); i.style.width = Math.round(o.progress * 100) + '%'; add(e, (() => { const b = h('div.bar'); b.appendChild(i); return b; })()); }
  return focusable(e, { ok: o.ok, focus: o.focus, blur: o.blur });
}
export function busy(e: HTMLElement, on: boolean) { const b = e.querySelector('.busy'); if (on && !b) e.appendChild(h('div.busy', spinner('s'))); else if (!on) b?.remove(); }

/** Horizontal row: the focused card always sits at the same place on the left, the row slides under it (APP_SPEC 16.11). */
export class Rail {
  el: HTMLElement; track = h('div.track'); idx = 0; protected x = 0;
  constructor(cls: string, public cells: HTMLElement[], protected targets: HTMLElement[] = cells, private pad = 80, private ahead = 9, private pivot = false) {
    this.el = h(cls, this.track); cells.forEach((c) => this.track.appendChild(c));
    group(this.track, { enter: () => this.targets[this.idx], move: (d, _c, rep) => this.step(d, rep) }); this.load();
  }
  private step(d: Dir, rep: number): HTMLElement | boolean | undefined {
    if (d === 'up' || d === 'down') return false; const n = this.idx + (d === 'right' ? 1 : -1);
    if (n < 0) return rep ? true : false;   // holding ◀ stops at the first card, a new press leaves the row
    if (n >= this.targets.length) return true; this.go(n); return this.targets[n];
  }
  go(n: number) { this.idx = Math.max(0, Math.min(n, this.targets.length - 1)); const c = this.cells[this.idx]; if (c) { const x = this.pivot ? Math.min(c.offsetLeft - 1920 * 0.3, this.track.scrollWidth - 1920) : c.offsetLeft - this.pad; this.shift(x); } this.load(); }
  protected shift(x: number) { this.x = Math.max(0, x); this.track.style.transform = `translate3d(${-this.x}px,0,0)`; }
  /** Left edge and width of card i in the row. */
  protected place(i: number): [number, number] { const c = this.cells[i]; return [c.offsetLeft, c.offsetWidth]; }
  /** The row slides just far enough when card i is cut off at a side of the screen. */
  protected fit(i: number, more = 0) { const [l, w] = this.place(i), r = l + w + more, st = document.getElementById('stage')!.getBoundingClientRect(), wide = 1920 - (this.el.getBoundingClientRect().left - st.left) / (st.width / 1920 || 1); if (l < this.x) this.shift(l - this.pad); else if (r > this.x + wide) this.shift(r + this.pad - wide); }
  /** Pointer focus on another card: remember it; the row stays under the pointer unless the card is cut off. */
  touch(e: HTMLElement) { const i = this.targets.indexOf(e); if (i >= 0) { this.idx = i; this.fit(i); this.load(); } }
  load() { for (let i = Math.max(0, this.idx - 3); i <= Math.min(this.targets.length - 1, this.idx + this.ahead); i++) (this.targets[i] as any).show?.(); }
  current() { return this.targets[this.idx]; }
  has() { const f = focused(); return !!f && this.el.contains(f); }
}
export const logoBox = () => h('div.logo');
/** Logo picture, or the title as text when there is none. */
export function setLogo(box: HTMLElement, m: Meta, final: boolean) {
  while (box.firstChild) box.removeChild(box.firstChild);
  if (m.logo) { const i = document.createElement('img'); i.alt = m.name; if ((m as any).logoDark) i.className = 'dk'; i.onerror = () => { i.remove(); box.appendChild(h('b', m.name)); }; i.src = m.logo; box.appendChild(i); } else if (final) box.appendChild(h('b', m.name));
}
export { css };
