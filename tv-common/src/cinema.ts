// Home / Series / Films in the Orbo Cinema layout (APP_SPEC 16.4, 16.8): a big banner, below it rows whose focused title opens into a wide card with its trailer inside.
import { CINESENSE } from '@web/config';
import { state, type Hist } from '@web/store';
import { top10 } from '@web/top10';
import { t, lang } from '@web/i18n';
import { catalogRows } from '@web/rows';
import type { Meta } from '@web/addons';
import { h, clear, img, tr } from './dom';
import { focus, focused, group, topLayer } from './focus';
import { button, card, busy, Rail, logoBox, setLogo } from './widgets';
import { full, unhidden, yearOf, progress, epNum, imdbOf } from './data';
import { trailerURL } from './tmdb';
import { openDetail } from './detail';
import { trailersOn, weak } from './platform';
import { continueWatching } from './play';
import { shell, type Page, type Kept, type Spot } from './shell';
import { rowKeys, rowData, playNow, kidOpts, rankWidth, sigOf, madeOf, KEEP_MS, TRAILER_AT, TRAILER_LOAD, type Kind } from './home';
import { art, place, blurred } from './art';

const HERO_H = 836, HW = 1728, HH = 812, ROW_H = 760, PAD = 96, CARD = 300, WIDE = 800, LEAD = 112;
const heroMemo = new Map<string, Meta>(), rowAt = new Map<string, number>();

/** "Series · Drama · 2023 · 45 min  IMDb 7.8" */
function infoLine(e: HTMLElement, m: Meta) { clear(e); const parts = [m.type === 'series' ? t('series') : tr('Phim', 'Film'), m.genres?.[0], yearOf(m), m.runtime].filter(Boolean); e.appendChild(h('span', parts.join('  ·  '))); if (m.imdbRating) e.appendChild(h('span.rt', h('span.imdb', 'IMDb'), String(m.imdbRating))); }

/** Row whose focused card stays at the same place on the left. Places are counted from closed cards: the open one is always the one at that place. */
class CineRail extends Rail {
  constructor(cells: HTMLElement[], targets: HTMLElement[], private pos: number[], private lead: number, private key: string) { super('div', cells, targets, PAD); }
  protected place(i: number): [number, number] { return [this.pos[i], CARD]; }
  /** Opened by the pointer: the wide card fits on the screen too. */
  widened() { this.fit(this.idx, WIDE * 1.11 - CARD); }
  go(n: number) {
    this.idx = Math.max(0, Math.min(n, this.targets.length - 1)); const w = wide() ? WIDE : CARD, end = this.pos[this.pos.length - 1] + CARD + (w - CARD) + w * 0.11 + 800 - 1920;
    this.shift(Math.min(this.pos[this.idx] - this.lead, end)); rowAt.set(this.key, this.idx); this.load();
  }
}
const wide = () => trailersOn();
interface Row { sig?: string; key: string; rail: CineRail; metas: Meta[]; el: HTMLElement; line: HTMLElement; text: HTMLElement }

export class CineHome implements Page {
  el = h('div.page.cin'); private glow = h('div.glow'); private box = h('div.cbox'); private inner = h('div.cin-in'); private hero = h('div.hc'); private inf = h('div.hi'); private logo = logoBox(); private ml = h('div.il'); private desc = h('div.hd'); private btns = h('div.btns'); private playB: HTMLElement; private infoB: HTMLElement;
  private rows: Row[] = []; private r = -1; private keys: string[] = []; private at = 0; private loading = false; private dead = false; private m: Meta | null = null; private wantEnter = false; private retry: HTMLElement | null = null; private spinner = h('div.center', h('div.spin'));
  private seq = 0; private timers: number[] = []; private vid: HTMLElement | null = null; private open: { c: HTMLElement; wd: HTMLElement } | null = null; private moved = 0; private onCardNow: { row: Row; m: Meta; c: HTMLElement } | null = null; private muted = false; private made: string; private born = Date.now();
  constructor(private kind: Kind, private left: Spot | null = null) {
    this.made = madeOf(kind); this.playB = button(t('play'), 'play', () => this.m && playNow(this.m), { focus: () => this.toHero(), blur: () => this.leaveHero() }); this.infoB = button(tr('Thông tin', 'More info'), null, () => this.m && openDetail(this.m), { focus: () => this.toHero(), blur: () => this.leaveHero() }); this.playB.classList.add('pill', 'pri'); this.infoB.classList.add('pill');
    this.btns.appendChild(this.playB); this.btns.appendChild(this.infoB); for (const x of [this.logo, this.ml, this.desc, this.btns]) this.inf.appendChild(x); this.hero.appendChild(h('div.hs')); this.hero.appendChild(this.inf); this.hero.style.visibility = 'hidden';
    this.inner.appendChild(this.hero); this.box.appendChild(this.inner); for (const x of [this.glow, this.box, this.spinner]) this.el.appendChild(x);
    group(this.btns, { enter: () => this.playB, move: (d, cur) => { if (d === 'right') return cur === this.playB ? this.infoB : true; if (d === 'left') return cur === this.infoB ? this.playB : true; if (d === 'up') return false; return this.rows.length ? this.cell(0) : true; } });
    group(this.inner, { enter: () => (this.r < 0 && this.m ? this.playB : this.cell(Math.max(0, this.r))), move: (d) => { if (d === 'left' || d === 'right') return true; if (d === 'up') return this.r > 0 ? this.cell(this.r - 1) : this.r === 0 && this.m ? this.playB : false; if (this.r < 0) return this.rows.length ? this.cell(0) : true; void this.fill(this.r + 4); return this.r + 1 < this.rows.length ? this.cell(this.r + 1) : true; } });
    void this.start();
  }
  private cell(r: number): HTMLElement { this.near(r); const x = this.rows[r].rail; x.go(x.idx); return x.current(); }
  private near(r: number) { this.rows.forEach((x, i) => x.el.classList.toggle('near', Math.abs(i - r) <= 1)); }
  private scroll(r: number) { if (r === this.r) return; this.r = r; this.moved = Date.now(); this.inner.style.transform = `translate3d(0,${r < 0 ? 0 : -(HERO_H + r * ROW_H)}px,0)`; this.near(Math.max(0, r)); this.glow.classList.toggle('on', r < 0); }
  private later(ms: number, f: () => void) { const s = this.seq; this.timers.push(window.setTimeout(() => { if (s === this.seq && !this.dead) f(); }, ms)); }

  // ---- banner
  private toHero() { this.scroll(-1); if (!this.vid && this.m && !this.timers.length) this.trailer(this.m, this.hero, this.inf, () => this.later(5000, () => { this.hero.style.setProperty('--drop', this.desc.offsetHeight + 20 + 'px'); this.hero.classList.add('nodesc'); })); }
  private leaveHero() { setTimeout(() => { const f = focused(); if (!f || !this.btns.contains(f)) if (!this.onCardNow) this.stop(); }, 0); }
  private async drawHero(m: Meta) {
    const show = (x: Meta, final: boolean) => { setLogo(this.logo, x, final); infoLine(this.ml, x); this.desc.textContent = x.description ?? ''; }; this.hero.style.visibility = ''; show(m, false); let shown = '';
    const picture = async (u?: string) => { if (!u || shown) return; shown = u; const a = (weak ? null : await art(u.replace(/\/t\/p\/w\d+\//, '/t/p/original/'))) ?? await art(u); if (!a || this.dead) return; place(a, HW, HH); a.im.className = 'hb'; this.hero.insertBefore(a.im, this.hero.firstChild); requestAnimationFrame(() => requestAnimationFrame(() => a.im.classList.add('ld')));
      try { this.glow.appendChild(blurred(a.im)); } catch { /* tint only */ } const c = h('div'); c.style.background = a.tint; this.glow.appendChild(c); this.glow.appendChild(h('div.sh')); if (this.r < 0) this.glow.classList.add('on'); };
    void picture(m.background); const f = await full(m); if (this.dead) return; show(f, true); void picture(f.background);
  }

  // ---- focused card
  private onCard(row: Row, m: Meta, c: HTMLElement) {
    const r = this.rows.indexOf(row); if (r < 0) return; this.stop(); this.onCardNow = { row, m, c }; if (r !== this.r) { this.scroll(r); void this.fill(r + 4); }
    const text = (x: Meta) => { infoLine(row.line, x); row.text.textContent = x.description ?? ''; }, wait = Math.max(0, 300 - (Date.now() - this.moved)); let now = m; this.later(wait, () => text(now)); const mouse = document.body.classList.contains('ptr');
    if (wide()) { if (mouse) this.later(700, () => { this.widen(m, c, () => now); row.rail.widened(); }); else this.widen(m, c, () => now); }
    this.later(mouse ? 750 : 200, () => { const s = this.seq; void full(m).then((f) => { if (s !== this.seq) return; now = f; if (Date.now() - this.moved >= 300) text(f); if (this.open?.c === c) this.dress(this.open.wd, f, true); }); });
  }
  private widen(m: Meta, c: HTMLElement, now: () => Meta) { const wd = h('div.wd', h('div.ws'), logoBox()); c.appendChild(wd); c.classList.add('open'); this.open = { c, wd }; this.dress(wd, now(), false); this.trailer(m, wd, wd.lastChild as HTMLElement); }
  private dress(wd: HTMLElement, m: Meta, final: boolean) { if (m.background && !wd.querySelector('img.bd')) wd.insertBefore(img(m.background, 'bd'), wd.firstChild); setLogo(wd.querySelector('.logo') as HTMLElement, m, final); }
  private offCard(row: Row, c: HTMLElement) { if (this.onCardNow?.c !== c) return; this.onCardNow = null; this.stop(); clear(row.line); row.text.textContent = ''; }

  // ---- trailer, in the banner or in the open card
  private trailer(m: Meta, host: HTMLElement, before: HTMLElement, shown?: () => void) {
    if (!trailersOn() || this.muted) return; const t0 = Date.now();
    this.later(TRAILER_LOAD, () => { const s = this.seq; void trailerURL(imdbOf(m.id)).then((u) => {
      if (!u || s !== this.seq || this.dead) return; const v = document.createElement('video'), box = h('div.tv', v); this.vid = box; v.preload = 'auto'; v.src = u; const end = () => { if (s !== this.seq) return; host.classList.remove('playing', 'nodesc'); box.classList.remove('on'); setTimeout(() => this.free(box), 600); };
      v.onplaying = () => { v.onplaying = null; box.classList.add('on'); host.classList.add('playing'); shown?.(); }; v.onended = v.onerror = end; host.insertBefore(box, before.parentElement === host ? host.querySelector(':scope > .hs, :scope > .ws') : null); this.later(Math.max(0, TRAILER_AT - (Date.now() - t0)), () => { v.play()?.catch?.(end); });
    }); });
  }
  private free(box: HTMLElement) { const v = box.querySelector('video')!; v.onended = v.onerror = v.onplaying = null; v.pause(); v.removeAttribute('src'); v.load(); box.remove(); }
  private stop() { this.seq++; this.timers.forEach(clearTimeout); this.timers = []; this.hero.classList.remove('playing', 'nodesc'); const b = this.vid; this.vid = null; if (b) this.free(b); const o = this.open; this.open = null; if (o) { o.c.classList.remove('open'); o.wd.remove(); } }

  // ---- data
  private async pick(): Promise<Meta | null> {
    const p = state.current!, k = this.kind, o = kidOpts(), rnd = (l: Meta[]) => l[Math.floor(Math.random() * l.length)] ?? null;
    if (k === 'all') {   // Home: one of the profile's own recommendations that it has not watched
      const cine = new Set(catalogRows().filter((x) => x.a.base.startsWith(CINESENSE)).map((x) => x.key)), seen = new Set((p.history ?? []).map((x) => x.imdb));
      if (this.keys.some((x) => cine.has(x))) for (const end = Date.now() + 2500; Date.now() < end && !this.dead; await new Promise((r) => setTimeout(r, 150))) { const mine = this.rows.filter((x) => cine.has(x.key)).flatMap((x) => x.metas.slice(0, 12)).filter((m) => !seen.has(imdbOf(m.id))); if (mine.length && !this.loading) return rnd(mine); }
    }
    const l = await Promise.all([k !== 'series' ? top10('movie', o) : [], k !== 'movie' ? top10('tv', o) : []].map((x) => Promise.resolve(x).catch(() => [] as Meta[]))); return rnd(unhidden(l.flatMap((x) => (k === 'all' ? x.slice(0, 6) : x))));
  }
  private async start() {
    const p = state.current!, hk = `${p.id}|${this.kind}|${lang()}`; this.keys = rowKeys(this.kind); let m: Meta | null = heroMemo.get(hk) ?? null; if (m && !unhidden([m]).length) m = null; const rows = this.fill(3); if (!m) m = await this.pick(); if (this.dead) return;
    const set = (x: Meta) => { this.m = x; heroMemo.set(hk, x); if (!this.left) { this.spinner.remove(); void this.drawHero(x); if (this.wantEnter) this.enter(false); } }; if (m) set(m); await rows; if (this.left) { await this.goBack(); if (!this.dead && m) void this.drawHero(m); } if (this.dead) return; this.spinner.remove(); if (!this.m && this.rows[0]) set(this.rows[0].metas[0]);
    if (this.wantEnter) this.enter(false); if (!this.rows.length && !this.m) { const b = button(tr('Thử lại', 'Try again'), null, () => shell?.rebuild(true)); this.retry = b; this.el.appendChild(h('div.center', h('div', t('errNetwork')), b)); if (this.wantEnter) { this.wantEnter = false; if (!shell?.menuFocused()) focus(b); } }
  }
  /** The page was built again: back to the row and title it was left on. */
  private async goBack() {
    const b = this.left!; if (this.keys.includes(b.key)) while (!this.dead && !this.rows.some((x) => x.key === b.key) && this.at < this.keys.length) { const n = this.at; await this.fill(this.rows.length + 1); if (this.at === n) await new Promise((r) => setTimeout(r, 50)); }
    this.left = null; const r = this.rows.findIndex((x) => x.key === b.key), f = focused(); if (this.dead || r < 0 || (f && this.el.contains(f))) return;
    const x = this.rows[r], i = x.metas.findIndex((m) => m.id === b.id); x.rail.go(i < 0 ? b.idx : i); this.scroll(r); void this.fill(r + 4);
  }
  private async fill(n: number) {
    if (this.loading || this.dead) return; this.loading = true;
    try { while (this.rows.length < n && this.at < this.keys.length && !this.dead) { const part = this.keys.slice(this.at, this.at + 3); this.at += part.length; const got = await Promise.all(part.map((k) => rowData(k).catch(() => null))); if (this.dead) return; part.forEach((k, i) => { const g = got[i]; if (g && g.metas.length) this.inner.appendChild(this.add(k, g.title, g.metas, g.hist, this.rows.length).el); }); } } finally { this.loading = false; }
    this.near(Math.max(0, this.r));
  }
  private add(key: string, title: string, metas: Meta[], hist: Hist[] | undefined, at: number): Row {
    const ranked = /^(top|netflix|prov:)/.test(key), targets: HTMLElement[] = [], pos: number[] = [], row = { key, metas, sig: sigOf(hist) } as Row, lead = PAD + (ranked ? LEAD : 0); let x0 = PAD;
    const cells = metas.map((m, i) => {
      const x = hist?.[i], n = x && epNum(x.videoID), c: HTMLElement = card(m, { focus: () => { row.rail.touch(c); this.onCard(row, m, c); }, blur: () => this.offCard(row, c), ok: () => { if (!x) { openDetail(m); return; } if (c.querySelector('.busy')) return; busy(c, true); void continueWatching(x, m).then(() => busy(c, false)); }, badge: n ? `S${n[0]} E${n[1]}` : null, progress: x ? progress(x) : 0 }); targets.push(c);
      const w = ranked ? Math.max(28, Math.round((rankWidth(i + 1) * 264) / 183 - CARD * (i >= 9 ? 0.2 : 0.14))) : 0; pos.push(x0 + w); x0 += w + CARD + (ranked ? 20 : 24); if (!ranked) return c; const num = h('div.n', h('span', String(i + 1))); num.style.width = w + 'px'; return h('div.rk' + (i >= 9 ? '.two' : ''), num, c);
    });
    const id = `${state.current!.id}|${this.kind}|${key}`; row.rail = new CineRail(cells, targets, pos, lead, id); row.line = h('div.il'); row.text = h('div.rt3'); const info = h('div.ri', row.line, row.text); info.style.paddingLeft = lead + 'px'; row.el = h('div.crow', h('h3.one', title), row.rail.el, info); const was = rowAt.get(id); if (was) row.rail.go(was); this.rows.splice(at, 0, row); return row;
  }
  enter(top: boolean) {
    const f = focused(), free = !f || !f.isConnected || !!shell?.menuFocused(); if (shell && topLayer() !== shell.layer) return; if (this.left) { this.wantEnter = true; return; }
    if (!top && this.r >= 0 && this.rows[this.r]) { this.wantEnter = false; if (free) focus(this.cell(this.r)); return; } if (this.retry) { focus(this.retry); return; } if (!this.m && !this.rows.length) { this.wantEnter = true; return; } this.wantEnter = false;
    if (free || top) focus(this.m ? this.playB : this.cell(0));
  }
  pause() { this.muted = true; this.stop(); } resume() { this.muted = false; this.refreshContinue(); } destroy() { this.dead = true; this.stop(); }
  kept: Kept = { calm: () => { if (this.vid) this.stop(); }, hide: () => { this.wantEnter = false; this.stop(); }, show: () => { if (this.r >= 0) this.cell(this.r); this.refreshContinue(); }, fresh: () => !this.retry && this.made === madeOf(this.kind) && Date.now() - this.born < KEEP_MS, spot: () => { const x = this.rows[this.r]; return x ? { key: x.key, id: x.metas[x.rail.idx].id, idx: x.rail.idx } : this.left; } };
  refresh() { shell?.rebuild(!shell.menuFocused()); }
  /** After a film: the Continue row follows the new progress without rebuilding the page. */
  private refreshContinue() {
    if (this.kind !== 'all' || !this.keys.includes('continue')) return; void rowData('continue').then((g) => {
      if (this.dead || !g) return; const i = this.rows.findIndex((x) => x.key === 'continue'), old = this.rows[i]; if ((old && old.sig === sigOf(g.hist)) || (!old && !g.metas.length)) return;
      const f = focused(), inside = !!old && !!f && old.el.contains(f), id = old?.metas[old.rail.idx]?.id, at = Math.max(0, i); if (old) { this.rows.splice(at, 1); old.el.remove(); }
      if (g.metas.length) { const x = this.add('continue', g.title, g.metas, g.hist, at); this.inner.insertBefore(x.el, this.rows[at + 1]?.el ?? null); const k = id ? g.metas.findIndex((y) => y.id === id) : -1; x.rail.go(Math.max(0, k)); }
      const by = (g.metas.length ? 1 : 0) - (old ? 1 : 0); if (by && this.r >= at && !inside) this.scroll(this.r + by); this.near(Math.max(0, this.r)); if (inside) { const n = Math.min(at, this.rows.length - 1); if (n < 0) focus(this.playB); else focus(this.cell(n)); }
    });
  }
}
