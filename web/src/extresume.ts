// After an external player (VLC / Outplayer / Infuse) was opened, ask on return whether the title was finished.
// Finished -> marked watched (series: the next episode becomes the "Play" target); not finished -> a slider (0..runtime) sets where it stopped.
import { sheet } from './ui';
import { state, edit, recordWatch, persist } from './store';
import { esc, haptic } from './util';
import { lang } from './i18n';
const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);

interface Pending { m: { id: string; type: string; name: string; poster?: string }; videoID: string; secs: number; at: number; profile: string; }
const KEY = 'orbo.extpending';
let showing = false;

export function runtimeSecs(runtime: string | undefined, series: boolean): number {
  const n = parseInt(String(runtime ?? '').replace(/[^\d]/g, ''), 10);
  return (n > 0 && n < 600 ? n : series ? 45 : 110) * 60;
}
export function rememberExternal(m: Pending['m'], videoID: string, secs: number) {
  try { localStorage.setItem(KEY, JSON.stringify({ m: { id: m.id, type: m.type, name: m.name, poster: m.poster }, videoID, secs, at: Date.now(), profile: state.current?.id ?? '' } as Pending)); } catch { /* */ }
}
const fmt = (s: number) => { const h = Math.floor(s / 3600), mi = Math.floor((s % 3600) / 60), se = s % 60; return (h ? `${h}:${String(mi).padStart(2, '0')}` : String(mi)) + `:${String(se).padStart(2, '0')}`; };

export function askExternalResume() {
  if (showing) return;
  let p: Pending | null = null; try { p = JSON.parse(localStorage.getItem(KEY) ?? 'null'); } catch { /* */ }
  if (!p || p.profile !== (state.current?.id ?? '') || Date.now() - p.at < 8000) return;   // too soon = the player did not even open yet
  if (Date.now() - p.at > 24 * 3600_000) { localStorage.removeItem(KEY); return; }
  showing = true; const pend = p;
  const done = () => { localStorage.removeItem(KEY); showing = false; };
  const s = sheet(`<div class="extq"><small>${esc(tr('PLAYER NGOÀI', 'EXTERNAL PLAYER'))}</small><h3>${esc(pend.m.name)}</h3>
    <p>${esc(tr('Bạn đã xem xong chưa?', 'Did you finish watching?'))}</p>
    <div class="extbtns"><button class="cbtn full" id="ext-no">${esc(tr('Chưa xong', 'Not finished'))}</button><button class="cbtn white full" id="ext-yes">${esc(tr('Đã xem xong', 'Finished'))}</button></div></div>`, done);
  (s.querySelector('.sheet') as HTMLElement).classList.add('extsheet');
  const box = s.querySelector('.extq') as HTMLElement;
  (s.querySelector('#ext-yes') as HTMLElement).onclick = () => { haptic(); recordWatch(pend.m, pend.videoID, true); (s as any).close(); if (location.hash.startsWith('#/title/')) location.reload(); };
  (s.querySelector('#ext-no') as HTMLElement).onclick = () => {
    haptic(); const total = pend.secs;
    box.innerHTML = `<small>${esc(tr('PLAYER NGOÀI', 'EXTERNAL PLAYER'))}</small><h3>${esc(pend.m.name)}</h3><p>${esc(tr('Kéo đến chỗ bạn dừng.', 'Drag to where you stopped.'))}</p>
      <div class="extpos"><b id="ext-t">0:00</b><span>/ ${fmt(total)}</span></div>
      <input type="range" id="ext-r" min="0" max="${total}" step="10" value="0" class="extrange">
      <div class="extbtns"><button class="cbtn full" id="ext-skip">${esc(tr('Bỏ qua', 'Skip'))}</button><button class="cbtn white full" id="ext-save">${esc(tr('Lưu', 'Save'))}</button></div>`;
    const r = box.querySelector('#ext-r') as HTMLInputElement, t = box.querySelector('#ext-t') as HTMLElement;
    r.oninput = () => { t.textContent = fmt(+r.value); const pc = (+r.value / total) * 100; r.style.setProperty('--p', pc + '%'); };
    r.style.setProperty('--p', '0%');
    (box.querySelector('#ext-skip') as HTMLElement).onclick = () => (s as any).close();
    (box.querySelector('#ext-save') as HTMLElement).onclick = () => {
      haptic(); const pos = +r.value;
      edit((x) => {
        const h = { videoID: pend.videoID, imdb: pend.m.id.split(':')[0], type: pend.m.type, name: pend.m.name, poster: pend.m.poster ?? null, watchedAt: Date.now(), position: pos, duration: total, completed: false };
        x.history = [h, ...(x.history ?? []).filter((y) => y.videoID !== pend.videoID)].slice(0, 200);
      }); persist(state.current!); (s as any).close(); if (location.hash.startsWith('#/title/')) location.reload();
    };
  };
}
