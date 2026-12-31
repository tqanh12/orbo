// Title logo resolution, port of the app's LogoView / LogoTone: first logo that loads and is readable on the dark fade wins,
// a dark one (measured on a 32x32 sample) is only the fallback and is drawn in white (template rendering).
import { getJSON } from './util';
import { TMDB_KEY } from './config';
import { lang } from './i18n';
import type { Meta } from './addons';

const isSvg = (u: string) => /\.svg($|\?)/i.test(u);
const toneCache = new Map<string, Promise<{ ok: boolean; dark: boolean }>>();
/** loads a logo; dark = fewer than 20% of the visible pixels are bright or clearly coloured. dark=false when the pixels cannot be read (no CORS). */
export function tone(url: string): Promise<{ ok: boolean; dark: boolean }> {
  const measure = (im: HTMLImageElement): { ok: boolean; dark: boolean } | null => {
    try {
      const n = 32, c = document.createElement('canvas'); c.width = c.height = n;
      const x = c.getContext('2d', { willReadFrequently: true })!; x.drawImage(im, 0, 0, n, n);
      const px = x.getImageData(0, 0, n, n).data; let vis = 0, w = 0, clear = 0;
      for (let i = 0; i < px.length; i += 4) {
        const a = px[i + 3] / 255; if (a < 0.1) clear++; if (a <= 0.8) continue; // only the solid core counts: a soft dark glow around white letters is not the logo (tinting it white left a solid white blob)
        const r = px[i] / 255 / a, g = px[i + 1] / 255 / a, b = px[i + 2] / 255 / a; w++;
        const mx = Math.max(r, g, b), mn = Math.min(r, g, b), sat = mx > 0 ? (mx - mn) / mx : 0;
        if (mx > 0.5 || 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.4 || (sat > 0.35 && mx > 0.15)) vis++;
      }
      // a picture without a transparent margin is not a cut-out logo: tinting it white would draw a solid white box
      return { ok: true, dark: clear >= 8 && w > 0 && vis / w < 0.2 };
    } catch { return null; } // tainted canvas: no CORS on this host
  };
  const load = (src: string, cors: boolean) => new Promise<HTMLImageElement | null>((res) => { const im = new Image(); if (cors) im.crossOrigin = 'anonymous'; im.onload = () => res(im); im.onerror = () => res(null); setTimeout(() => res(null), 8000); /* a hung request must not freeze the title */ im.src = src; });
  if (!toneCache.has(url)) toneCache.set(url, (async () => {
    if (isSvg(url)) { const im = await load(url, false); return { ok: !!im, dark: false }; } // Safari draws an SVG onto a canvas wrongly: not measured, shown as it is
    const im = await load(url, true);
    const m = im && measure(im); if (m) return m;
    // host without CORS: read the pixels through an image proxy that sends CORS headers (so a black logo is still detected and drawn white)
    const px = await load(`https://wsrv.nl/?url=${encodeURIComponent(url)}&w=96&output=png`, true);
    const m2 = px && measure(px); if (m2) return m2;
    const plain = im ?? await load(url, false);
    return plain ? { ok: true, dark: false } : { ok: false, dark: false };
  })());
  return toneCache.get(url)!;
}

const trimCache = new Map<string, Promise<string>>();
/** TMDB logos come with very different transparent borders (one language's logo looked bigger than another's): the empty margin is cut off.
 *  Falls back to the original url when the pixels cannot be read (no CORS). */
export function trimmed(url: string): Promise<string> {
  if (isSvg(url)) return Promise.resolve(url); // not cut: Safari's canvas turns an SVG into a solid block
  if (!trimCache.has(url)) trimCache.set(url, Promise.race([new Promise<string>((r) => setTimeout(() => r(url), 6000)), (async () => {
    try {
      const im = await new Promise<HTMLImageElement>((res, rej) => { const i = new Image(); i.crossOrigin = 'anonymous'; i.onload = () => res(i); i.onerror = rej; i.src = url; });
      const w = im.naturalWidth, h = im.naturalHeight; if (!w || !h) return url;
      const c = document.createElement('canvas'); c.width = w; c.height = h;
      const x = c.getContext('2d', { willReadFrequently: true })!; x.drawImage(im, 0, 0);
      const d = x.getImageData(0, 0, w, h).data; let x0 = w, x1 = -1, y0 = h, y1 = -1;
      for (let y = 0; y < h; y++) for (let xx = 0; xx < w; xx++) if (d[(y * w + xx) * 4 + 3] > 100) { if (xx < x0) x0 = xx; if (xx > x1) x1 = xx; if (y < y0) y0 = y; if (y > y1) y1 = y; }
      if (x1 < x0 || y1 < y0 || (x1 - x0 + 1 === w && y1 - y0 + 1 === h)) return url;
      const cw = x1 - x0 + 1, ch = y1 - y0 + 1, o = document.createElement('canvas'); o.width = cw; o.height = ch;
      o.getContext('2d')!.drawImage(c, x0, y0, cw, ch, 0, 0, cw, ch);
      return o.toDataURL('image/png'); // data url, not a blob: url (a blob url stored with the cached detail page is dead after a reload)
    } catch { trimCache.delete(url); return url; }   // a failed read is not remembered (the next call tries again)
  })()]));
  return trimCache.get(url)!;
}

interface TmdbLogos { list: { url: string; iso: string | null }[]; names: string[] }
async function tmdbLogos(imdb: string, series: boolean): Promise<TmdbLogos> {
  const none: TmdbLogos = { list: [], names: [] };
  if (!TMDB_KEY) return none;
  const eyJ = TMDB_KEY.startsWith('eyJ'), hdr = eyJ ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined, key = eyJ ? '' : '&api_key=' + TMDB_KEY;
  try {
    const f: any = await getJSON(`https://api.themoviedb.org/3/find/${imdb}?external_source=imdb_id${key}`, 30 * 86400_000, hdr);
    const hitS = f?.tv_results?.[0], hitM = f?.movie_results?.[0];
    const hit = series ? (hitS ?? hitM) : (hitM ?? hitS); if (!hit) return none;
    const kind = (series ? hitS : hitM) ? (series ? 'tv' : 'movie') : (series ? 'movie' : 'tv');
    const d: any = await getJSON(`https://api.themoviedb.org/3/${kind}/${hit.id}/images?include_image_language=${lang()},en,null${key}`, 7 * 86400_000, hdr);
    const logos: any[] = d?.logos ?? [];
    const all = (code: string | null) => logos.filter((l) => (l.iso_639_1 ?? null) === code && l.file_path).sort((a, b) => (b.vote_average ?? 0) - (a.vote_average ?? 0)).map((l) => ({ p: l.file_path as string, iso: code }));
    const ordered = [...all(lang()), ...all('en'), ...all(null)];
    const list = [...ordered.filter((x) => !/\.svg$/i.test(x.p)), ...ordered.filter((x) => /\.svg$/i.test(x.p))].map((x) => ({ url: 'https://image.tmdb.org/t/p/w500' + x.p, iso: x.iso })); // PNG first, SVG only as a last resort
    return { list, names: [hit.title, hit.original_title, hit.name, hit.original_name].filter(Boolean) };
  } catch { return none; }
}

/** Cane 31/12: a logo that is not in the profile language (original / English one) gets the localized name in small text under it.
 *  Nothing is shown when the profile language is English, when the logo's language is unknown, or when the name equals the original title. */
const plain = (x: string) => x.normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/đ/gi, 'd').toLowerCase().replace(/[^a-z0-9]+/g, '');
function subFor(m: Meta, iso: string | null | undefined, names: string[]): string | undefined {
  if (lang() === 'en' || iso === undefined || iso === lang() || !m.name) return undefined;
  const n = plain(m.name); if (!n || names.some((x) => plain(x) === n)) return undefined;
  return m.name;
}

const memoKey = (m: Meta) => `orbo.logo6.${m.id}|${lang()}`;
/** { url, dark, sub } for a title, or null when none loads (the caller then shows the name as text). sub = localized name to print under a non-localized logo */
export async function resolveLogo(m: Meta): Promise<{ url: string; dark: boolean; sub?: string } | null> {
  const given = m.logo || null, imdb = m.id.split(':')[0], isImdb = /^tt\d+$/.test(imdb);
  const tryOne = async (u: string) => { const t = await tone(u); return t.ok ? t : null; };
  let found: string | null = null, dark = false, iso: string | null | undefined, names: string[] = [];
  const tl = isImdb ? await tmdbLogos(imdb, m.type === 'series') : { list: [], names: [] } as TmdbLogos;
  names = tl.names;
  const tail = (u: string) => (u.match(/\/([^/?]+\.(?:png|svg|jpg))(?:\?|$)/i) ?? [])[1];   // a Cinesense logo is the same TMDB file in another size (w300/w780/original): match by file name, not by whole URL
  const isoOf = (u: string): string | null | undefined => { const f = tail(u), h = tl.list.find((x) => x.url === u || (f && tail(x.url) === f && /image\.tmdb\.org/.test(u))); return h ? h.iso : /images\.metahub\.space/.test(u) ? 'en' : undefined; };
  let memo: { u: string; i?: string | null } | null = null;
  try { memo = JSON.parse(localStorage.getItem(memoKey(m)) || 'null'); } catch { /* old format */ }
  if (memo?.u) { const t = await tryOne(memo.u); if (t) { found = memo.u; dark = t.dark; iso = memo.i; } }
  if (!found && m.fromCinesense && given) { const t = await tryOne(given); if (t) { found = given; dark = t.dark; iso = isoOf(given); } }
  if (!found && isImdb) {
    let darkOne: { url: string; iso: string | null } | null = null;
    for (const c of tl.list.slice(0, 6)) {
      const t = await tryOne(c.url); if (!t) continue;
      if (t.dark) { darkOne ??= c; } else { found = c.url; dark = false; iso = c.iso; break; }
    }
    if (!found && darkOne) { found = darkOne.url; dark = true; iso = darkOne.iso; }
  }
  if (!found && isImdb) { const u = `https://images.metahub.space/logo/medium/${imdb}/img`, t = await tryOne(u); if (t) { found = u; dark = t.dark; iso = 'en'; } }
  if (!found && given) { const t = await tryOne(given); if (t) { found = given; dark = t.dark; iso = isoOf(given); } }
  if (!found) return null;
  try { localStorage.setItem(memoKey(m), JSON.stringify({ u: found, i: iso })); } catch { /* full */ }
  return { url: found, dark, sub: subFor(m, iso, names) };
}
/** resolveLogo applied to a Meta, never waiting longer than `ms` (the hero must not stall on a slow logo) */
export async function withLogo<T extends Meta>(m: T, ms = 2500): Promise<T> {
  const r = await Promise.race([resolveLogo(m), new Promise<null>((res) => setTimeout(() => res(null), ms))]);
  return r ? { ...m, logo: await trimmed(r.url), logoDark: r.dark, logoSub: r.sub } : m;
}
