import { state } from '@web/store';
import { h, clear, tr } from './dom';
import { focus, focused, group } from './focus';
import { card } from './widgets';
import { unhidden } from './data';
import { openDetail } from './detail';
import type { Meta } from '@web/addons';
import type { Page } from './shell';
export class MyList implements Page {
  el = h('div.page.mylist'); private grid = h('div.grid'); private box = h('div.scroll', this.grid); private sig = ''; private last: HTMLElement | null = null;
  constructor() { this.box.dataset.pad = '44'; this.el.appendChild(this.box); group(this.grid, { enter: () => (this.grid.firstChild as HTMLElement) ?? null }); this.draw(); }
  private draw() {
    const l = unhidden(state.current?.watchlist ?? []); this.sig = l.map((x) => x.id).join(); clear(this.grid); if (!l.length) { this.grid.appendChild(h('div.dim', tr('Chưa có gì. Mở một phim và chọn "Danh sách".', 'Nothing yet. Open a title and choose "My List".'))); return; }
    const cards = l.map((m) => card({ id: m.id, type: m.type, name: m.name, poster: m.poster ?? undefined } as Meta, { ok: () => openDetail(m as Meta), focus: () => { this.last = focused(); cards.slice(Math.max(0, cards.indexOf(c(m.id)) - 14), cards.indexOf(c(m.id)) + 30).forEach((x) => x.show()); } })), c = (id: string) => cards[l.findIndex((x) => x.id === id)]; cards.forEach((x, i) => { this.grid.appendChild(x); if (i < 28) x.show(); });
  }
  enter(top: boolean) { const f = this.grid.querySelector<HTMLElement>('.f'), l = this.last; if (f) focus(!top && l?.isConnected ? l : f); }
  resume() { const l = unhidden(state.current?.watchlist ?? []).map((x) => x.id).join(); if (l !== this.sig) { const i = Array.from(this.grid.children).indexOf(focused() as any); this.draw(); const k = this.grid.children; focus((k[Math.max(0, Math.min(i, k.length - 1))] as HTMLElement)?.classList.contains('f') ? (k[Math.max(0, Math.min(i, k.length - 1))] as HTMLElement) : null); } }
  refresh() { this.resume(); } destroy() { /* nothing runs */ }
}
