// Account → signed-in devices + change password (APP_SPEC 9.10). Same RPCs and rules as iOS/Android; loaded on demand, no polling.
import { esc, toast } from './util';
import { lang } from './i18n';
import { sheet, confirmBox } from './ui';
import * as sb from './supabase';
import { errText } from './auth-views';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
const msg = (e: unknown) => (e instanceof sb.AuthFail && e.message === 'unavailable' ? tr('Danh sách thiết bị chưa được bật trên máy chủ.', "The device list isn't enabled on the server yet.") : errText(e));
const ICON: Record<string, string> = { tvos: '📺', androidtv: '📺', web: '🌐', ipados: '▭', android: '📱', ios: '📱', tizen: '📺', webos: '📺', desktop: '🖥' };

function ago(iso: string | null): string {
  if (!iso) return '';
  const m = Math.floor((Date.now() - Date.parse(iso)) / 60_000);
  if (m < 2) return tr('vừa xong', 'just now');
  try {
    const f = new Intl.RelativeTimeFormat(lang(), { numeric: 'auto' });
    return m < 60 ? f.format(-m, 'minute') : m < 48 * 60 ? f.format(-Math.floor(m / 60), 'hour') : f.format(-Math.floor(m / 1440), 'day');
  } catch { return ''; }
}

const signedOut = () => { sessionStorage.clear(); location.hash = '#/'; location.reload(); };

export function openDevices() {
  const s = sheet(`<h3>${esc(tr('Thiết bị đã đăng nhập', 'Signed-in devices'))}</h3><div id="dvl"><div class="spin"></div></div>`);
  const box = s.querySelector('#dvl') as HTMLElement;
  const draw = (list: sb.SignedInDevice[]) => {
    box.innerHTML = `<div class="list">${list.map((d) => {
      const kind = d.platform || sb.guessPlatform(d.user_agent);
      const title = d.name || sb.deviceGuess(d.user_agent);
      const sub = d.current ? `<small style="color:var(--light)">${esc(tr('Thiết bị này', 'This device'))}</small>` : `<small>${esc(tr('Hoạt động ', 'Active ') + ago(d.last_active))}</small>`;
      return `<div class="item"><span>${ICON[kind] ?? '•'} ${esc(title)}${d.app ? `<small>${esc(d.app)}</small>` : ''}${sub}</span>${d.current ? '' : `<button class="v" style="color:#ff8a8a" data-out="${esc(d.session_id)}">${esc(tr('Đăng xuất', 'Sign out'))}</button>`}</div>`;
    }).join('')}</div>
    <p style="color:var(--dim);font-size:12px;margin:8px 4px 14px">${esc(tr('Thiết bị bị đăng xuất sẽ thoát trong vòng 1 giờ.', 'A signed-out device is logged out within an hour.'))}</p>
    <div class="list"><button class="item danger" id="dvall"><span>${esc(tr('Đăng xuất mọi thiết bị', 'Sign out of all devices'))}</span></button></div>`;
    box.querySelectorAll<HTMLElement>('[data-out]').forEach((b) => (b.onclick = async () => {
      const d = list.find((x) => x.session_id === b.dataset.out); if (!d) return;
      if (!await confirmBox(tr('Đăng xuất ', 'Sign out ') + (d.name || sb.deviceGuess(d.user_agent)) + '?')) return;
      try { await sb.deviceLogout(d.session_id); draw(list.filter((x) => x !== d)); toast('✓'); } catch (e) { toast(msg(e)); }
    }));
    (box.querySelector('#dvall') as HTMLElement).onclick = async () => {
      if (!await confirmBox(tr('Đăng xuất mọi thiết bị, kể cả thiết bị này?', 'Sign out of every device, this one included?'))) return;
      try { await sb.signOutScope('global'); signedOut(); } catch (e) { toast(msg(e)); }
    };
  };
  (async () => {
    try { await sb.deviceHello(); draw(await sb.devices()); }
    catch (e) { box.innerHTML = `<p style="color:var(--dim)">${esc(msg(e))}</p>`; }
  })();
}

export function openChangePassword() {
  const s = sheet(`<h3>${esc(tr('Đổi mật khẩu', 'Change password'))}</h3>
    <input class="field" type="password" id="np1" autocomplete="new-password" placeholder="${esc(tr('Mật khẩu mới', 'New password'))}" style="margin-bottom:10px">
    <input class="field" type="password" id="np2" autocomplete="new-password" placeholder="${esc(tr('Nhập lại mật khẩu mới', 'Confirm new password'))}">
    <p style="color:var(--dim);font-size:12px;margin:6px 4px 12px" id="nph">${esc(tr('Ít nhất 6 ký tự.', 'At least 6 characters.'))}</p>
    <div class="list"><label class="item"><span>${esc(tr('Đăng xuất các thiết bị khác', 'Sign out of other devices'))}<small>${esc(tr('Các thiết bị khác phải đăng nhập lại bằng mật khẩu mới.', 'Other devices have to sign in again with the new password.'))}</small></span><input type="checkbox" id="npo" checked style="width:22px;height:22px;accent-color:#fff"></label></div>
    <div class="err" id="npe"></div>
    <button class="btn" id="nps" style="margin-top:14px" disabled>${esc(tr('Lưu mật khẩu', 'Save password'))}</button>`);
  const p1 = s.querySelector('#np1') as HTMLInputElement, p2 = s.querySelector('#np2') as HTMLInputElement;
  const btn = s.querySelector('#nps') as HTMLButtonElement, err = s.querySelector('#npe') as HTMLElement, hint = s.querySelector('#nph') as HTMLElement;
  const check = () => {
    const mismatch = p2.value !== '' && p1.value !== p2.value;
    hint.textContent = mismatch ? tr('Hai mật khẩu không khớp.', "The passwords don't match.") : tr('Ít nhất 6 ký tự.', 'At least 6 characters.');
    hint.style.color = mismatch ? '#ff8a8a' : '';
    btn.disabled = p1.value.length < 6 || p1.value !== p2.value; err.textContent = '';
  };
  p1.oninput = check; p2.oninput = check; p1.focus();
  btn.onclick = async () => {
    btn.disabled = true;
    try {
      await sb.updatePassword(p1.value);
      if ((s.querySelector('#npo') as HTMLInputElement).checked) { try { await sb.signOutScope('others'); } catch { /* password already changed */ } }
      (s as any).close(); toast(tr('Đã đổi mật khẩu', 'Password changed'));
    } catch (e) { err.textContent = msg(e); btn.disabled = false; }
  };
}
