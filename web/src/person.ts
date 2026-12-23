// Page of an actor, crew member or production company (iOS PersonView, APP_SPEC 5.5), plus the rows that lead to it and the reviews.
import { TMDB_KEY } from './config';
import { t, lang } from './i18n';
import { state, hiddenIds, isHidden } from './store';
import { kidFilter } from './kids';
import { I, posterCard, sheet } from './ui';
import { esc, getJSON } from './util';
import type { Meta } from './addons';

const IMG = 'https://image.tmdb.org/t/p/', DAY = 86400_000;
const tmdb = (path: string, q = '', ttl = 7 * DAY): Promise<any> => { const eyJ = TMDB_KEY.startsWith('eyJ'); return getJSON(`https://api.themoviedb.org/3${path}?${q}${eyJ ? '' : '&api_key=' + TMDB_KEY}`, ttl, eyJ ? { headers: { Authorization: 'Bearer ' + TMDB_KEY } } : undefined).catch(() => null); };

export interface Review { author: string; text: string; rating?: number }
export const reviewsOf = (d: any): Review[] => ((d?.reviews?.results ?? []) as any[]).slice(0, 8).map((r) => ({ author: r.author ?? '', text: r.content ?? '', rating: r.author_details?.rating ?? undefined }));
export const companiesOf = (d: any): { id: number; name: string; logo: string }[] => ((d?.production_companies ?? []) as any[]).map((c) => ({ id: c.id, name: c.name ?? '', logo: c.logo_path ? IMG + 'w185' + c.logo_path : '' }));
export const personCard = (x: any) => `<a class="gperson" ${x.id ? `href="#/person/${x.id}"` : ''}><span class="ph">${x.photo ? `<img loading="lazy" src="${esc(x.photo)}" alt="">` : ''}</span><b>${esc(x.name)}</b><small>${esc(x.role)}</small></a>`;
export const companyCard = (c: any) => `<a class="gcomp" href="#/company/${c.id}">${c.logo ? `<img loading="lazy" src="${esc(c.logo)}" alt="${esc(c.name)}">` : esc(c.name)}</a>`;
export const reviewCard = (r: Review, i: number, open = false) => `<button class="grev${open ? ' open' : ''}" data-rev="${i}"><b>${esc(r.author)}${r.rating ? `<i>★ ${Math.trunc(r.rating)}/10</i>` : ''}</b><span>${esc(r.text)}</span></button>`;
export function bindReviews(el: HTMLElement, l: Review[]) {
  el.querySelectorAll<HTMLElement>('[data-rev]').forEach((b) => (b.onclick = () => sheet(reviewCard(l[+b.dataset.rev!], 0, true))));
  const all = el.querySelector<HTMLElement>('#allrev'); if (all) all.onclick = () => sheet(`<h3>${esc(t('reviews'))}</h3>${l.map((r, i) => reviewCard(r, i, true)).join('')}`);
}

interface Known { meta: Meta; role: string; year: string; rating: number }
/** TMDB titles as ours. The IMDb id must lead back to the same TMDB title, else another film would open (APP_SPEC 7.2). */
async function resolve(items: any[], limit: number): Promise<Known[]> {
  const l = await Promise.all(items.filter((x) => x.poster_path).slice(0, limit + 4).map(async (x): Promise<Known | null> => {
    const kind = x.media_type === 'tv' ? 'tv' : 'movie', imdb = (await tmdb(`/${kind}/${x.id}/external_ids`))?.imdb_id; if (!imdb) return null;
    const f = await tmdb(`/find/${imdb}`, 'external_source=imdb_id'); if ((kind === 'tv' ? f?.tv_results : f?.movie_results)?.[0]?.id !== x.id) return null;
    const year = String(x.release_date || x.first_air_date || '').slice(0, 4);
    return { meta: { id: imdb, type: kind === 'tv' ? 'series' : 'movie', name: x.title ?? x.name ?? '', poster: IMG + 'w342' + x.poster_path, releaseInfo: year } as Meta, role: x.character ?? '', year, rating: x.vote_average ?? 0 };
  }));
  const seen = new Set<string>(); return (l.filter(Boolean) as Known[]).filter((k) => !seen.has(k.meta.id) && !!seen.add(k.meta.id)).slice(0, limit);
}
/** What the world watches today (TMDB), as ours. */
export const trending = async (kind: 'movie' | 'tv') => (await resolve(((await tmdb(`/trending/${kind}/day`, 'language=' + lang(), 6 * 3600_000))?.results ?? []).map((x: any) => ({ ...x, media_type: kind })), 10)).map((k) => k.meta);
const NOT_ACTING = new Set([10767, 10763, 10764]), SELF = /\b(self|himself|herself|themselves|host|presenter|narrator|guest)\b/i;   // talk, news, reality; appearances as themselves
function born(d: string): string {
  const x = new Date(d + 'T12:00:00'); if (isNaN(+x)) return d; const n = new Date(); let age = n.getFullYear() - x.getFullYear(); if (n.getMonth() < x.getMonth() || (n.getMonth() === x.getMonth() && n.getDate() < x.getDate())) age--;
  return `${x.toLocaleDateString(lang(), { dateStyle: 'long' })} (${age})`;
}

export async function personView(el: HTMLElement, company: boolean, id: string) {
  const L = 'language=' + lang(); let d: any = null, bio = '', open = false, loading = true, items: Known[] = [], films = 0, shows = 0, since = '';
  const draw = () => {
    const pic = company ? d?.logo_path : d?.profile_path, n = films + shows, x = el.querySelector<HTMLElement>('.gstrip')?.scrollLeft ?? 0, row = (k: string, v: string) => (v ? `<div><span>${esc(k)}</span><b>${esc(v)}</b></div>` : '');
    const facts = row(t('born'), d?.birthday ? born(d.birthday) : '') + row(t('birthplace'), d?.place_of_birth ?? '') + row(t('credits'), n ? `${n}${since ? ` · ${t('since')} ${since}` : ''}` : '');
    el.innerHTML = `<div class="gd ppage"><button class="gcirc gback" id="bk" aria-label="back">${I.back}</button>
      <div class="pphead"><span class="${company ? 'pplogo' : 'ppic'}">${pic ? `<img src="${IMG}${company ? 'w300' : 'w500'}${esc(pic)}" alt="">` : ''}</span><div><h1>${esc(d?.name ?? '')}</h1>${d?.known_for_department ? `<p>${esc(d.known_for_department)}</p>` : ''}${n ? `<small>${films} ${esc(t('films'))} &nbsp; ${shows} ${esc(t('series'))}</small>` : ''}</div></div>
      ${facts ? `<div class="ppbox ppfacts">${facts}</div>` : ''}
      ${bio ? `<div class="ppbox"><h3>${esc(t('biography'))}</h3><p class="ppbio${open ? ' open' : ''}">${esc(bio)}</p>${bio.length > 220 ? `<button class="ppmore">${esc(open ? t('showLess') : t('showMore'))}</button>` : ''}</div>` : ''}
      ${items.length ? `<section class="gsec"><h3>${esc(t('knownFor'))}</h3><div class="gstrip">${items.slice(0, 10).map((k) => `<div class="ppk">${posterCard(k.meta)}<b>${esc(k.meta.name)}</b>${k.role ? `<small>${esc(k.role)}</small>` : ''}<small>${esc(k.year)}${k.rating ? ` <i>★</i> ${k.rating.toFixed(1)}` : ''}</small></div>`).join('')}</div></section>` : ''}
      ${items.length > 10 ? `<section class="gsec"><h3>${esc(t('allTitles'))}</h3><div class="grid ppgrid">${items.slice(10).map((k) => posterCard(k.meta)).join('')}</div></section>` : ''}
      ${loading ? '<div class="spin"></div>' : items.length ? '' : `<div class="empty">${esc(t('noResults'))}</div>`}</div>`;
    const s = el.querySelector<HTMLElement>('.gstrip'); if (s) s.scrollLeft = x;
    el.querySelector<HTMLElement>('#bk')!.onclick = () => (history.length > 1 ? history.back() : (location.hash = '#/home'));
    const m = el.querySelector<HTMLElement>('.ppmore'); if (m) m.onclick = () => { open = !open; draw(); };
  };
  const here = location.hash, gone = () => location.hash !== here || !el.isConnected; draw(); id = String(+id || 0);
  const show = async (l: any[], limit: number) => { const p = state.current!; let k = await resolve(l, limit); const hid = hiddenIds(); if (p.kid) { const ok = new Set((await kidFilter(k.map((x) => x.meta), p.kidMaxAge ?? 12)).map((x) => x.id)); k = k.filter((x) => ok.has(x.meta.id)); } if (gone()) return; items = k.filter((x) => !isHidden(hid, x.meta.id)); };
  if (company) {
    const q = `${L}&with_companies=${id}&sort_by=popularity.desc`, [c, mv, tv] = await Promise.all([tmdb('/company/' + id), tmdb('/discover/movie', q, DAY), tmdb('/discover/tv', q, DAY)]); if (gone()) return; d = c; draw();
    await show([...(mv?.results ?? []).slice(0, 12).map((x: any) => ({ ...x, media_type: 'movie' })), ...(tv?.results ?? []).slice(0, 12).map((x: any) => ({ ...x, media_type: 'tv' }))].sort((a, b) => (b.popularity ?? 0) - (a.popularity ?? 0)), 24);
  } else {
    const [x, c] = await Promise.all([tmdb('/person/' + id, L), tmdb(`/person/${id}/combined_credits`, L)]); if (gone()) return; d = x; bio = x?.biography ?? '';
    const all: any[] = c?.cast ?? []; films = all.filter((i) => i.media_type === 'movie').length; shows = all.filter((i) => i.media_type === 'tv').length; since = all.map((i) => String(i.release_date || i.first_air_date || '').slice(0, 4)).filter((y) => y.length === 4).sort()[0] ?? ''; draw();
    if (!bio && lang() !== 'en') void tmdb('/person/' + id, 'language=en').then((e) => { if (!gone() && e?.biography) { bio = e.biography; draw(); } });
    const real = all.filter((i) => !(i.genre_ids ?? []).some((g: number) => NOT_ACTING.has(g)) && !SELF.test(i.character ?? '') && (i.vote_count ?? 1) >= 5).sort((a, b) => (b.popularity ?? 0) - (a.popularity ?? 0));
    await show(real, 10); if (gone()) return; draw(); if (real.length > 10) await show(real, 40);
  }
  if (gone()) return; loading = false; draw();
}
