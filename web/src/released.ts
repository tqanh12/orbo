import { TMDB_KEY } from './config';
import { state } from './store';
import { getJSON } from './util';
import type { Meta } from './addons';

/** "Only released titles". Cinesense catalogs are filtered on the server, so callers skip this step for them.
 *  Other catalogs: a title from a past year passes, a future year is dropped; only a MOVIE from this year is looked up:
 *  TMDB /movie/{id}/release_dates -> theatrical (type 3) in the US, else in Germany, else the earliest of types 3-6; date > today = not released.
 *  Unknown date = keep. Series are never looked up. Lookups are cached for 30 days. */
const MONTH = 30 * 86400_000;
export async function movieDate(imdb: string): Promise<string> {
  const eyJ = TMDB_KEY.startsWith('eyJ'), hdr = eyJ ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined, key = eyJ ? '' : '&api_key=' + TMDB_KEY;
  const f: any = await getJSON(`https://api.themoviedb.org/3/find/${imdb}?external_source=imdb_id${key}`, MONTH, hdr);
  const id = f?.movie_results?.[0]?.id; if (!id) return '';
  const r: any = await getJSON(`https://api.themoviedb.org/3/movie/${id}/release_dates?${key.slice(1)}`, MONTH, hdr);
  const list: { iso_3166_1: string; release_dates: { type: number; release_date: string }[] }[] = r?.results ?? [];
  const day = (x: { release_date: string }) => (x.release_date ?? '').slice(0, 10);
  const of = (cc: string, types: number[]) => (list.find((c) => c.iso_3166_1 === cc)?.release_dates ?? []).filter((d) => types.includes(d.type) && day(d)).map(day).sort()[0];
  const all = list.flatMap((c) => c.release_dates ?? []).filter((d) => d.type >= 3 && d.type <= 6 && day(d)).map(day).sort()[0];
  return of('US', [3]) ?? of('DE', [3]) ?? all ?? '';
}
export async function filterReleased<T extends Meta>(items: T[]): Promise<T[]> {
  if (state.current?.onlyReleased !== true) return items;
  const nowY = new Date().getFullYear(), today = new Date().toISOString().slice(0, 10);
  const ok = await Promise.all(items.map(async (m) => {
    const y = parseInt(String((m as any).year ?? m.releaseInfo ?? '').slice(0, 4), 10);
    if (y && y < nowY) return true; if (y && y > nowY) return false;
    if (m.type !== 'movie' || !TMDB_KEY || !/^tt\d+$/.test(m.id.split(':')[0])) return true;
    try { const d = await movieDate(m.id.split(':')[0]); return !d || d <= today; } catch { return true; }
  }));
  return items.filter((_, i) => ok[i]);
}
