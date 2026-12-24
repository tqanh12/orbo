// Casting from the film screen (iOS: CastingOverlay, CastSheet): the film pauses here and plays on the TV. The connection itself: web/src/desk-cast.ts.
import { h, tr } from '../../tv-common/src/dom';
import { engine } from './engine';
interface Now { m: { id: string; type: string; name: string; poster?: string; background?: string }; vid: string; title: string; sub: { url: string; lang: string; name: string } | null; file: string }
const C = () => (parent as any).__orboCast, now = (): Now | undefined => (window as any).orboNow?.();
const svg = (d: string, fill = false) => { const s = h('i.ic'); s.innerHTML = `<svg viewBox="0 0 24 24" ${fill ? '' : 'style="fill:none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"'}>${d}</svg>`; return s; };
export const GLYPH = '<path d="M3 8V6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-5"/><path d="M3 12a8 8 0 0 1 8 8M3 16a4 4 0 0 1 4 4M3 20h.01"/>';
export const castIcon = () => svg(GLYPH);
let over: HTMLElement | null = null, unwatch: (() => void) | null = null;
export const casting = () => !!over?.isConnected;
/** Esc: the list closes first, then the film screen (the TV plays on). */
export function castBack(): boolean { const b = document.querySelector('.castbox'); if (!b) return false; b.remove(); return true; }

export function castMenu(btn: HTMLElement) {
  if (castBack()) return; const pl = btn.closest('.pl'); if (!pl) return; const box = h('div.castbox'); pl.appendChild(box); box.addEventListener('click', (e) => e.stopPropagation());
  C().list(box, () => box.remove(), () => void begin());
}
/** Sends the film that is open to the chosen TV. */
async function begin() {
  const n = now(), e = engine(), pl = document.querySelector<HTMLElement>('.pl'); if (!n || !e || !pl || !C().tv) return; e.pause(); show(pl, n);
  const bad: string | null = await C().send({ id: n.m.id, type: n.m.type, name: n.m.name, poster: n.m.poster, vid: n.vid, title: n.title, sub: n.sub ?? undefined, url: e.url, mkv: /\.mkv|matroska/i.test(e.url + n.file + e.format), pos: e.position(), dur: e.duration() });
  if (bad) { C().note = bad; draw(); }
}
function show(pl: HTMLElement, n: Now) {
  over?.remove(); unwatch?.(); const b = (d: string, f: () => void, cls = '', fill = false) => { const x = h('div.db' + cls, svg(d, fill)); x.addEventListener('click', f); return x; }, mid = h('div.cmid'), pic = document.createElement('img'); pic.src = n.m.background ?? n.m.poster ?? '';
  const go = h('div.cstop', tr('Dừng truyền, xem tiếp trên máy này', 'Stop casting, continue here')); go.addEventListener('click', () => void home());
  mid.append(svg('<rect x="2.500" y="5" width="19" height="12.500" rx="2"/><path d="M8 21h8"/>'), h('div.tl', n.title), h('div.con'), h('div.cbt', b('<path d="M4 12a8 8 0 1 0 2.600-5.900L4 8.500M4 4v4.500h4.500"/>', () => void C().seek(-10)), b('', () => void C().toggle(), '.big', true), b('<path d="M20 12a8 8 0 1 1-2.600-5.900L20 8.500M20 4v4.500h-4.500"/>', () => void C().seek(10))), h('div.cnote'), go);
  over = h('div.castov', pic, mid); over.addEventListener('click', (e) => e.stopPropagation()); pl.insertBefore(over, pl.querySelector('.dk')); let was = C().tv; pl.classList.add('casting');
  unwatch = C().watch(() => { if (!over?.isConnected) { unwatch?.(); unwatch = null; return; } if (!C().tv && was) { hide(); return; } was = C().tv; draw(); }); draw();
}
function draw() {
  if (!over) return; const c = C(), s = (q: string) => over!.querySelector<HTMLElement>(q)!; s('.con').textContent = `${tr('Đang phát trên', 'Playing on')} ${c.tv?.name ?? 'TV'}`; s('.cnote').textContent = c.note;
  s('.big').replaceChildren(svg(c.playing ? '<path fill="currentColor" d="M7 5h3.500v14H7zM13.500 5H17v14h-3.500z"/>' : '<path fill="currentColor" d="M8 5v14l11-7z"/>', true));
}
function hide() { over?.remove(); over = null; unwatch?.(); unwatch = null; document.querySelector('.pl')?.classList.remove('casting'); }
/** Back to this computer, at the place the TV had reached. */
async function home() { hide(); const at: number = await C().stop(), e = engine(); if (!e) return; if (at > 1) e.seek(at); e.play(); }

/** A TV was chosen before the film opened: it goes there as soon as its address and subtitle are known. */
export function castOnOpen() {
  if (!C()?.tv) return; const pl = document.querySelector<HTMLElement>('.pl'), t0 = Date.now(); let ready = 0;
  const look = setInterval(() => { const e = engine(), n = now(); if (!pl?.isConnected || !e || !C().tv || Date.now() - t0 > 60_000) { clearInterval(look); return; } if (!e.ready() || !n) return; if (!ready) { ready = Date.now(); e.pause(); } if (n.sub || Date.now() - ready > 4000) { clearInterval(look); void begin(); } }, 150);
}
