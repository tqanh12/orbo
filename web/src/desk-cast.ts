// "Cast to TV" of the Windows / Mac app (iOS: LanCast.swift, Cast.swift; APP_SPEC 16.7, 17.5): one button, one list. The player's page (desktop/player) uses the same object.
import { invoke, listen } from './desktop';
import { lang } from './i18n';
import * as sb from './supabase';
import { esc } from './util';

const tr = (vi: string, en: string) => (lang() === 'vi' ? vi : en);
export interface Tv { id: string; kind: 'orbo' | 'cast'; name: string }
/** What the player shows now, for the TV to take over. */
export interface Film { id: string; type: string; name: string; poster?: string; vid: string; title: string; sub?: { url: string; lang: string; name: string }; url: string; mkv: boolean; pos: number; dur: number }
const tag = async () => { const e = sb.email().trim().toLowerCase(); return e ? [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode('orbo-tv:' + e)))].map((b) => b.toString(16).padStart(2, '0')).join('').slice(0, 16) : ''; };
const type = (f: Film) => ({ m3u8: 'application/x-mpegURL', mpd: 'application/dash+xml', webm: 'video/webm', mkv: 'video/x-matroska', mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/mp4' } as Record<string, string>)[/\.(\w+)$/.exec(f.url.split(/[?#]/)[0])?.[1].toLowerCase() ?? ''] ?? (f.mkv ? 'video/x-matroska' : 'video/mp4');

let found: Tv[] = [], at: string | undefined, poll = 0;
const subs = new Set<() => void>(), tell = () => { subs.forEach((f) => f()); document.querySelectorAll('.gcast').forEach((b) => b.classList.toggle('on', !!cast.tv)); };
const orbo = async (path: string, body: object = {}) => { const r = await invoke<[number, any, string]>('cast_orbo', { id: cast.tv!.id, at, path, body: { ...body, a: await tag() } }).catch(() => [0, null, ''] as [number, any, string]); if (r[2]) at = r[2]; return r; };
export const cast = {
  tv: null as Tv | null, playing: false, note: '',
  watch(f: () => void) { subs.add(f); return () => { subs.delete(f); }; },
  /** null = connected; otherwise what went wrong. */
  async pick(tv: Tv): Promise<string | null> {
    if (cast.tv) await cast.stop(); at = undefined; cast.note = '';
    if (tv.kind === 'cast') { const e = await invoke('cast_open', { id: tv.id }).then(() => null, String); if (e) return tr('Không kết nối được TV', 'Could not reach the TV'); }
    cast.tv = tv; cast.playing = false; if (tv.kind === 'orbo') poll = window.setInterval(() => void orbo('/state').then(([c, o]) => { if (c === 200 && cast.tv === tv && !!o?.playing !== cast.playing) { cast.playing = !!o?.playing; tell(); } }), 5000); tell(); return null;
  },
  /** Hands the film to the TV. null = it plays there. */
  async send(f: Film): Promise<string | null> {
    if (!cast.tv) return ''; if (!/^https?:/i.test(f.url)) return tr('Phim nằm trên máy này nên TV không lấy được. Chọn nguồn trên mạng để truyền.', 'This film is a file on this computer, which the TV cannot fetch. Pick an online source to cast.');
    if (cast.tv.kind === 'orbo') {
      const [c, o] = await orbo('/play', { item: { id: f.id, type: f.type, name: f.name, poster: f.poster ?? null, videoID: f.vid, title: f.title, url: f.url, position: f.pos, duration: f.dur } }); if (c === 200) { cast.playing = true; tell(); return null; }
      return c === 409 ? tr('Mở app Orbo trên TV rồi thử lại.', 'Open the Orbo app on the TV, then try again.') : c === 403 ? tr('TV này đăng nhập tài khoản Orbo khác.', 'That TV is signed in to another Orbo account.') : o?.error ?? tr('Không kết nối được TV', 'Could not reach the TV');
    }
    const s = f.sub && /^https?:/i.test(f.sub.url) ? f.sub : undefined;
    await invoke('cast_do', { what: 'load', load: { autoplay: true, currentTime: f.pos, ...(s ? { activeTrackIds: [1] } : {}), media: { contentId: f.url, contentType: type(f), streamType: 'BUFFERED', metadata: { metadataType: f.type === 'series' ? 2 : 1, title: f.name, ...(f.title !== f.name ? { subtitle: f.title } : {}), images: f.poster ? [{ url: f.poster }] : [] },
      ...(s ? { tracks: [{ trackId: 1, type: 'TEXT', subtype: 'SUBTITLES', trackContentId: `https://orbo-tv.pages.dev/api/vtt?u=${encodeURIComponent(s.url)}&lang=${encodeURIComponent(s.lang)}`, trackContentType: 'text/vtt', name: s.name || s.lang, language: s.lang }], textTrackStyle: { backgroundColor: '#00000000', edgeType: 'OUTLINE', edgeColor: '#000000FF', foregroundColor: '#FFFFFFFF' } } : {}) } } }); cast.playing = true; cast.note = ''; tell(); return null;
  },
  async toggle() { if (cast.tv?.kind === 'orbo') { await orbo('/cmd', { do: 'toggle' }); const [c, o] = await orbo('/state'); if (c === 200) cast.playing = !!o?.playing; } else { await invoke('cast_do', { what: 'toggle' }); cast.playing = !cast.playing; } tell(); },
  async seek(by: number) { if (cast.tv?.kind === 'orbo') await orbo('/cmd', { do: 'seek', by }); else await invoke('cast_do', { what: 'seek', by }); },
  /** Ends it on the TV; answers where the film was. */
  async stop(): Promise<number> { const tv = cast.tv; if (!tv) return 0; clearInterval(poll); const p = tv.kind === 'orbo' ? +((await orbo('/stop'))[1]?.position ?? 0) : await invoke<number>('cast_do', { what: 'stop' }).catch(() => 0); cast.tv = null; cast.playing = false; tell(); return p || 0; },
  /** The list, in any page: looks for TVs only while it is there. */
  list(box: HTMLElement, close: () => void, picked: () => void) {
    const doc = box.ownerDocument, head = `<h3>${esc(tr('Truyền tới TV', 'Cast to TV'))}</h3>`; found = [];
    if (cast.tv) { box.innerHTML = `${head}<p>${esc(tr('Đang kết nối: ', 'Connected: ') + cast.tv.name)}</p><button data-off>${esc(tr('Ngắt kết nối', 'Disconnect'))}</button>`; box.querySelector<HTMLElement>('[data-off]')!.onclick = () => { void cast.stop(); close(); }; return; }
    box.innerHTML = head + '<div></div><div></div>'; const list = box.children[1], say = box.children[2], rows = new Map<string, HTMLButtonElement>(); let busy = '', bad = '';
    // A button stays the same element while other TVs turn up, and new ones go below it: a click under way is not lost and does not hit another TV
    const draw = () => {
      rows.forEach((b, id) => { if (!found.some((x) => x.id === id)) { b.remove(); rows.delete(id); } });
      for (const x of found) {
        let b = rows.get(x.id); if (!b) { b = doc.createElement('button'); b.dataset.i = String(rows.size); b.innerHTML = '<b></b><small></small>'; b.onclick = async () => { if (busy) return; busy = x.id; bad = ''; draw(); const e = await cast.pick(x); busy = ''; if (e) { bad = e; draw(); } else { close(); picked(); } }; rows.set(x.id, b); list.appendChild(b); }
        b.disabled = !!busy; b.children[0].textContent = x.name; b.children[1].textContent = busy === x.id ? tr('Đang nối…', 'Connecting…') : x.kind === 'orbo' ? tr('App Orbo · phát bằng player của TV', "Orbo app · plays with the TV's own player") : 'Chromecast';
      }
      say.innerHTML = (found.length ? '' : `<p class="look">${esc(tr('Đang tìm TV trong cùng mạng Wi-Fi…', 'Looking for TVs on this Wi-Fi…'))}</p><small>${esc(tr('TV có app Orbo cần đang mở app và cùng tài khoản.', 'A TV with the Orbo app must have it open, with the same account.'))}</small>`) + (bad ? `<p class="bad">${esc(bad)}</p>` : '');
    };
    draw(); let live = true; const f = () => { if (live) draw(); }; onFound.add(f); void tag().then((a) => { if (live) return invoke('cast_find', { tag: a }); });
    const gone = new MutationObserver(() => { if (box.isConnected) return; live = false; gone.disconnect(); onFound.delete(f); void invoke('cast_find_end'); }); gone.observe(doc.body, { childList: true, subtree: true });
  },
};
const onFound = new Set<() => void>();
export function initCast() {
  (window as any).__orboCast = cast; void listen<Tv[]>('cast-found', (l) => { found = l; onFound.forEach((f) => f()); });
  void listen<{ state: string; playing?: boolean; position?: number; error?: string }>('cast', (e) => {
    if (cast.tv?.kind !== 'cast') return; if (e.state === 'status') { if (cast.playing === !!e.playing) return; cast.playing = !!e.playing; }
    else if (e.state === 'ended') { cast.tv = null; cast.playing = false; } else if (e.state === 'finished') cast.playing = false; else if (e.state === 'failed') { cast.playing = false; cast.note = tr('TV không phát được nguồn này. Thử nguồn khác (MP4, H.264).', 'The TV cannot play this source. Try another one (MP4, H.264).'); } tell();
  });
}
const GLYPH = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M3 8V6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-5"/><path d="M3 12a8 8 0 0 1 8 8M3 16a4 4 0 0 1 4 4M3 20h.01"/></svg>';
/** The round button of the title page, top right. */
export function castButton(): HTMLElement {
  const b = document.createElement('button'); b.className = 'gcirc gcast' + (cast.tv ? ' on' : ''); b.title = tr('Truyền tới TV', 'Cast to TV'); b.innerHTML = GLYPH;
  b.onclick = (e) => { e.stopPropagation(); const s = document.createElement('div'); s.className = 'scrim castpop'; s.innerHTML = '<div class="castbox"></div>'; const close = () => s.remove(); (s as any).close = close; s.onclick = (x) => { if (x.target === s) close(); }; document.body.appendChild(s); const r = b.getBoundingClientRect(), box = s.firstElementChild as HTMLElement; box.style.top = r.bottom + 8 + 'px'; box.style.right = Math.max(10, innerWidth - r.right) + 'px'; cast.list(box, close, () => {}); }; return b;
}
