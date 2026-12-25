// Subtitles: parsing (SRT / VTT / ASS text subset), cleaning, automatic timing. Port of Player.kt SubParser / SubAlign (APP_SPEC 6.6, 6.6a).
import { subMatches, isUnknownLang } from '@web/addons';
export interface Cue { start: number; end: number; text: string }
export interface SubItem { id: string; url: string; lang: string; addon: string; name: string; stream: boolean; matched: boolean; forced?: boolean; headers?: Record<string, string> }
export const isEmbedded = (s?: SubItem | null) => !!s && s.url.startsWith('embedded:');
export const isUnknownSub = (s: SubItem) => (isEmbedded(s) ? s.stream : s.stream || isUnknownLang(s.lang));

export function stripSDH(s: string): string | null {
  const out = s.split('\n').map((l) => {
    if (/[♪♫]/.test(l)) return null;
    const t = l.replace(/\[[^\]]*\]|\([^)]*\)/g, '').replace(/^\s*[-–]?\s*[A-Z][A-Z0-9 .'’#-]{1,24}:\s*/, '').trim();
    return !t || t === '-' || t === '–' ? null : t;
  }).filter((x): x is string => x !== null);
  return out.length ? out.join('\n') : null;
}
export function normalizeTags(raw: string): string {
  let b = raw; for (const k of ['i', 'b', 'u']) b = b.split(`{\\${k}1}`).join(`<${k}>`).split(`{\\${k}0}`).join(`</${k}>`);
  return b.replace(/\{[^}]*\}/g, '').replace(/\\[Nn]/g, '\n').replace(/<(?!\/?[biu]>)[^>]*>/gi, '').replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&');
}
function time(s: string): number | null {
  const p = (s.trim().split(/\s/)[0] ?? '').replace(',', '.').split(':'); if (p.length < 2) return null;
  const n = p.map((x) => (/^\d+(\.\d+)?$/.test(x) ? +x : NaN)); return n.some(isNaN) ? null : n.reduce((a, b) => a * 60 + b, 0);
}
const assColor = (v?: string): string | null => { const h = (v ?? '').trim().replace(/&/g, '').replace(/^h/i, '').slice(-6).padStart(6, '0'); return /^[0-9a-f]{6}$/i.test(h) ? h.slice(4, 6) + h.slice(2, 4) + h.slice(0, 2) : null; };
export function parseAss(raw: string): Cue[] {
  const styles = new Map<string, { b: boolean; i: boolean; c: string | null }>(); let sf: string[] = [], ef: string[] = [], sect = ''; const out: Cue[] = [];
  const list = (l: string) => l.slice(l.indexOf(':') + 1).split(',').map((x) => x.trim());
  for (const l0 of raw.replace(/\r\n?/g, '\n').split('\n')) {
    const l = l0.trim(); if (l.startsWith('[')) { sect = l.toLowerCase(); continue; }
    if (sect.startsWith('[v4')) {
      if (l.startsWith('Format:')) sf = list(l).map((x) => x.toLowerCase());
      else if (l.startsWith('Style:')) { const v = list(l), g = (k: string) => v[sf.indexOf(k)], on = (x?: string) => x === '-1' || x === '1'; if (g('name')) styles.set(g('name'), { b: on(g('bold')), i: on(g('italic')), c: assColor(g('primarycolour')) }); }
    } else if (sect === '[events]') {
      if (l.startsWith('Format:')) { ef = list(l).map((x) => x.toLowerCase()); continue; }
      if (!l.startsWith('Dialogue:') || !ef.length) continue;
      const parts = l.slice(l.indexOf(':') + 1).trimStart().split(','), v = [...parts.slice(0, ef.length - 1), parts.slice(ef.length - 1).join(',')], g = (k: string) => v[ef.indexOf(k)];
      const st = time(g('start') ?? ''), en = time(g('end') ?? ''), body = g('text'); if (st === null || en === null || !body) continue;
      if (/\\(pos|move|p[1-9]|clip|iclip|org)\b/.test(body)) continue;   // typeset sign / drawing
      const sty = styles.get((g('style') ?? '').trim()); let b = !!sty?.b, i = !!sty?.i, u = false, c = sty?.c ?? null, txt = '';
      const emit = (t: string) => { t = t.replace(/\\[Nn]/g, '\n').replace(/\\h/g, ' '); if (!t) return;
        txt += (c && c.toUpperCase() !== 'FFFFFF' ? `<c#${c}>` : '') + (b ? '<b>' : '') + (i ? '<i>' : '') + (u ? '<u>' : '') + t + (u ? '</u>' : '') + (i ? '</i>' : '') + (b ? '</b>' : '') + (c && c.toUpperCase() !== 'FFFFFF' ? '</c>' : ''); };
      let pos = 0; const rx = /\{([^}]*)\}/g; let m: RegExpExecArray | null;
      while ((m = rx.exec(body))) {
        emit(body.slice(pos, m.index)); pos = m.index + m[0].length; const tr = /\\(1c|c|b|i|u|r)(?![a-z])([^\\]*)/gi; let t: RegExpExecArray | null;
        while ((t = tr.exec(m[1]))) { const k = t[1].toLowerCase(), a = t[2].trim();
          if (k === 'b') b = a === '1' || a === '-1' || a.startsWith('7'); else if (k === 'i') i = a === '1'; else if (k === 'u') u = a === '1';
          else if (k === 'r') { b = !!sty?.b; i = !!sty?.i; u = false; c = sty?.c ?? null; } else c = assColor(a) ?? c; }
      }
      emit(body.slice(pos)); txt = txt.trim(); if (txt.replace(/<[^>]*>/g, '').trim()) out.push({ start: st, end: en, text: txt });
    }
  }
  return out.sort((a, b) => a.start - b.start);
}
export function parseSubs(raw: string): Cue[] {
  if (/\[Events\]/i.test(raw) && raw.includes('Dialogue:')) return parseAss(raw);
  const out: Cue[] = [];
  for (const block of raw.replace(/\r\n?/g, '\n').replace(/\n[ \t]+\n/g, '\n\n').split('\n\n')) {
    const lines = block.split('\n').map((x) => x.trim()), i = lines.findIndex((x) => x.includes('-->')); if (i < 0) continue;
    const p = lines[i].split('-->'); if (p.length !== 2) continue; const s = time(p[0]), e = time(p[1]); if (s === null || e === null) continue;
    const body = normalizeTags(lines.slice(i + 1).join('\n')).trim(); if (body) out.push({ start: s, end: e, text: body });
  }
  return out.sort((a, b) => a.start - b.start);
}
export function decode(buf: ArrayBuffer): string {
  const d = new Uint8Array(buf); let s: string;
  if (d[0] === 0xff && d[1] === 0xfe) s = new TextDecoder('utf-16le').decode(d); else if (d[0] === 0xfe && d[1] === 0xff) s = new TextDecoder('utf-16be').decode(d);
  else { s = new TextDecoder('utf-8').decode(d); if (s.includes('\ufffd')) s = new TextDecoder('windows-1252').decode(d); }
  return s.replace(/\ufeff/g, '');
}
/** Downloads one subtitle file; null = could not be loaded (the player says so instead of showing nothing). */
export async function loadSub(s: SubItem): Promise<Cue[] | null> {
  try { const r = await fetch(s.url, s.headers ? { headers: s.headers } : undefined); if (!r.ok) return null; const c = parseSubs(decode(await r.arrayBuffer())); return c.length ? c : null; } catch { return null; }
}
/** Cue(s) on screen at a time; the list is sorted by start. */
export function cueAt(cues: Cue[], t: number): string {
  let lo = 0, hi = cues.length; while (lo < hi) { const m = (lo + hi) >> 1; if (cues[m].start <= t) lo = m + 1; else hi = m; }
  const on: string[] = []; for (let i = lo - 1; i >= 0 && i > lo - 8; i--) if (cues[i].end > t) on.unshift(cues[i].text);
  return [...new Set(on)].join('\n');
}
/** Safe HTML of a cue: only b / i / u and colours survive. */
export function cueHTML(raw: string): string {
  let out = '', rest = raw; const rx = /<\/?[biu]>|<c#[0-9a-f]{6}>|<\/c>/i, open: string[] = [];
  const e = (t: string) => t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/\n/g, '<br>');
  for (;;) {
    const m = rx.exec(rest); if (!m) break; out += e(rest.slice(0, m.index)); const g = m[0].toLowerCase(); rest = rest.slice(m.index + m[0].length);
    if (g.startsWith('</')) { const tag = g === '</c>' ? 'span' : g.slice(2, -1), i = open.lastIndexOf(tag); if (i >= 0) { const inner = open.splice(i); out += inner.reverse().map((x) => `</${x}>`).join(''); } }
    else if (g.startsWith('<c#')) { out += `<span style="color:#${g.slice(3, 9)}">`; open.push('span'); } else { out += g; open.push(g.slice(1, -1)); }
  }
  return out + e(rest) + open.reverse().map((x) => `</${x}>`).join('');
}
/** Shift (s) that lines the add-on cues up with starts heard from the built-in track; null unless clearly better. */
export function bestOffset(emb: number[], ext: number[]): number | null {
  if (emb.length < 8 || ext.length < 20) return null; const xs = [...ext].sort((a, b) => a - b);
  const near = (v: number) => { let lo = 0, hi = xs.length - 1; while (lo < hi) { const m = (lo + hi) >> 1; if (xs[m] < v) lo = m + 1; else hi = m; } return Math.min(Math.abs(xs[lo] - v), lo ? Math.abs(xs[lo - 1] - v) : Infinity); };
  const score = (d: number) => emb.filter((x) => near(x - d) <= 0.3).length; let bd = 0, bs = -1;
  for (let k = -1200; k <= 1200; k++) { const d = k * 0.1, s = score(d); if (s > bs || (s === bs && Math.abs(d) < Math.abs(bd))) { bs = s; bd = d; } }
  let rd = bd, rs = bs; for (let k = -5; k <= 5; k++) { const d = bd + k * 0.02, s = score(d); if (s > rs) { rs = s; rd = d; } }
  return rs / emb.length >= 0.6 && rs >= score(0) + 3 ? rd : null;
}
/** Same-file rules of the apps: by URL, and by file name for loose files; label-only entries of an add-on that also names its files are dropped. */
export function mergeSubs(list: SubItem[]): SubItem[] {
  const weird = (x: SubItem) => isUnknownLang(x.lang), named = new Set(list.filter((x) => x.stream).map((x) => x.addon)), seen = new Set<string>(), out: SubItem[] = [];
  for (const x of list) {
    if (weird(x) && !x.stream && named.has(x.addon)) continue;
    const file = (x.url.split('?')[0].split('/').pop() ?? '').toLowerCase(), k = (x.stream || isUnknownSub(x)) && file.length > 4 ? 'n|' + file : 'u|' + x.url;
    if (seen.has('u|' + x.url) || seen.has(k)) continue; seen.add('u|' + x.url); seen.add(k); out.push(x);
  }
  return out;
}
export const rankSub = (s: SubItem, prio: string[]) => { const i = isUnknownSub(s) ? prio.indexOf('unknown') : prio.findIndex((c) => subMatches(s.lang, c)); return i < 0 ? 999 : i; };
/** Automatic subtitle (APP_SPEC 6.6, same on every platform): the first language of the profile's list that has a file; in it the source's own loose file, then a built-in track, then the add-ons (the file's own release first). "Prefer loose" wins over all. */
export function autoPick(subs: SubItem[], prio: string[], loose: boolean): SubItem | null {
  const ext = subs.filter((s) => !isEmbedded(s)), own = loose ? ext.find(isUnknownSub) : undefined; if (own) return own;
  for (const c of prio) {
    const l = c === 'unknown' ? subs.filter(isUnknownSub) : subs.filter((s) => (s.stream && !isEmbedded(s) ? !isUnknownLang(s.lang) : !isUnknownSub(s)) && subMatches(s.lang, c));
    const f = l.find((s) => s.stream && !isEmbedded(s)) ?? l.find(isEmbedded) ?? l.find((s) => s.matched) ?? l[0]; if (f) return f;
  }
  return null;
}
/** What was picked by hand for a film or episode: [video, address, language], address '' = off. Only on this device, the newest 200. */
const PICKS = 'orbo.subPicks', picks = (): string[][] => { try { const l = JSON.parse(localStorage.getItem(PICKS) ?? '[]'); return Array.isArray(l) ? l.filter((x) => Array.isArray(x) && x.length === 3) : []; } catch { return []; } };
export function savePick(vid: string, s: SubItem | null) { if (!vid) return; try { localStorage.setItem(PICKS, JSON.stringify([[vid, s?.url ?? '', s?.lang ?? ''], ...picks().filter((x) => x[0] !== vid)].slice(0, 200))); } catch { /* no room: only not remembered */ } }
/** null = nothing picked (or not in the list yet), 'off' = switched off. A built-in track is known by its number, but another source can have other tracks: its language has to fit too. */
export function savedPick(vid: string, subs: SubItem[]): SubItem | 'off' | null {
  const x = picks().find((y) => y[0] === vid); if (!x) return null; if (!x[1]) return 'off'; const same = subs.find((s) => s.url === x[1]); if (!x[1].startsWith('embedded:')) return same ?? null;
  return same?.lang === x[2] ? same : (x[2] !== 'und' && subs.find((s) => isEmbedded(s) && s.lang === x[2])) || null;
}
/** OpenSubtitles hash: size + 64-bit sums of the first and last 64 KiB (two range requests). */
export async function fileHash(url: string): Promise<{ hash: string; size: number } | null> {
  try {
    const N = 65536, get = (r: string) => fetch(url, { headers: { Range: r } });
    const a = await get(`bytes=0-${N - 1}`); const size = +((a.headers.get('content-range') ?? '').split('/')[1] ?? 0); if (a.status !== 206 || !size || size < N * 2) return null;
    const b = await get(`bytes=${size - N}-${size - 1}`); if (b.status !== 206) return null;
    let lo = size % 4294967296, hi = Math.floor(size / 4294967296);
    for (const buf of [await a.arrayBuffer(), await b.arrayBuffer()]) { if (buf.byteLength !== N) return null; const v = new DataView(buf);
      for (let i = 0; i < N; i += 8) { lo += v.getUint32(i, true); const c = Math.floor(lo / 4294967296); lo %= 4294967296; hi = (hi + v.getUint32(i + 4, true) + c) % 4294967296; } }
    return { hash: hi.toString(16).padStart(8, '0') + lo.toString(16).padStart(8, '0'), size };
  } catch { return null; }
}
