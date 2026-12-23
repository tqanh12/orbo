// The film screen with the remote control of APP_SPEC 16.6: starts bare (only the parents guide), OK = pause, ◀▶ = 10 s, hold = fast seek, ▲▼ = controls.
import * as A from '@web/addons';
import { state, edit, pref, setPref, flush } from '@web/store';
import { getJSON } from '@web/util';
import { LANGS, t } from '@web/i18n';
import type { Meta, Stream, Video } from '@web/addons';
import { h, clear, icon, img, spinner, clock, toast, tr } from './dom';
import { pushLayer, popLayer, focus, focused, focusable, group, firstIn, topLayer, type Layer, type KeyInfo } from './focus';
import { line, logoBox, setLogo, button } from './widgets';
import { createPlayer, type PlayerEvent, type TvPlayer } from './player';
import { record, flushHistory, rememberLink, rememberPick, seriesPick, collect, order, streamPrefs, streamLabel, sortedEps, subPriority, imdbOf } from './data';
import { originalLanguage } from './tmdb';
import * as S from './subs';
import type { SubItem, Cue } from './subs';
import { keepAwake } from './platform';

export interface PlayReq { meta: Meta; vid: string; url: string; start: number; streams: Stream[]; stream: Stream | null; fallback: boolean }
interface Seg { kind: 'recap' | 'intro' | 'outro'; start: number; end: number }
let running: { hidden: (on: boolean) => void } | null = null;
/** The TV went to another app / came back (APP_SPEC 6.12). */
export const playerVisibility = (hidden: boolean) => running?.hidden(hidden);
const langName = (c: string) => LANGS.find((l) => A.subMatches(c, l.code))?.name ?? (c ? c.toUpperCase() : '');
const host = () => document.getElementById('video')!;

export function openPlayer(req: PlayReq) {
  if (running) return; const m = req.meta, prof = state.current!, series = m.type === 'series', eps = sortedEps(m);
  let vid = req.vid, url = req.url, stream = req.stream, sources = req.streams, alive = true, ready = false, failed = false, switching = false, dur = 0, last = req.start, gen = 0;
  const tried = new Set<string>(), errors: string[] = [], epOf = (id: string): Video | undefined => eps.find((v) => v.id === id), nextOf = () => { const i = eps.findIndex((v) => v.id === vid); return i >= 0 ? eps[i + 1] : undefined; };
  // ---- screen
  const load = h('div.load'), subsEl = h('div.subs'), wait = h('div.wait', spinner()), seekLn = h('div.ln'), seekI = document.createElement('i'), kn = h('div.kn'), tt = h('div.tt'), title = h('div.tl.one', m.name), st = h('div.st.one'), tm = h('div.tm'), ib = h('div.ib'), ctl = h('div.ctl'), skip = h('div.skip'), guide = h('div.guide'), hold = h('div.hold'), fl = h('div.flash'), fr = h('div.flash'); fl.style.left = '180px'; fr.style.right = '180px';
  seekLn.appendChild(seekI); const seek = h('div.seek', seekLn, kn, tt); ctl.appendChild(h('div.b', title, st, seek, ib)); const el = h('div.layer.pl', subsEl, wait, ctl, skip, guide, hold, fl, fr, load); const stage = document.getElementById('stage')!;
  const layer: Layer = { el, back, key }; stage.appendChild(el); pushLayer(layer); document.body.classList.add('playing'); keepAwake(true);
  const player: TvPlayer = createPlayer(host(), on);
  const loading = (status: string) => { if (!load.firstChild) { const lg = logoBox(); setLogo(lg, m, true); if (m.background ?? m.poster) load.appendChild(img(m.background ?? m.poster)); load.appendChild(h('div.center', lg, h('div.dim.lst', status), spinner())); } load.style.display = ''; load.querySelector('.lst')!.textContent = status; };

  // ---- opening, watchdog, next source
  let dog = 0; const arm = () => { clearTimeout(dog); const g = gen; dog = window.setTimeout(() => { if (g === gen && !ready && alive) broken('timeout'); }, 20_000); };
  function open(u: string, start: number, paused = false) { gen++; ready = false; failed = false; url = u; last = start; loading(t('buildingPlayer')); player.open(u, { start, headers: stream?.headers, paused }); player.setRate(speed); arm(); }
  function broken(msg: string) {
    clearTimeout(dog); errors.push(msg); const at = ready ? player.position() || last : last;
    if (ready && bgAt && Date.now() - bgAt < 15_000 && reopened < 3) { reopened++; open(url, at, true); return; }   // the link died while the TV was elsewhere: same link, same place
    tried.add(url); const n = sources.find((s) => s.playable && s.url && !tried.has(s.url)); if (req.fallback && n) { toast(tr('Nguồn lỗi, thử nguồn khác', 'Source failed, trying another')); use(n, at); return; }
    if (!sources.length && req.fallback) { loading(t('findingSources')); void more().then(() => { if (!alive) return; const x = sources.find((s) => s.playable && s.url && !tried.has(s.url)); if (x) use(x, at); else fail(); }); return; } fail();
  }
  function use(s: Stream, at: number) { stream = s; open(s.url!, at); void loadSubs(); }
  function fail() {
    failed = true; closePanel(); const b = button(t('back'), null, exit); loading(''); const c = load.querySelector('.center') as HTMLElement; clear(c); c.appendChild(h('div.errb', h('div.tl', tr('Không phát được', 'Cannot play this')), h('p', errors.slice(-3).join('\n')), b)); (b as HTMLElement).style.marginTop = '30px'; focus(b);
  }
  const more = async () => { sources = order(await collect(m, vid, 8), { ...streamPrefs(), mode: 'highest' }, seriesPick(m)); };
  if (!sources.length) setTimeout(() => { if (alive && !sources.length) void more(); }, 4000);
  function on(e: PlayerEvent) {
    if (!alive) return;
    if (e.type === 'ready') { clearTimeout(dog); ready = true; dur = player.duration(); load.style.display = 'none'; clear(load); rememberLink(vid, url); void pickAudio(); showGuide(); trackSubs(); void matchRelease(); if (!showCtl && !panel) focus(null); }
    else if (e.type === 'error') broken(e.message); else if (e.type === 'ended') ended(); else if (e.type === 'tracks') trackSubs(); else if (e.type === 'cue') { embText = e.text; if (syncing && e.text && player.playing() && Date.now() - seekAt > 2000) syncStarts.push(player.position()); drawSubs(); }
    if (e.type === 'state' || e.type === 'ready') { playIcon(); wait.style.display = ready && player.buffering() ? '' : 'none'; if (!player.playing() && showCtl) poke(); }
  }
  function ended() { save(dur, dur); const n = nextOf(); if (n && pref('autoNext', false) && !cancelled) playEpisode(n); else exit(); }
  function exit() {
    if (!alive) return; alive = false; const p = player.position() || last; if (ready && p > 5) save(p, dur); clearInterval(tick); [dog, hideT, flashT, saveSubT].forEach(clearTimeout); syncing = false; player.close(); running = null; document.body.classList.remove('playing'); keepAwake(false); popPanel(); popLayer(layer); flush(); void flushHistory();
  }

  // ---- progress
  let acc = 0, lastTick = 0, savedAt = req.start, subDirty = false; const skipped = new Set<number>(); let cancelled = false, count: number | null = null;
  function save(pos: number, d: number) { if (d <= 0) return; record(m, vid, pos, d, acc); acc = 0; if (ready) { rememberPick(m, stream, !subDirty ? null : !primary ? 'off' : S.isUnknownSub(primary) ? 'unknown' : subPriority().find((c) => c !== 'unknown' && A.subMatches(primary!.lang, c)) ?? primary.lang); subDirty = false; } }
  const tick = window.setInterval(() => {
    const now = Date.now(); if (ready) { last = player.position(); dur = player.duration() || dur; if (player.playing() && !player.buffering() && lastTick) acc += Math.min(1.5, (now - lastTick) / 1000); } lastTick = now; if (!ready) return;
    if (Math.abs(last - savedAt) > 20 && dur > 0) { savedAt = last; save(last, dur); }
    const seg = segAt(); if (seg && seg.kind !== 'outro' && pref('autoSkipIntro', false) && !skipped.has(seg.start)) { skipped.add(seg.start); go(seg.end); }
    const n = nextOf(), rem = dur - last; if (n && pref('autoNext', false) && dur > 120 && !cancelled && rem <= 10) { if (rem <= 0.4) { cancelled = true; count = null; playEpisode(n); return; } count = Math.ceil(rem); } else count = null;
    drawTime(); drawSubs(); drawSkip();
  }, 250);
  let seekAt = 0; function go(s: number) { seekAt = Date.now(); last = Math.max(0, Math.min(s, dur || s)); savedAt = last; player.seek(last); drawTime(); drawSubs(); }

  // ---- skip intro, next episode
  let segs: Seg[] = []; const segAt = () => segs.find((s) => last >= s.start - 1 && last < s.end - 1); let act: (() => void) | null = null, skipKey = '';
  async function loadSegs() { segs = []; const p = vid.split(':'); if (p.length !== 3 || !p[0].startsWith('tt')) return; const v = vid, j: any = await getJSON(`https://api.introdb.app/segments?imdb_id=${p[0]}&season=${p[1]}&episode=${p[2]}`, 7 * 86400_000); if (v !== vid || !j) return;
    segs = (['recap', 'intro', 'outro'] as const).map((k) => ({ kind: k, start: +(j[k]?.start_sec ?? -1), end: +(j[k]?.end_sec ?? -1) })).filter((s) => s.start >= 0 && s.end > s.start); }
  function drawSkip() {
    const n = nextOf(), seg = segAt(), rem = dur - last; let k = '', f: (() => void) | null = null, e: HTMLElement | null = null; const nx = () => { cancelled = true; count = null; if (n) playEpisode(n); };
    if (panel || !ready) k = ''; else if (count !== null) { k = 'c' + count; f = nx; e = h('div.cd', `${t('nextEpIn')} ${count}s`, h('small', tr('OK: xem ngay  ·  Back: huỷ', 'OK: play now  ·  Back: cancel'))); }
    else if (n && !cancelled && dur > 300 && (seg?.kind === 'outro' || rem <= 40)) { k = 'n'; f = nx; e = h('div.s.w', t('nextEpisode'), icon('next')); }
    else if (seg && (seg.kind !== 'outro' || !n)) { k = seg.kind + seg.start; f = () => go(seg.end); e = h('div.s', t(seg.kind === 'intro' ? 'skipIntro' : seg.kind === 'recap' ? 'skipRecap' : 'skipOutro'), icon('ff')); }
    act = f; if (k === skipKey) return; skipKey = k; clear(skip); if (e) skip.appendChild(focusable(e, { ok: () => act?.() })); skip.querySelector('.f')?.classList.remove('f');   // OK works without focus; the pointer clicks it below
  }
  skip.addEventListener('click', () => act?.());
  function playEpisode(v: Video) {
    if (switching) return; switching = true; if (ready && dur > 0) save(Math.max(last, dur - last <= 60 ? dur : last), dur); closePanel(); setCtl(false); player.pause(); ready = false; loading(t('findingSources')); const pf = streamPrefs();
    void collect(m, v.id, pf.timeout).then((all) => {
      switching = false; if (!alive) return; const l = order(all, pf, seriesPick(m)); if (!l[0]?.url) { toast(t('noStreams')); if (dur && last < dur - 5) { ready = true; load.style.display = 'none'; clear(load); player.play(); } else exit(); return; }
      vid = v.id; sources = l; stream = l[0]; cancelled = false; count = null; userPicked = false; subs = []; primary = secondary = null; pCues = []; sCues = []; subsOn = true; offset = state.current?.subOffsets?.[vid] ?? 0; syncFor = ''; dur = 0; savedAt = 0; skipped.clear(); tried.clear(); audioDone = false; matchedFor = ''; caption(); void loadSegs(); open(l[0].url, 0); void loadSubs();
    });
  }

  // ---- audio
  let audioDone = false; async function pickAudio() {
    if (audioDone) return; const v = vid; await new Promise((r) => setTimeout(r, 600)); const want = pref('audioLang', 'original') || 'original', target = want === 'original' ? await originalLanguage(m.id, series) : want; if (!alive || v !== vid || !target) return;
    const l = player.audio(); if (l.length > 1 && !l.some((a) => a.selected && A.subMatches(a.lang, target))) { const a = l.find((x) => A.subMatches(x.lang, target)); if (a) player.setAudio(a.id); } audioDone = true; trackSubs();
  }

  // ---- subtitles
  let subs: SubItem[] = [], primary: SubItem | null = null, secondary: SubItem | null = null, pCues: Cue[] = [], sCues: Cue[] = [], embText = '', subsOn = true, userPicked = false, bilingual = pref('bilingual', false), offset: number = prof.subOffsets?.[vid] ?? 0, shown = '', chooseN = 0, saveSubT = 0;
  const seriesSub = () => seriesPick(m)?.sub ?? null, prio = () => { const s = seriesSub(), p = subPriority(); return !s || s === 'off' ? p : [s, ...p.filter((x) => x !== s)]; };
  const forcedLang = () => { if (!pref('sub_forced', false)) return null; const main = subPriority().find((x) => x !== 'unknown'), a = player.audio().find((x) => x.selected)?.lang; return main && a && A.subMatches(a, main) ? main : null; };
  async function choose(p: SubItem | null, s: SubItem | null) {
    const n = ++chooseN; primary = p; secondary = s; embText = ''; if (userPicked) subDirty = true; const emb = S.isEmbedded(p) ? p : S.isEmbedded(s) ? s : null; player.setText(emb ? +emb.url.slice(9) : null); pCues = []; sCues = []; drawSubs(); drawSubsPanel();
    const get = async (x: SubItem | null) => { if (!x || S.isEmbedded(x)) return []; const c = await S.loadSub(x); if (c === null) { if (n === chooseN && userPicked) toast(tr('Không tải được phụ đề này', "Couldn't load this subtitle")); return []; } return pref('sub_stripSDH', false) ? c.map((y) => ({ ...y, text: S.stripSDH(y.text) ?? '' })).filter((y) => y.text) : c; };
    const [a, b] = await Promise.all([get(p), get(s)]); if (n !== chooseN || !alive) return; pCues = a; sCues = b; drawSubs(); void autoSync();
    if (p && !a.length && !S.isEmbedded(p) && !userPicked) { subs = subs.filter((x) => x !== p); auto(); }   // an automatic pick that cannot be read: the next one
  }
  function auto() {
    if (userPicked) return; if (prof.autoSubs === false || seriesSub() === 'off') { subsOn = false; if (primary) void choose(null, null); return; } const fo = forcedLang(); if (fo) { const f = subs.find((x) => S.isEmbedded(x) && x.forced && A.subMatches(x.lang, fo)) ?? null; subsOn = !!f; if (primary !== f) void choose(f, null); return; }
    const p = prio(), f = S.autoPick(subs, p, prof.preferLooseSubs !== false); if (!f) { if (primary) void choose(null, null); return; } if (primary && (primary === f || primary.url === f.url || (S.rankSub(primary, p) <= S.rankSub(f, p) && !f.matched))) return; subsOn = true; void choose(f, null);
  }
  function trackSubs() { const emb: SubItem[] = player.text().map((x) => ({ id: 'e' + x.id, url: 'embedded:' + x.id, lang: x.lang || 'und', addon: 'Built-in', name: x.title || langName(x.lang) || '#' + (x.id + 1), stream: !x.lang, matched: false, forced: x.forced })); if (emb.length === subs.filter(S.isEmbedded).length) return; subs = [...emb, ...subs.filter((x) => !S.isEmbedded(x))]; auto(); drawSubsPanel(); }
  const toItems = (l: A.Sub[], own = false): SubItem[] => l.map((x) => ({ id: x.url, url: x.url, lang: x.lang, addon: x.addon, name: x.name || A.fileOf(x.url, x.lang), stream: own, matched: x.match === 1 }));
  async function loadSubs(extra: Record<string, string> = {}) {
    const v = vid, s = stream, net = await A.subtitles(state.addons, m.type, v, extra).catch(() => [] as A.Sub[]); if (!alive || v !== vid) return; const own: SubItem[] = [...(s?.subs ?? []).map((x) => ({ id: x.url, url: x.url, lang: x.lang || 'und', addon: s!.addon, name: A.fileOf(x.url, x.lang), stream: true, matched: false })), ...toItems(A.looseSubs(await A.streams(state.addons.filter((a) => a.name === s?.addon), m.type, v).catch(() => []), s ?? undefined), true)];
    if (!alive || v !== vid) return; const known = subs.filter((x) => !S.isEmbedded(x)); subs = [...subs.filter(S.isEmbedded), ...S.mergeSubs([...known, ...own, ...toItems(net)])]; auto(); drawSubsPanel();
  }
  /** Ask the subtitle add-ons again with the file's own fingerprint (exact-release subtitles). */
  let matchedFor = ''; async function matchRelease() { const u = url; if (matchedFor === u) return; matchedFor = u; await new Promise((r) => setTimeout(r, 2000)); if (!alive || u !== url) return; const x = stream?.videoHash && stream.videoSize ? { hash: stream.videoHash, size: stream.videoSize } : /\.m3u8/i.test(u) ? null : await S.fileHash(u), file = stream ? A.fileNameOf(stream) : ''; if (!alive || u !== url || (!x && !file)) return; void loadSubs({ filename: file, videoSize: x ? String(x.size) : '', videoHash: x?.hash ?? '' }); }
  const subSize = () => +pref('subSize', 20) || 20;
  function drawSubs() {
    const at = last + offset, p = !subsOn || !primary ? '' : S.isEmbedded(primary) ? embText : S.cueAt(pCues, at), s = !subsOn || !bilingual || !secondary ? '' : S.isEmbedded(secondary) ? embText : S.cueAt(sCues, at), hex = (k: string, d: string) => { const v = String(pref(k, d)); return /^[0-9a-f]{6}$/i.test(v) ? '#' + v : '#' + d; };
    const pos = +pref('subPos', 0.05), k = [p, s, subSize(), pos, bilingual, pref('sub_color', ''), pref('sub_bgOp', 0)].join('|'); if (k === shown) return; shown = k; subsEl.style.bottom = 24 + pos * 840 + 'px'; const bg = +pref('sub_bgOp', 0), font = { rounded: 'inherit', serif: 'serif', mono: 'monospace' }[String(pref('sub_font', 'default'))] ?? 'inherit';
    const one = (x: string, sec: boolean) => { const c = hex(sec ? 'sub2_color' : 'sub_color', sec ? 'FFD60A' : 'FFFFFF'), z = (sec ? +pref('sub2_size', 18) || 18 : subSize()) * 2; return `<div><span class="q" style="font-size:${z}px;line-height:${z * 1.25}px;color:${c};font-family:${font};${(sec ? pref('sub2_italic', true) : false) ? 'font-style:italic;' : ''}${pref(sec ? 'sub2_bold' : 'sub_bold', false) ? 'font-weight:800;' : ''}${bg ? `background:rgba(0,0,0,${bg});` : ''}">${S.cueHTML(x)}</span></div>`; };
    subsEl.innerHTML = (p ? one(p, false) : '') + (s ? one(s, true) : '');
  }
  let syncing = false, syncFor = ''; const syncStarts: number[] = [];
  /** Listen to a built-in text track (unseen) and shift the add-on subtitle to its timing, only when clearly better. */
  async function autoSync() {
    const p = primary; if (!p || !ready || !pref('sub_autoSync', true) || offset !== 0 || S.isEmbedded(p) || S.isEmbedded(secondary) || syncFor === p.url || !pCues.length) return; const l = player.text(), e = l.find((x) => A.subMatches(x.lang, 'en')) ?? l[0]; if (!e) return; syncFor = p.url; syncStarts.length = 0; syncing = true; player.setText(e.id); const n = chooseN;
    for (let i = 0; i < 150 && alive && n === chooseN && syncStarts.length < 25; i++) await new Promise((r) => setTimeout(r, 2000)); syncing = false; embText = ''; if (!alive || n !== chooseN) return; player.setText(null); const r = S.bestOffset(syncStarts, pCues.map((c) => c.start)); if (offset === 0 && r !== null && Math.abs(r) > +pref('sub_syncTol', 300) / 1000) { setOffset(Math.round(-r * 10) / 10); toast(`${tr('Đã đồng bộ phụ đề', 'Subtitles synced')} ${offset > 0 ? '+' : ''}${offset}s`); }
  }
  function setOffset(v: number) { offset = Math.round(v * 10) / 10; const id = vid; drawSubs(); clearTimeout(saveSubT); saveSubT = window.setTimeout(() => edit((p) => { const o = { ...(p.subOffsets ?? {}) }; if (offset) o[id] = offset; else delete o[id]; p.subOffsets = o; }), 400); }

  // ---- controls
  let showCtl = false, hideT = 0, speed = 1, fill = false, opener: HTMLElement | null = null; const btn = (ic: Parameters<typeof icon>[0], ok: () => void) => { const b = focusable(h('div.i', icon(ic)), { ok: () => { poke(); ok(); }, focus: poke }); return b; };
  const toggle = () => { if (player.playing()) player.pause(); else player.play(); }, playB = btn('pause', toggle), speedB = btn('speed', () => openPanel('speed', speedB)), fillB = btn('fill', () => { fill = !fill; player.setFill(fill); }), nextB = btn('next', () => { const n = nextOf(); if (n) playEpisode(n); });
  const ccB = btn('cc', () => openPanel('subs', ccB)), auB = btn('audio', () => openPanel('audio', auB)), srcB = btn('cloud', () => openPanel('sources', srcB)), epB = btn('layers', () => openPanel('episodes', epB)); for (const b of [playB, nextB, ccB, auB, srcB, speedB, fillB, epB]) ib.appendChild(b); ib.appendChild(tm); if (!eps.length) epB.remove();
  let pi = ''; const playIcon = () => { const n = player.playing() ? 'pause' : 'play'; if (n === pi) return; pi = n; clear(playB); playB.appendChild(icon(n)); };
  function caption() { const v = epOf(vid); st.textContent = v ? `S${v.season} E${v.episode}${v.title ? ' • ' + v.title : ''}` : ''; nextB.style.display = nextOf() ? '' : 'none'; } caption();
  focusable(seek, { focus: poke, blur: () => { barAt = null; seek.classList.remove('scrub'); }, ok: toggle }); let barAt: number | null = null;
  group(ib, { enter: () => playB, move: (d, cur) => { const l = Array.from(ib.querySelectorAll<HTMLElement>('.i')).filter((x) => x.style.display !== 'none'); if (d === 'up') return seek; if (d === 'down') return true; return l[l.indexOf(cur) + (d === 'right' ? 1 : -1)] ?? true; } });
  const x01 = (v: number) => (dur > 0 ? Math.max(0, Math.min(1, v / dur)) : 0);
  function drawTime() { if (!showCtl) return; const v = barAt ?? last, p = x01(v) * 100 + '%'; seekI.style.width = p; kn.style.left = p; tt.style.left = p; tt.textContent = clock(v); tm.textContent = `${clock(last)} / ${clock(dur)}`; }
  function setCtl(on: boolean, where: HTMLElement = playB) { showCtl = on; ctl.classList.toggle('on', on); el.classList.toggle('c', on); if (on) { drawTime(); playIcon(); focus(where); poke(); } else { clearTimeout(hideT); barAt = null; focusNone(); } }
  const focusNone = () => { if (focused() && el.contains(focused())) focus(dummy, false); }; const dummy = h('div'); el.appendChild(dummy);
  function poke() { clearTimeout(hideT); hideT = window.setTimeout(() => { if (showCtl && !panel && ready && player.playing()) setCtl(false); }, 4000); }
  let flashN = 0, flashSide = '', flashT = 0; function jump(s: number) { go(last + s); const side = s < 0 ? 'b' : 'f'; flashN = flashSide === side ? flashN + Math.abs(s) : Math.abs(s); flashSide = side; const f = s < 0 ? fl : fr, o = s < 0 ? fr : fl; o.classList.remove('on'); clear(f); f.appendChild(icon(s < 0 ? 'rew' : 'ff')); f.appendChild(h('div', flashN + ' s')); f.classList.add('on'); clearTimeout(flashT); flashT = window.setTimeout(() => { fl.classList.remove('on'); fr.classList.remove('on'); flashSide = ''; }, 700); }
  let holdAt: number | null = null; const stepOf = (r: number) => Math.min(1 + r * 0.25, 30);
  function drawHold() { hold.classList.toggle('on', holdAt !== null); if (holdAt === null) return; const d = holdAt - last; clear(hold); hold.appendChild(h('span', `${d >= 0 ? '+' : '-'}${clock(Math.abs(d))}   ${clock(holdAt)}`)); const l = h('div.ln'), i = document.createElement('i'); i.style.width = x01(holdAt) * 100 + '%'; l.appendChild(i); hold.appendChild(l); }
  function key(k: KeyInfo): boolean | void {
    const hz = k.key === 'left' ? -1 : k.key === 'right' ? 1 : 0, f = focused();
    if (k.up) { if (hz && holdAt !== null) { go(holdAt); holdAt = null; drawHold(); return true; } if (hz && f === seek && showCtl && !panel) { if (barAt !== null) { go(barAt); barAt = null; seek.classList.remove('scrub'); } else if (barDown) jump(hz * 10); barDown = false; poke(); drawTime(); } else barDown = false; return true; }
    if (failed) return; if (k.key === 'stop') { exit(); return true; }
    if (!ready) return k.key !== 'back' && k.key !== 'del';
    if (k.key === 'playpause' || (k.key === 'space' && !panel)) { toggle(); setCtl(true, showCtl && f ? f : playB); return true; } if (k.key === 'play') { player.play(); return true; } if (k.key === 'pause') { player.pause(); setCtl(true); return true; }
    if (k.key === 'ff') { jump(10); return true; } if (k.key === 'rew') { jump(-10); return true; } if (k.key === 'next') { const n = nextOf(); if (n) playEpisode(n); return true; }
    if (panel) return; if (showCtl) { poke(); if (f === seek) { if (hz) { barDown = true; if (k.repeat && dur) { barAt = Math.max(0, Math.min(dur, (barAt ?? last) + hz * stepOf(k.repeat))); seek.classList.add('scrub'); drawTime(); } return true; } if (k.key === 'down') { focus(playB); return true; } if (k.key === 'up') return true; } return; }
    if (hz) { if (k.repeat && dur) { holdAt = Math.max(0, Math.min(dur, (holdAt ?? last) + hz * stepOf(k.repeat))); drawHold(); } else jump(hz * 10); return true; }
    if (k.key === 'ok') { if (k.repeat) return true; if (act) act(); else { toggle(); setCtl(true); } return true; } if (k.key === 'up') { setCtl(true, playB); return true; } if (k.key === 'down') { setCtl(true, seek); return true; }
  }
  let barDown = false;
  function back() { if (panel) { closePanel(); return; } if (count !== null) { cancelled = true; count = null; drawSkip(); return; } if (showCtl && ready) { setCtl(false); return; } exit(); }
  // pointer: moving shows the controls, a click on the bar seeks
  el.addEventListener('mousemove', () => { if (ready && !showCtl && !panel) { showCtl = true; ctl.classList.add('on'); el.classList.add('c'); drawTime(); } poke(); }); seek.addEventListener('click', (e) => { const r = seek.getBoundingClientRect(); if (dur) go(((e.clientX - r.left) / r.width) * dur); }, true);

  // ---- panels
  type Panel = 'subs' | 'audio' | 'sources' | 'episodes' | 'speed'; let panel: Panel | null = null, pel: HTMLElement | null = null, subLang = '', epSeason = 1; const popPanel = () => { pel?.remove(); pel = null; panel = null; };
  function closePanel() { if (!panel) return; popPanel(); if (alive && ready) setCtl(true, opener?.isConnected ? opener : playB); }
  function openPanel(p: Panel, from: HTMLElement) {
    opener = from; popPanel(); panel = p; clearTimeout(hideT); showCtl = false; ctl.classList.remove('on'); el.classList.remove('c'); drawSkip(); if (p === 'subs') { subLang = ''; pel = h('div.layer.subp'); el.appendChild(pel); drawSubsPanel(); return; }
    if (p === 'speed') { const chips = h('div.chips'), big = h('div.big', speed.toFixed(2) + 'x'); pel = h('div.speedp', big, chips); el.appendChild(pel); let cur: HTMLElement | null = null; for (const r of player.rates) { const c = focusable(h('div.chip' + (r === speed ? '.sel' : ''), String(r)), { ok: () => { speed = r; player.setRate(r); big.textContent = r.toFixed(2) + 'x'; chips.querySelectorAll('.sel').forEach((x) => x.classList.remove('sel')); c.classList.add('sel'); } }); chips.appendChild(c); if (r === speed) cur = c; } group(chips, { move: (d) => (d === 'up' || d === 'down' ? true : undefined) }); focus(cur ?? firstIn(chips)); return; }
    const box = h('div.scroll'), head = h('h2', t(p === 'sources' ? 'streams' : p === 'audio' ? 'audio' : 'episodes')); pel = h('div.panel' + (p === 'audio' ? '' : '.w'), head, box); el.appendChild(pel); let start: HTMLElement | null = null; const row = (e: HTMLElement, on: boolean) => { if (on) { e.classList.add('on'); start ??= e; } box.appendChild(e); };
    if (p === 'audio') { const l = player.audio(); if (!l.length) box.appendChild(h('div.dim', t('none'))); l.forEach((a, i) => row(line(langName(a.lang) || a.title || '#' + (i + 1), a.selected ? '✓' : null, langName(a.lang) ? a.title || null : null, () => { player.setAudio(a.id); audioDone = true; closePanel(); }), a.selected)); }
    else if (p === 'sources') { const draw = () => { clear(box); const l = sources.filter((s) => s.playable && s.url).slice(0, 60); if (!l.length) box.appendChild(h('div.dim', t('noStreams'))); for (const s of l) row(line(`${s.addon} · ${streamLabel(s) || s.name}`, s.url === url ? '✓' : null, s.detail.split('\n').slice(0, 2).join('\n'), () => { const at = last; closePanel(); setCtl(false); tried.clear(); use(s, at); }), s.url === url); if (panel === 'sources') focus(start ?? firstIn(box)); }; if (sources.length) draw(); else { box.appendChild(h('div.center', spinner())); void more().then(() => { if (panel === 'sources') draw(); }); return; } return; }
    else { epSeason = epOf(vid)?.season ?? eps[0]?.season ?? 1; const ss = [...new Set(eps.map((v) => v.season ?? 0))], chips = h('div.chips'); if (ss.length > 1) pel.insertBefore(chips, box);
      const draw = () => { clear(box); start = null; for (const v of eps.filter((x) => (x.season ?? 0) === epSeason)) { const e = focusable(h('div.epr', h('div.th', img(v.thumbnail, 'ld', m.background)), h('div.tx', h('div.one', `${v.episode}. ${v.title ?? ''}`), h('p', v.overview ?? ''))), { ok: () => { if (v.id === vid) closePanel(); else playEpisode(v); } }); row(e, v.id === vid); } };
      const cs = ss.map((s) => { const c = focusable(h('div.chip' + (s === epSeason ? '.sel' : ''), s > 0 ? `${t('season')} ${s}` : t('specials')), { ok: () => {}, focus: () => { cs.forEach((x) => x.classList.toggle('sel', x === c)); if (epSeason !== s) { epSeason = s; draw(); } chips.style.transform = `translateX(${-Math.max(0, c.offsetLeft + c.offsetWidth - 860)}px)`; } }); chips.appendChild(c); return c; }); group(chips, { enter: () => cs[ss.indexOf(epSeason)], move: (d, c) => (d === 'left' || d === 'right' ? cs[cs.indexOf(c) + (d === 'right' ? 1 : -1)] ?? true : undefined) }); chips.style.overflow = 'visible'; draw(); }
    group(box, { enter: () => start ?? firstIn(box) }); focus(start ?? firstIn(box));
  }
  /** Three columns: language, subtitle, style (APP_SPEC 6.5). */
  function drawSubsPanel() {
    if (panel !== 'subs' || !pel) return; const f = focused(), keep = f && pel.contains(f) ? f.dataset.k : null, scrolls = Array.from(pel.querySelectorAll('.scroll')).map((x) => x.scrollTop); clear(pel); const pr = subPriority(), only = !!prof.onlyPreferredSubs && pr.length > 0, nameOf = (s: SubItem) => (S.isUnknownSub(s) ? t('unknown') : langName(s.lang));
    const list = subs.filter((s) => !only || S.isUnknownSub(s) || S.rankSub(s, pr) < 999 || s === primary || s === secondary).map((s, i) => ({ s, i, r: S.isUnknownSub(s) ? Math.min(S.rankSub(s, pr), -1) : S.rankSub(s, pr) })).sort((a, b) => a.r - b.r || +b.s.matched - +a.s.matched || a.i - b.i).map((x) => x.s), names = [...new Set(list.map(nameOf))]; if (!names.includes(subLang)) subLang = primary ? nameOf(primary) : names[0] ?? '';
    const c1 = h('div.scroll'), c2 = h('div.scroll'), c3 = h('div'), K = (e: HTMLElement, k: string) => { e.dataset.k = k; return e; }, tog = (label: string, on: boolean, k: string, ok: () => void) => K(line(label, on ? tr('Bật', 'On') : tr('Tắt', 'Off'), null, ok), k);
    c1.appendChild(K(line(t('none'), !subsOn || !primary ? '✓' : null, null, () => { userPicked = true; subsOn = false; void choose(null, null); }), 'off')); for (const n of names) { const r = K(line(n, String(list.filter((s) => nameOf(s) === n).length), null, () => { subLang = n; drawSubsPanel(); focus(firstIn(pel!.querySelectorAll<HTMLElement>('.scroll')[1])); }), 'l' + n); if (n === subLang) r.classList.add('on'); c1.appendChild(r); }
    list.filter((s) => nameOf(s) === subLang).slice(0, 80).forEach((s, i) => { const n = subsOn && s === primary ? 1 : subsOn && s === secondary ? 2 : 0, r = K(line(S.isEmbedded(s) ? s.name : `${subLang === t('unknown') ? s.name : langName(s.lang)} ${i + 1}`, null, `${s.addon}${s.matched ? ' · ' + t('subMatched') : ''}${S.isEmbedded(s) || s.name === s.lang ? '' : '\n' + s.name.slice(0, 60)}`, () => {
      userPicked = true; subsOn = true; let a = primary, b = secondary; if (!bilingual) { a = primary === s ? null : s; b = null; } else if (primary === s) { a = secondary; b = null; } else if (secondary === s) b = null; else if (!primary) a = s; else b = s; if (!a) subsOn = false; void choose(a, b); }), 's' + s.url); if (n) { r.classList.add('on'); r.appendChild(h('span.num', bilingual ? String(n) : '✓')); } c2.appendChild(r); });
    const step = (label: string, val: string, k: string, ch: (d: number) => void) => { const b = (ic: 'minus' | 'plus', d: number) => K(button('', ic, () => { ch(d); (row.querySelector('b') as HTMLElement).textContent = value(); }), k + d), value = () => vals[k](); const row = h('div.step2', b('minus', -1), h('b', val), b('plus', 1)); c3.appendChild(h('div.note', label)); c3.appendChild(row); }, vals: Record<string, () => string> = { o: () => `${offset > 0 ? '+' : ''}${offset.toFixed(1)} s`, z: () => String(subSize()), p: () => String(Math.round(+pref('subPos', 0.05) * 100)) };
    step(t('subDelay'), vals.o(), 'o', (d) => setOffset(offset + d * 0.1)); step(t('subSize'), vals.z(), 'z', (d) => { setPref('subSize', Math.max(12, Math.min(40, subSize() + d))); drawSubs(); }); step(t('subPosition'), vals.p(), 'p', (d) => { setPref('subPos', Math.max(0, Math.min(1, Math.round((+pref('subPos', 0.05) + d * 0.05) * 100) / 100))); drawSubs(); });
    c3.appendChild(tog(t('bilingual'), bilingual, 'bi', () => { bilingual = !bilingual; setPref('bilingual', bilingual); if (!bilingual && secondary) { userPicked = true; void choose(primary, null); } else { drawSubs(); drawSubsPanel(); } }));
    const enter = (c: HTMLElement) => () => c.querySelector<HTMLElement>('.sr.on') ?? firstIn(c); group(c1, { enter: enter(c1) }); group(c2, { enter: enter(c2) }); group(c3, { enter: () => firstIn(c3) }); pel.appendChild(h('h2', t('subtitles'))); pel.appendChild(h('div.cols', h('div.co', h('h4', t('languages')), c1), h('div.co.m', h('h4', t('subtitles')), c2), h('div.co', h('h4', t('style')), c3)));
    [c1, c2].forEach((c, i) => { c.scrollTop = scrolls[i] ?? 0; }); const back = keep ? Array.from(pel.querySelectorAll<HTMLElement>('[data-k]')).find((x) => x.dataset.k === keep) : null; if (topLayer() === layer) focus(back ?? enter(primary ? c2 : c1)());
  }

  // ---- parents guide, once per film
  let guideList: [string, string][] = [], guideShown = false; void getJSON(`https://api.tiffara.com/titles/${imdbOf(m.id)}/parentsGuide`, 3 * 3600_000).then((j: any) => {
    const N: Record<string, string> = { SEXUAL_CONTENT: t('gNudity'), VIOLENCE: t('gViolence'), PROFANITY: t('gProfanity'), ALCOHOL_DRUGS: t('gAlcohol'), FRIGHTENING_INTENSE_SCENES: t('gFrightening') }, L: Record<string, [number, string]> = { severe: [0, t('gSevere')], moderate: [1, t('gModerate')], mild: [2, t('gMild')] };
    const out: [number, string, string][] = []; for (const c of j?.parentsGuide ?? []) { const n = N[String(c.category).toUpperCase()]; if (!n) continue; let none = 0, best = '', votes = -1; for (const b of c.severityBreakdowns ?? []) { const lv = String(b.severityLevel).toLowerCase(), v = +b.voteCount || 0; if (lv === 'none') none = v; else if (v > votes) { votes = v; best = lv; } } if (L[best] && votes > none) out.push([L[best][0], n, L[best][1]]); }
    guideList = out.sort((a, b) => a[0] - b[0]).slice(0, 5).map((x) => [x[1], x[2]]); if (ready) showGuide(); });
  function showGuide() { if (guideShown || !guideList.length) return; guideShown = true; clear(guide); const ls = guideList.map(([a, b]) => { const d = h('div', h('b', a), h('span', ' · ' + b)); guide.appendChild(d); return d; }); guide.classList.add('on'); ls.forEach((d, i) => setTimeout(() => d.classList.add('on'), 150 + i * 450)); setTimeout(() => guide.classList.remove('on'), 150 + ls.length * 450 + 7000); }

  // ---- the TV shows another app / wakes up: paused, same place, no reload
  let bgAt = 0, reopened = 0; running = { hidden: (away) => { if (away) { if (ready) { last = player.position() || last; save(last, dur); flush(); } player.pause(); player.suspend(); } else { bgAt = Date.now(); reopened = 0; player.resume(); if (ready) setCtl(true); } } };
  focus(dummy, false); void loadSegs(); open(url, req.start); void loadSubs();
}

/** Full-screen trailer from the title page: OK pauses, Back or the end closes. */
export function openTrailer(url: string) {
  const v = document.createElement('video'), el = h('div.layer.bg', v), end = () => { v.pause(); v.removeAttribute('src'); v.load(); popLayer(layer); }, layer: Layer = { el, back: end, key: (k) => { if (k.up) return true; if (k.key === 'ok' || k.key === 'playpause') { if (v.paused) void v.play(); else v.pause(); return true; } if (k.key === 'left' || k.key === 'right') { v.currentTime += k.key === 'left' ? -10 : 10; return true; } } };
  v.style.cssText = 'width:100%;height:100%;object-fit:contain'; v.src = url; v.autoplay = true; v.onended = v.onerror = end; document.getElementById('stage')!.appendChild(el); pushLayer(layer); v.play()?.catch?.(() => {});
}
