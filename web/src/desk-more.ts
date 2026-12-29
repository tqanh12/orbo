// What the phone apps do outside their pages: orbo:// links and shortcuts (APP_SPEC 17.2), the remote switch and "new version" (2.4), About. Desktop only.
import { DESKTOP } from './config';
import { pinFlow } from './auth-views';
import { deskHooks, deskPages, invoke, listen, openLink, OS } from './desktop';
import { lang, t } from './i18n';
import { scan } from './notifier';
import { edit, mergeDel, state } from './store';
import { askPin, sheet } from './ui';
import { esc, toast } from './util';
import { getPlayer, PLAYERS } from './views';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
export const VERSION = '1.0.2', BUILD = +(import.meta.env.VITE_DESK_BUILD ?? 0) || 0;   // 0 = built by hand: never "too old"
const REPO = 'https://github.com/tqanh12/orbo';
// Windows, Linux and Mac have official releases, made by hand ("windows", "linux", "mac"); "latest-desktop" changes with every merge and is for testing.
// Linux has three package types, so it gets the release page to pick from.
const TEST = 'latest-desktop', OFFICIAL = OS === 'Windows' ? 'windows' : OS === 'Linux' ? 'linux' : OS === 'Mac' ? 'mac' : TEST, file = (tag = OFFICIAL) => (OS === 'Linux' ? `${REPO}/releases/tag/${tag}` : `${REPO}/releases/download/${tag}/` + (OS === 'Mac' ? 'Orbo-mac.dmg' : 'Orbo-windows-setup.exe'));
/** What a release holds: the file for this system with its SHA-256, and its number, from the release's title, "... (test, build 86)", or in the notes of an official one, "This is build 137"; 0 = no such release, -1 = no connection. */
const release = (tag: string): Promise<Build & { build: number; sha256?: string }> => fetch(`https://api.github.com/repos/tqanh12/orbo/releases/tags/${tag}`).then((r) => r.json()).then((r) => {
  const a = (r?.assets ?? []).find((x: any) => x.name === (OS === 'Linux' ? 'Orbo-linux.AppImage' : OS === 'Mac' ? 'Orbo-mac.dmg' : 'Orbo-windows-setup.exe')), sha256 = /^sha256:([0-9a-f]{64})$/i.exec(a?.digest ?? '')?.[1];
  return { build: +(/build (\d+)/.exec(`${r?.name}\n${r?.body}`)?.[1] ?? 0), version: /\d+\.\d+\.\d+/.exec(r?.name ?? '')?.[0], url: sha256 && a.browser_download_url, sha256 };
}).catch(() => ({ build: -1 }));

// ---- links: wait until a profile is open, then go there
const inside = () => !!document.querySelector('.shell') && !!state.current;
let wanted: string | null = null;
function open(link: string) {
  if (link.startsWith('#/')) { location.hash = link; return; }
  const m = /^orbo:\/\/([a-z]+)\/?([^?#]*)/.exec(link); if (!m) return; const parts = m[2].split('/').filter(Boolean).map((x) => { try { return decodeURIComponent(x); } catch { return x; } }), hist = state.current?.history ?? [];
  const go = (h: string) => { location.hash = '#/' + h; };
  const play = (h?: { type: string; imdb: string }) => { if (!h) { go('home'); return; } go(`title/${h.type}/${encodeURIComponent(h.imdb)}`); const until = Date.now() + 15_000, look = window.setInterval(() => { const b = document.querySelector<HTMLElement>('#dview.on #play'); if (b || Date.now() > until) { clearInterval(look); b?.click(); } }, 200); };
  if (m[1] === 'title' && parts.length >= 2 && /^(movie|series)$/.test(parts[0])) go(`title/${parts[0]}/${encodeURIComponent(parts[1])}`);
  else if (m[1] === 'resume' && parts[0]) play(hist.find((h) => h.videoID === parts[0]));
  else if (m[1] === 'open') { if (parts[0] === 'search') { go('search'); setTimeout(() => document.querySelector<HTMLElement>('#view input')?.focus(), 300); } else if (parts[0] === 'downloads' && !state.current?.kid) go('downloads'); else if (parts[0] === 'continue') play(hist.find((h) => !h.completed && h.duration > 0 && h.position / h.duration > 0.02 && h.position / h.duration < 0.95 && !(state.current?.hidden ?? []).some((x: { id: string }) => x.id === h.imdb))); else go('home'); }
}
function later() { if (!wanted) return; if (inside()) { const w = wanted; wanted = null; open(w); } else setTimeout(later, 400); }
const take = async () => { const l = await invoke<string | null>('take_link').catch(() => null); if (l) { wanted = l; later(); } };
let named = '';
/** Menu of the taskbar button or Dock icon: the three shortcuts of the phone's app icon, in the profile's language. */
export function shortcuts() {
  if (!inside() || state.current!.kid) return; const l: [string, string][] = [[t('search'), 'orbo://open/search'], [t('history'), 'orbo://open/continue'], [tr('Tải xuống', 'Downloads'), 'orbo://open/downloads']], k = JSON.stringify(l); if (k === named) return; named = k;
  void invoke('shortcuts', { items: l }).catch((e) => console.warn('[orbo] shortcuts', e));
}

// ---- remote switch
interface Build { version?: string; build?: number; url?: string; notes?: string }
interface Remote { desktop?: Build & { minBuild?: number }; disabled?: boolean; message?: string; notice?: { id?: string; title?: string; body?: string; force?: boolean } | null }
const KEY = 'orbo.remote', saved = (): Remote => { try { return JSON.parse(localStorage.getItem(KEY) ?? '{}') ?? {}; } catch { return {}; } };
const link = (b?: Build) => (/^https:\/\//.test(b?.url ?? '') ? b!.url! : file());
/** The newest official release (or, for a test build, what the button in About found), when newer than this one; else what docs/remote.json announces. */
let fresh: (Build & { sha256?: string }) | null = null;
export const update = (): Build | null => { if (fresh) return fresh; const d = saved().desktop; return BUILD && (d?.build ?? 0) > BUILD ? d! : null; };
export const updateRow = () => { const u = update(); return u ? `<button class="item upd" data-upd><span><b>${esc(tr('Có bản cập nhật', 'Update available'))}</b><small>${esc((u.version ? `v${u.version} · ` : '') + tr('Cập nhật ngay', 'Update now'))}</small>${u.notes ? `<small>${esc(u.notes)}</small>` : ''}</span></button>` : ''; };
export const getUpdate = () => void offer(true);

// ---- update from inside the app: desktop/src-tauri/src/update.rs fetches, checks and starts it
const LATER = 'orbo.update.later';
let looked = 0, from = OFFICIAL;
/** By itself: once an hour at most, only the official release. Mac has none yet. */
async function look() {
  if (!BUILD || OFFICIAL === TEST || Date.now() - looked < 3600_000) return; looked = Date.now();
  const r = await release(OFFICIAL); if (r.build < 0) { looked = 0; return; }
  if (r.build <= BUILD) return; fresh = r; from = OFFICIAL; dispatchEvent(new Event('orbo-notif')); void offer();
}
let waiting = 0;
/** The question. Unasked it waits for a profile and never comes over a film or another panel; "Later" keeps it quiet for a day (the bell still has it). */
async function offer(asked = false): Promise<void> {
  const u = fresh; if (!u) { openLink(link(update() ?? undefined)); return; }
  if (document.getElementById('upbox')) return; clearTimeout(waiting);
  if (!asked) {
    if (state.current?.kid && inside()) return; const [b, until] = (localStorage.getItem(LATER) ?? '').split(' ').map(Number); if (b === u.build && Date.now() < until) return;
    if (!inside() || document.documentElement.classList.contains('playing') || document.querySelector('.scrim')) { waiting = window.setTimeout(() => void offer(), 3000); return; }
  }
  const self = !!u.sha256 && (await invoke<string>('update_how').catch(() => 'link')) === 'self'; if (document.getElementById('upbox')) return;
  let loading = false, broken = false;
  const s = sheet(`<div id="upbox"><h3>${esc(tr('Có bản Orbo mới', 'New version of Orbo'))}</h3><p class="note">${esc((u.version ? `${u.version} · ` : '') + tr(`bản ${u.build}`, `build ${u.build}`))}</p><p class="note" id="upsay">${esc(self ? tr('Orbo tự tải, cài rồi mở lại. Hồ sơ và phim đã tải vẫn còn.', 'Orbo downloads it, installs it and opens again. Profiles and downloaded films stay.') : tr('Tải về rồi cài đè lên bản đang dùng. Hồ sơ và phim đã tải vẫn còn.', 'Download it and install it over this one. Profiles and downloaded films stay.'))}</p><div class="upbar" hidden><i></i></div><div class="extbtns"><button class="cbtn full" id="upno">${esc(tr('Để sau', 'Later'))}</button><button class="cbtn white full" id="upgo">${esc(self ? tr('Cập nhật', 'Update') : tr('Tải về', 'Download'))}</button></div></div>`,
    () => { if (loading) void invoke('update_stop'); localStorage.setItem(LATER, `${u.build} ${Date.now() + 86_400_000}`); });
  s.classList.add('cmpop'); const q = <E extends HTMLElement>(x: string) => s.querySelector<E>(x)!, no = q('#upno'), go = q('#upgo'), say = q('#upsay'), bar = q('.upbar'), close = () => (s as any).close();
  s.addEventListener('click', (e) => { if (loading && e.target === s) e.stopImmediatePropagation(); }, true);   // a click beside it must not throw the download away
  no.onclick = close;
  go.onclick = async () => {
    if (!self || broken) { openLink(file(from)); close(); return; }
    loading = true; bar.hidden = false; go.hidden = true; no.textContent = t('cancel'); say.textContent = tr('Đang tải…', 'Downloading…'); progress = (have, size) => { const n = size ? Math.min(100, Math.floor((have / size) * 100)) : 0; q('.upbar i').style.width = n + '%'; say.textContent = tr(`Đang tải ${n}%`, `Downloading ${n}%`); };
    const err = await invoke('update_get', { url: u.url, sha256: u.sha256 }).then(() => '', String); loading = false; progress = null; if (!err || !s.isConnected) { if (!err) say.textContent = tr('Đang mở bản mới…', 'Opening the new version…'); return; }
    broken = true; bar.hidden = true; go.hidden = false; go.textContent = tr('Tải bằng trình duyệt', 'Download in the browser'); no.textContent = tr('Để sau', 'Later');
    say.textContent = err === 'mismatch' ? tr('File tải về không khớp nên chưa cài. Hãy thử lại sau ít phút.', 'The downloaded file did not match, so it was not installed. Try again in a few minutes.') : tr('Không tự cập nhật được: ', 'Could not update by itself: ') + err;
  };
}
let progress: ((have: number, size: number) => void) | null = null;
function wall() {
  const r = saved(), old = !!BUILD && BUILD < (r.desktop?.minBuild ?? 0), on = r.disabled === true || old; let w = document.getElementById('orbo-wall'); if (!on) { w?.remove(); return; }
  if (!w) { w = document.createElement('div'); w.id = 'orbo-wall'; document.body.appendChild(w); }
  w.innerHTML = `<div><b>ORBO</b><p>${esc(r.message || (r.disabled ? tr('Orbo đang tạm ngừng.', 'Orbo is temporarily unavailable.') : tr('Hãy cài bản Orbo mới nhất.', 'Please install the latest version of Orbo.')))}</p>${r.disabled ? '' : `<button class="btn">${esc(tr('Tải về', 'Download'))}</button>`}</div>`;
  const b = w.querySelector('button'); if (b) b.onclick = () => openLink(link(r.desktop));
}
let asked = 0;
async function remote() {
  if (Date.now() - asked < 600_000) return; asked = Date.now();
  const r: Remote | null = await fetch(`https://tqanh12.github.io/orbo/remote.json?t=${Math.floor(Date.now() / 60_000)}`, { cache: 'no-store', signal: AbortSignal.timeout?.(10_000) }).then((x) => (x.ok ? x.json() : null)).catch(() => null);
  if (!r || typeof r !== 'object') return; localStorage.setItem(KEY, JSON.stringify(r)); wall(); dispatchEvent(new Event('orbo-notif'));
  const n = r.notice; if (!n?.id || !(n.title || n.body) || (localStorage.getItem('orbo.seenNotice') === n.id && !n.force)) return;
  const s = sheet(`<h3>${esc(n.title ?? '')}</h3><p class="note" style="margin:0 0 18px">${esc(n.body ?? '')}</p><button class="btn" id="nok">${n.force ? esc(tr('Tải về', 'Download')) : 'OK'}</button>`); s.classList.add('cmpop', 'mid');
  s.querySelector<HTMLElement>('#nok')!.onclick = () => { if (n.force) { openLink(link(r.desktop)); return; } localStorage.setItem('orbo.seenNotice', n.id!); (s as any).close(); };
}

// ---- About
deskPages.about = (el) => {
  const row = (a: string, b: string) => `<div class="item"><span>${esc(a)}</span><span class="v">${esc(b)}</span></div>`;
  el.innerHTML = `<div class="page"><div data-g="about"><div class="list">${row('Orbo', `${VERSION} (${BUILD || 'dev'})`)}${row(tr('Hệ máy', 'System'), OS === 'Mac' ? 'macOS' : OS)}${row(t('player'), PLAYERS.find(([k]) => k === getPlayer())?.[1] ?? '')}${getPlayer() === 'orbo' ? row(tr('Bộ phát phim', 'Playback engine'), 'libmpv') : ''}
    <button class="item" id="chk"><span>${esc(tr('Kiểm tra bản mới', 'Check for a new version'))}<small></small></span><span class="v">›</span></button><a class="item" href="${REPO}" target="_blank" rel="noopener"><span>GitHub</span><span class="v">›</span></a></div>
    <p class="note">${esc(tr('Có bản mới thì Orbo hỏi trước rồi mới cài. Hồ sơ và phim đã tải vẫn còn.', 'Orbo asks before it installs a new version. Profiles and downloaded films stay.'))}</p>${update() ? `<div class="list">${updateRow()}</div>` : ''}</div></div>`;
  const b = el.querySelector<HTMLElement>('#chk')!, say = b.querySelector('small')!; let newer = false; const up = el.querySelector<HTMLElement>('[data-upd]'); if (up) up.onclick = getUpdate;
  b.onclick = async () => {
    if (newer) { void offer(true); return; } say.textContent = tr('Đang kiểm tra…', 'Checking…');
    let r = await release(from = OFFICIAL); if (OFFICIAL !== TEST && r.build > 0 && BUILD > r.build) r = await release(from = TEST); const n = r.build;   // newer than the official one: a test build, which follows the test release
    if (!b.isConnected) return;
    newer = n > BUILD && BUILD > 0; if (newer) fresh = r; say.textContent = n < 0 ? tr('Không kết nối được', 'No connection') : newer ? tr(`Có bản ${n}. Bấm để cập nhật.`, `Build ${n} is out. Press to update.`) : !BUILD || !n ? tr('Không rõ bản đang dùng', 'This build has no number') : tr('Đang dùng bản mới nhất', 'You have the latest version');
  };
};

// ---- watch history as on iOS: episode, how far, when; a row can be taken out (also from Continue watching)
deskHooks.history = (el) => {
  const l = state.current?.history ?? [], when = (n: number) => new Date(n).toLocaleString(lang(), { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' });
  const sub = (h: typeof l[0]) => { const p = h.videoID.split(':'); return [h.type === 'series' && p.length >= 3 ? `S${p[p.length - 2]} E${p[p.length - 1]}` : '', h.completed ? tr('Đã xem xong', 'Watched') : `${h.duration > 0 ? Math.round((h.position / h.duration) * 100) : 0}%`, when(h.watchedAt)].filter(Boolean).join(' · '); };
  el.innerHTML = `<div class="page"><h3 class="sec">${esc(tr('Lịch sử xem', 'Watch history'))}</h3>${l.length ? `<div class="list">${l.map((h) => `<div class="item hrow"><a href="#/title/${esc(h.type)}/${encodeURIComponent(h.imdb)}"><img src="${esc(h.poster ?? '')}" alt="" loading="lazy"><span>${esc(h.name || h.imdb)}<small>${esc(sub(h))}</small></span></a><button class="v" data-hd="${esc(h.videoID)}">${esc(t('delete'))}</button></div>`).join('')}</div>` : `<div class="empty">${esc(tr('Chưa có lịch sử xem.', 'No watch history yet.'))}</div>`}</div>`;
  el.querySelectorAll<HTMLElement>('[data-hd]').forEach((b) => (b.onclick = () => { const id = b.dataset.hd!; edit((x) => { x.history = x.history.filter((h) => h.videoID !== id); x.histDel = mergeDel(x.histDel ?? {}, { [id]: Date.now() }); }); b.closest('.item')!.remove(); if (!el.querySelector('.hrow')) deskHooks.history!(el); dispatchEvent(new Event('orbo-hist')); }));
};
// a PIN is only changed or taken off by somebody who knows it, and a new one is typed twice
deskHooks.pin = async (remove, done) => {
  const cur = state.current?.pin ?? null;
  if (remove) { if (!cur || (await askPin(cur))) edit((x) => { x.pin = null; }); } else { const n = await pinFlow(cur); if (n) edit((x) => { x.pin = n; }); }
  done();
};

export function initMore() {
  if (!DESKTOP) return; wall(); void listen('deep-link', () => void take()); void take(); const news = () => { void remote(); void look(); }; news(); addEventListener('focus', news); setInterval(news, 3600_000);
  void listen<[number, number]>('update', ([have, size]) => progress?.(have, size));
  setInterval(() => void scan(), 1800_000);   // an app stays open for days; scan() itself waits 3 hours between two looks
  addEventListener('offline', () => toast(tr('Mất mạng. Phim đã tải vẫn xem được.', 'No connection. Downloaded films still play.')));
}
