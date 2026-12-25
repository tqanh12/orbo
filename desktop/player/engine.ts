// libmpv behind the player interface of the TV apps (tv-common/src/player.ts). It draws under the page; see src-tauri/src/mpv.rs.
import { pref } from '@web/store';
import type { PlayerEvent, Track, TvPlayer } from '../../tv-common/src/player';
export type { PlayerEvent, Track, TvPlayer };
interface MpvTrack { id: number; type: string; title?: string; lang?: string; selected?: boolean; forced?: boolean; image?: boolean; albumart?: boolean; codec?: string; external?: boolean }
interface Msg { gen: number; name: string; value: any }
const T = (parent as any).__TAURI__, invoke = <R>(cmd: string, args?: object): Promise<R> => T.core.invoke(cmd, args);
const quiet = (p: Promise<unknown>) => { p.catch((e) => console.warn('[orbo] mpv', e)); };

let live: Mpv | null = null;
export const engine = () => live;
let listening: Promise<unknown> | null = null;
/** The end of the last film. The app has one mpv: an "open" sent before that "close" is answered can be overtaken by it, and the new film never starts. */
let ending: Promise<unknown> = Promise.resolve();
/** Called when the film screen closed. */
export let onClosed: () => void = () => {};
export const whenClosed = (f: () => void) => { onClosed = f; };
/** Called when the shape of the picture is known. */
let onShape: () => void = () => {};
export const whenShape = (f: () => void) => { onShape = f; };

export class Mpv implements TvPlayer {
  readonly engine = 'video'; url = ''; format = ''; /** Width by height of the picture, 0 = not known yet. */ aspect = 0; private drawn = false; ready() { return this.started; } rates = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4];
  private gen = 0; private min = 1; private n = 0; private chain: Promise<unknown> = Promise.resolve();
  private pos = 0; private at = 0; private dur = 0; private paused = false; private starving = false; private seeking = false; private started = false; private over = false; private rate = 1; private vol: number | null = null; private tracks: MpvTrack[] = []; private textId: number | null = null;
  constructor(private on: (e: PlayerEvent) => void) { live = this; listening ??= T.event.listen('mpv', (e: { payload: Msg }) => live?.got(e.payload)); }
  open(url: string, o: { start: number; headers?: Record<string, string>; paused?: boolean; debrid?: boolean }) {
    const n = ++this.n; this.url = url; this.drawn = false; this.pos = o.start; this.at = 0; this.dur = 0; this.paused = !!o.paused; this.starving = false; this.seeking = false; this.started = false; this.over = false; this.tracks = []; this.textId = null; this.min = Infinity;
    this.chain = Promise.all([this.chain, listening, Promise.race([ending, new Promise((r) => setTimeout(r, 10_000))])]).then(async () => {
      if (n !== this.n || live !== this) return; this.min = this.gen + 1;   // from here only events of the new film count
      try { this.gen = await invoke<number>('mpv_open', { url, startAt: o.start, headers: o.headers ?? {}, paused: !!o.paused, stereo: pref('downmixStereo', false), debrid: !!o.debrid }); this.min = this.gen; this.set('speed', this.rate); if (this.vol !== null) this.set('volume', this.vol); } catch (e) { if (n === this.n) this.on({ type: 'error', message: String(e) }); }
    });
  }
  private got(m: Msg) {
    if (m.gen < this.min) return; const v = m.value, state = () => this.on({ type: 'state' });
    switch (m.name) {
      case 'time-pos': if (typeof v === 'number' && !this.seeking && this.started) { this.pos = v; this.at = Date.now(); } break;
      case 'video-out-params/aspect': this.aspect = v || 0; onShape(); break;
      case 'duration': this.dur = v ?? 0; break;
      case 'pause': this.pos = this.position(); this.at = Date.now(); this.paused = !!v; state(); break;
      case 'paused-for-cache': this.pos = this.position(); this.at = Date.now(); this.starving = !!v; state(); break;
      case 'seeking': if (!v) this.seeking = false; state(); break;
      case 'restart': this.seeking = false; this.at = Date.now(); if (!this.started) { this.started = true; this.on({ type: 'ready' }); this.on({ type: 'tracks' }); } state(); break;
      case 'eof-reached': if (v && !this.over) { this.over = true; this.pos = this.dur || this.pos; state(); this.on({ type: 'ended' }); } else if (!v) this.over = false; break;
      case 'track-list': this.tracks = Array.isArray(v) ? v : []; this.on({ type: 'tracks' }); break;
      case 'sub-text': if (this.textId !== null && !this.drawn) this.on({ type: 'cue', text: String(v ?? '') }); break;
      case 'error': this.on({ type: 'error', message: String(v) }); break;
    }
  }
  private set(name: string, value: unknown) { quiet(invoke('mpv_set', { name, value: String(value) })); }
  play() { this.pos = this.position(); this.at = Date.now(); this.paused = false; this.set('pause', 'no'); this.on({ type: 'state' }); }
  pause() { this.pos = this.position(); this.paused = true; this.set('pause', 'yes'); this.on({ type: 'state' }); }
  seek(s: number) { this.pos = Math.max(0, s); this.at = 0; this.seeking = true; this.over = false; quiet(invoke('mpv_seek', { to: this.pos })); this.on({ type: 'state' }); }
  why() { return invoke<string>('mpv_why').catch(() => ''); }
  close() { this.n++; this.min = Infinity; if (live === this) live = null; const shut = this.chain.then(() => invoke('mpv_close')); quiet(shut); ending = Promise.all([ending, shut]).catch(() => {}); onClosed(); }
  // mpv reports ten times a second at most: carry on from the last report in between
  position() { const run = this.playing() && this.at && !this.buffering(); return Math.min(this.dur || Infinity, this.pos + (run ? Math.min(0.5, (Date.now() - this.at) / 1000) * this.rate : 0)); }
  duration() { return this.dur; }
  playing() { return !this.paused && !this.over; }
  buffering() { return !this.started || this.starving || this.seeking; }
  audio(): Track[] { return this.tracks.filter((t) => t.type === 'audio').map((t) => ({ id: t.id, title: t.title ?? '', lang: t.lang ?? '', selected: !!t.selected })); }
  setAudio(id: number) { this.set('aid', id); }
  private subs() { return this.tracks.filter((t) => t.type === 'sub' && !t.external); }
  private picture(t: MpvTrack) { return t.image ?? /pgs|dvd|dvb|xsub/i.test(t.codec ?? ''); }
  // the film screen numbers unnamed tracks "#id+1"; mpv counts from 1
  text(): Track[] { return this.subs().map((t) => ({ id: t.id - 1, title: t.title ?? '', lang: t.lang ?? '', selected: t.id - 1 === this.textId, forced: !!t.forced })); }
  /** Text is drawn by Orbo ('cue'); picture subtitles (Blu-ray, DVD) and ASS/SSA with their own fonts, places and effects by mpv (as on iOS). `listen` = only the timing is wanted. */
  setText(id: number | null, listen = false) {
    const t = id === null ? undefined : this.subs().find((x) => x.id - 1 === id), pic = !!t && this.picture(t); if (pic && listen) return;
    const own = pic || (!listen && /^(ass|ssa)$/i.test(t?.codec ?? '')); this.drawn = own; if (own || listen) this.on({ type: 'cue', text: '' }); this.textId = t ? id : null; this.set('sub-visibility', own ? 'yes' : 'no'); this.set('sid', t ? t.id : 'no');
  }
  /** An ASS file of a subtitle add-on or folder: mpv draws it in its own style. false = could not be read. */
  async addAss(url: string, name: string): Promise<boolean> {
    const n = this.n, path = url.startsWith('orbo-file:') ? url : await invoke<string>('fetch_sub', { url, name, keepBold: true }).catch(() => ''); if (!path || n !== this.n) return false;
    try { await invoke('mpv_sub', { path }); this.textId = null; this.drawn = true; this.set('sub-visibility', 'yes'); return true; } catch { return false; }
  }
  /** Seconds the built-in subtitle comes later (the film screen moves its own subtitles itself). */
  setDelay(s: number) { this.set('sub-delay', s); }
  setRate(r: number) { this.pos = this.position(); this.at = Date.now(); this.rate = r; if (this.gen) this.set('speed', r); }
  setFill(on: boolean) { this.set('panscan', on ? 1 : 0); }
  /** Also kept for open(): mpv only starts with the first film, and until then nothing can be set. */
  volume(v: number) { this.vol = v; if (this.gen) this.set('volume', v); }
  suspend() { /* a computer keeps playing in the background */ } resume() { /* nothing was let go */ }
}
export const createPlayer = (_host: HTMLElement, on: (e: PlayerEvent) => void): TvPlayer => new Mpv(on);
