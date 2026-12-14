// Port of the app's Kids (Sources/Orbo/KidFilter.swift): minimum age of a title from TMDB (US certification), used on kid profiles.
import { getJSON } from './util';
import { TMDB_KEY } from './config';
import type { Meta } from './addons';

const MONTH = 30 * 86400_000;
const movieAge: Record<string, number> = { G: 0, '0': 0, PG: 8, 'PG-13': 13, R: 17, 'NC-17': 18, '18': 18, '6': 6, '12': 12, '16': 16 };
const tvAge: Record<string, number> = { 'TV-Y': 0, 'TV-G': 0, 'TV-Y7': 7, 'TV-Y7-FV': 7, 'TV-PG': 10, 'TV-14': 14, 'TV-MA': 17 };
const memo = new Map<string, Promise<number | null>>();

async function tmdb(path: string, query: string[]): Promise<any> {
  const eyJ = TMDB_KEY.startsWith('eyJ');
  return getJSON(`https://api.themoviedb.org/3${path}?${[...query, ...(eyJ ? [] : ['api_key=' + TMDB_KEY])].join('&')}`, MONTH, eyJ ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined);
}
/** minimum age, or null when unknown (unknown = not allowed on a kid profile) */
export function minAge(imdb: string, type: string): Promise<number | null> {
  const id = imdb.split(':')[0], key = `${type}:${id}`;
  if (!memo.has(key)) memo.set(key, (async () => {
    if (!TMDB_KEY || !/^tt\d+$/.test(id)) return null;
    try {
      const f = await tmdb(`/find/${id}`, ['external_source=imdb_id']);
      if (type === 'series') {
        const tv = f?.tv_results?.[0]; if (!tv) return null;
        const r = (await tmdb(`/tv/${tv.id}/content_ratings`, []))?.results?.find((x: any) => x.iso_3166_1 === 'US')?.rating as string | undefined;
        if (!r) return null;
        return tvAge[r] ?? movieAge[r] ?? null;
      }
      const mv = f?.movie_results?.[0]; if (!mv) return null;
      const us = (await tmdb(`/movie/${mv.id}/release_dates`, []))?.results?.find((x: any) => x.iso_3166_1 === 'US');
      const c = us?.release_dates?.map((x: any) => x.certification as string).find((x: string) => x) as string | undefined;
      return c ? (movieAge[c] ?? null) : null;
    } catch { return null; }
  })());
  return memo.get(key)!;
}
/** first 40 titles, only those with a known age <= maxAge, order preserved (app: Kids.filter) */
export async function kidFilter(metas: Meta[], maxAge: number): Promise<Meta[]> {
  const items = metas.slice(0, 40);
  const ages = await Promise.all(items.map((m) => minAge(m.id, m.type)));
  return items.filter((_, i) => ages[i] !== null && ages[i]! <= maxAge);
}
export const kidTopLike = (label: string) => /top|rank|hạng|netflix|trending|popular|thịnh hành|phổ biến/i.test(label);
