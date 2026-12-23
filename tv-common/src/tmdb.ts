import { TMDB_KEY } from '@web/config';
import { getJSON } from '@web/util';
import { lang } from '@web/i18n';
import type { Meta, Video } from '@web/addons';
const bearer = TMDB_KEY.startsWith('eyJ');
export const hasTmdb = !!TMDB_KEY;
export function tmdb(path: string, q: string[] = [], ttl = 24 * 3600_000): Promise<any> {
  if (!TMDB_KEY) return Promise.resolve(null);
  return getJSON(`https://api.themoviedb.org/3${path}?${[...q, ...(bearer ? [] : ['api_key=' + TMDB_KEY])].join('&')}`, ttl, bearer ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined).catch(() => null);
}
export async function find(imdb: string, series: boolean): Promise<{ kind: 'tv' | 'movie'; id: number; lang: string } | null> {
  if (!/^tt\d+/.test(imdb)) return null; const f = await tmdb(`/find/${imdb.split(':')[0]}`, ['external_source=imdb_id'], 30 * 86400_000); if (!f) return null;
  const tv = f.tv_results?.[0], mv = f.movie_results?.[0], kind = (series ? tv : mv) ? (series ? 'tv' : 'movie') : series ? 'movie' : 'tv', x = kind === 'tv' ? tv : mv;
  return x ? { kind, id: x.id, lang: x.original_language === 'cn' ? 'zh' : x.original_language ?? '' } : null;
}
export const originalLanguage = async (imdb: string, series: boolean) => (await find(imdb, series))?.lang ?? '';
const im = (p: string | null | undefined, w: string) => (p ? `https://image.tmdb.org/t/p/${w}${p}` : undefined);
/** Localized text + art from TMDB for a title whose add-ons gave little. */
export async function details(m: Meta): Promise<Partial<Meta> & { tmdbId?: number; seasons?: number[] } | null> {
  const f = await find(m.id, m.type === 'series'); if (!f) return null;
  const d = await tmdb(`/${f.kind}/${f.id}`, [`language=${lang()}`, 'append_to_response=credits', 'include_image_language=en,null']); if (!d) return null;
  return { tmdbId: f.id, name: d.title ?? d.name, description: d.overview || undefined, background: im(d.backdrop_path, 'w1280'), poster: im(d.poster_path, 'w342'), genres: (d.genres ?? []).map((g: any) => g.name),
    cast: (d.credits?.cast ?? []).slice(0, 4).map((c: any) => c.name), runtime: d.runtime ? d.runtime + ' min' : undefined, seasons: (d.seasons ?? []).map((s: any) => s.season_number) };
}
/** Titles, stills and summaries of the episodes in the app's language (at most 16 seasons). */
export async function fillEpisodes(m: Meta): Promise<Video[] | null> {
  const vs = m.videos; if (!vs?.length) return null; const f = await find(m.id, true); if (!f || f.kind !== 'tv') return null;
  const seasons = [...new Set(vs.map((v) => v.season ?? 0))].slice(0, 16), by = new Map<string, any>();
  await Promise.all(seasons.map(async (s) => { const d = await tmdb(`/tv/${f.id}/season/${s}`, [`language=${lang()}`]); for (const e of d?.episodes ?? []) by.set(s + ':' + e.episode_number, e); }));
  if (!by.size) return null;
  return vs.map((v) => { const e = by.get((v.season ?? 0) + ':' + (v.episode ?? 0)); return e ? { ...v, title: e.name || v.title, overview: e.overview || v.overview, thumbnail: im(e.still_path, 'w300') ?? v.thumbnail } : v; });
}
export async function similar(m: Meta): Promise<Meta[]> {
  const f = await find(m.id, m.type === 'series'); if (!f) return []; const r = await tmdb(`/${f.kind}/${f.id}/recommendations`, [`language=${lang()}`], 12 * 3600_000);
  const out = await Promise.all(((r?.results ?? []) as any[]).filter((x) => x.poster_path).slice(0, 20).map(async (x) => { const e = await tmdb(`/${f.kind}/${x.id}/external_ids`, [], 30 * 86400_000);
    return e?.imdb_id ? ({ id: e.imdb_id, type: f.kind === 'tv' ? 'series' : 'movie', name: x.title ?? x.name, poster: im(x.poster_path, 'w342'), background: im(x.backdrop_path, 'w1280') } as Meta) : null; }));
  return out.filter((x): x is Meta => !!x);
}
export async function trending(): Promise<Meta[]> {
  const r = await tmdb('/trending/all/day', [`language=${lang()}`], 6 * 3600_000);
  const out = await Promise.all(((r?.results ?? []) as any[]).filter((x) => x.poster_path && x.backdrop_path && !(x.genre_ids ?? []).includes(27)).slice(0, 12).map(async (x) => { const tv = x.media_type === 'tv', e = await tmdb(`/${tv ? 'tv' : 'movie'}/${x.id}/external_ids`, [], 30 * 86400_000);
    return e?.imdb_id ? ({ id: e.imdb_id, type: tv ? 'series' : 'movie', name: x.title ?? x.name, poster: im(x.poster_path, 'w342'), background: im(x.backdrop_path, 'w1280') } as Meta) : null; }));
  return out.filter((x): x is Meta => !!x);
}
/** IMDb's own trailer file (plain MP4, up to 1080p), as on Android TV. */
const trailers = new Map<string, Promise<string | null>>();
export function trailerURL(imdb: string): Promise<string | null> {
  if (!/^tt\d+$/.test(imdb)) return Promise.resolve(null);
  if (!trailers.has(imdb)) trailers.set(imdb, (async () => {
    try {
      const r = await fetch('https://api.graphql.imdb.com/', { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-imdb-client-name': 'imdb-web-next-localized' },
        body: JSON.stringify({ operationName: 'T', query: 'query T($id: ID!) { title(id: $id) { latestTrailer { playbackURLs { displayName { value } videoMimeType url } } } }', variables: { id: imdb } }) });
      const l: any[] = (await r.json())?.data?.title?.latestTrailer?.playbackURLs ?? []; const h = (x: any) => +(/(\d{3,4})p/.exec(x.displayName?.value ?? '')?.[1] ?? 0) || (/^sd$/i.test(x.displayName?.value ?? '') ? 480 : 0);
      return l.filter((x) => x.videoMimeType === 'MP4' && h(x) <= 1080).sort((a, b) => h(b) - h(a))[0]?.url ?? null;
    } catch { return null; }
  })());
  return trailers.get(imdb)!;
}
