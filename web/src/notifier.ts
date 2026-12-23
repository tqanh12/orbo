// "A new episode / film has a source" (iOS Notifier.swift, APP_SPEC 8.2). A website cannot look in the background: it looks when Orbo is
// opened or comes back to the front, at most every 3 hours, and only in a browser where the person allowed notifications.
import * as A from './addons';
import { state, type Profile } from './store';
import { movieDate } from './released';
import { trending } from './person';
import { t, lang } from './i18n';
import { sheet, sw } from './ui';
import { $, esc } from './util';
import { DESKTOP } from './config';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en), DAY = 86400_000, EVERY = 3 * 3600_000;
interface Entry { title: string; body: string; at: number; href?: string }
// kept in this browser, like on the phones: the permission belongs to the device, not to the account
const read = <T>(k: string, d: T): T => { try { return JSON.parse(localStorage.getItem('orbo.' + k) ?? 'null') ?? d; } catch { return d; } }, write = (k: string, v: unknown) => localStorage.setItem('orbo.' + k, JSON.stringify(v));
const pid = () => state.current?.id ?? '', log = () => read<Entry[]>('notifLog.' + pid(), []);
const supported = DESKTOP || 'Notification' in window, allowed = () => supported && Notification.permission === 'granted';
const libOn = () => read('notifEnabled', true), hotOn = () => read('notifHot', false);
export const unseen = () => (log()[0]?.at ?? 0) > read('notifSeen.' + pid(), 0);

async function post(p: Profile, e: Omit<Entry, 'at'>) {
  write('notifLog.' + p.id, [{ ...e, at: Date.now() }, ...read<Entry[]>('notifLog.' + p.id, [])].slice(0, 60)); dispatchEvent(new Event('orbo-notif')); if (!allowed()) return;
  const o = { body: e.body, icon: '/icon-192.png', data: { href: e.href ?? '#/home' } }, reg = await navigator.serviceWorker?.getRegistration().catch(() => undefined);   // phones only allow it through the service worker
  try { if (reg) await reg.showNotification(e.title, o); else { const n = new Notification(e.title, o); n.onclick = () => { focus(); if (e.href) location.hash = e.href; n.close(); }; } } catch { /* the list still has it */ }
}
let busy = false;
export async function scan(force = false): Promise<void> {
  const p = state.current; if (!p || p.id === 'DEMO' || busy || !allowed() || !(libOn() || hotOn())) return; if (!force && Date.now() - read('notifAt.' + p.id, 0) < EVERY) return;
  const on = p.addons.filter((a) => !a.disabled), from = on.filter((a) => a.provides.includes('stream')); if (!from.length) return; busy = true; write('notifAt.' + p.id, Date.now());
  const key = 'notified.' + p.id, done = new Set(read<string[]>(key, [])), now = Date.now(), has = async (type: string, id: string) => (await A.streams(from, type, id).catch(() => [])).some((s) => s.playable), href = (type: string, id: string) => `#/title/${type}/${encodeURIComponent(id)}`;
  const tell = async (k: string, e: Omit<Entry, 'at'>) => { done.add(k); write(key, [...done].slice(-400)); await post(p, e); };
  try {
    const mine = new Map<string, { id: string; type: string; name: string }>(); for (const s of p.watchlist ?? []) if (!mine.has(s.id)) mine.set(s.id, s); for (const h of p.history ?? []) if (!mine.has(h.imdb)) mine.set(h.imdb, { id: h.imdb, type: h.type, name: h.name });
    for (const x of libOn() ? [...mine.values()].slice(0, 25) : []) {
      if (state.current?.id !== p.id) return;   // another profile was picked meanwhile
      if (x.type === 'series') {
        const at = (v: A.Video) => Date.parse(v.released ?? '') || Infinity, m = await A.meta([...on, A.CINEMETA_ADDON], 'series', x.id).catch(() => null);
        const l = (m?.videos ?? []).filter((v) => (v.season ?? 0) > 0 && at(v) <= now && now - at(v) < 14 * DAY && !done.has(v.id)).sort((a, b) => b.season! - a.season! || b.episode! - a.episode!).slice(0, 2);
        for (const v of l) if (await has('series', v.id)) await tell(v.id, { title: x.name, body: `S${v.season}E${v.episode}${v.title ? ' · ' + v.title : ''}`, href: href('series', x.id) });
      } else if (!done.has('movie:' + x.id)) { const d = Date.parse(await movieDate(x.id.split(':')[0]).catch(() => '')); if (d && d <= now && now - d < 60 * DAY && (await has('movie', x.id))) await tell('movie:' + x.id, { title: x.name, body: '▶', href: href('movie', x.id) }); }
    }
    let sent = 0; if (hotOn() && !p.kid) for (const m of (await trending('movie')).slice(0, 8)) { if (sent >= 2 || state.current?.id !== p.id) break; if (!done.has('hot:' + m.id) && (await has('movie', m.id))) { sent++; await tell('hot:' + m.id, { title: m.name, body: '🔥 ▶', href: href('movie', m.id) }); } }
  } finally { busy = false; }
}

const ago = (at: number) => { const m = Math.max(1, Math.round((Date.now() - at) / 60_000)), f = new Intl.RelativeTimeFormat(lang(), { numeric: 'auto' }); return m < 60 ? f.format(-m, 'minute') : m < 1440 ? f.format(-Math.round(m / 60), 'hour') : f.format(-Math.round(m / 1440), 'day'); };
export function openNotices() {
  const l = log(); write('notifSeen.' + pid(), Date.now()); dispatchEvent(new Event('orbo-notif'));
  const sh = sheet(`<h3>${esc(t('notifications'))}</h3>${l.length ? `<div class="list">${l.map((e, i) => `<button class="item ntc" data-i="${i}"><span><b>${esc(e.title)}</b><small>${esc(e.body)}</small><small class="ntt">${esc(ago(e.at))}</small></span></button>`).join('')}</div>` : `<div class="empty" style="padding:30px 16px">${esc(t('noNotifications'))}</div>`}`);
  sh.querySelectorAll<HTMLElement>('.ntc').forEach((b) => (b.onclick = () => { const h = l[+b.dataset.i!].href; (sh as any).close(); if (h) location.hash = h; }));
}

export function notifyHtml(): string {
  if (!supported) return `<div class="empty" style="padding:30px 16px">${esc(tr('Trình duyệt này không hiện được thông báo. Trên iPhone/iPad: thêm Orbo vào Màn hình chính rồi mở từ đó.', 'This browser cannot show notifications. On iPhone/iPad: add Orbo to the Home Screen and open it from there.'))}</div>`;
  return `<div class="list"><button class="item" id="nnew"><span>${esc(t('notifyNew'))}</span>${sw(libOn() && allowed())}</button><button class="item" id="nhot"><span>${esc(t('notifyHot'))}</span>${sw(hotOn() && allowed())}</button></div>
    <p class="note">${esc(DESKTOP ? tr('Chỉ báo khi phim trong Danh sách của tôi hoặc lịch sử đã có nguồn phát. Orbo kiểm tra khi app đang mở, cách nhau ít nhất 3 giờ.', 'Only when a title in My List or your history has a playable source. Orbo checks while the app is open, at most every 3 hours.') : tr('Chỉ báo khi phim trong Danh sách của tôi hoặc lịch sử đã có nguồn phát. Bản web kiểm tra lúc bạn mở Orbo, cách nhau ít nhất 3 giờ.', 'Only when a title in My List or your history has a playable source. The website checks while Orbo is open, at most every 3 hours.'))}</p>
    <div class="list"><button class="item" id="nscan"><span>${esc(t('scanNow'))}</span></button><button class="item" id="ntest"><span>${esc(t('testNotification'))}</span></button></div><p class="note" id="nst"></p>`;
}
export function bindNotify(el: HTMLElement, redraw: () => void) {
  const say = (s: string) => { const n = $('#nst', el); if (n) n.textContent = s; }, ask = async () => { if (!allowed()) await Notification.requestPermission().catch(() => {}); if (!allowed()) say(tr('Trình duyệt đang chặn thông báo của Orbo.', 'The browser is blocking notifications from Orbo.')); return allowed(); };
  const flip = (id: string, k: string, cur: () => boolean) => { const b = $(id, el); if (b) b.onclick = async () => { const on = !(cur() && allowed()); if (on && !(await ask())) return; write(k, on); redraw(); if (on) void scan(); }; }; flip('#nnew', 'notifEnabled', libOn); flip('#nhot', 'notifHot', hotOn);
  const s = $('#nscan', el), x = $('#ntest', el); if (s) s.onclick = async () => { say(t('scanning')); if (await ask()) { await scan(true); say(t('scanDone')); } };
  if (x) x.onclick = async () => { if ((await ask()) && state.current) { await post(state.current, { title: 'Orbo', body: t('testNotificationBody') }); say(t('testSent')); } };
}
