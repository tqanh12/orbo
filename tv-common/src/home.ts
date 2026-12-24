// Home / Movies / Series in the Orbo Spotlight layout (APP_SPEC 16.11): picture and details on top, one catalog row at a time below.
import * as A from '@web/addons';
import { state, pref, type Hist } from '@web/store';
import { top10 } from '@web/top10';
import { kidFilter, kidTopLike } from '@web/kids';
import { filterReleased } from '@web/released';
import { t, lang } from '@web/i18n';
import { syncRows, arrangedKeys, catalogRows } from '@web/rows';
import type { Meta } from '@web/addons';
import { h, clear, tr } from './dom';
import { focus, focused, group, topLayer } from './focus';
import { button, card, busy, Rail, logoBox, setLogo } from './widgets';
import { full, unhidden, yearOf, progress, epNum, imdbOf } from './data';
import { hiddenIds } from '@web/store';
import { trailerURL, topOn, weekTop, PROVIDERS } from './tmdb';
import { openDetail } from './detail';
import { trailersOn } from './platform';
import { continueWatching } from './play';
import { shell, type Page, type Kept, type Spot } from './shell';

export type Kind = 'all' | 'movie' | 'series';
const ROW_H = 417, PIC_H = 651;
const heroMemo = new Map<string, Meta>();
/** Trailers: loaded silently once the focus has rested TRAILER_LOAD ms, picture and sound start together after TRAILER_AT (Cane 24/12). */
export const TRAILER_LOAD = 700, TRAILER_AT = 2000;
/** What a Home page was built from; another value = build it again. */
export const madeOf = (k: Kind) => { const p = state.current!; return JSON.stringify([p.id, lang(), rowKeys(k), kidOpts(), [...hiddenIds()], p.showTypeSuffix]); };
/** A kept page is built again (at the same place) after this long, for new titles. */
export const KEEP_MS = 30 * 60_000;
/** Digits 1 to 10 of fonts/rank.woff2 in em: advance, and where the ink ends on the right. Written down, not measured: before the font has loaded a measurement gives another font's widths, the same for every digit, and the thin 1 stood away from its poster.
 *  The 1 has Android TV's room on its right (0.105 em instead of this font's 0.046), or its stem would be under the poster. */
const ADV = [0.449, 0.599, 0.62, 0.657, 0.6, 0.617, 0.55, 0.614, 0.617, 1.04 - 0.06], INK = [0.344, 0.563, 0.594, 0.641, 0.578, 0.594, 0.531, 0.594, 0.594, 1.015 - 0.03];
export const rankWidth = (n: number) => ADV[n - 1] * 183;
/** Room for the number in Orbo Spotlight (206 px poster): the poster covers 7 % of its own width of every digit (10: 10 %; the thin 1: 2.5 %, the focused poster grows over more of it). */
const rankSlot = (n: number) => Math.round(INK[n - 1] * 183 - 206 * (n >= 10 ? 0.1 : n === 1 ? 0.025 : 0.07));
export const kidOpts = () => { const p = state.current!; return { kid: p.kid, maxAge: p.kidMaxAge ?? 12, onlyReleased: p.onlyReleased === true, hidden: hiddenIds() }; };

/** Picture, logo, facts and trailer of the title the focus is on. */
export class Feature {
  el = h('div.feat.hero'); private pic = h('div.pic', h('div.fade')); private inf = h('div.inf'); private logo = logoBox(); private ml = h('div.ml'); private gen = h('div.gen.one'); private desc = h('div.desc'); private facts = h('div.facts', this.ml, this.gen, this.desc); hb = h('div.hb.btns');
  private seq = 0; private timers: number[] = []; private video: HTMLElement | null = null; m: Meta | null = null; private muted = false; private playing = false; private tseq = 0; private tt: number[] = [];
  constructor() { for (const x of [this.logo, this.facts, this.hb]) this.inf.appendChild(x); this.el.appendChild(this.pic); this.el.appendChild(this.inf); }
  private at(ms: number, f: () => void) { const s = this.seq; this.timers.push(window.setTimeout(() => { if (s === this.seq) f(); }, ms)); }
  /** live: the focus is on this title, so its trailer may come; without it only picture and text (preview from the menu). */
  set(m: Meta, hero: boolean, live = false) {
    this.el.classList.toggle('hero', hero); if (this.m?.id === m.id && this.m.type === m.type) { if (live) this.arm(m); return; } this.stop(); this.m = m; this.text(m, false); this.picture(m.background);
    this.at(350, () => { const s = this.seq; void full(m).then((f) => { if (s !== this.seq) return; this.text(f, true); if (f.background && !m.background) this.picture(f.background); }); }); if (live) this.arm(m);
  }
  private text(m: Meta, final: boolean) {
    setLogo(this.logo, m, final); clear(this.ml); const y = yearOf(m); if (y) this.ml.appendChild(h('span', y)); if (m.runtime) this.ml.appendChild(h('span', m.runtime)); if (m.imdbRating) this.ml.appendChild(h('span.rt', h('span.imdb', 'IMDb'), String(m.imdbRating)));
    this.gen.textContent = (m.genres ?? []).slice(0, 3).join(' · '); this.desc.textContent = m.description ?? ''; this.drop();
  }
  /** How far the logo glides down when the text under it goes away: the text's real height. */
  private drop() { this.el.style.setProperty('--drop', this.facts.offsetHeight + 12 + 'px'); }
  private picture(src?: string) {
    const olds = Array.from(this.pic.querySelectorAll('img')); const out = () => olds.forEach((o) => { o.classList.remove('on'); setTimeout(() => o.remove(), 520); }); if (!src) { out(); return; }
    const s = this.seq, i = new Image(); i.onload = () => { if (s !== this.seq) return; this.pic.insertBefore(i, this.pic.lastChild); requestAnimationFrame(() => requestAnimationFrame(() => i.classList.add('on'))); out(); }; i.onerror = out; i.src = src;
  }
  /** Trailer in the picture's place (once per stay on the title), summary gone 3.5 s later. */
  private arm(m: Meta) {
    if (!trailersOn() || this.muted || this.playing) return; this.playing = true; const t0 = Date.now(), s = this.tseq, at = (ms: number, f: () => void) => { this.tt.push(window.setTimeout(() => { if (s === this.tseq) f(); }, ms)); };
    at(TRAILER_LOAD, () => { void trailerURL(imdbOf(m.id)).then((u) => {
      if (!u || s !== this.tseq || this.muted) return; const v = document.createElement('video'), box = h('div.trl', v, h('div.fade')); this.video = box; v.preload = 'auto'; v.src = u;
      const end = () => { if (s !== this.tseq) return; box.classList.remove('on'); this.el.classList.remove('playing', 'nodesc'); setTimeout(() => this.free(box, v), 700); };
      v.onloadedmetadata = () => { box.style.width = Math.min(1688, Math.round(PIC_H * (v.videoWidth || 16) / (v.videoHeight || 9))) + 'px'; };
      v.onplaying = () => { v.onplaying = null; box.classList.add('on'); this.el.classList.add('playing'); at(3500, () => { this.drop(); this.el.classList.add('nodesc'); }); }; v.onended = v.onerror = end;
      this.el.insertBefore(box, this.inf); at(Math.max(0, TRAILER_AT - (Date.now() - t0)), () => { v.play()?.catch?.(end); });
    }); });
  }
  private free(box: HTMLElement, v: HTMLVideoElement) { v.onended = v.onerror = v.onplaying = null; v.pause(); v.removeAttribute('src'); v.load(); box.remove(); }
  stop() { this.seq++; this.timers.forEach(clearTimeout); this.timers = []; this.calm(); }
  /** Trailer off; picture and text stay. */
  calm() { this.tseq++; this.tt.forEach(clearTimeout); this.tt = []; this.playing = false; this.el.classList.remove('playing', 'nodesc'); const b = this.video; this.video = null; if (b) this.free(b, b.querySelector('video')!); }
  hush() { this.muted = true; const m = this.m; this.stop(); this.m = null; if (m) this.keep = m; } private keep: Meta | null = null;
  wake() { this.muted = false; const m = this.keep; this.keep = null; if (m && !this.m) { const hero = this.el.classList.contains('hero'); this.set(m, hero); } }
}

/** Home rows of the profile for this page, in the profile's order. */
export function rowKeys(k: Kind): string[] {
  const p = state.current!, ty = new Map(catalogRows().map((x) => [x.key, x.c.type]));
  return arrangedKeys(p, syncRows(p).filter((x) => x.on).map((x) => x.key)).filter((x) => (k === 'all' ? true : x === 'continue' ? false : x === 'topMovies' || x === 'netflixMovies' ? k === 'movie' : x === 'topSeries' || x === 'netflixSeries' ? k === 'series' : x.startsWith('prov:') || ty.get(x) === k));
}
/** Play on the big title: goes on where the profile stopped, else its page opens and starts by itself. */
export function playNow(m: Meta) { const x = state.current?.history?.find((y) => y.imdb === imdbOf(m.id) && !y.completed && progress(y) < 0.95); if (x && x.position > 30) void continueWatching(x, m); else openDetail(m, { autoPlay: true }); }
/** Title and films of one Home row (both layouts); null = leave the row out. */
export async function rowData(key: string): Promise<{ title: string; metas: Meta[]; hist?: Hist[] } | null> {
  const p = state.current!, o = kidOpts();
  if (key === 'continue') { const seen = new Set<string>(), hist = unhidden((p.history ?? []).map((x) => ({ ...x, id: x.imdb }))).filter((x) => !x.completed && progress(x) > 0.02 && progress(x) < 0.95 && !seen.has(x.imdb) && !!seen.add(x.imdb)).slice(0, 15); return { title: t('history'), hist, metas: hist.map((x) => ({ id: x.imdb, type: x.type, name: x.name, poster: x.poster ?? undefined })) }; }
  if (key === 'topMovies' || key === 'topSeries') { const s = key === 'topSeries'; return { title: p.kid ? (s ? tr('Top 10 series cho bé', 'Top 10 series for kids') : tr('Top 10 phim cho bé', 'Top 10 movies for kids')) : t(s ? 'top10SeriesToday' : 'top10MoviesToday'), metas: (await top10(s ? 'tv' : 'movie', o)).slice(0, 10) }; }
  if (key === 'netflixMovies' || key === 'netflixSeries' || key.startsWith('prov:')) { if (p.kid) return null; const s = key === 'netflixSeries', pv = PROVIDERS[key.slice(5)]; if (key.startsWith('prov:') && !pv) return null; let l = unhidden(pv ? await topOn(key.slice(5)) : await weekTop(s)); if (p.onlyReleased) l = await filterReleased(l); return { title: pv ? t('topOn').replace('%@', pv) : t(s ? 'top10Series' : 'top10Movies'), metas: l.slice(0, 10) }; }
  const c = catalogRows().find((x) => x.key === key); if (!c) return null; const title = (c.c.name ?? c.c.id) + (p.showTypeSuffix ? ' – ' + t(c.c.type === 'series' ? 'series' : 'films') : ''); if (p.kid && kidTopLike(title + ' ' + c.c.id)) return null;
  let raw = await A.catalog(c.a, c.c); if (raw.length && raw.length < 24) { const more = await A.catalog(c.a, c.c, { skip: raw.length }).catch(() => [] as Meta[]); raw = [...raw, ...more.filter((n) => !raw.some((x) => x.id === n.id))]; } let l = unhidden(raw.filter((m) => m.poster)); if (p.onlyReleased) l = await filterReleased(l); if (p.kid) l = await kidFilter(l, o.maxAge); return l.length >= 5 ? { title, metas: l } : null;
}

/** Order and progress of a Continue row. */
export const sigOf = (h?: Hist[]) => JSON.stringify(h?.map((x) => [x.videoID, Math.round(progress(x) * 100)]));
interface Row { sig?: string; key: string; rail: Rail; metas: Meta[]; el: HTMLElement }
export class Home implements Page {
  el = h('div.page'); private feat = new Feature(); private inner = h('div.in'); private rows: Row[] = []; private r = -1; private keys: string[] = []; private at = 0; private loading = false; private dead = false; private hero: Meta | null = null; private playB: HTMLElement; private infoB: HTMLElement; private wantEnter = false; private retry: HTMLElement | null = null; private spinner = h('div.center', h('div.spin')); private made: string; private born = Date.now();
  constructor(private kind: Kind, private left: Spot | null = null) {
    this.made = madeOf(kind); this.playB = button(t('play'), 'play', () => this.hero && playNow(this.hero), { focus: () => this.toHero() }); this.infoB = button(tr('Thông tin', 'More info'), null, () => this.hero && openDetail(this.hero), { focus: () => this.toHero() });
    [this.playB, this.infoB].forEach((b) => b.classList.add('pill')); this.feat.hb.appendChild(this.playB); this.feat.hb.appendChild(this.infoB); const box = h('div.rows', this.inner); this.el.appendChild(this.feat.el); this.el.appendChild(box); this.el.appendChild(this.spinner);
    group(this.feat.hb, { enter: () => this.playB, move: (d, cur) => { if (d === 'right') return cur === this.playB ? this.infoB : true; if (d === 'left') return cur === this.infoB ? this.playB : false; if (d === 'up') return true; return this.rows.length ? this.cell(0) : true; } });
    group(this.inner, { enter: () => this.cell(Math.max(0, this.r)), move: (d) => { if (d === 'left') return false; if (d === 'right') return true; if (d === 'up') return this.r > 0 ? this.cell(this.r - 1) : this.hero ? this.playB : true; void this.fill(this.r + 5); return this.r + 1 < this.rows.length ? this.cell(this.r + 1) : true; } });
    void this.start();
  }
  private cell(r: number): HTMLElement { this.showRow(r); return this.rows[r].rail.current(); }
  private toHero() { this.r = -1; this.inner.style.transform = 'translate3d(0,0,0)'; this.near(0); if (this.hero) this.feat.set(this.hero, true, true); }
  private near(r: number) { this.rows.forEach((x, i) => x.el.classList.toggle('near', Math.abs(i - r) <= 1)); }
  private showRow(r: number) { this.near(r); const x = this.rows[r]; if (x) x.rail.go(x.rail.idx); }
  private onCard(row: Row, m: Meta) { const r = this.rows.indexOf(row); if (r < 0) return; if (r !== this.r) { this.r = r; this.inner.style.transform = `translate3d(0,${-r * ROW_H}px,0)`; this.near(r); void this.fill(r + 5); } this.feat.set(m, false, true); }

  private async start() {
    const p = state.current!, k = this.kind; this.keys = rowKeys(k);
    const hk = `${p.id}|${k}|${lang()}`; this.hero = heroMemo.get(hk) ?? null; if (this.hero && !unhidden([this.hero]).length) this.hero = null;
    if (!this.hero) { const o = kidOpts(), l = (await Promise.all([k !== 'series' ? top10('movie', o) : [], k !== 'movie' ? top10('tv', o) : []].map((x) => Promise.resolve(x).catch(() => [])))).flat(); const pool = unhidden(l.filter((m) => m.background)); this.hero = pool[Math.floor(Math.random() * pool.length)] ?? null; }
    if (this.dead) return; if (this.hero) { heroMemo.set(hk, this.hero); if (!this.left) { this.feat.set(this.hero, true); this.spinner.remove(); if (this.wantEnter) this.enter(false); } }
    await this.fill(4); if (this.left) await this.goBack(); if (this.dead) return; this.spinner.remove();
    if (!this.hero && this.rows[0]) { this.hero = this.rows[0].metas[0]; heroMemo.set(hk, this.hero); if (this.r < 0) this.feat.set(this.hero, true); }
    if (this.wantEnter) this.enter(false); if (!this.rows.length && !this.hero) { const b = button(tr('Thử lại', 'Try again'), null, () => shell?.rebuild(true)); this.retry = b; this.el.appendChild(h('div.center', h('div', t('errNetwork')), b)); if (this.wantEnter) { this.wantEnter = false; if (!shell?.menuFocused()) focus(b); } }
  }
  /** The page was built again: back to the row and title it was left on. */
  private async goBack() {
    const b = this.left!; if (this.keys.includes(b.key)) while (!this.dead && !this.rows.some((x) => x.key === b.key) && this.at < this.keys.length) { const n = this.at; await this.fill(this.rows.length + 1); if (this.at === n) await new Promise((r) => setTimeout(r, 50)); }
    this.left = null; if (this.dead) return; const r = this.rows.findIndex((x) => x.key === b.key), f = focused(); if (r < 0 || (f && this.el.contains(f))) { if (this.hero && r < 0) this.feat.set(this.hero, true); return; }
    const x = this.rows[r], i = x.metas.findIndex((m) => m.id === b.id); this.r = r; x.rail.go(i < 0 ? b.idx : i); this.inner.style.transform = `translate3d(0,${-r * ROW_H}px,0)`; this.near(r); this.feat.set(x.metas[x.rail.idx], false); void this.fill(r + 5);
  }
  /** Loads rows in order until `n` exist (3 requests at a time); short catalogs are left out. */
  private async fill(n: number) {
    if (this.loading || this.dead) return; this.loading = true;
    try { while (this.rows.length < n && this.at < this.keys.length && !this.dead) { const part = this.keys.slice(this.at, this.at + 3); this.at += part.length; const got = await Promise.all(part.map((k) => rowData(k).catch(() => null))); if (this.dead) return; part.forEach((k, i) => { const g = got[i]; if (g && g.metas.length) this.add(k, g.title, g.metas, g.hist); }); } } finally { this.loading = false; }
    this.near(Math.max(0, this.r));
  }
  private add(key: string, title: string, metas: Meta[], hist?: Hist[]) {
    const ranked = /^(top|netflix|prov:)/.test(key), targets: HTMLElement[] = [], row = { key, metas, sig: sigOf(hist) } as Row;
    const cells = metas.map((m, i) => {
      const x = hist?.[i], n = x && epNum(x.videoID), c = card(m, { focus: () => { row.rail.touch(c); this.onCard(row, m); }, ok: () => { if (!x) { openDetail(m); return; } if (c.querySelector('.busy')) return; busy(c, true); void continueWatching(x, m).then(() => busy(c, false)); }, badge: n ? `S${n[0]} E${n[1]}` : null, progress: x ? progress(x) : 0 }); targets.push(c);
      return ranked ? h('div.rk' + (i >= 9 ? '.two' : ''), h('div.n', h('span', String(i + 1))), c) : c;
    });
    row.rail = new Rail('div', cells, targets, 80); row.el = h('div.row', h('h3', title), row.rail.el); this.rows.push(row); this.inner.appendChild(row.el); if (ranked) row.el.querySelectorAll<HTMLElement>('.rk .n').forEach((n, i) => { n.style.width = rankSlot(i + 1) + 'px'; });
  }
  enter(top: boolean) {
    const f = focused(), free = !f || !f.isConnected || !!shell?.menuFocused(); if (shell && topLayer() !== shell.layer) return; if (this.left) { this.wantEnter = true; return; }
    if (!top && this.r >= 0 && this.rows[this.r]) { this.wantEnter = false; if (free) focus(this.cell(this.r)); return; } if (this.retry) { focus(this.retry); return; } if (!this.hero && !this.rows.length) { this.wantEnter = true; return; } this.wantEnter = false;
    if (top) this.rows.forEach((x) => { if (x.rail.idx) x.rail.go(0); }); if (free || top) focus(this.hero ? this.playB : this.cell(0));
  }
  pause() { this.feat.hush(); } resume() { this.feat.wake(); this.refreshContinue(); } destroy() { this.dead = true; this.feat.stop(); }
  kept: Kept = { calm: () => this.feat.calm(), hide: () => { this.wantEnter = false; this.feat.calm(); }, show: () => { if (this.r >= 0) this.showRow(this.r); this.refreshContinue(); }, fresh: () => !this.retry && this.made === madeOf(this.kind) && Date.now() - this.born < KEEP_MS, spot: () => { const x = this.rows[this.r]; return x ? { key: x.key, id: x.metas[x.rail.idx].id, idx: x.rail.idx } : this.left; } };
  refresh() { shell?.rebuild(!shell.menuFocused()); }
  /** After a film: the Continue row follows the new progress without rebuilding the page. */
  private refreshContinue() {
    if (this.kind !== 'all' || !this.keys.includes('continue')) return; void rowData('continue').then((g) => {
      if (this.dead || !g) return; const old = this.rows.find((x) => x.key === 'continue'); if ((old && old.sig === sigOf(g.hist)) || (!old && !g.metas.length)) return;
      const inside = !!old && this.rows[this.r] === old && !!focused() && old.el.contains(focused()), i = old ? this.rows.indexOf(old) : 0, id = old?.metas[old.rail.idx]?.id; if (old) { this.rows.splice(i, 1); old.el.remove(); }
      if (g.metas.length) { this.add('continue', g.title, g.metas, g.hist); const x = this.rows.pop()!; this.inner.insertBefore(x.el, this.rows[i]?.el ?? null); this.rows.splice(i, 0, x); const n = g.metas.findIndex((m) => m.id === id); if (n > 0) x.rail.go(n); if (!old && this.r >= i) { this.r++; this.inner.style.transform = `translate3d(0,${-this.r * ROW_H}px,0)`; } } else if (this.r > i) { this.r--; this.inner.style.transform = `translate3d(0,${-this.r * ROW_H}px,0)`; }
      this.near(Math.max(0, this.r)); if (inside) focus(this.rows.length ? this.cell(Math.min(this.r, this.rows.length - 1)) : this.playB);
    });
  }
}
