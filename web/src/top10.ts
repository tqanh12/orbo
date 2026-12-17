// Shared Top 10 snapshot (docs/APP_SPEC.md 4.8): one list per day and language, built by Cinesense, identical on every device.
import { CINESENSE } from './config';
import * as sb from './supabase';
import { lang } from './i18n';
import type { Meta } from './addons';

export type Item = { tmdb: number; imdb: string; type: 'movie' | 'series'; title: string; originalTitle?: string; poster: string | null; backdrop?: string | null; date: string | null; age: number | null; adult: boolean };
export type Snap = { v: number; lang: string; generatedAt: number; movie: Item[]; tv: Item[]; kids: { movieG: Item[]; moviePG: Item[]; moviePG13: Item[]; tv: Item[] } };
const REFRESH = 6 * 3600_000;
const inflight = new Map<string, Promise<Snap | null>>();

export function snapshot(): Promise<Snap | null> {
  const l = lang(), key = 'orbo.top10.v2.' + l;
  let cached: Snap | null = null;
  try { cached = JSON.parse(localStorage.getItem(key) ?? 'null'); } catch { /* ignore */ }
  if (cached && Date.now() - (cached as any).fetchedAt < REFRESH) return Promise.resolve(cached);
  if (!inflight.has(l)) inflight.set(l, (async () => {
    try {
      const tok = await sb.token(); if (!tok) return cached;
      const r = await fetch(`${CINESENSE}/api/app/top10?lang=${encodeURIComponent(l)}`, { headers: { Authorization: 'Bearer ' + tok } });
      if (!r.ok) return cached;
      const s = (await r.json()) as Snap;
      if (!s?.movie || !s?.tv) return cached;
      if (cached && cached.generatedAt === s.generatedAt) (cached as any).fetchedAt = Date.now(), localStorage.setItem(key, JSON.stringify(cached));
      else { (s as any).fetchedAt = Date.now(); try { localStorage.setItem(key, JSON.stringify(s)); } catch { /* full */ } }
      return cached && cached.generatedAt === s.generatedAt ? cached : s;
    } catch { return cached; } finally { setTimeout(() => inflight.delete(l), 0); }
  })());
  return inflight.get(l)!;
}

/** Top 10 for a profile: server order kept, then local filters (released, hidden, age limit), first 10. */
export async function top10(kind: 'movie' | 'tv', o: { kid: boolean; maxAge: number; onlyReleased: boolean; hidden: Set<string> }): Promise<Meta[]> {
  const s = await snapshot(); if (!s) return [];
  const list = o.kid ? (kind === 'tv' ? s.kids?.tv : o.maxAge <= 7 ? s.kids?.movieG : o.maxAge <= 12 ? s.kids?.moviePG : s.kids?.moviePG13) : s[kind];
  const today = new Date().toISOString().slice(0, 10);
  return (list ?? [])
    .filter((x) => x.imdb && x.poster)
    .filter((x) => !o.onlyReleased || (!!x.date && x.date <= today))
    .filter((x) => !o.hidden.has(x.imdb))
    .filter((x) => !o.kid || (!x.adult && x.age !== null && x.age <= o.maxAge))
    .slice(0, 10)
    // background: the snapshot's own TMDB backdrop at w1280 (hero art, same size Cinesense catalogs give; spec 4.8)
    .map((x) => ({ id: x.imdb, type: x.type, name: x.title, poster: 'https://image.tmdb.org/t/p/w342' + x.poster, background: x.backdrop ? 'https://image.tmdb.org/t/p/w1280' + x.backdrop : undefined, year: x.date?.slice(0, 4) }) as unknown as Meta);
}
