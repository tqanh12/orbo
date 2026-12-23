// Search (APP_SPEC 7.2, 16.4): keyboard grid, genres or predictions under it, posters on the right. No search history on TV.
import * as A from '@web/addons';
import { state } from '@web/store';
import { t, lang } from '@web/i18n';
import { top10 } from '@web/top10';
import { kidFilter } from '@web/kids';
import { needsCine, searchCats, searchLang } from '@web/rows';
import type { Meta } from '@web/addons';
import { h, clear, icon, spinner, tr } from './dom';
import { focus, focusable, group, scrollBox, type KeyInfo } from './focus';
import { card } from './widgets';
import { unhidden } from './data';
import { trending } from './tmdb';
import { kidOpts } from './home';
import { openDetail } from './detail';
import type { Page } from './shell';

const GENRES: [string, string, string][] = [['Action', 'Hành động', 'Action'], ['Comedy', 'Hài', 'Comedies'], ['Drama', 'Chính kịch', 'Drama'], ['Thriller', 'Giật gân', 'Thrillers'], ['Horror', 'Kinh dị', 'Horror'], ['Romance', 'Lãng mạn', 'Romance'], ['Sci-Fi', 'Khoa học viễn tưởng', 'Sci-Fi'], ['Fantasy', 'Giả tưởng', 'Fantasy'], ['Crime', 'Hình sự', 'Crime'], ['Mystery', 'Bí ẩn', 'Mystery'], ['Adventure', 'Phiêu lưu', 'Adventure'], ['Animation', 'Hoạt hình', 'Animation'], ['Family', 'Gia đình', 'Kids & Family'], ['Documentary', 'Tài liệu', 'Documentaries']];
const fold = (s: string) => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/đ/g, 'd').trim();
/** Same order as the other platforms: exact name, starts with, has the word, contains; then the IMDb rating. */
export function relevance(name: string, q: string): number { const n = fold(name), s = fold(q); return n === s ? 4 : n.startsWith(s) ? 3 : (' ' + n.replace(/[^\p{L}\p{N}]+/gu, ' ')).includes(' ' + s) ? 2 : n.includes(s) ? 1 : 0; }
const inter = (l: Meta[][]) => { const out: Meta[] = [], seen = new Set<string>(); for (let i = 0; i < Math.max(0, ...l.map((x) => x.length)); i++) for (const x of l) if (x[i] && !seen.has(x[i].id)) { seen.add(x[i].id); out.push(x[i]); } return out; };
export async function searchTitles(q: string): Promise<Meta[]> {
  const p = state.current!, cats = searchCats(p, q).filter((c) => c.on), res = await Promise.all(cats.map((c) => A.catalog(c.a, c.c, { search: q, lang: needsCine(q) ? searchLang(q) : undefined }).catch(() => [] as Meta[])));
  let l = inter(res).filter((m) => m.poster).map((m, i) => ({ m, i, s: relevance(m.name, q) })).sort((a, b) => b.s - a.s || (+(b.m.imdbRating ?? 0) || 0) - (+(a.m.imdbRating ?? 0) || 0) || a.i - b.i).map((x) => x.m); if (p.kid) l = await kidFilter(l, p.kidMaxAge ?? 12); return unhidden(l).slice(0, 80);
}
export class Search implements Page {
  el = h('div.page.srch'); private q = ''; private genre = -1; private seq = 0; private tm = 0; private head = h('div.qh'); private grid = h('div.grid'); private gbox = h('div.scroll', this.grid); private words = h('div.words.scroll'); private keys: HTMLElement[] = []; private lastKey = 0; private rec: Meta[] = [];
  constructor() {
    const kb = h('div.kb'), key = (label: string, ok: () => void, ic?: 'space' | 'back') => { const i = this.keys.length, e = focusable(h('div.key' + (ic ? '.w' : ''), ic ? icon(ic) : label), { ok, focus: () => { this.lastKey = i; } }); this.keys.push(e); kb.appendChild(e); };
    key('', () => this.type(' '), 'space'); key('', () => this.del(), 'back'); for (const c of 'abcdefghijklmnopqrstuvwxyz1234567890') key(c, () => this.type(c));
    group(kb, { enter: () => this.keys[this.lastKey] }); group(this.words, { enter: () => this.words.querySelector<HTMLElement>('.word.sel') ?? this.words.querySelector<HTMLElement>('.word') });
    this.gbox.dataset.pad = '24'; group(this.grid, { enter: () => { const top = this.gbox.scrollTop - 20; return Array.from(this.grid.querySelectorAll<HTMLElement>('.card')).find((c) => c.offsetTop >= top) ?? null; }, move: (d, cur) => { const l = Array.from(this.grid.querySelectorAll<HTMLElement>('.card')); return d === 'down' && !l.some((c) => c.offsetTop > cur.offsetTop + 10) ? true : undefined; } });
    this.el.appendChild(h('div.k', kb, this.words)); this.el.appendChild(h('div.res', this.head, this.gbox)); this.draw(); void this.recommend();
  }
  private async recommend() { const o = kidOpts(); let l = inter(await Promise.all([top10('movie', o).catch(() => []), top10('tv', o).catch(() => [])])); if (!l.length && !o.kid) l = unhidden(await trending()); this.rec = l; if (!this.q.trim() && this.genre < 0) this.posters(l); }
  private type(c: string) { this.q += c; this.genre = -1; this.changed(); } private del() { if (!this.q) return; this.q = this.q.slice(0, -1); this.changed(); }
  private changed() {
    clearTimeout(this.tm); const s = ++this.seq, q = this.q.trim(); this.draw(q.length >= 2); if (!q) { this.posters(this.rec); return; } if (q.length < 2) { this.posters([]); return; }
    this.tm = window.setTimeout(async () => { const l = await searchTitles(q).catch(() => []); if (s !== this.seq) return; this.draw(false, l); this.posters(l); if (!l.length) this.grid.appendChild(h('div.dim', t('noResults'))); }, 450);
  }
  private async pickGenre(i: number) {
    this.genre = i; const s = ++this.seq; this.draw(true); this.words.querySelectorAll<HTMLElement>('.word')[i] && focus(this.words.querySelectorAll<HTMLElement>('.word')[i]); this.posters([]); const p = state.current!;
    let l = inter(await Promise.all(A.CINEMETA_ADDON.catalogs.map((c) => A.catalog(A.CINEMETA_ADDON, c, { genre: GENRES[i][0] }).catch(() => [] as Meta[])))).filter((m) => m.poster); if (p.kid) l = await kidFilter(l, p.kidMaxAge ?? 12); if (s !== this.seq) return; this.draw(false); focus(this.words.querySelectorAll<HTMLElement>('.word')[i]); this.posters(unhidden(l));
  }
  private draw(busy = false, found: Meta[] = []) {
    clear(this.head); const typing = !!this.q.trim(); if (typing) { this.head.appendChild(icon('search')); this.head.appendChild(h('span.one', this.q)); } else this.head.appendChild(h('span', this.genre >= 0 ? GENRES[this.genre][lang() === 'vi' ? 1 : 2] : tr('Đề xuất cho bạn', 'Search suggestions for you'))); if (busy) this.head.appendChild(spinner('s'));
    if (typing && busy) return; clear(this.words); this.words.scrollTop = 0; const w = (label: string, sel: boolean, ok: () => void) => this.words.appendChild(focusable(h('div.word.one' + (sel ? '.sel' : ''), label), { ok }));
    if (typing) { const seen = new Set<string>(); for (const m of found) { const k = m.name.toLowerCase(); if (seen.has(k) || seen.size >= 8) continue; seen.add(k); w(m.name, k === this.q.trim().toLowerCase(), () => { this.q = m.name; this.changed(); focus(this.keys[this.lastKey]); }); } } else GENRES.forEach((g, i) => w(lang() === 'vi' ? g[1] : g[2], i === this.genre, () => void this.pickGenre(i)));
  }
  private posters(l: Meta[]) { clear(this.grid); scrollBox(this.gbox, 0); const cs = l.map((m, i) => card(m, { ok: () => openDetail(m), focus: () => cs.slice(i, i + 16).forEach((x) => x.show()) })); cs.forEach((c, i) => { this.grid.appendChild(c); if (i < 16) c.show(); }); }
  enter(top: boolean) { if (top) this.lastKey = 0; focus(this.keys[this.lastKey]); }
  key(k: KeyInfo) { if (k.up) return; if (k.key === 'char' || k.key === 'space') { this.type(k.char); return true; } if (k.key === 'del' && this.q) { this.del(); return true; } }
  destroy() { this.seq++; clearTimeout(this.tm); }
}
