import { TMDB_KEY } from '@web/config';
import { getJSON } from '@web/util';
import { lang } from '@web/i18n';
import { CINEMETA_ADDON, catalog, type Meta, type Video } from '@web/addons';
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
    } catch { trailers.delete(imdb); return null; }   // a failed request is not "no trailer": the next focus asks again
  })());
  return trailers.get(imdb)!;
}

/** Home rows "Top 10 on …" (Android: Tmdb.topOn): the most popular films and series of a streaming service in this TV's region. */
export const PROVIDERS: Record<string, string> = { 337: 'Disney+', 9: 'Prime Video', 1899: 'Max', 350: 'Apple TV+' };
export async function topOn(id: string): Promise<Meta[]> {
  const region = /-([A-Z]{2})$/.exec(navigator.language || '')?.[1] ?? 'US', kinds = ['movie', 'tv'] as const;
  const all = (await Promise.all(kinds.map(async (k) => (((await tmdb(`/discover/${k}`, [`language=${lang()}`, 'sort_by=popularity.desc', 'watch_region=' + region, 'with_watch_providers=' + id, 'with_watch_monetization_types=flatrate'], 12 * 3600_000))?.results ?? []) as any[]).slice(0, 10).map((x) => ({ k, x }))))).flat();
  const out = await Promise.all(all.sort((a, b) => b.x.popularity - a.x.popularity).filter((y) => y.x.poster_path).slice(0, 14).map(async ({ k, x }) => {
    const e = await tmdb(`/${k}/${x.id}/external_ids`, [], 30 * 86400_000); if (!e?.imdb_id) return null; const f = await find(e.imdb_id, k === 'tv'); if (f?.id !== x.id) return null;   // the IMDb id must lead back to this title (APP_SPEC 5.6)
    return { id: e.imdb_id, type: k === 'tv' ? 'series' : 'movie', name: x.title ?? x.name, poster: im(x.poster_path, 'w342'), background: im(x.backdrop_path, 'w1280'), year: (x.release_date ?? x.first_air_date ?? '').slice(0, 4) || undefined } as Meta; }));
  return out.filter((x): x is Meta => !!x).slice(0, 10);
}
/** Weekly worldwide list (Android: Top10.load). A packaged TV app may read it directly; a browser may not, then the row stays out. */
let week: Promise<string> | null = null;
export async function weekTop(series: boolean): Promise<Meta[]> {
  week ??= (async () => { for (const u of ['https://www.netflix.com/tudum/top10/data/all-weeks-global.tsv', 'https://top10.netflix.com/data/all-weeks-global.tsv']) { const r = await fetch(u).catch(() => null); if (r?.ok) return r.text(); } week = null; return ''; })();
  const rows = (await week).split('\n').filter(Boolean).map((l) => l.split('\t')), hd = (rows.shift() ?? []).map((x) => x.trim()), at = (n: string) => hd.indexOf(n), w = at('week'), ti = at('show_title'), c = at('category'); if (w < 0 || ti < 0 || c < 0) return [];
  const last = rows.reduce((a, r) => (r[w] > a ? r[w] : a), ''), val = (r: string[]) => +(r[at('weekly_views')] || 0) || +(r[at('weekly_hours_viewed')] || 0) || 1000 - +(r[at('weekly_rank')] || 0);
  const top = rows.filter((r) => r[w] === last && r[c].startsWith('TV') === series).sort((a, b) => val(b) - val(a)).slice(0, 14).map((r) => r[ti].split(' // ')[0].replace(/:\s*(Season|Limited Series|Part|Volume|Chapter)\b.*$/i, '').trim());
  const cat = CINEMETA_ADDON.catalogs[series ? 1 : 0], got = await Promise.all(top.map(async (q) => { const l = await catalog(CINEMETA_ADDON, cat, { search: q }).catch(() => [] as Meta[]); return l.find((m) => m.name.toLowerCase() === q.toLowerCase()) ?? l[0]; }));
  return got.filter((m, i, a): m is Meta => !!m && a.findIndex((x) => x?.id === m.id) === i);
}
