// External sources in the Windows / Mac app: Jellyfin, Emby and Plex servers, folders and files on this computer. iOS: MediaSources.swift, Plex.swift. docs/APP_SPEC.md 10 and 19.6
// Nothing here goes to the account: servers, folders and the place in a film stay on this computer.
import type { Meta, Stream } from './addons';
import { lang, t } from './i18n';
import { deskPages, invoke, openLink, playHere, playIn } from './desktop';
import { confirmBox, sheet } from './ui';
import { esc, toast } from './util';
import { getPlayer } from './views';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
const svg = (d: string) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${d}</svg>`;
const IC = { disk: svg('<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.500h.1M7 16.500h.1"/>'), dir: svg('<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'), film: svg('<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M8 5v14M16 5v14M3 12h18"/>'), plus: svg('<path d="M12 5v14M5 12h14"/>'), bin: svg('<path d="M5 7h14M10 7V5h4v2M7 7l1 12h8l1-12"/>'), back: svg('<path d="M15 5l-7 7 7 7"/>'), done: svg('<path d="M6 12.500l4 4 8-9"/>') };

type Kind = 'jellyfin' | 'emby' | 'plex';
interface Server { id: string; kind: Kind; name: string; url: string; user: string; token: string; alts?: string[] }
interface Item { id: string; name: string; type: string; text: string; year?: number; minutes?: number; index?: number; season?: number; seen: boolean; at: number; image?: string; play?: string; source?: string; container?: string; subs: { url: string; lang: string }[] }
const KIND: Record<Kind, string> = { jellyfin: 'Jellyfin', emby: 'Emby', plex: 'Plex' };
const read = (): Server[] => { try { return JSON.parse(localStorage.getItem('orbo.ext.servers') ?? '[]'); } catch { return []; } };
let servers = read(); const keep = () => localStorage.setItem('orbo.ext.servers', JSON.stringify(servers));
const device = () => { let d = localStorage.getItem('orbo.ext.device'); if (!d) localStorage.setItem('orbo.ext.device', (d = crypto.randomUUID())); return d; };

// ---- one request; network trouble and "not allowed" are told apart
class Refused extends Error {}
async function call(url: string, headers: Record<string, string>, body?: unknown, secs = 20, method = body === undefined ? 'GET' : 'POST'): Promise<any> {
  const b = new Uint8Array(await invoke<ArrayBuffer>('fetch_server', { method, url, headers: { Accept: 'application/json', ...(body === undefined ? {} : { 'Content-Type': 'application/json' }), ...headers }, body: body === undefined ? '' : JSON.stringify(body), secs })), n = b.indexOf(10), status = parseInt(new TextDecoder().decode(b.subarray(0, n)));
  if (status >= 400) throw new Refused('HTTP ' + status); try { return JSON.parse(new TextDecoder().decode(b.subarray(n + 1))); } catch { return {}; }
}
const base = (s: Server) => (s.kind === 'emby' ? s.url + '/emby' : live.get(s.id) ?? s.url);

// ---- Jellyfin / Emby
export function normalize(raw: string) { const s = raw.trim().replace(/\/+$/, ''); if (/^https?:\/\//i.test(s)) return s; const host = s.split('/')[0]; return (/^[0-9.]+(:\d+)?$/.test(host) || host.endsWith('.local') || host.includes(':') || host === 'localhost' ? 'http://' : 'https://') + s; }
const jfHead = (kind: Kind, token?: string) => ({ [kind === 'emby' ? 'X-Emby-Authorization' : 'Authorization']: `MediaBrowser Client="Orbo", Device="PC", DeviceId="${device()}", Version="1.0"${token ? `, Token="${token}"` : ''}` });
async function login(kind: Kind, url: string, user: string, pass: string): Promise<Server> {
  const root = normalize(url), b = root + (kind === 'emby' ? '/emby' : ''), j = await call(b + '/Users/AuthenticateByName', jfHead(kind), { Username: user, Pw: pass }); if (!j.AccessToken || !j.User?.Id) throw new Refused('no token');
  const info = await call(b + '/System/Info/Public', jfHead(kind)).catch(() => ({})); return { id: crypto.randomUUID(), kind, name: info.ServerName || root.replace(/^https?:\/\//i, ''), url: root, user: j.User.Id, token: j.AccessToken };
}
const q = (o: Record<string, string>) => new URLSearchParams(o).toString();
async function jfList(s: Server, of: Item | null): Promise<Item[]> {
  const b = base(s), F = 'Overview,MediaSources,ProductionYear,RunTimeTicks', path = !of ? `/Users/${s.user}/Views` : of.type === 'Series' ? `/Shows/${of.id}/Episodes?${q({ UserId: s.user, Fields: F })}` : `/Users/${s.user}/Items?${q({ ParentId: of.id, SortBy: 'SortName', SortOrder: 'Ascending', Limit: '1000', Fields: F })}`;
  return ((await call(b + path, jfHead(s.kind, s.token))).Items ?? []).map((j: any): Item => {
    const m = j.MediaSources?.[0], src = m?.Id ?? j.Id, box = String(m?.Container ?? 'mkv').split(',')[0].toLowerCase();
    return { id: j.Id, name: j.Name ?? '', type: j.Type ?? '', text: j.Overview ?? '', year: j.ProductionYear, minutes: j.RunTimeTicks ? Math.round(j.RunTimeTicks / 6e8) : undefined, index: j.IndexNumber, season: j.ParentIndexNumber, seen: !!j.UserData?.Played, at: (j.UserData?.PlaybackPositionTicks ?? 0) / 1e7,
      image: j.ImageTags?.Primary ? `${b}/Items/${j.Id}/Images/Primary?maxHeight=480` : undefined, play: ['Movie', 'Episode', 'Video', 'MusicVideo'].includes(j.Type) ? `${b}/Videos/${j.Id}/stream.${box}?${q({ static: 'true', MediaSourceId: src, api_key: s.token, DeviceId: device() })}` : undefined, container: box,
      subs: (m?.MediaStreams ?? []).filter((x: any) => x.Type === 'Subtitle' && x.IsExternal && x.Index !== undefined).map((x: any) => ({ url: `${b}/Videos/${j.Id}/${src}/Subtitles/${x.Index}/0/Stream.srt?api_key=${s.token}`, lang: x.Language ?? 'und' })) };
  });
}

// ---- Plex: sign-in with a code on plex.tv (no password typed here); every server of the account is added
const live = new Map<string, string>();
const pxHead = (token?: string): Record<string, string> => ({ 'X-Plex-Client-Identifier': device(), 'X-Plex-Product': 'Orbo', 'X-Plex-Version': '1.0', 'X-Plex-Platform': /Mac/.test(navigator.userAgent) ? 'macOS' : 'Windows', 'X-Plex-Device': 'PC', 'X-Plex-Device-Name': 'Orbo', ...(token ? { 'X-Plex-Token': token } : {}) });
/** All connections at once; the best-ranked one that answers wins. */
async function probe(uris: string[], token: string) { const ok = await Promise.all(uris.map((u) => call(u + '/identity', pxHead(token), undefined, 5).then(() => true, () => false))), i = ok.indexOf(true); return i < 0 ? null : uris[i]; }
async function plexLogin(gone: () => boolean): Promise<Server[]> {
  const pin = await call('https://plex.tv/api/v2/pins?strong=true', pxHead(), '', 20, 'POST'); if (!pin.id || !pin.code) throw new Error('pin');
  openLink('https://app.plex.tv/auth#?' + q({ clientID: device(), code: pin.code, 'context[device][product]': 'Orbo' })); let account = '';
  for (let i = 0; i < 150 && !account; i++) { await new Promise((r) => setTimeout(r, 2000)); if (gone()) return []; account = (await call('https://plex.tv/api/v2/pins/' + pin.id, pxHead()).catch(() => ({}))).authToken ?? ''; }
  if (!account) throw new Error('timeout'); const out: Server[] = [];
  for (const r of (await call('https://plex.tv/api/v2/resources?includeHttps=1&includeRelay=1', pxHead(account))) as any[]) {
    if (!String(r.provides ?? '').includes('server')) continue; const rank = (c: any) => (c.relay ? 2 : c.local ? 0 : 1), uris = [...(r.connections ?? [])].sort((a: any, b: any) => rank(a) - rank(b)).map((c: any) => String(c.uri)), token = r.accessToken ?? account, best = await probe(uris, token);
    if (best) out.push({ id: crypto.randomUUID(), kind: 'plex', name: r.name ?? 'Plex', url: best, user: r.clientIdentifier ?? '', token, alts: uris });
  }
  return out;
}
async function plex(s: Server, path: string): Promise<any> {
  try { return (await call(base(s) + path, pxHead(s.token))).MediaContainer ?? {}; } catch (e) { if (e instanceof Refused) throw e; const alt = await probe(s.alts ?? [s.url], s.token); if (!alt || alt === base(s)) throw e; live.set(s.id, alt); return (await call(alt + path, pxHead(s.token))).MediaContainer ?? {}; }
}
function pxItem(s: Server, j: any): Item {
  const part = j.Media?.[0]?.Part?.[0], key = (k: string) => `${base(s)}${k}?X-Plex-Token=${encodeURIComponent(s.token)}`, th = j.thumb ?? j.grandparentThumb;
  return { id: String(j.ratingKey ?? j.key ?? ''), name: j.title ?? '', type: ({ movie: 'Movie', episode: 'Episode', show: 'Series', season: 'Season', clip: 'Video' } as Record<string, string>)[j.type] ?? 'Folder', text: j.summary ?? '', year: j.year, minutes: j.duration ? Math.round(j.duration / 6e4) : undefined, index: j.index, season: j.parentIndex, seen: (j.viewCount ?? 0) > 0, at: (j.viewOffset ?? 0) / 1000,
    image: th ? `${base(s)}/photo/:/transcode?${q({ width: '320', height: '480', minSize: '1', upscale: '1', url: th, 'X-Plex-Token': s.token })}` : undefined, play: part?.key ? key(part.key) : undefined, container: part?.container ?? j.Media?.[0]?.container,
    subs: (part?.Stream ?? []).filter((x: any) => x.streamType === 3 && x.key && /^(srt|vtt)$/i.test(x.codec ?? '')).map((x: any) => ({ url: key(x.key), lang: x.languageCode ?? 'und' })) };
}
async function pxList(s: Server, of: Item | null): Promise<Item[]> {
  if (!of) return ((await plex(s, '/library/sections')).Directory ?? []).filter((d: any) => ['movie', 'show'].includes(d.type)).map((d: any): Item => ({ id: 'section:' + d.key, name: d.title ?? '', type: 'Folder', text: '', seen: false, at: 0, subs: [] }));
  return ((await plex(s, of.id.startsWith('section:') ? `/library/sections/${of.id.slice(8)}/all?sort=titleSort` : `/library/metadata/${of.id}/${of.type === 'Series' ? 'allLeaves' : 'children'}`)).Metadata ?? []).map((j: any) => pxItem(s, j));
}

// ---- play: always the original file. The place in it is kept here, never in the account's history.
const PLACES = 'orbo.ext.places', places = (): Record<string, [number, number, number]> => { try { return JSON.parse(localStorage.getItem(PLACES) ?? '{}'); } catch { return {}; } };
(window as any).__orboExt = (vid: string, pos: number, dur: number) => { const p = places(); p[vid] = [Math.round(pos), Math.round(dur), Date.now()]; const k = Object.keys(p); if (k.length > 500) delete p[k.reduce((a, b) => (p[a][2] < p[b][2] ? a : b))]; localStorage.setItem(PLACES, JSON.stringify(p)); };
const part = (vid: string) => { const p = places()[vid]; return p && p[1] > 0 ? p[0] / p[1] : 0; };
function play(vid: string, title: string, url: string, subs: { url: string; lang: string }[], from: string, server = 0, poster?: string) {
  const p = places()[vid], start = p ? (p[1] > 0 && p[0] / p[1] < 0.95 ? p[0] : 0) : server > 30 ? server : 0, meta = { id: vid, type: 'movie', name: title, poster, background: poster } as Meta, st: Stream = { addon: from, name: title, detail: '', url, playable: true, subs };
  if (getPlayer() === 'orbo' || getPlayer() === 'browser') void playHere({ meta, vid, url, start, streams: [st], stream: st, fallback: false }); else void playIn(getPlayer(), url, subs[0]?.url, start, title);
}
async function playItem(s: Server, it: Item, series: string) {
  if (s.kind === 'plex') { const j = (await plex(s, '/library/metadata/' + it.id).catch(() => ({}))).Metadata?.[0]; if (j) it = pxItem(s, j); }   // lists carry no subtitles
  if (!it.play) { toast(tr('Không phát được mục này', 'Cannot play this')); return; }
  play(`ext:${s.kind === 'plex' ? 'plex' : 'jf'}:${s.id}:${it.id}`, it.type === 'Episode' && it.index !== undefined ? `${series ? series + ' ' : ''}S${it.season ?? 1}E${it.index} · ${it.name}` : it.name, it.play, it.subs, s.name, it.seen ? 0 : it.at, it.image);
}

// ---- pages: #/sources, #/sources/s/<server>/<item>/…, #/sources/f/<folder>/<path>
interface Root { id: string; name: string; path: string; there: boolean }
interface Entry { name: string; path: string; dir: boolean; size: number; subs: string[] }
const known = new Map<string, Item>(), langOf = (u: string) => /\.([a-z]{2,3})(?:\.[a-z]+)?\.[a-z]+$/i.exec(decodeURIComponent(u))?.[1]?.toLowerCase() ?? 'und';
const head = (title: string, sub = '', find = false) => `<div class="srch"><button class="gcirc" data-back>${IC.back}</button><h1>${esc(title)}${sub ? `<small>${esc(sub)}</small>` : ''}</h1>${find ? `<input class="field" type="search" placeholder="${esc(t('search'))}">` : ''}</div>`;
const place = () => location.hash;
const bar = (vid: string) => (part(vid) > 0.01 ? `<i class="srcbar"><i style="width:${Math.min(100, part(vid) * 100)}%"></i></i>` : '');
function frame(el: HTMLElement, html: string) { el.innerHTML = `<div class="page srcpage">${html}</div>`; const b = el.querySelector<HTMLElement>('[data-back]'); if (b) b.onclick = () => history.back(); const f = el.querySelector<HTMLInputElement>('.srch input'); if (f) f.oninput = () => { const v = f.value.trim().toLowerCase(); el.querySelectorAll<HTMLElement>('[data-n]').forEach((x) => { x.hidden = !!v && !x.dataset.n!.includes(v); }); el.querySelectorAll<HTMLElement>('.srcs').forEach((x) => { x.hidden = !x.querySelector('[data-n]:not([hidden])'); }); }; }

async function rootPage(el: HTMLElement) {
  const at = place(), roots = await invoke<Root[] | null>('files_roots').catch(() => null) ?? []; if (at !== place()) return;
  const row = (icon: string, name: string, sub: string, href: string, rm: string) => `<div class="item srow"><a href="${href}">${icon}<span>${esc(name)}<small>${esc(sub)}</small></span></a><button data-rm="${esc(rm)}" title="${esc(t('delete'))}">${IC.bin}</button></div>`, add = (k: string, s: string) => `<button class="item sadd" data-add="${k}">${IC.plus}<span>${esc(s)}</span></button>`;
  frame(el, `<h1 class="big">${esc(tr('Nguồn ngoài', 'External sources'))}</h1><h3 class="sec">Jellyfin / Emby / Plex</h3><div class="list">${servers.map((s) => row(IC.disk, s.name, `${KIND[s.kind]} · ${s.url}`, `#/sources/s/${s.id}`, 's' + s.id)).join('')}${add('jellyfin', tr('Thêm máy chủ Jellyfin', 'Add Jellyfin server'))}${add('emby', tr('Thêm máy chủ Emby', 'Add Emby server'))}${add('plex', tr('Thêm máy chủ Plex', 'Add Plex server'))}</div><p class="note">${esc(tr('Phát trực tiếp từ máy chủ của bạn (file gốc, không chuyển mã).', 'Plays straight from your own server (original file, no transcoding).'))}</p>
    <h3 class="sec">${esc(tr('File trên máy', 'Files on this computer'))}</h3><div class="list">${roots.map((r) => row(IC.dir, r.name, r.there ? r.path : r.path + ' · ' + tr('không thấy thư mục', 'folder not found'), `#/sources/f/${r.id}`, 'f' + r.id)).join('')}${add('folder', tr('Thêm thư mục…', 'Add a folder…'))}${add('file', tr('Mở một file…', 'Open a file…'))}</div><p class="note">${esc(tr('Phụ đề .srt, .vtt, .ass cùng tên và nằm cạnh phim được nhận tự động. Danh sách này chỉ nằm trên máy này.', 'Subtitle files (.srt, .vtt, .ass) beside the film with the same name are found by themselves. This list stays on this computer.'))}</p>`);
  el.querySelectorAll<HTMLElement>('[data-rm]').forEach((b) => (b.onclick = async () => { const k = b.dataset.rm!, id = k.slice(1); if (!(await confirmBox(tr('Bỏ nguồn này khỏi Orbo?', 'Remove this source from Orbo?')))) return; if (k[0] === 's') { servers = servers.filter((s) => s.id !== id); keep(); } else await invoke('files_forget', { id }); void rootPage(el); }));
  el.querySelectorAll<HTMLElement>('[data-add]').forEach((b) => (b.onclick = async () => {
    const k = b.dataset.add!; if (k === 'folder') { if (await invoke<boolean>('files_add')) void rootPage(el); } else if (k === 'plex') void addPlex(el); else if (k !== 'file') addServer(k as Kind, el);
    else { const f = await invoke<{ id: string; name: string; url: string; subs: string[] } | null>('files_open'); if (f) play('ext:file:' + f.id, f.name.replace(/\.[^.]+$/, ''), f.url, f.subs.map((u) => ({ url: u, lang: langOf(u) })), tr('File trên máy', 'This computer')); }
  }));
}
function addServer(kind: Kind, el: HTMLElement) {
  const s = sheet(`<h3>${KIND[kind]}</h3><form class="sform"><input class="field" name="url" placeholder="${esc(tr('Địa chỉ máy chủ, ví dụ 192.168.1.10:8096', 'Server address, e.g. 192.168.1.10:8096'))}" spellcheck="false" required><input class="field" name="user" placeholder="${esc(tr('Tên đăng nhập', 'Username'))}" spellcheck="false" autocomplete="off" required><input class="field" name="pass" type="password" placeholder="${esc(tr('Mật khẩu (có thể để trống)', 'Password (may be empty)'))}" autocomplete="off"><p class="serr" hidden></p><button class="btn">${esc(tr('Đăng nhập', 'Sign in'))}</button></form>`);
  const f = s.querySelector('form')!, i = (n: string) => f.elements.namedItem(n) as HTMLInputElement, err = s.querySelector<HTMLElement>('.serr')!, b = s.querySelector<HTMLButtonElement>('.btn')!; i('url').focus();
  f.onsubmit = async (e) => { e.preventDefault(); b.disabled = true; err.hidden = true;
    try { const x = await login(kind, i('url').value, i('user').value.trim(), i('pass').value); servers = [...servers.filter((o) => !(o.kind === kind && o.url === x.url && o.user === x.user)), x]; keep(); (s as any).close(); void rootPage(el); } catch (e2) { err.textContent = e2 instanceof Refused ? tr('Sai tên đăng nhập hoặc mật khẩu.', 'Wrong username or password.') : tr('Không tới được máy chủ. Kiểm tra địa chỉ.', 'Cannot reach the server. Check the address.'); err.hidden = false; }
    b.disabled = false; };
}
async function addPlex(el: HTMLElement) {
  let gone = false; const s = sheet(`<h3>Plex</h3><p>${esc(tr('Đăng nhập trên trang Plex vừa mở trong trình duyệt, rồi quay lại đây.', 'Sign in on the Plex page that opened in your browser, then come back here.'))}</p><div class="spin"></div>`, () => { gone = true; });
  try { const l = await plexLogin(() => gone); if (gone) return; for (const x of l) servers = [...servers.filter((o) => !(o.kind === 'plex' && o.user && o.user === x.user)), x]; keep(); (s as any).close(); if (l.length) void rootPage(el); else toast(tr('Không thấy máy chủ Plex nào truy cập được từ máy này.', 'No Plex server is reachable from this computer.')); }
  catch { if (!gone) { (s as any).close(); toast(tr('Không kết nối được Plex. Thử lại.', 'Could not connect to Plex. Try again.')); } }
}
async function serverPage(el: HTMLElement, id: string, item: string) {
  const s = servers.find((x) => x.id === id), of = item ? known.get(id + '/' + item) : null, at = place(); if (!s || of === undefined) { location.replace(s ? '#/sources/s/' + id : '#/sources'); return; }
  frame(el, head(of?.name ?? s.name, of ? s.name : '') + '<div class="spin"></div>'); let l: Item[]; try { l = await (s.kind === 'plex' ? pxList : jfList)(s, of); } catch (e) { if (at === place()) frame(el, head(of?.name ?? s.name) + `<div class="empty">${esc(e instanceof Refused ? tr('Máy chủ từ chối. Xoá nguồn này rồi đăng nhập lại.', 'The server refused. Remove this source and sign in again.') : tr('Không tải được. Kiểm tra kết nối tới máy chủ.', 'Could not load. Check the connection to the server.'))}</div>`); return; }
  if (at !== place()) return; const pre = `ext:${s.kind === 'plex' ? 'plex' : 'jf'}:${s.id}:`, series = of?.type === 'Series';
  const card = (x: Item, i: number) => { const wide = x.type === 'Episode'; return `<button class="srcc ${wide ? 'wide' : ''}" data-i="${i}" data-n="${esc(x.name.toLowerCase())}"><span class="srcp">${x.image ? `<img loading="lazy" src="${esc(x.image)}" alt="">` : x.play ? IC.film : IC.dir}${x.seen ? `<i class="gepck">${IC.done}</i>` : ''}${bar(pre + x.id)}</span><b>${esc(wide && x.index !== undefined ? `${x.index}. ${x.name}` : x.name)}</b><small>${esc([x.year, x.minutes ? x.minutes + ' min' : ''].filter(Boolean).join(' · '))}</small></button>`; };
  const seasons = series ? [...new Set(l.map((x) => x.season ?? 0))].sort((a, b) => a - b) : [];
  frame(el, head(of?.name ?? s.name, of ? s.name : KIND[s.kind], l.length > 8) + (!l.length ? `<div class="empty">${esc(t('empty'))}</div>` : series ? seasons.map((n) => `<section class="srcs"><h3 class="sec">${esc(n ? `${tr('Mùa', 'Season')} ${n}` : tr('Đặc biệt', 'Specials'))}</h3><div class="srcg wide">${l.map((x, i) => ((x.season ?? 0) === n ? card(x, i) : '')).join('')}</div></section>`).join('') : `<div class="srcg ${l[0].type === 'Episode' ? 'wide' : ''}">${l.map(card).join('')}</div>`));
  el.querySelectorAll<HTMLElement>('[data-i]').forEach((b) => (b.onclick = () => { const x = l[+b.dataset.i!]; if (x.play || x.type === 'Movie' || x.type === 'Episode') void playItem(s, x, of?.name ?? ''); else { known.set(id + '/' + x.id, x); location.hash = `#/sources/s/${id}/${encodeURIComponent(x.id)}`; } }));
}
async function folderPage(el: HTMLElement, id: string, path: string) {
  const at = place(), root = (await invoke<Root[] | null>('files_roots') ?? []).find((r) => r.id === id); if (!root) { location.replace('#/sources'); return; }
  let l: Entry[] = [], bad = false; try { l = await invoke<Entry[]>('files_list', { id, path }); } catch { bad = true; } if (at !== place()) return; const vid = (e: Entry) => 'ext:file:' + e.path.replace(/^orbo-file:\/\/dir\//, '');
  frame(el, head(path.split('/').pop() || root.name, path ? root.name : root.path, l.length > 8) + (l.length ? `<div class="list srcf">${l.map((e, i) => `<button class="item" data-i="${i}" data-n="${esc(e.name.toLowerCase())}">${e.dir ? IC.dir : IC.film}<span>${esc(e.dir ? e.name : e.name.replace(/\.[^.]+$/, ''))}${e.dir ? '' : `<small>${esc([(e.size >= 1e9 ? (e.size / 1e9).toFixed(1) + ' GB' : Math.max(1, Math.round(e.size / 1e6)) + ' MB'), e.name.split('.').pop()!.toUpperCase(), e.subs.length ? t('subtitles') : ''].filter(Boolean).join(' · '))}</small>${bar(vid(e))}`}</span></button>`).join('')}</div>` : `<div class="empty">${esc(bad ? tr('Không mở được thư mục này.', 'Cannot open this folder.') : tr('Không có phim nào trong thư mục này.', 'No films in this folder.'))}</div>`));
  el.querySelectorAll<HTMLElement>('[data-i]').forEach((b) => (b.onclick = () => { const e = l[+b.dataset.i!]; if (e.dir) location.hash = `#/sources/f/${id}/${encodeURIComponent(e.path)}`; else play(vid(e), e.name.replace(/\.[^.]+$/, ''), e.path, e.subs.map((u) => ({ url: u, lang: langOf(u) })), root.name); }));
}
deskPages.sources = (el) => { const [, k, id, ...rest] = place().replace(/^#\/?/, '').split('/'); if (k === 's' && id) void serverPage(el, id, decodeURIComponent(rest[0] ?? '')); else if (k === 'f' && id) void folderPage(el, id, decodeURIComponent(rest[0] ?? '')); else void rootPage(el); };
addEventListener('orbo-hist', () => { const el = document.querySelector<HTMLElement>('.srcpage')?.parentElement; if (el && /^#\/sources/.test(place())) deskPages.sources(el); });   // the bars after watching
