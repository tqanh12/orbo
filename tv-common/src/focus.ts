// Remote control: keys, layers (page, dialog, player) and focus. One element has the focus (class "foc"); nothing uses the browser's own focus except text fields.
export type Dir = 'left' | 'right' | 'up' | 'down';
export type Key = Dir | 'ok' | 'back' | 'play' | 'pause' | 'playpause' | 'stop' | 'ff' | 'rew' | 'next' | 'prev' | 'del' | 'space' | 'char' | 'other';
export interface KeyInfo { key: Key; char: string; repeat: number; up: boolean; ev: KeyboardEvent }
interface Item { ok?: () => void; /** What a click does where it is not the same as OK (the seek bar). */ click?: (e: MouseEvent) => void; focus?: () => void; blur?: () => void }
export interface Group {
  /** Element that gets the focus when it comes in from outside (fixed entry points). null = this group refuses. */
  enter?: (dir: Dir | null) => HTMLElement | null | undefined;
  /** Own movement: an element to focus, true = handled (stay), false = search outside this group, undefined = normal search. */
  move?: (dir: Dir, cur: HTMLElement, repeat: number) => HTMLElement | boolean | null | undefined;
}
export interface Layer { el: HTMLElement; /** The part the arrows may move in now (an open panel); the rest of the layer is out of reach. */ scope?: () => HTMLElement | null; back?: () => void; key?: (k: KeyInfo) => boolean | void; saved?: HTMLElement | null; paused?: () => void; resumed?: () => void }

const items = new WeakMap<HTMLElement, Item>(), groups = new WeakMap<HTMLElement, Group>();
const layers: Layer[] = [];
let cur: HTMLElement | null = null;
export const focused = () => cur;
export const topLayer = () => layers[layers.length - 1];
export const layerCount = () => layers.length;

export function focusable<T extends HTMLElement>(el: T, it: Item): T { el.classList.add('f'); items.set(el, it); return el; }
export function group<T extends HTMLElement>(el: T, g: Group): T { el.classList.add('g'); groups.set(el, g); return el; }

export function focus(el: HTMLElement | null | undefined, scroll = true): boolean {
  if (!el || !el.isConnected) return false;
  if (el === cur) { if (scroll) reveal(el); return true; } if (!scroll) uncover(el);
  const old = cur; cur = el;
  if (old) { old.classList.remove('foc'); items.get(old)?.blur?.(); }
  el.classList.add('foc'); if (scroll) reveal(el); items.get(el)?.focus?.(); return true;
}
export function dropFocus() { const o = cur; cur = null; if (o) { o.classList.remove('foc'); items.get(o)?.blur?.(); } }

export function pushLayer(l: Layer) { const t = topLayer(); if (t) { t.saved = cur; t.paused?.(); } layers.push(l); dropFocus(); }
export function popLayer(l: Layer) {
  const i = layers.indexOf(l); if (i < 0) return; const top = i === layers.length - 1; layers.splice(i, 1); l.el.remove();
  if (!top) return; dropFocus(); const t = topLayer(); if (!t) return;
  t.resumed?.(); if (!cur) { if (t.saved?.isConnected) focus(t.saved); else focus(firstIn(t.el)); }
}
export function resetLayers() { while (layers.length) layers.pop()!.el.remove(); dropFocus(); }

const visible = (e: HTMLElement) => e.offsetParent !== null || e.offsetWidth > 0;
const all = (root: HTMLElement) => Array.from(root.querySelectorAll<HTMLElement>('.f')).filter(visible);
export const firstIn = (root: HTMLElement): HTMLElement | null => all(root)[0] ?? null;
const groupOf = (e: HTMLElement | null, root: HTMLElement): HTMLElement | null => { let p = e?.parentElement ?? null; while (p && root.contains(p)) { if (groups.has(p)) return p; p = p.parentElement; } return null; };

/** Android TV's rule for every list: the focused item is brought to 30 % of the list's height, as far as the list can scroll. */
export const PIVOT = 0.3;
export function reveal(el: HTMLElement) {
  const box = el.closest<HTMLElement>('.scroll'); if (!box || box.dataset.pin) return; const top = topIn(el, box);
  if (el.closest('[data-head]')) { scrollBox(box, Math.max(0, top + el.offsetHeight + 60 - box.clientHeight)); return; }   // the head of a page is shown whole
  const room = box.clientHeight * (1 - PIVOT), to = Math.max(0, Math.min(box.scrollHeight - box.clientHeight, el.offsetHeight > room && el.offsetHeight <= box.clientHeight ? top + el.offsetHeight - box.clientHeight : top - box.clientHeight * PIVOT));
  scrollBox(box, to);
}
function topIn(el: HTMLElement, box: HTMLElement) { let top = 0, e: HTMLElement | null = el; while (e && e !== box) { top += e.offsetTop; e = e.offsetParent as HTMLElement | null; if (e && !box.contains(e)) { top -= box.offsetTop; break; } } return top; }
/** Pointed at with the Magic Remote / mouse: the list only moves when the item is cut off, and just far enough. */
function uncover(el: HTMLElement) {
  const box = el.closest<HTMLElement>('.scroll'); if (!box || box.dataset.pin || el.offsetHeight > box.clientHeight) return; const top = topIn(el, box), end = top + el.offsetHeight, h = box.clientHeight, max = box.scrollHeight - h;
  if (top < box.scrollTop) scrollBox(box, Math.max(0, top - 40)); else if (end > box.scrollTop + h) scrollBox(box, Math.min(max, end + 40 - h));
}
const anims = new WeakMap<HTMLElement, number>();
export function scrollBox(box: HTMLElement, to: number) {
  const id = (anims.get(box) ?? 0) + 1; anims.set(box, id); const from = box.scrollTop, t0 = performance.now();
  const step = (t: number) => { if (anims.get(box) !== id) return; const k = Math.min(1, (t - t0) / 220); box.scrollTop = from + (to - from) * (1 - Math.pow(1 - k, 3)); if (k < 1) requestAnimationFrame(step); };
  requestAnimationFrame(step);
}

/** Nearest focusable in a direction: small gap ahead first, sideways distance weighs more. */
function nearest(from: DOMRect, list: HTMLElement[], dir: Dir): HTMLElement | null {
  let best: HTMLElement | null = null, bs = Infinity; const hz = dir === 'left' || dir === 'right';
  for (const e of list) {
    const r = e.getBoundingClientRect(); if (!r.width) continue;
    const ahead = dir === 'right' ? r.left - from.right : dir === 'left' ? from.left - r.right : dir === 'down' ? r.top - from.bottom : from.top - r.bottom;
    const c1 = hz ? (r.left + r.right) / 2 - (from.left + from.right) / 2 : (r.top + r.bottom) / 2 - (from.top + from.bottom) / 2;
    if (dir === 'right' || dir === 'down' ? c1 <= 4 : c1 >= -4) continue;
    if (ahead < -(hz ? Math.min(r.width, from.width) : Math.min(r.height, from.height)) * 0.6) continue;
    const gap = hz ? Math.max(0, r.top - from.bottom, from.top - r.bottom) : Math.max(0, r.left - from.right, from.left - r.right);
    const off = hz ? Math.abs((r.top + r.bottom - from.top - from.bottom) / 2) : Math.abs((r.left + r.right - from.left - from.right) / 2);
    const s = Math.max(0, ahead) + gap * 3 + off * 0.3; if (s < bs) { bs = s; best = e; }
  }
  return best;
}
export function move(dir: Dir, repeat = 0): boolean {
  const l = topLayer(); if (!l) return false; const root = l.scope?.() ?? l.el;
  if (!cur || !root.contains(cur) || !cur.isConnected) return focus(firstIn(root));
  const from = cur.getBoundingClientRect(); let scope: HTMLElement = cur, g = groupOf(cur, root);
  while (g) {
    const r = groups.get(g)!.move?.(dir, cur, repeat);
    if (r === true) return true; if (r instanceof HTMLElement) return focus(r);
    if (r !== false) { const n = nearest(from, all(g).filter((e) => e !== cur && !scope.contains(e)), dir); if (n) return enter(n, g, dir); }
    scope = g; g = groupOf(g, root);
  }
  const rest = all(root).filter((e) => !scope.contains(e) && (dir === 'up' || !e.closest('.topbar')));   // the bar of Orbo Cinema is only reached with ▲
  // ◀ from the first card while its row still slides: the card is measured left of the menu, so ask for the menu itself
  const n = nearest(from, rest, dir) ?? (dir === 'left' ? rest.find((e) => e.closest('.menu')) : null); return n ? enter(n, root, dir) : false;
}
/** Coming into groups from outside: the outermost new group decides where the focus lands. */
function enter(n: HTMLElement, root: HTMLElement, dir: Dir): boolean {
  const chain: HTMLElement[] = []; let g = groupOf(n, root); while (g && g !== root && !g.contains(cur)) { chain.unshift(g); g = groupOf(g, root); }
  for (const c of chain) { const en = groups.get(c)!.enter; if (en) { const e = en(dir); if (e === null) return false; if (e) return focus(e); } }
  return focus(n);
}

// ---- keys
const CODES: Record<number, Key> = { 37: 'left', 38: 'up', 39: 'right', 40: 'down', 13: 'ok', 27: 'back', 10009: 'back', 461: 'back', 415: 'play', 19: 'pause', 10252: 'playpause', 179: 'playpause', 413: 'stop', 178: 'stop',
  417: 'ff', 412: 'rew', 425: 'next', 10233: 'next', 176: 'next', 424: 'prev', 10232: 'prev', 177: 'prev', 8: 'del', 32: 'space' };
let held = 0, rep = 0, okTimer = 0;
const typing = () => { const a = document.activeElement; return a instanceof HTMLInputElement ? a : null; };
function info(ev: KeyboardEvent, up: boolean): KeyInfo {
  const key = CODES[ev.keyCode] ?? (/^[a-z0-9]$/i.test(ev.key) ? 'char' : 'other');
  if (!up) { if (held === ev.keyCode) rep++; else { held = ev.keyCode; rep = 0; } } const repeat = rep; if (up) { held = 0; rep = 0; }
  return { key, char: key === 'char' ? ev.key.toLowerCase() : key === 'space' ? ' ' : '', repeat, up, ev };
}
export function initKeys(stage: HTMLElement) {
  addEventListener('keydown', (ev) => {
    document.body.classList.remove('ptr'); const k = info(ev, false), inp = typing(), l = topLayer(); if (!l) return;
    if (inp) {   // a text field: the TV keyboard types; Back / Done leave it
      if (k.key === 'back' || ev.keyCode === 65385) { ev.preventDefault(); inp.blur(); return; }
      if (k.key === 'ok' || ev.keyCode === 65376) { ev.preventDefault(); inp.blur(); move('down'); return; }
      if (k.key === 'up' || k.key === 'down') { ev.preventDefault(); inp.blur(); move(k.key); }
      return;
    }
    if (k.key !== 'other') ev.preventDefault();
    if (l.key?.(k)) return;
    if (k.key === 'left' || k.key === 'right' || k.key === 'up' || k.key === 'down') move(k.key, k.repeat);
    else if (k.key === 'ok') { if (!k.repeat) press(); }
    else if (k.key === 'back' || (k.key === 'del' && !/Tizen|Web0S/i.test(navigator.userAgent))) { if (!k.repeat) l.back?.(); }
  });
  addEventListener('keyup', (ev) => { const k = info(ev, true); if (!typing()) topLayer()?.key?.(k); });
  // LG Magic Remote / mouse: pointing selects, a click is OK unless the item has its own `click`, a click beside an open panel is Back, the wheel is ▲ ▼
  const target = (e: Event) => { const el = (e.target as HTMLElement | null)?.closest?.<HTMLElement>('.f'); const l = topLayer(); return el && l && (l.scope?.() ?? l.el).contains(el) ? el : null; };
  let mx = -1, my = -1;
  stage.addEventListener('mousemove', (e) => { if (Math.abs(e.clientX - mx) + Math.abs(e.clientY - my) < 4) return; mx = e.clientX; my = e.clientY; document.body.classList.add('ptr'); const el = target(e); if (el && el !== cur) focus(el, false); });
  stage.addEventListener('click', (e) => { const el = target(e); if (el) { focus(el, false); const c = items.get(el)?.click; if (c) c(e); else press(); } else if (/\b(shd|scrim)\b/.test((e.target as HTMLElement).className)) topLayer()?.back?.(); });
  let wheelAt = 0; stage.addEventListener('wheel', (e) => { if (Date.now() - wheelAt < 160) return; wheelAt = Date.now(); const k: Dir = e.deltaY > 0 ? 'down' : 'up'; if (!topLayer()?.key?.({ key: k, char: '', repeat: 0, up: false, ev: e as any })) move(k); }, { passive: true });
}
export function press() { if (!cur) return; const e = cur; e.classList.add('dn'); clearTimeout(okTimer); okTimer = window.setTimeout(() => e.classList.remove('dn'), 140); items.get(e)?.ok?.(); }
