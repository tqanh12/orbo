// One player interface, two engines: Samsung's AVPlay (hardware, MKV / HDR / Dolby) and <video> (LG's own pipeline, and any browser).
export interface Track { id: number; title: string; lang: string; selected: boolean; forced?: boolean }
export type PlayerEvent = { type: 'ready' } | { type: 'state' } | { type: 'ended' } | { type: 'error'; message: string } | { type: 'tracks' } | { type: 'cue'; text: string };
export interface TvPlayer {
  readonly engine: 'avplay' | 'video';
  open(url: string, o: { start: number; headers?: Record<string, string>; paused?: boolean }): void;
  play(): void; pause(): void; seek(s: number): void; close(): void;
  position(): number; duration(): number; playing(): boolean; buffering(): boolean;
  audio(): Track[]; setAudio(id: number): void;
  /** Text tracks inside the file; their cues arrive as 'cue' events, Orbo draws them itself. */
  text(): Track[]; setText(id: number | null): void;
  rates: number[]; setRate(r: number): void; setFill(on: boolean): void;
  suspend(): void; resume(): void;
  /** Computers only: the player's last steps, for the error screen. */
  why?(): Promise<string>;
}
type On = (e: PlayerEvent) => void;
declare const webapis: any;
export const hasAVPlay = () => typeof webapis !== 'undefined' && !!webapis?.avplay;
export function createPlayer(host: HTMLElement, on: On): TvPlayer { return hasAVPlay() ? new AvPlayer(host, on) : new VideoPlayer(host, on); }

class VideoPlayer implements TvPlayer {
  readonly engine = 'video'; private v: HTMLVideoElement | null = null; private wait = true; private cueTrack: TextTrack | null = null; private rate = 1; private fill = false; private url = '';
  rates = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4];
  constructor(private host: HTMLElement, private on: On) {}
  open(url: string, o: { start: number; paused?: boolean }) {
    this.close(); this.url = url; const v = document.createElement('video'); this.v = v; this.wait = true; let ready = false;
    v.autoplay = !o.paused; v.preload = 'auto'; v.style.cssText = 'position:absolute;left:0;top:0;width:100%;height:100%;background:#000;object-fit:' + (this.fill ? 'cover' : 'contain');
    const mine = (f: () => void) => () => { if (this.v === v) f(); };
    v.onloadedmetadata = mine(() => { if (o.start > 0) v.currentTime = o.start; this.on({ type: 'tracks' }); });
    v.oncanplay = mine(() => { this.wait = false; v.playbackRate = this.rate; if (!ready) { ready = true; this.on({ type: 'ready' }); this.on({ type: 'tracks' }); } this.on({ type: 'state' }); });
    v.onwaiting = mine(() => { this.wait = true; this.on({ type: 'state' }); }); v.onplaying = mine(() => { this.wait = false; this.on({ type: 'state' }); });
    v.onpause = v.onplay = v.onseeked = mine(() => this.on({ type: 'state' })); v.onended = mine(() => this.on({ type: 'ended' }));
    v.onerror = mine(() => this.on({ type: 'error', message: ['', 'aborted', 'network', 'decode', 'not supported'][v.error?.code ?? 0] || 'error' }));
    // LG: `type` tells the hardware pipeline what is coming (it cannot always guess MKV or HLS from the address)
    const path = url.split('?')[0].toLowerCase(), type = path.endsWith('.m3u8') ? 'application/vnd.apple.mpegurl' : path.endsWith('.mkv') ? 'video/x-matroska' : '';
    if (type && v.canPlayType(type)) { const s = document.createElement('source'); s.src = url; s.type = type; s.onerror = mine(() => this.on({ type: 'error', message: 'not supported' })); v.appendChild(s); } else v.src = url;
    this.host.appendChild(v); if (!o.paused) v.play()?.catch?.(() => this.on({ type: 'state' }));
  }
  play() { this.v?.play()?.catch?.(() => {}); } pause() { this.v?.pause(); }
  seek(s: number) { if (this.v) this.v.currentTime = Math.max(0, s); }
  close() { const v = this.v; this.v = null; this.setTextTrack(null); if (v) { v.pause(); v.removeAttribute('src'); while (v.firstChild) v.removeChild(v.firstChild); v.load(); v.remove(); } }   // load() on an empty element frees the TV's decoder
  position() { return this.v?.currentTime ?? 0; } duration() { const d = this.v?.duration ?? 0; return isFinite(d) ? d : 0; }
  playing() { return !!this.v && !this.v.paused && !this.v.ended; } buffering() { return this.wait; }
  private at(): any[] { return Array.from((this.v as any)?.audioTracks ?? []); }
  audio() { return this.at().map((t, id) => ({ id, title: t.label || '', lang: t.language || '', selected: !!t.enabled })); }
  setAudio(id: number) { this.at().forEach((t, i) => { t.enabled = i === id; }); this.on({ type: 'tracks' }); }
  private tt() { return Array.from(this.v?.textTracks ?? []).filter((t) => t.kind !== 'metadata' && t.kind !== 'chapters'); }
  text() { return this.tt().map((t, id) => ({ id, title: t.label || '', lang: t.language || '', selected: t === this.cueTrack, forced: (t.kind as string) === 'forced' })); }
  setText(id: number | null) { this.setTextTrack(id === null ? null : this.tt()[id] ?? null); }
  private setTextTrack(t: TextTrack | null) {
    if (this.cueTrack) { this.cueTrack.oncuechange = null; this.cueTrack.mode = 'disabled'; } this.cueTrack = t;
    if (t) { t.mode = 'hidden'; t.oncuechange = () => this.on({ type: 'cue', text: Array.from(t.activeCues ?? []).map((c) => (c as VTTCue).text ?? '').join('\n') }); }
  }
  setRate(r: number) { this.rate = r; if (this.v) this.v.playbackRate = r; }
  setFill(on: boolean) { this.fill = on; if (this.v) this.v.style.objectFit = on ? 'cover' : 'contain'; }
  suspend() { this.v?.pause(); } resume() { /* the element keeps its place */ }
}

class AvPlayer implements TvPlayer {
  readonly engine = 'avplay'; private obj: HTMLElement; private wait = true; private ready = false; private pos = 0; private dur = 0; private fill = false; private textId: number | null = null; private gen = 0; private pendingSeek: number | null = null; private seeking = false;
  rates = [1, 2, 4];   // AVPlay only has whole-number speeds (docs/APP_SPEC.md 18.3)
  private a = webapis.avplay;
  constructor(host: HTMLElement, private on: On) { this.obj = document.createElement('object'); (this.obj as any).type = 'application/avplayer'; this.obj.style.cssText = 'position:absolute;left:0;top:0;width:100%;height:100%'; host.appendChild(this.obj); }
  private st(): string { try { return this.a.getState(); } catch { return 'NONE'; } }
  private try(f: () => void) { try { f(); return true; } catch { return false; } }
  open(url: string, o: { start: number; headers?: Record<string, string>; paused?: boolean }) {
    this.reset(); const g = ++this.gen, mine = (f: (...x: any[]) => void) => (...x: any[]) => { if (g === this.gen) f(...x); };
    this.wait = true; this.ready = false; this.pos = o.start; this.dur = 0; this.textId = null; this.audioId = null; this.audioDue = false;
    const fail = (e: any) => this.on({ type: 'error', message: String(e?.name ?? e?.message ?? e ?? 'AVPlay') });
    try {
      this.a.open(url); this.rect();
      this.a.setListener({
        onbufferingstart: mine(() => { this.wait = true; this.on({ type: 'state' }); }), onbufferingcomplete: mine(() => { this.wait = false; this.on({ type: 'state' }); }),
        oncurrentplaytime: mine((ms: number) => { if (!this.seeking) this.pos = ms / 1000; }), onstreamcompleted: mine(() => this.on({ type: 'ended' })),
        onerror: mine(fail), onevent: mine(() => {}),
        onsubtitlechange: mine((ms: number, text: string) => { this.on({ type: 'cue', text: String(text ?? '').replace(/<br\s*\/?>/gi, '\n') }); clearTimeout(this.cueT); this.cueT = window.setTimeout(mine(() => this.on({ type: 'cue', text: '' })), Math.max(500, +ms || 0)); }),
      });
      const hd = o.headers ?? {}, pick = (n: string) => Object.entries(hd).find(([k]) => k.toLowerCase() === n)?.[1];
      const ua = pick('user-agent'), ck = pick('cookie');   // the only request headers AVPlay lets an app set
      if (ua) this.try(() => this.a.setStreamingProperty('USER_AGENT', ua)); if (ck) this.try(() => this.a.setStreamingProperty('COOKIE', ck));
      this.try(() => this.a.setTimeoutForBuffering(20));
      if (o.start > 0) this.try(() => this.a.seekTo(Math.round(o.start * 1000)));   // before prepare = start position
      this.a.prepareAsync(mine(() => {
        this.ready = true; this.wait = false; this.dur = (this.a.getDuration() || 0) / 1000; this.rect(); this.try(() => this.a.setSilentSubtitle(true));
        if (!o.paused) this.try(() => this.a.play()); this.on({ type: 'ready' }); this.on({ type: 'tracks' }); this.on({ type: 'state' });
      }), mine(fail));
    } catch (e) { setTimeout(mine(() => fail(e)), 0); }
  }
  private cueT = 0;
  private rect() { this.try(() => { this.a.setDisplayRect(0, 0, 1920, 1080); this.a.setDisplayMethod(this.fill ? 'PLAYER_DISPLAY_MODE_FULL_SCREEN' : 'PLAYER_DISPLAY_MODE_LETTER_BOX'); }); }
  private reset() { this.gen++; clearTimeout(this.cueT); this.seeking = false; this.pendingSeek = null; if (this.st() !== 'NONE') { this.try(() => this.a.stop()); this.try(() => this.a.close()); } }
  play() { if (this.try(() => this.a.play()) && this.audioDue) this.pickAudio(); this.on({ type: 'state' }); } pause() { if (this.st() === 'PLAYING') this.try(() => this.a.pause()); this.on({ type: 'state' }); }
  seek(s: number) {
    this.pos = Math.max(0, s); if (!this.ready) return; if (this.seeking) { this.pendingSeek = this.pos; return; }   // AVPlay refuses a second seek while one runs: keep the latest
    this.seeking = true; const g = this.gen, done = () => { if (g !== this.gen) return; this.seeking = false; if (this.pendingSeek !== null) { const p = this.pendingSeek; this.pendingSeek = null; this.seek(p); } this.on({ type: 'state' }); };
    if (!this.try(() => this.a.seekTo(Math.round(this.pos * 1000), done, done))) done();
  }
  close() { this.reset(); this.obj.remove(); }
  position() { return this.pos; } duration() { return this.dur; } playing() { return this.st() === 'PLAYING'; } buffering() { return this.wait; }
  private tracks(type: 'AUDIO' | 'TEXT'): Track[] {
    try {
      const curr = new Set((this.a.getCurrentStreamInfo() as any[]).filter((t) => t.type === type).map((t) => t.index));
      return (this.a.getTotalTrackInfo() as any[]).filter((t) => t.type === type).map((t) => { let x: any = {}; try { x = JSON.parse(t.extra_info); } catch { /* none */ }
        const lang = String(x.language ?? x.track_lang ?? '').trim(), ch = +(x.channels ?? 0);
        return { id: t.index, lang: /^(und|un)$/i.test(lang) ? '' : lang, title: type === 'AUDIO' ? [String(x.fourCC ?? '').replace(/^audio\/(x-)?/, '').toUpperCase(), ch ? ch + 'ch' : ''].filter(Boolean).join(' · ') : String(x.subtitle_type ?? ''), selected: type === 'TEXT' ? t.index === this.textId : this.audioId !== null ? t.index === this.audioId : curr.has(t.index) }; });
    } catch { return []; }
  }
  audio() { return this.tracks('AUDIO'); } text() { return this.tracks('TEXT'); }
  /** AVPlay takes another audio track only while it plays, and getCurrentStreamInfo goes on naming the first one: the choice is kept here. */
  private audioId: number | null = null; private audioDue = false;
  private pickAudio() { const id = this.audioId; this.audioDue = false; if (id !== null) this.try(() => this.a.setSelectTrack('AUDIO', id)); }
  setAudio(id: number) { this.audioId = id; this.audioDue = true; if (this.playing()) this.pickAudio(); this.on({ type: 'tracks' }); }
  setText(id: number | null) { this.textId = id; if (id === null) this.try(() => this.a.setSilentSubtitle(true)); else { this.try(() => this.a.setSelectTrack('TEXT', id)); this.try(() => this.a.setSilentSubtitle(false)); } }
  setRate(r: number) { this.try(() => this.a.setSpeed(r)); } setFill(on: boolean) { this.fill = on; this.rect(); }
  suspend() { this.try(() => this.a.suspend()); } resume() { if (!this.try(() => this.a.restore())) return; this.audioDue = this.audioId !== null; this.try(() => this.a.pause()); }
}
