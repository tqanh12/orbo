// Main screen: left menu + the open page (APP_SPEC 16.4, 16.11).
import { state, refreshOnForeground } from '@web/store';
import { t } from '@web/i18n';
import { h, clear, icon, img, avatar, tr } from './dom';
import { pushLayer, popLayer, focus, focusable, focused, group, resetLayers, topLayer, type Layer, type KeyInfo } from './focus';
import { confirmExit } from './app';
import { exitApp } from './platform';
import { flush } from '@web/store';
import { pullTrackers } from '@web/trackers';
import { flushHistory } from './data';
import { Home } from './home';
import { CineHome } from './cinema';
import { uiMode } from './layout';
import { Search } from './search';
import { MyList } from './mylist';
import { Settings } from './settings';

export interface Page { el: HTMLElement; /** Focus into the page: top = its first item, else where it was. */ enter(top: boolean): void; destroy(): void; back?(): boolean; key?(k: KeyInfo): boolean | void; pause?(): void; resume?(): void; refresh?(): void;
  /** Home, Films, Series are kept when another tab opens and come back exactly as they were left. */ kept?: Kept }
/** Where a page was left: row, title in it. */
export interface Spot { key: string; id: string; idx: number }
export interface Kept { /** The focus went to the menu: only a preview now, no trailer. */ calm(): void; hide(): void; show(): void; /** Nothing it was built from has changed. */ fresh(): boolean; spot(): Spot | null }
type Tab = 'search' | 'home' | 'movie' | 'series' | 'list' | 'settings';
const TABS: { id: Tab; ic: Parameters<typeof icon>[0]; name: () => string; make?: () => Page }[] = [
  { id: 'search', ic: 'search', name: () => t('search'), make: () => new Search() }, { id: 'home', ic: 'home', name: () => t('home') },
  { id: 'movie', ic: 'film', name: () => t('films') }, { id: 'series', ic: 'tv', name: () => t('series') },
  { id: 'list', ic: 'list', name: () => t('myList'), make: () => new MyList() }, { id: 'settings', ic: 'gear', name: () => t('settings'), make: () => new Settings() },
];
export let shell: Shell | null = null;
export class Shell {
  el: HTMLElement; private cinema = uiMode() === 'full'; private menu = h(this.cinema ? 'div.topbar' : 'div.menu'); private host = h('div'); private page!: Page; private tab: Tab = 'home'; private items = new Map<Tab, HTMLElement>(); private rest = 0; /** The open page had the focus since it was opened (not just previewed from the menu). */ private used = false; private kept = new Map<Tab, Page>(); private av!: HTMLElement; layer: Layer;
  constructor(private switchProfile: () => void) {
    this.el = h('div.layer.bg' + (this.cinema ? '.cinema' : ''), this.host, this.menu);
    this.layer = { el: this.el, back: () => { if (this.inMenu()) confirmExit(); else if (!this.page.back?.()) focus(this.items.get(this.tab)); }, key: (k) => (this.inMenu() ? undefined : this.page.key?.(k)), paused: () => this.page.pause?.(), resumed: () => this.page.resume?.() };
    shell = this; document.getElementById('stage')!.appendChild(this.el); pushLayer(this.layer); this.drawMenu();
    group(this.menu, { enter: () => this.items.get(this.tab), move: (d, cur) => { if (this.cinema) { if (d === 'up') return true; if (d === 'down') { this.go(cur === this.av ? this.items.get(this.tab)! : cur); return true; } const l = [this.av, ...this.items.values()]; return l[l.indexOf(cur) + (d === 'right' ? 1 : -1)] ?? true; } if (d === 'left') return true; if (d === 'right') { this.go(cur); return true; } const l = [this.av, ...this.items.values()], n = l[l.indexOf(cur) + (d === 'down' ? 1 : -1)]; return n ?? true; } });
    this.open('home'); this.used = true; this.page.enter(true); void this.fromTrackers();
  }
  /** The pointer can go from the menu into the page without OK or ▶. */
  private entered() { const f = focused(); if (f && this.page.el.contains(f)) this.used = true; }
  private inMenu() { const f = focused(); return !!f && this.menu.contains(f); }
  drawMenu() {
    while (this.menu.firstChild) this.menu.removeChild(this.menu.firstChild); if (this.cinema) { this.drawBar(); return; } const p = state.current!; const on = () => { this.menu.classList.add('open'); this.page?.kept?.calm(); }, off = () => { clearTimeout(this.rest); setTimeout(() => { this.entered(); if (!this.inMenu()) this.menu.classList.remove('open'); }, 0); };
    this.av = focusable(h('div.mi.av', avatar(p.avatar), h('span', p.name, h('small', t('switchProfile')))), { ok: () => this.avatarMenu(), focus: on, blur: off }); this.menu.appendChild(this.av); this.menu.appendChild(h('div.sp1'));
    for (const x of TABS) { const e = focusable(h('div.mi' + (x.id === this.tab ? '.sel' : ''), icon(x.ic), h('span', x.name())), { ok: () => this.go(e), focus: () => { on(); clearTimeout(this.rest); this.rest = window.setTimeout(() => { if (this.inMenu() && topLayer() === this.layer) this.open(x.id); }, 300); }, blur: off }); this.items.set(x.id, e); this.menu.appendChild(e); } this.menu.appendChild(h('div.sp2'));
  }
  /** Orbo Cinema: the menu is a bar across the top, tabs in the middle. */
  private drawBar() {
    clear(this.menu); const p = state.current!, off = () => { clearTimeout(this.rest); setTimeout(() => this.entered(), 0); }, tabs = h('div.tabs'); this.av = focusable(h('div.av', avatar(p.avatar), icon('drop')), { ok: () => this.avatarMenu(), blur: off }); this.menu.appendChild(this.av); this.items.clear();
    for (const id of ['search', 'home', 'series', 'movie', 'list', 'settings'] as Tab[]) { const x = TABS.find((y) => y.id === id)!, glyph = id === 'search' || id === 'settings', e = focusable(h('div.tb' + (glyph ? '.gl' : '') + (id === this.tab ? '.sel' : ''), glyph ? icon(x.ic) : x.name()), { ok: () => this.go(e), focus: () => { off(); this.rest = window.setTimeout(() => { if (this.inMenu() && topLayer() === this.layer) this.open(id); }, 300); }, blur: off }); this.items.set(id, e); tabs.appendChild(e); }
    this.menu.appendChild(tabs); this.menu.appendChild(h('div.brand', 'ORBO'));
  }
  /** The other layout was chosen in Settings: start again on Home with it. */
  relayout() { const sw = this.switchProfile; this.leave(); new Shell(sw); }
  /** OK or ▶ on a menu item: Home, Films, Series and the page that is already open go on where they were left, another page starts on its top-left item. */
  private go(e: HTMLElement) { if (e === this.av) { this.avatarMenu(); return; } const id = [...this.items].find(([, x]) => x === e)?.[0]; if (!id) return; clearTimeout(this.rest); const same = id === this.tab && this.used; this.open(id); this.used = true; this.page.enter(!same && !this.page.kept); }
  open(id: Tab, force = false) {
    if (this.page && this.tab === id && !force) return; let spot: Spot | null = null; const old = this.page;
    if (old) { if (force) spot = old.kept?.spot() ?? null; if (old.kept && !force) { old.kept.hide(); this.kept.set(this.tab, old); } else old.destroy(); old.el.remove(); } this.tab = id; this.items.forEach((e, k) => e.classList.toggle('sel', k === id));
    this.used = false; const was = this.kept.get(id); this.kept.delete(id); if (was?.kept!.fresh()) { this.page = was; this.host.appendChild(was.el); was.kept!.show(); return; } if (was) { spot = was.kept!.spot(); was.destroy(); }
    const kind = id === 'home' ? 'all' : id; this.page = kind === 'all' || kind === 'movie' || kind === 'series' ? new (this.cinema ? CineHome : Home)(kind, spot) : TABS.find((x) => x.id === id)!.make!(); this.host.appendChild(this.page.el);
  }
  /** Language, rows or hidden titles changed: build the open page again. */
  rebuild(enter = false) { this.drawMenu(); this.open(this.tab, true); if (enter) { this.used = true; this.page.enter(!this.page.kept); } }
  /** The menu is in use: a page that finishes loading must not take the focus (APP_SPEC 16.11). */
  menuFocused() { return this.inMenu(); }
  leave() { clearTimeout(this.rest); this.page.destroy(); this.kept.forEach((p) => p.destroy()); this.kept.clear(); shell = null; flush(); resetLayers(); }
  private avatarMenu() {
    const p = state.current!, close = () => popLayer(layer), it = (ic: HTMLElement, a: string, b: string | null, ok: () => void) => focusable(h('div.it', ic, h('div', a, b && h('small', b))), { ok });
    const a = it(avatar(p.avatar), p.name, t('switchProfile'), () => { this.leave(); this.switchProfile(); }), b = it(icon('exit'), tr('Thoát Orbo', 'Exit Orbo'), null, () => { flush(); exitApp(); });
    const box = group(h('div.avmenu', a, b), { move: (d) => { if (d === 'left' || d === 'right') { close(); return true; } return d === 'down' ? b : a; } }), el = h('div.layer.scrim', box), layer: Layer = { el, back: close };
    document.getElementById('stage')!.appendChild(el); pushLayer(layer); focus(a);
  }
  /** Films paused or watched in other apps come into Continue watching. */
  private async fromTrackers() { if ((await pullTrackers()) && shell === this) { void flushHistory(); if (topLayer() === this.layer) this.page.refresh?.(); } }
  async foreground() { void this.fromTrackers(); if (await refreshOnForeground()) { if (!state.current) { this.leave(); this.switchProfile(); return; } if (topLayer() === this.layer) this.page.refresh?.(); } }
}
