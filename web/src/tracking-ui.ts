import { pullTrackers } from './trackers';
import * as A from './addons';
import { state } from './store';
import * as T from './tracking';
import { sheet } from './ui';
import { $, esc } from './util';
import { toast } from './util';
import { lang } from './i18n';
import { DESKTOP } from './config';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
const NAMES: Record<T.Service, string> = { trakt: 'Trakt', simkl: 'Simkl', mdblist: 'MDBList' };
const DESC: Record<T.Service, [string, string]> = {
  trakt: ['Gửi lịch sử xem cho Cinesense một lần, sau đó đồng bộ các phim bạn xem lên Trakt.', 'Sends your history to Cinesense once, then syncs what you watch to Trakt.'],
  simkl: ['Gửi lịch sử xem cho Cinesense một lần, sau đó đồng bộ các phim bạn xem lên Simkl.', 'Sends your history to Cinesense once, then syncs what you watch to Simkl.'],
  mdblist: ['Nhập API key MDBList của bạn. Lịch sử được gửi cho Cinesense một lần, sau đó phim bạn xem được đồng bộ lên MDBList.', 'Enter your MDBList API key. History goes to Cinesense once, then what you watch syncs to MDBList.'],
};

export function trackingHtml(): string {
  const l = T.links();
  const card = (s: T.Service) => { const on = !!l[s]?.access, again = !!l[s]?.reauth; return `<div class="trk" data-s="${s}"><b class="trkh"><img src="/trackers/${s}.png" alt="">${NAMES[s]}</b><small>${esc(again ? tr('Cần liên kết lại', 'Link it again') : on ? tr('Đã kết nối', 'Connected') + (l[s]?.user ? ' · ' + l[s]!.user : '') : tr('Chưa kết nối', 'Not connected'))}</small><p>${esc(tr(...DESC[s]))}</p>
    <div class="trkb">${on ? `<button class="link" data-a="off">${esc(tr('Ngắt kết nối', 'Disconnect'))}</button>` : ''}${on && !again ? '' : `<button class="btn" data-a="on">${esc(again ? tr('Liên kết lại', 'Link again') : tr('Kết nối', 'Connect'))}</button>`}</div></div>`; };
  return `<p class="note">${esc(tr('Chỉ khi bạn kết nối, Orbo mới đọc lịch sử từ trang đó và gửi cho Cinesense (một lần). Không kết nối thì không đọc gì.', 'Only when you connect does Orbo read the history from that site and send it to Cinesense (once). Not connected = nothing is read.'))}</p>
    ${(['trakt', 'simkl', 'mdblist'] as T.Service[]).map(card).join('')}`;
}

export async function bindTracking(el: HTMLElement, redraw: () => void) {
  const run = async (s: T.Service, work: () => Promise<number | void>, btn?: HTMLElement) => {
    if (btn) { btn.setAttribute('disabled', ''); btn.textContent = '…'; }
    try { const n = await work(); toast(typeof n === 'number' ? tr(`Đã gửi ${n} mục cho Cinesense`, `Sent ${n} titles to Cinesense`) : tr('Xong', 'Done')); }
    catch (e) { toast(String((e as Error).message || e)); }
    redraw();
    if (s !== 'mdblist' && T.isLinked(s)) void pullTrackers(true);   // paused/recent titles from other apps -> Continue watching
  };
  if (T.pendingTrakt?.code) await run('trakt', async () => { await T.finishTrakt(); return T.importOnce('trakt'); });
  el.querySelectorAll<HTMLElement>('.trk').forEach((c) => {
    const s = c.dataset.s as T.Service;
    c.querySelector<HTMLElement>('[data-a="off"]')?.addEventListener('click', () => { T.unlink(s); redraw(); });
    c.querySelector<HTMLElement>('[data-a="on"]')?.addEventListener('click', (e) => {
      const btn = e.currentTarget as HTMLElement;
      if (s === 'trakt' && DESKTOP) void run(s, async () => { await T.linkTraktDesktop(); return T.importOnce('trakt'); }, btn);
      else if (s === 'trakt') void run(s, () => T.startTrakt(), btn);
      else if (s === 'mdblist') {
        const sh = sheet(`<h3>MDBList</h3><input class="field" id="mk" placeholder="API key" autocapitalize="none" autocorrect="off"><button class="btn" id="mgo" style="margin-top:12px;width:100%">${esc(tr('Kết nối', 'Connect'))}</button>`);
        $('#mgo', sh)!.onclick = () => { const v = ($('#mk', sh) as HTMLInputElement).value.trim(); if (!v) return; (sh as any).close(); void run(s, async () => { await T.linkMdblist(v); return T.importOnce('mdblist'); }); };
      } else void (async () => {
        let pin: T.Pin; try { pin = await T.startSimkl(); } catch (e) { toast(String((e as Error).message)); return; }
        let stop = false;
        const sh = sheet(`<h3>Simkl</h3><p>${esc(tr('Mở trang này và nhập mã:', 'Open this page and enter the code:'))}</p><p><a href="${esc(pin.url)}" target="_blank" rel="noopener" style="color:var(--light)">${esc(pin.url)}</a></p><p style="font-size:30px;letter-spacing:6px;text-align:center;margin:14px 0"><b>${esc(pin.code)}</b></p><p class="note" style="margin:0">${esc(tr('Đang chờ bạn xác nhận…', 'Waiting for you to confirm…'))}</p>`, () => { stop = true; });
        if (await T.pollSimkl(pin.code, () => stop)) { (sh as any).close(); await run(s, () => T.importOnce('simkl')); }
      })();
    });
  });
}

/** Cinesense "Configure": just the favourites picker (max 20). */
export async function openFavorites() {
  let items = await T.getSeeds(); let found: A.Meta[] = []; let q = '';
  const sh = sheet('<div id="fv"></div>');
  const save = async () => { if (!(await T.putSeeds(items))) toast(tr('Không lưu được', 'Could not save')); };
  const draw = () => {
    $('#fv', sh)!.innerHTML = `<h3>${esc(tr('Phim bạn yêu thích', 'Your favourites'))} <small style="color:var(--dim);font-weight:400">${items.length}/20</small></h3>
      <p class="note" style="margin:0 0 10px">${esc(tr('Cinesense dùng các phim này để hiểu gu của bạn. Tối đa 20.', 'Cinesense uses these titles to learn your taste. Up to 20.'))}</p>
      <div>${items.map((x, i) => `<div class="item"><span>${esc(x.name || x.id)}</span><button class="link" data-rm="${i}">✕</button></div>`).join('')}</div>
      ${items.length < 20 ? `<input class="field" id="fq" type="search" placeholder="${esc(tr('Tìm phim để thêm', 'Search a title to add'))}" value="${esc(q)}" style="margin-top:12px">` : ''}
      <div>${found.map((m, i) => `<button class="item" data-add="${i}"><span>${esc(m.name)}${m.releaseInfo ? ' · ' + esc(String(m.releaseInfo).slice(0, 4)) : ''}</span><span class="v">＋</span></button>`).join('')}</div>`;
    sh.querySelectorAll<HTMLElement>('[data-rm]').forEach((b) => (b.onclick = () => { items.splice(+b.dataset.rm!, 1); void save(); draw(); }));
    sh.querySelectorAll<HTMLElement>('[data-add]').forEach((b) => (b.onclick = () => { const m = found[+b.dataset.add!]; if (items.length < 20 && !items.some((x) => x.id === m.id)) { items.push({ id: m.id, type: m.type, name: m.name }); void save(); } found = []; q = ''; draw(); }));
    const fq = $('#fq', sh) as HTMLInputElement | null; let tm: number;
    if (fq) fq.oninput = () => { q = fq.value; clearTimeout(tm); tm = window.setTimeout(async () => {
      if (q.trim().length < 2) { found = []; draw(); fq.focus(); return; }
      const r = await Promise.all(A.CINEMETA_ADDON.catalogs.map((c) => A.catalog(A.CINEMETA_ADDON, c, { search: q.trim() }).catch(() => [] as A.Meta[])));
      found = r.flat().filter((m) => /^tt\d+$/.test(m.id) && !items.some((x) => x.id === m.id)).slice(0, 8); draw(); const f2 = $('#fq', sh) as HTMLInputElement; f2.focus(); f2.setSelectionRange(q.length, q.length);
    }, 350); };
  };
  draw(); void state;
}
