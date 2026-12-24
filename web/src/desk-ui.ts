// The computer layout of the Windows / Mac app: sidebar, settings in two panes, mouse and keyboard. Loaded by desktop.ts only; the website never sees it. docs/APP_SPEC.md 19.4
import './desk-ui.css';
import './desk-settings';
import { active, initDownloads } from './desk-downloads';
import './desk-sources';
import { castButton, initCast } from './desk-cast';
import { getUpdate, initMore, shortcuts, update, updateRow } from './desk-more';
import { deskHooks } from './desktop';
import { lang, t } from './i18n';
import { CINEMETA_ADDON, catalog } from './addons';
import { kidFilter } from './kids';
import { hiddenIds, inList, state, toggleList } from './store';
import { openNotices, unseen } from './notifier';
import { avatarUrl, I, posterCard, sheet } from './ui';
import { esc } from './util';
import * as sb from './supabase';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en), MAC = /Mac/.test(navigator.userAgent), CTRL = MAC ? '⌘' : 'Ctrl+';
const ic = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${d}</svg>`;
const IC = {
  down: ic('<path d="M12 4v11M7 11l5 5 5-5M5 20h14"/>'),
  bolt: ic('<path d="M13 3 5 13.500h6L10 21l8-10.500h-6z"/>'), text: ic('<rect x="3" y="5" width="18" height="14" rx="3"/><path d="M7 11h4M14 11h3M7 15h7M17 15h.1"/>'),
  clock: ic('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'), puzzle: ic('<rect x="3.5" y="3.5" width="7" height="7" rx="2"/><rect x="13.5" y="3.5" width="7" height="7" rx="2"/><rect x="3.5" y="13.5" width="7" height="7" rx="2"/><rect x="13.5" y="13.5" width="7" height="7" rx="2"/>'),
  sync: ic('<path d="M20 11a8 8 0 0 0-14-4.5L4 9M4 13a8 8 0 0 0 14 4.5l2-2.5M4 4v5h5M20 20v-5h-5"/>'), side: ic('<rect x="3" y="4.5" width="18" height="15" rx="3"/><path d="M9 4.5v15"/>'), eyeoff: ic('<path d="M3 3l18 18M10.6 6.2A9 9 0 0 1 12 6c5 0 8.5 4.5 9.5 6a14 14 0 0 1-3 3.3M6.5 7.6A14 14 0 0 0 2.5 12C3.5 13.5 7 18 12 18c1.4 0 2.6-.3 3.7-.8"/>'),
  person: ic('<circle cx="12" cy="8" r="4"/><path d="M4 21c0-4.4 3.6-7 8-7s8 2.6 8 7"/>'), card: ic('<rect x="4" y="4" width="16" height="16" rx="3"/><circle cx="12" cy="10" r="2.6"/><path d="M7 18c.8-2.4 2.6-3.6 5-3.6s4.2 1.2 5 3.6"/>'), rows: ic('<rect x="3.5" y="4" width="17" height="6" rx="2"/><rect x="3.5" y="14" width="17" height="6" rx="2"/>'), filter: ic('<path d="M4 6h16M7 12h10M10 18h4"/>'),
  look: ic('<circle cx="12" cy="12" r="9"/><path d="M12 3v18M12 8h7.6M12 13h8.9M12 18h6"/>'), play: ic('<path d="M7 4.5l12 7.5-12 7.5z"/>'), disk: ic('<ellipse cx="12" cy="6" rx="8" ry="3"/><path d="M4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3"/>'), info: ic('<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.6v.2"/>'), out: ic('<path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 16l-4-4 4-4M6 12h11"/>'), swap: ic('<path d="M4 8h14l-4-4M20 16H6l4 4"/>'), keys: ic('<rect x="2.5" y="6" width="19" height="12" rx="2.5"/><path d="M6 10h.1M10 10h.1M14 10h.1M18 10h.1M7 14h10"/>'),
};
const $ = <E extends HTMLElement = HTMLElement>(s: string, el: ParentNode = document) => el.querySelector<E>(s);
const path = () => location.hash.replace(/^#\/?/, '') || 'home';
const go = (h: string) => { location.hash = '#/' + h; };

type Item = [path: string, icon: string, name: string];
/** Left column of Settings: everything the phone spreads over Profile and Settings. */
const settings = (): (Item | null)[] => [
  ['settings/account', IC.person, t('account')], ['settings/profile', IC.card, t('profile')], null,
  ['addons', IC.puzzle, t('addons')], ['settings/catalogs', IC.rows, t('catalogs')], ['settings/searchsrc', I.search, t('searchSources')], ['settings/content', IC.filter, t('contentFilters')], ['settings/debrid', IC.bolt, 'Debrid'], null,
  ['settings/playback', IC.play, t('playback')], ['settings/subtitles', IC.text, tr('Giao diện phụ đề', 'Subtitle appearance')], ['settings/appearance', IC.look, tr('Giao diện', 'Appearance')], ['settings/notifications', I.bell, t('notifications')], ['settings/tracking', IC.sync, tr('Theo dõi và đồng bộ', 'Tracking and sync')], null,
  ['profile/history', IC.clock, tr('Lịch sử xem', 'Watch history')], ['profile/hidden', IC.eyeoff, t('hiddenTitles')], null,
  ['settings/advanced', IC.disk, tr('Bộ nhớ', 'Storage')], ['settings/about', IC.info, t('about')],
];
const isSettings = (p: string) => /^(settings|addons|profile)(\/|$)/.test(p);
let under = 'home';   // the page a film page lies over keeps its place in the sidebar lit

function draw() {
  const shell = $('.shell'), p = state.current; if (!shell || !p) return; shortcuts();
  let side = $('#side'); if (!side) { side = Object.assign(document.createElement('aside'), { id: 'side' }); shell.prepend(side); }
  const now = path(); if (!/^(title|person|company)\//.test(now)) under = now;
  const a = ([k, icon, name]: Item, hint = '', on = under === k) => `<a class="si ${on ? 'on' : ''}" href="#/${k}" title="${esc(name)}">${icon}<span>${esc(name)}</span>${hint ? `<kbd>${hint}</kbd>` : ''}</a>`;
  side.innerHTML = `<div class="sbrand"><b>ORBO</b><button id="sfold" title="${esc(tr('Thu gọn', 'Collapse'))} (${CTRL}B)">${IC.side}</button></div>
    <nav>${a(['home', I.home, t('home')], CTRL + '1')}${a(['search', I.search, t('search')], CTRL + 'F')}${a(['library', I.lib, t('myList')], CTRL + '3')}</nav>
    ${p.kid ? '' : `<nav>${a(['profile/history', IC.clock, tr('Lịch sử xem', 'Watch history')])}${a(['downloads', IC.down, tr('Tải xuống', 'Downloads')], active() ? String(active()) : '')}${a(['sources', IC.disk, tr('Nguồn ngoài', 'External sources')], '', /^sources(\/|$)/.test(under))}${a(['addons', IC.puzzle, t('addons')])}</nav>`}
    <div class="sgrow"></div>
    <nav>${p.kid ? '' : `<button class="si ${unseen() || update() ? 'new' : ''}" id="sbell" title="${esc(t('notifications'))}">${I.bell}<span>${esc(t('notifications'))}</span></button>${a(['settings/playback', I.gear, t('settings')], CTRL + ',', isSettings(under) && !['profile/history', 'addons'].includes(under))}`}</nav>
    <button class="sme" id="sme" title="${esc(p.name)}"><img src="${avatarUrl(p.avatar)}" alt=""><span><b>${esc(p.name)}</b><small>${esc(p.kid ? t('kidProfile') : sb.email())}</small></span></button>`;
  $('#sfold', side)!.onclick = fold; const bell = $('#sbell', side); if (bell) bell.onclick = notices; $('#sme', side)!.onclick = meMenu;
  const view = $('#view')!, set = isSettings(under) && !p.kid; view.classList.toggle('two', set); let nav = $('#setnav');
  if (!set) { nav?.remove(); return; }
  if (!nav) { nav = Object.assign(document.createElement('aside'), { id: 'setnav' }); view.before(nav); }
  const l = settings(); nav.innerHTML = `<h1>${esc(t('settings'))}</h1>` + l.map((x) => (x ? a(x) : '<hr>')).join('');
  view.dataset.title = l.find((x) => x?.[0] === under)?.[2] ?? '';
}
/** The bell's list, with the new version on top. */
function notices() {
  openNotices(); const row = updateRow(), s = [...document.querySelectorAll<HTMLElement>('.scrim .sheet')].pop(); if (!row || !s) return;
  const l = $('.list', s); if (l) l.insertAdjacentHTML('afterbegin', row); else { $('.empty', s)?.remove(); s.insertAdjacentHTML('beforeend', `<div class="list">${row}</div>`); } $('[data-upd]', s)!.onclick = getUpdate;
}
let settle: (() => void) | null = null;
/** Collapse or open the sidebar in one movement. The content is laid out once, at its wide size (before it slides left, after it slid right), and only slides meanwhile. It is drawn first (`wait`), so that a slow computer does not swallow the movement. */
function fold() {
  settle?.(); const root = document.documentElement, c = root.classList, shut = !c.contains('rail'), tell = () => dispatchEvent(new Event('resize')); localStorage.setItem('orbo.desk.rail', shut ? '1' : '0');
  if (c.contains('narrow') || matchMedia('(prefers-reduced-motion: reduce)').matches) { c.toggle('rail', shut); tell(); return; }
  if (shut) c.add('rail', 'wait'); const far = { translate: '160px' }, near = { translate: '0px' };
  const moves = ['#view', '#dview.on', '#setnav', '#bar'].map((q) => $(q)).filter((e) => !!e).map((e) => { const m = e.animate(shut ? [far, near] : [near, far], { duration: 220, easing: 'cubic-bezier(.3,.7,.3,1)', fill: 'both' }); m.pause(); return m; });
  let t = 0; settle = () => { settle = null; clearTimeout(t); c.remove('wait', 'opening'); c.toggle('rail', shut); moves.forEach((m) => m.cancel()); tell(); }; const mine = settle;
  requestAnimationFrame(() => requestAnimationFrame(() => { if (settle !== mine) return; if (shut) c.remove('wait'); else { c.add('opening'); c.remove('rail'); } moves.forEach((m) => m.play()); t = window.setTimeout(mine, 240); }));
}
const switchProfile = () => { sessionStorage.removeItem('orbo.cur'); state.currentID = ''; location.hash = '#/'; location.reload(); };
function meMenu() {
  const kid = !!state.current?.kid, rows: [string, string, () => void][] = [[IC.swap, t('switchProfile'), switchProfile], ...(kid ? [] : [[IC.card, tr('Sửa hồ sơ', 'Edit profile'), () => go('settings/profile')], [IC.keys, tr('Phím tắt', 'Keyboard shortcuts'), keysSheet], [IC.out, t('signOut'), () => { void sb.signOut().then(() => { sessionStorage.clear(); location.hash = '#/'; location.reload(); }); }]] as [string, string, () => void][])];
  const s = sheet(rows.map(([i, n], k) => `<button class="item" data-i="${k}">${i}<span>${esc(n)}</span></button>`).join('')); s.classList.add('cmpop', 'memenu');
  const box = $('.sheet', s)!, r = $('#sme')!.getBoundingClientRect(); box.style.left = r.left + 'px'; box.style.top = Math.max(10, r.top - box.offsetHeight - 8) + 'px';
  s.querySelectorAll<HTMLElement>('[data-i]').forEach((b) => (b.onclick = () => { (s as any).close(); rows[+b.dataset.i!][2](); }));
}
function keysSheet() {
  const k: [string, string][] = [[CTRL + 'F  ·  /', t('search')], [CTRL + '1 / 2 / 3', `${t('home')} / ${t('search')} / ${t('myList')}`], [CTRL + ',', t('settings')], [CTRL + 'B', tr('Thu gọn thanh bên', 'Collapse the sidebar')], ['← ↑ → ↓  ·  Enter', tr('Chọn và mở phim', 'Pick and open a title')], ['Esc', tr('Quay lại', 'Back')], [MAC ? '⌃⌘F' : 'F11', tr('Toàn màn hình', 'Full screen')],
    [tr('Khi xem phim', 'While watching'), ''], ['Space', tr('Phát / dừng', 'Play / pause')], ['← →', tr('Tua 10 giây', 'Jump 10 seconds')], ['F', tr('Toàn màn hình', 'Full screen')], ['M', tr('Tắt tiếng', 'Mute')], [tr('Lăn chuột', 'Mouse wheel'), tr('Âm lượng', 'Volume')]];
  sheet(`<h3>${esc(tr('Phím tắt', 'Keyboard shortcuts'))}</h3><div class="keys">${k.map(([a, b]) => (b ? `<kbd>${esc(a)}</kbd><span>${esc(b)}</span>` : `<h4>${esc(a)}</h4>`)).join('')}</div>`);
}

/** Lists to pick from (player, language, season, notifications) open beside the control that was clicked. */
function popups() {
  let from: DOMRect | null = null, at = 0; addEventListener('pointerdown', (e) => { const x = (e.target as HTMLElement).closest?.('button,a,select,.item,h3'); from = x ? x.getBoundingClientRect() : null; at = Date.now(); }, true);
  new MutationObserver((l) => l.forEach((m) => m.addedNodes.forEach((n) => {
    if (!(n instanceof HTMLElement) || !n.matches('.scrim:not(.cmpop)') || !from || Date.now() - at > 900 || !n.querySelector('.sheet > .pickl, .sheet > .gsm, .sheet .ntc')) return;
    n.classList.add('pop'); const b = $('.sheet', n)!, wide = from.width > 420, x = wide ? from.right - b.offsetWidth : from.left, y = from.bottom + 6 + b.offsetHeight > innerHeight - 10 ? from.top - 6 - b.offsetHeight : from.bottom + 6;
    b.style.left = Math.max(10, Math.min(x, innerWidth - b.offsetWidth - 10)) + 'px'; b.style.top = Math.max(10, y) + 'px';
  }))).observe(document.body, { childList: true });
}
/** One small button row that moves to the poster under the mouse. */
function posterButtons() {
  const bar = Object.assign(document.createElement('div'), { className: 'hov' }); bar.innerHTML = `<button data-a="list"></button><button data-a="more">•••</button>`; let card: HTMLElement | null = null;
  const mark = () => { bar.firstElementChild!.innerHTML = inList(state.current?.watchlist, card!.dataset.id!) ? I.check : I.plus; };
  addEventListener('mouseover', (e) => { const c = (e.target as HTMLElement).closest?.<HTMLElement>('.card-p[data-id]') ?? null; if (c === card) return; card = c; if (!c || c.closest('.cw')) { bar.remove(); return; } mark(); c.appendChild(bar); });
  bar.addEventListener('click', (e) => {
    e.preventDefault(); e.stopPropagation(); const b = (e.target as HTMLElement).closest('button'), c = card; if (!b || !c) return;
    if (b.dataset.a === 'list') { const d = c.dataset; toggleList('watchlist', { id: d.id!, type: d.type!, name: d.name!, poster: d.poster || undefined } as never); mark(); return; }
    const r = b.getBoundingClientRect(); c.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, clientX: r.left, clientY: r.bottom + 6 }));
  });
}
/** Search page before typing: large posters over the whole width, films and series in turn; a last line that is not full is left out. The two lists are the ones the page loads anyway. */
deskHooks.recommended = async (g, live) => {
  const cats = CINEMETA_ADDON.catalogs.filter((c) => !c.searchOnly && !c.requiresExtra).slice(0, 2), got = await Promise.all(cats.map((c) => catalog(CINEMETA_ADDON, c))), hid = hiddenIds(), kid = state.current?.kid;
  let l = Array.from({ length: 50 }, (_, i) => got.map((x) => x[i])).flat().filter((m) => m?.poster && !hid.has(m.id)).slice(0, 72); if (kid) l = await kidFilter(l, state.current?.kidMaxAge ?? 12);
  if (!live()) return; g.className = 'grid sgrid'; g.innerHTML = l.map((m) => posterCard(m, `<span class="tbadge">${esc(m.type === 'series' ? t('series') : t('films'))}</span>`)).join(''); const cards = [...g.children] as HTMLElement[];
  const whole = () => { const n = getComputedStyle(g).gridTemplateColumns.split(' ').length, keep = Math.max(n, cards.length - cards.length % n); cards.forEach((c, i) => { c.style.display = i < keep ? '' : 'none'; }); }; let w = 0; new ResizeObserver(([e]) => { if (e.contentRect.width !== w) { w = e.contentRect.width; requestAnimationFrame(whole); } }).observe(g); whole();   // not inside the observer: hiding cards changes the grid's own height
};
/** Arrow keys walk over whatever can be opened, by place on the screen. */
function arrows(e: KeyboardEvent) {
  const dir = ({ ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] } as Record<string, number[]>)[e.key]; if (!dir) return;
  const root = $('#dview.on') ?? $('#view')!, all = [...root.querySelectorAll<HTMLElement>('.card-p[data-id],.gep[data-v],.gplay,.gplus,.dlp:not(:disabled),.recitem,.gperson[href],.gtrlcard')].filter((x) => x.offsetParent && getComputedStyle(x.closest('.ginfo') ?? x).opacity !== '0');
  const cur = all.find((x) => x === document.activeElement), mid = (r: DOMRect) => [r.left + r.width / 2, r.top + r.height / 2]; let to: HTMLElement | undefined;
  if (!cur) to = all.find((x) => { const r = x.getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; }) ?? all[0];
  else { const [x, y] = mid(cur.getBoundingClientRect()); let best = Infinity; for (const o of all) { if (o === cur) continue; const [a, b] = mid(o.getBoundingClientRect()), along = (a - x) * dir[0] + (b - y) * dir[1], off = Math.abs((a - x) * dir[1]) + Math.abs((b - y) * dir[0]); if (along < 8 || (dir[0] && off > 60)) continue; const s = along + off * (dir[0] ? 4 : 0.6); if (s < best) { best = s; to = o; } } }
  if (!to) return; e.preventDefault(); if (to.tabIndex < 0) to.tabIndex = 0; to.focus({ preventScroll: true }); to.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'smooth' });
}
function keys(e: KeyboardEvent) {
  if (document.documentElement.classList.contains('playing') || !$('#side')) return; const box = !!(e.target as HTMLElement).closest?.('input,textarea,select'), cmd = MAC ? e.metaKey : e.ctrlKey, k = e.key.toLowerCase();
  const search = () => { if (path() !== 'search') go('search'); setTimeout(() => $<HTMLInputElement>('#view input')?.focus(), 80); };
  if ((cmd && k === 'f' && !e.shiftKey && !(MAC && e.ctrlKey)) || (!box && k === '/')) { e.preventDefault(); search(); return; }
  if (cmd && !e.altKey && ['1', '2', '3', ',', 'b'].includes(k)) { e.preventDefault(); if (k === 'b') fold(); else if (k === '2') search(); else go(k === '1' ? 'home' : k === '3' ? 'library' : 'settings/playback'); return; }
  const top = [...document.querySelectorAll<HTMLElement>('.scrim')].pop() as (HTMLElement & { close?: () => void }) | undefined; if (top) { if (e.key === 'Escape' && top.close) { e.stopImmediatePropagation(); top.close(); } return; }
  if (box) { if (e.key === 'ArrowDown') { (e.target as HTMLElement).blur(); arrows(e); } return; }
  if (e.key === 'Enter' && (document.activeElement as HTMLElement | null)?.matches('.gep')) { (document.activeElement as HTMLElement).click(); return; }
  if (e.key === 'F1' || e.key === '?') { e.preventDefault(); keysSheet(); return; }
  arrows(e);
}

export function initDeskUi() {
  const root = document.documentElement; if (localStorage.getItem('orbo.desk.rail') === '1') root.classList.add('rail');
  const narrow = matchMedia('(max-width:1099px)'), fit = () => root.classList.toggle('narrow', narrow.matches); fit(); narrow.addEventListener('change', fit);
  addEventListener('hashchange', () => { if (/^(settings|profile)\/?$/.test(path()) && !state.current?.kid) { history.replaceState(null, '', '#/settings/account'); } draw(); }, true);
  addEventListener('orbo-notif', draw); addEventListener('keydown', keys, true); posterButtons(); popups(); initMore(); initCast(); deskHooks.corner = (el) => { if (!$('.gcast', el)) $('.gback', el)?.after(castButton()); }; void initDownloads(draw).catch((e) => console.warn('[orbo] downloads', e));
  new MutationObserver(() => { if ($('.shell') && !$('#side')) draw(); }).observe(document.getElementById('app') ?? document.body, { childList: true, subtree: true });
  document.addEventListener('change', () => setTimeout(draw, 60));   // a new name, picture or language shows at once
}
