import { TMDB_KEY } from './config';
import { state } from './store';
import { getJSON } from './util';
import type { Meta } from './addons';

/** "Only released titles" (same rule as the app): a title from a past year passes, a future year is dropped, this year is checked
 *  against its TMDB release date (needs a TMDB key; unknown date = keep). */
export async function filterReleased<T extends Meta>(items: T[]): Promise<T[]> {
  if (state.current?.onlyReleased === false) return items;
  const nowY = new Date().getFullYear(), today = new Date().toISOString().slice(0, 10);
  const hdr = TMDB_KEY.startsWith('eyJ') ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined, key = TMDB_KEY.startsWith('eyJ') ? '' : '&api_key=' + TMDB_KEY;
  const ok = await Promise.all(items.map(async (m) => {
    const y = parseInt(String((m as any).year ?? m.releaseInfo ?? '').slice(0, 4), 10);
    if (y && y < nowY) return true; if (y && y > nowY) return false;
    if (!TMDB_KEY || !/^tt\d+$/.test(m.id.split(':')[0])) return true;
    try {
      const f: any = await getJSON(`https://api.themoviedb.org/3/find/${m.id.split(':')[0]}?external_source=imdb_id${key}`, 30 * 86400_000, hdr);
      const d = f?.movie_results?.[0]?.release_date ?? f?.tv_results?.[0]?.first_air_date ?? '';
      return !d || d <= today;
    } catch { return true; }
  }));
  return items.filter((_, i) => ok[i]);
}
