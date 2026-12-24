// Downloads in the Windows / Mac app: button on films and episodes, the Downloads page, smart downloads. iOS: Downloads.swift, SmartDownloads.swift. The files are kept by desktop/src-tauri/src/downloads.rs. docs/APP_SPEC.md 19.5
import * as A from './addons';
import { LANGS, lang, t } from './i18n';
import { deskHooks, deskPages, invoke, listen, playerTools, playHere, playIn } from './desktop';
import { pref, state } from './store';
import { avatarUrl, confirmBox, imgUrl, sheet } from './ui';
import { esc, toast } from './util';
import { getPlayer } from './views';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
export interface Dl {
  id: string; url: string; headers: Record<string, string>; title: string; meta: A.Meta & { src?: string }; videoId: string; season: number | null; episode: number | null; epName: string; auto: boolean;
  subs: { lang: string; addon: string; url: string; file: string }[]; file: string; size: number; have: number; speed: number; state: 'waiting' | 'loading' | 'paused' | 'failed' | 'done'; error: string; at: number;
}
let items: Dl[] = [];
export const active = () => items.filter((x) => x.state === 'loading' || x.state === 'waiting').length;
const of = (vid: string) => items.find((x) => x.videoId === vid);
const pct = (x: Dl) => (x.state === 'done' ? 100 : x.size ? Math.min(99, Math.floor((x.have / x.size) * 100)) : 0);
const bytes = (n: number) => (n >= 1e9 ? (n / 1e9).toFixed(1) + ' GB' : Math.round(n / 1e6) + ' MB');
const svg = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${d}</svg>`;
const DOWN = svg('<path d="M12 4v11M7 11l5 5 5-5M5 20h14"/>'), PAUSE = svg('<path d="M9 6v12M15 6v12"/>'), GO = svg('<path d="M8 5.500l10 6.500-10 6.500z" fill="currentColor"/>'), DONE = svg('<path d="M6 12.500l4 4 8-9"/>'), BIN = svg('<path d="M5 7h14M10 7V5h4v2M7 7l1 12h8l1-12M10.500 11v5M13.500 11v5"/>'), X = svg('<path d="M6 6l12 12M18 6L6 18"/>'), DIR = svg('<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>');

// ---- the round button: arrow, ring with pause / play, tick
function face(b: HTMLElement) {
  const x = of(b.dataset.dl!), k = x ? x.state + pct(x) : ''; if (b.dataset.k === k && b.firstChild) return; b.dataset.k = k;
  const stop = x && (x.state === 'paused' || x.state === 'failed');
  b.title = !x ? tr('Tải xuống', 'Download') : x.state === 'done' ? tr('Đã tải', 'Downloaded') : stop ? tr('Tải tiếp', 'Resume') : `${pct(x)}%`; b.classList.toggle('done', x?.state === 'done');
  b.innerHTML = !x ? DOWN : x.state === 'done' ? DONE : `<svg class="ring" viewBox="0 0 36 36"><circle cx="18" cy="18" r="16"/><circle class="v" cx="18" cy="18" r="16" pathLength="100" stroke-dasharray="${Math.max(3, pct(x))} 100"/></svg>${stop ? GO : PAUSE}`;
}
function ring(vid: string, cls: string, start: () => void) {
  const b = document.createElement('button'); b.className = cls + ' gdl'; b.dataset.dl = vid; face(b);
  b.onclick = (e) => { e.stopPropagation(); const x = of(vid); if (!x) start(); else if (x.state === 'done') location.hash = '#/downloads'; else void toggle(x); };
  return b;
}
deskHooks.decorate = (el, vid, start) => {
  el.querySelector('.gbtns')?.appendChild(ring(vid, 'gplus', () => start(vid)));
  el.querySelectorAll<HTMLElement>('.gep[data-v]').forEach((c) => c.querySelector('.gepmore')?.before(ring(c.dataset.v!, 'gepmore', () => start(c.dataset.v!))));
};

// ---- start
const real = async (u: string, vid: string) => { const d = await playerTools(); return d.isPlaceholder(u) ? await d.resolve(u, vid) : u; };
type Sub = { url: string; lang: string; addon: string };
const prio = (): string[] => { const p = state.current!; return (p.preferredSubs?.length ? p.preferredSubs : [p.primarySub, p.secondarySub]).filter((c): c is string => !!c && c !== 'unknown'); };
async function add(m: A.Meta, vid: string, st: A.Stream, subs: Sub[], auto = false) {
  const url = await real(st.url!, vid); if (!url) { if (!auto) toast(tr('Nguồn debrid không khả dụng', 'Debrid source not available')); return; }
  const v = m.videos?.find((x) => x.id === vid), n = vid.split(':'), series = m.type === 'series', season = series ? v?.season ?? +n[n.length - 2] : null, episode = series ? v?.episode ?? +n[n.length - 1] : null;
  const item = { id: crypto.randomUUID(), url, headers: st.headers ?? {}, title: series ? `${m.name} S${season}E${episode}` : m.name + (m.year ? ` (${String(m.year).slice(0, 4)})` : ''), videoId: vid, season, episode, epName: v?.title ?? '', auto, subs: subs.slice(0, 8).map((s) => ({ url: s.url, lang: s.lang, addon: s.addon })),
    meta: { id: m.id, type: m.type, name: m.name, poster: m.poster, background: m.background, src: url === st.url ? undefined : st.url } };
  try { await invoke('dl_start', { item }); if (!auto) toast(tr('Đã thêm vào tải xuống', 'Added to downloads')); } catch (e) { toast(tr('Không tải được: ', 'Could not download: ') + e); }
}
deskHooks.download = async (m, vid, st) => {
  const own: Sub[] = (st.subs ?? []).map((s) => ({ url: s.url, lang: s.lang || 'und', addon: st.addon })), codes = prio();
  const net = (await A.subtitles(state.addons, m.type, vid).catch(() => [] as A.Sub[])), first = (c: string) => net.find((s) => A.subMatches(s.lang, c));
  if (!pref('askDownloadSubs', false)) { void add(m, vid, st, [...own, ...codes.slice(0, 2).map(first).filter((s): s is A.Sub => !!s)]); return; }
  const loose = codes.flatMap((c) => net.filter((s) => A.subMatches(s.lang, c))), all: Sub[] = [...loose, ...own], on = new Set<Sub>(codes.map(first).filter((s): s is A.Sub => !!s)), name = (l: string) => LANGS.find((x) => A.subMatches(l, x.code))?.name ?? l;
  const s = sheet(`<h3>${esc(tr('Phụ đề tải kèm', 'Subtitles to download'))}</h3><div class="dsubs"></div><button class="btn" data-go style="width:100%"></button><button class="link" data-no style="width:100%;margin-top:8px">${esc(tr('Tải xuống không kèm phụ đề', 'Download without subtitles'))}</button>`), box = s.querySelector('.dsubs')!;
  const row = (x: Sub) => `<label class="item"><span>${esc(name(x.lang))}<small>${esc(x.addon)}</small></span><input type="checkbox" data-i="${all.indexOf(x)}" ${on.has(x) ? 'checked' : ''}></label>`;
  box.innerHTML = (loose.length ? `<h3 class="sec">${esc(tr('Phụ đề rời', 'Loose subtitles'))}</h3><div class="list">${loose.map(row).join('')}</div>` : '') + (own.length ? `<h3 class="sec">${esc(tr('Phụ đề từ addon của luồng', "From the stream's addon"))}</h3><div class="list">${own.map(row).join('')}</div>` : '') || `<p class="note">${esc(tr('Không tìm thấy phụ đề', 'No subtitles found'))}</p>`;
  const go = s.querySelector<HTMLElement>('[data-go]')!, say = () => { go.textContent = tr(`Tải xuống (${on.size} phụ đề)`, `Download (${on.size} subtitles)`); }; say();
  box.addEventListener('change', (e) => { const i = e.target as HTMLInputElement, x = all[+i.dataset.i!]; if (i.checked) on.add(x); else on.delete(x); say(); });
  go.onclick = () => { (s as any).close(); void add(m, vid, st, [...on]); }; s.querySelector<HTMLElement>('[data-no]')!.onclick = () => { (s as any).close(); void add(m, vid, st, []); };
};
/** Pause or carry on; a debrid link may have expired meanwhile, so it is asked for again. */
async function toggle(x: Dl) {
  let url: string | null = null; if ((x.state === 'failed' || x.state === 'paused') && x.meta.src) url = await real(x.meta.src, x.videoId).catch(() => null);
  await invoke('dl_toggle', { id: x.id, url });
}
async function remove(x: Dl[], q: string) { if (await confirmBox(q)) for (const i of x) await invoke('dl_remove', { id: i.id }).catch((e) => toast(String(e))); }

// ---- play
const startOf = (vid: string) => { const h = state.current?.history?.find((x) => x.videoID === vid); return h && h.duration > 0 && h.position / h.duration < 0.95 ? h.position : 0; };
function play(x: Dl, m: A.Meta = x.meta) {
  const at = 'orbo-file://dl/' + x.id, subs = x.subs.flatMap((s, i) => (s.file ? [{ url: `${at}/${i}`, lang: s.lang }] : [])), st: A.Stream = { addon: tr('Đã tải', 'Downloaded'), name: x.file, detail: bytes(x.size), url: at, filename: x.file, playable: true, subs };
  if (getPlayer() === 'orbo') void playHere({ meta: m, vid: x.videoId, url: at, start: startOf(x.videoId), streams: [st], stream: st, fallback: false });
  else void playIn(getPlayer() === 'browser' ? 'orbo' : getPlayer(), at, subs[0]?.url, startOf(x.videoId), x.title);
}
/** Play on a title that is already here uses the file. */
deskHooks.saved = (m, vid) => { const x = of(vid); if (x?.state !== 'done' || getPlayer() === 'browser') return false; play(x, m); return true; };

// ---- page
const status = (x: Dl) => (x.state === 'failed' ? tr('Lỗi, bấm ▶ để thử lại', 'Failed, press ▶ to try again') + (x.error ? ` · ${x.error === 'not a file' ? tr('nguồn này không phải một file', 'this source is not a file') : x.error}` : '')
  : x.state === 'paused' ? `${tr('Đã tạm dừng', 'Paused')} · ${pct(x)}%` : x.state === 'waiting' ? tr('Đang chờ', 'Waiting') : x.state === 'done' ? bytes(x.size)
  : `${pct(x)}% · ${bytes(x.have)}${x.size ? ' / ' + bytes(x.size) : ''}${x.speed ? ` · ${(x.speed / 1e6).toFixed(1)} MB/s${x.size ? ` · ${left((x.size - x.have) / x.speed)}` : ''}` : ''}`);
const left = (s: number) => (s >= 3600 ? tr(`còn ${Math.floor(s / 3600)} giờ ${Math.round((s % 3600) / 60)} phút`, `${Math.floor(s / 3600)} h ${Math.round((s % 3600) / 60)} min left`) : s >= 60 ? tr(`còn ${Math.round(s / 60)} phút`, `${Math.round(s / 60)} min left`) : tr(`còn ${Math.round(s)} giây`, `${Math.round(s)} s left`));
const line = (x: Dl, title: string) => `<div class="dli" data-id="${x.id}"><button class="dlp" data-a="play" ${x.state === 'done' ? '' : 'disabled'}>${GO}</button><div class="dlt"><b>${esc(title)}</b><i class="dlbar" ${x.state === 'done' ? 'hidden' : ''}><i style="width:${pct(x)}%"></i></i><small class="${x.state === 'failed' ? 'bad' : ''}">${esc(status(x))}</small></div>
  ${x.state === 'done' ? `<button data-a="show" title="${esc(tr('Mở thư mục', 'Show in folder'))}">${DIR}</button>` : `<button data-a="toggle" title="${esc(x.state === 'paused' || x.state === 'failed' ? tr('Tải tiếp', 'Resume') : tr('Tạm dừng', 'Pause'))}">${x.state === 'paused' || x.state === 'failed' ? GO : PAUSE}</button>`}<button data-a="rm" class="bad" title="${esc(x.state === 'done' ? t('delete') : tr('Hủy tải xuống', 'Cancel download'))}">${x.state === 'done' ? BIN : X}</button></div>`;
let page: HTMLElement | null = null, shape = '', dir = '';
function draw() {
  const el = page; if (!el?.isConnected || !el.querySelector('.dlpage')) { page = null; return; }
  const now = dir + items.map((x) => x.id + x.state + x.error).join();
  if (now === shape) { for (const x of items) { const r = el.querySelector<HTMLElement>(`.dli[data-id="${x.id}"]`); if (!r || x.state === 'done') continue; r.querySelector<HTMLElement>('.dlbar i')!.style.width = pct(x) + '%'; r.querySelector('small')!.textContent = status(x); } return; }
  shape = now; const groups = new Map<string, Dl[]>(); for (const x of items) groups.set(x.meta.id, [...(groups.get(x.meta.id) ?? []), x]);
  el.innerHTML = `<div class="page dlpage"><h1 class="big">${esc(tr('Tải xuống', 'Downloads'))}</h1><div class="dlhead"><span>${DIR}<span>${esc(dir)}</span></span><small>${items.length ? esc(bytes(items.reduce((n, x) => n + (x.state === 'done' ? x.size : x.have), 0))) : ''}</small><button class="link" data-f="open">${esc(tr('Mở thư mục', 'Open folder'))}</button><button class="link" data-f="pick">${esc(tr('Đổi thư mục', 'Change folder'))}</button></div>
    ${items.length ? [...groups.values()].map((g) => { const f = g[0], series = f.meta.type === 'series', eps = [...g].sort((a, b) => (a.season! - b.season!) || (a.episode! - b.episode!)); return `<section class="dlc"><a href="#/title/${f.meta.type}/${encodeURIComponent(f.meta.id)}"><img src="${esc(imgUrl(f.meta.poster) || avatarUrl(1))}" alt=""></a><div>${series ? `<h2>${esc(f.meta.name)}<small>${esc(((n) => tr(`${n} tập đã tải`, `${n} ${n === 1 ? 'episode' : 'episodes'} downloaded`))(g.filter((x) => x.state === 'done').length))}</small></h2>` : ''}${eps.map((x) => line(x, series ? `S${x.season} E${x.episode}${x.epName ? ' · ' + x.epName : ''}` : x.meta.name)).join('')}</div></section>`; }).join('')
      : `<div class="empty">${esc(tr('Chưa có gì. Bấm nút mũi tên ở trang phim hoặc tập phim để tải về xem khi không có mạng.', 'Nothing here yet. Use the arrow button on a film or an episode to keep it for watching offline.'))}</div>`}</div>`;
  el.querySelectorAll<HTMLElement>('[data-f]').forEach((b) => (b.onclick = async () => { if (b.dataset.f === 'open') void invoke('dl_show', { id: null }).catch((e) => toast(String(e))); else { dir = await invoke<string>('dl_folder', { pick: true }); draw(); } }));
  el.querySelectorAll<HTMLElement>('.dli [data-a]').forEach((b) => (b.onclick = () => {
    const x = items.find((i) => i.id === b.closest<HTMLElement>('.dli')!.dataset.id); if (!x) return; const a = b.dataset.a;
    if (a === 'play') play(x); else if (a === 'toggle') void toggle(x); else if (a === 'show') void invoke('dl_show', { id: x.id }).catch(() => toast(tr('Không còn file này', 'The file is gone')));
    else void remove([x], x.state === 'done' ? tr('Xóa bản đã tải?', 'Delete this download?') : tr('Hủy bản đang tải? Phần đã tải dở sẽ bị xóa.', 'Cancel this download? The partly downloaded file is deleted.'));
  }));
}
deskPages.downloads = (el) => { page = el; shape = ''; el.innerHTML = '<div class="dlpage"></div>'; void invoke<string>('dl_folder', { pick: false }).then((d) => { dir = d; draw(); }); };

// ---- smart downloads: an episode was watched to the end -> its file goes, the next episode comes (APP_SPEC 17.4)
deskHooks.playing = (m) => {
  if (m.type !== 'series' || !pref('smartDownloads', false) || !items.some((x) => x.meta.id === m.id)) return; const seen = () => new Set((state.current?.history ?? []).filter((h) => h.imdb === m.id.split(':')[0] || h.imdb === m.id).filter((h) => h.completed || (h.duration > 0 && h.position / h.duration >= 0.9)).map((h) => h.videoID)), before = seen();
  addEventListener('orbo-hist', () => { void (async () => {
    const news = [...seen()].filter((v) => !before.has(v)); if (!news.length) return; for (const v of news) { const x = of(v); if (x?.state === 'done') await invoke('dl_remove', { id: x.id }); }
    const full = m.videos?.length ? m : await A.meta(state.addons, 'series', m.id); if (!full) return;
    const eps = (full.videos ?? []).filter((v) => (v.season ?? 0) > 0).sort((a, b) => a.season! - b.season! || a.episode! - b.episode!), i = Math.max(...news.map((v) => eps.findIndex((e) => e.id === v))), next = eps[i + 1];
    if (i < 0 || !next || of(next.id) || (next.released && Date.parse(next.released) > Date.now())) return;
    const d = await playerTools(), st = d.order(await d.collect(full, next.id, Math.max(state.current?.stream?.timeout ?? 3, 6)), undefined, d.seriesPick(full)).find((x) => x.playable && x.url); if (!st) return;
    const net = await A.subtitles(state.addons, 'series', next.id).catch(() => [] as A.Sub[]); await add(full, next.id, st, [...(st.subs ?? []).map((s) => ({ url: s.url, lang: s.lang || 'und', addon: st.addon })), ...prio().slice(0, 2).flatMap((c) => net.find((s) => A.subMatches(s.lang, c)) ?? [])], true);
  })(); }, { once: true });
};

export async function initDownloads(changed: () => void) {
  const got = (l: Dl[]) => {
    const n = active(), was = new Map(items.map((x) => [x.id, x.state])); items = l;
    for (const x of l) if (x.state === 'done' && was.has(x.id) && was.get(x.id) !== 'done') { const s = `${x.title}`; toast(tr('Đã tải xong: ', 'Downloaded: ') + s); if (Notification.permission === 'granted' && !document.hasFocus()) new Notification(tr('Đã tải xong', 'Download complete'), { body: s, data: { href: '#/downloads' } }); }
    document.querySelectorAll<HTMLElement>('.gdl[data-dl]').forEach(face); draw(); if (active() !== n) changed();
  };
  await listen<Dl[]>('downloads', got); got(await invoke<Dl[]>('dl_list'));
}
