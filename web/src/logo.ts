// Title logo resolution, port of the app's LogoView / LogoTone: first logo that loads and is readable on the dark fade wins,
// a dark one (measured on a 32x32 sample) is only the fallback and is drawn in white (template rendering).
import { getJSON } from './util';
import { TMDB_KEY } from './config';
import { lang } from './i18n';
import type { Meta } from './addons';

const toneCache = new Map<string, Promise<{ ok: boolean; dark: boolean }>>();
/** loads a logo; dark = fewer than 20% of the visible pixels are bright or clearly coloured. dark=false when the pixels cannot be read (no CORS). */
export function tone(url: string): Promise<{ ok: boolean; dark: boolean }> {
  if (!toneCache.has(url)) toneCache.set(url, new Promise((res) => {
    const im = new Image(); im.crossOrigin = 'anonymous';
    im.onload = () => {
      try {
        const n = 32, c = document.createElement('canvas'); c.width = c.height = n;
        const x = c.getContext('2d', { willReadFrequently: true })!; x.drawImage(im, 0, 0, n, n);
        const px = x.getImageData(0, 0, n, n).data; let vis = 0, w = 0;
        for (let i = 0; i < px.length; i += 4) {
          const a = px[i + 3] / 255; if (a <= 0.4) continue;
          const r = px[i] / 255 / a, g = px[i + 1] / 255 / a, b = px[i + 2] / 255 / a; w++;
          const mx = Math.max(r, g, b), mn = Math.min(r, g, b), sat = mx > 0 ? (mx - mn) / mx : 0;
          if (mx > 0.5 || 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.4 || (sat > 0.35 && mx > 0.15)) vis++;
        }
        res({ ok: true, dark: w > 0 && vis / w < 0.2 });
      } catch { res({ ok: true, dark: false }); }
    };
    im.onerror = () => { const i2 = new Image(); i2.onload = () => res({ ok: true, dark: false }); i2.onerror = () => res({ ok: false, dark: false }); i2.src = url; };
    im.src = url;
  }));
  return toneCache.get(url)!;
}

async function tmdbLogos(imdb: string, series: boolean): Promise<string[]> {
  if (!TMDB_KEY) return [];
  const eyJ = TMDB_KEY.startsWith('eyJ'), hdr = eyJ ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined, key = eyJ ? '' : '&api_key=' + TMDB_KEY;
  try {
    const f: any = await getJSON(`https://api.themoviedb.org/3/find/${imdb}?external_source=imdb_id${key}`, 30 * 86400_000, hdr);
    const hitS = f?.tv_results?.[0], hitM = f?.movie_results?.[0];
    const hit = series ? (hitS ?? hitM) : (hitM ?? hitS); if (!hit) return [];
    const kind = (series ? hitS : hitM) ? (series ? 'tv' : 'movie') : (series ? 'movie' : 'tv');
    const d: any = await getJSON(`https://api.themoviedb.org/3/${kind}/${hit.id}/images?include_image_language=${lang()},en,null${key}`, 7 * 86400_000, hdr);
    const logos: any[] = d?.logos ?? [];
    const all = (code: string | null) => logos.filter((l) => (l.iso_639_1 ?? null) === code && l.file_path).sort((a, b) => (b.vote_average ?? 0) - (a.vote_average ?? 0)).map((l) => l.file_path as string);
    return [...all(lang()), ...all('en'), ...all(null)].map((p) => 'https://image.tmdb.org/t/p/w500' + p);
  } catch { return []; }
}

const memoKey = (m: Meta) => `orbo.logo.${m.id}|${lang()}`;
/** { url, dark } for a title, or null when none loads (the caller then shows the name as text) */
export async function resolveLogo(m: Meta): Promise<{ url: string; dark: boolean } | null> {
  const given = m.logo || null, imdb = m.id.split(':')[0], isImdb = /^tt\d+$/.test(imdb);
  const tryOne = async (u: string) => { const t = await tone(u); return t.ok ? t : null; };
  let found: string | null = null, dark = false;
  const memo = localStorage.getItem(memoKey(m));
  if (memo) { const t = await tryOne(memo); if (t) { found = memo; dark = t.dark; } }
  if (!found && m.fromCinesense && given) { const t = await tryOne(given); if (t) { found = given; dark = t.dark; } }
  if (!found && isImdb) {
    let darkOne: string | null = null;
    for (const c of (await tmdbLogos(imdb, m.type === 'series')).slice(0, 6)) {
      const t = await tryOne(c); if (!t) continue;
      if (t.dark) { darkOne ??= c; } else { found = c; dark = false; break; }
    }
    if (!found && darkOne) { found = darkOne; dark = true; }
  }
  if (!found && isImdb) { const u = `https://images.metahub.space/logo/medium/${imdb}/img`, t = await tryOne(u); if (t) { found = u; dark = t.dark; } }
  if (!found && given) { const t = await tryOne(given); if (t) { found = given; dark = t.dark; } }
  if (!found) return null;
  try { localStorage.setItem(memoKey(m), found); } catch { /* full */ }
  return { url: found, dark };
}
/** resolveLogo applied to a Meta, never waiting longer than `ms` (the hero must not stall on a slow logo) */
export async function withLogo<T extends Meta>(m: T, ms = 2500): Promise<T> {
  const r = await Promise.race([resolveLogo(m), new Promise<null>((res) => setTimeout(() => res(null), ms))]);
  return r ? { ...m, logo: r.url, logoDark: r.dark } : m;
}
