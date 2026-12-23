// Main screen: left menu + the open page (APP_SPEC 16.4, 16.11).
import { state, refreshOnForeground } from '@web/store';
import { t } from '@web/i18n';
import { h, icon, img, avatar, tr } from './dom';
import { pushLayer, popLayer, focus, focusable, focused, group, resetLayers, topLayer, type Layer, type KeyInfo } from './focus';
import { confirmExit } from './app';
import { exitApp } from './platform';
import { flush } from '@web/store';
import { pullTrackers } from '@web/trackers';
import { flushHistory } from './data';
import { Home } from './home';
import { Search } from './search';
import { MyList } from './mylist';
import { Settings } from './settings';

export interface Page { el: HTMLElement; /** Focus into the page: top = its first item, else where it was. */ enter(top: boolean): void; destroy(): void; back?(): boolean; key?(k: KeyInfo): boolean | void; pause?(): void; resume?(): void; refresh?(): void }
type Tab = 'search' | 'home' | 'movie' | 'series' | 'list' | 'settings';
const TABS: { id: Tab; ic: Parameters<typeof icon>[0]; name: () => string; make: () => Page }[] = [
  { id: 'search', ic: 'search', name: () => t('search'), make: () => new Search() }, { id: 'home', ic: 'home', name: () => t('home'), make: () => new Home('all') },
  { id: 'movie', ic: 'film', name: () => t('films'), make: () => new Home('movie') }, { id: 'series', ic: 'tv', name: () => t('series'), make: () => new Home('series') },
  { id: 'list', ic: 'list', name: () => t('myList'), make: () => new MyList() }, { id: 'settings', ic: 'gear', name: () => t('settings'), make: () => new Settings() },
];
export let shell: Shell | null = null;
export class Shell {
  el: HTMLElement; private menu = h('div.menu'); private host = h('div'); private page!: Page; private tab: Tab = 'home'; private items = new Map<Tab, HTMLElement>(); private rest = 0; /** The open page had the focus since it was opened (not just previewed from the menu). */ private used = false; private av!: HTMLElement; layer: Layer;
  constructor(private switchProfile: () => void) {
    this.el = h('div.layer.bg', this.host, this.menu);
    this.layer = { el: this.el, back: () => { if (this.inMenu()) confirmExit(); else if (!this.page.back?.()) focus(this.items.get(this.tab)); }, key: (k) => (this.inMenu() ? undefined : this.page.key?.(k)), paused: () => this.page.pause?.(), resumed: () => this.page.resume?.() };
    shell = this; document.getElementById('stage')!.appendChild(this.el); pushLayer(this.layer); this.drawMenu();
    group(this.menu, { enter: () => this.items.get(this.tab), move: (d, cur) => { if (d === 'left') return true; if (d === 'right') { this.go(cur); return true; } const l = [this.av, ...this.items.values()], n = l[l.indexOf(cur) + (d === 'down' ? 1 : -1)]; return n ?? true; } });
    this.open('home'); this.used = true; this.page.enter(true); void this.fromTrackers();
  }
  private inMenu() { const f = focused(); return !!f && this.menu.contains(f); }
  drawMenu() {
    while (this.menu.firstChild) this.menu.removeChild(this.menu.firstChild); const p = state.current!; const on = () => this.menu.classList.add('open'), off = () => { clearTimeout(this.rest); setTimeout(() => { if (!this.inMenu()) this.menu.classList.remove('open'); }, 0); };
    this.av = focusable(h('div.mi.av', img(avatar(p.avatar)), h('span', p.name)), { ok: () => this.avatarMenu(), focus: on, blur: off }); this.menu.appendChild(this.av); this.menu.appendChild(h('div.sp1'));
    for (const x of TABS) { const e = focusable(h('div.mi' + (x.id === this.tab ? '.sel' : ''), icon(x.ic), h('span', x.name())), { ok: () => this.go(e), focus: () => { on(); clearTimeout(this.rest); this.rest = window.setTimeout(() => { if (this.inMenu() && topLayer() === this.layer) this.open(x.id); }, 300); }, blur: off }); this.items.set(x.id, e); this.menu.appendChild(e); } this.menu.appendChild(h('div.sp2'));
  }
  /** OK or ▶ on a menu item: its page, on the top-left item; the page that is already open: back to where it was left. */
  private go(e: HTMLElement) { if (e === this.av) { this.avatarMenu(); return; } const id = [...this.items].find(([, x]) => x === e)?.[0]; if (!id) return; clearTimeout(this.rest); const same = id === this.tab && this.used; this.open(id); this.used = true; this.page.enter(!same); }
  open(id: Tab, force = false) {
    if (this.page && this.tab === id && !force) return; this.page?.destroy(); this.page?.el.remove(); this.tab = id; this.items.forEach((e, k) => e.classList.toggle('sel', k === id));
    this.used = false; this.page = TABS.find((x) => x.id === id)!.make(); this.host.appendChild(this.page.el);
  }
  /** Language, rows or hidden titles changed: build the open page again. */
  rebuild(enter = false) { this.drawMenu(); this.open(this.tab, true); if (enter) { this.used = true; this.page.enter(true); } }
  /** The menu is in use: a page that finishes loading must not take the focus (APP_SPEC 16.11). */
  menuFocused() { return this.inMenu(); }
  leave() { clearTimeout(this.rest); this.page.destroy(); shell = null; flush(); resetLayers(); }
  private avatarMenu() {
    const p = state.current!, close = () => popLayer(layer), it = (ic: HTMLElement, a: string, b: string | null, ok: () => void) => focusable(h('div.it', ic, h('div', a, b && h('small', b))), { ok });
    const a = it(img(avatar(p.avatar)), p.name, t('switchProfile'), () => { this.leave(); this.switchProfile(); }), b = it(icon('exit'), tr('Thoát Orbo', 'Exit Orbo'), null, () => { flush(); exitApp(); });
    const box = group(h('div.avmenu', a, b), { move: (d) => { if (d === 'left' || d === 'right') { close(); return true; } return d === 'down' ? b : a; } }), el = h('div.layer.scrim', box), layer: Layer = { el, back: close };
    document.getElementById('stage')!.appendChild(el); pushLayer(layer); focus(a);
  }
  /** Films paused or watched in other apps come into Continue watching. */
  private async fromTrackers() { if ((await pullTrackers()) && shell === this) { void flushHistory(); if (topLayer() === this.layer) this.page.refresh?.(); } }
  async foreground() { void this.fromTrackers(); if (await refreshOnForeground()) { if (!state.current) { this.leave(); this.switchProfile(); return; } if (topLayer() === this.layer) this.page.refresh?.(); } }
}
