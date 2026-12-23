// Title page (APP_SPEC 5, 16.4).
import { state, toggleList, inList, rate } from '@web/store';
import { t, lang } from '@web/i18n';
import type { Meta, Video } from '@web/addons';
import { h, clear, img, clock, tr } from './dom';
import { pushLayer, popLayer, focus, focused, focusable, group, scrollBox, topLayer, type Layer } from './focus';
import { button, card, logoBox, setLogo, Rail } from './widgets';
import { full, withEpisodes, playTarget, progress, sortedEps, unhidden, imdbOf } from './data';
import { similar, trailerURL } from './tmdb';
import { kidFilter } from '@web/kids';
import { startPick } from './play';
import { openTrailer } from './playerui';

export function openDetail(base: Meta, o: { autoPlay?: boolean } = {}) {
  let m: Meta = { ...base }, alive = true, season: number | null = null, busyPlay = false;
  const bg = h('div.dbg'), top = h('div.top'), logo = logoBox(), ml = h('div.ml'), gen = h('div.gen'), desc = h('div.desc'), cast = h('div.cast.one'), pbar = h('div.pb'), btns = h('div.btns'), seasons = h('div.chips'), eps = h('div'), sim = h('div.sim');
  const box = h('div.scroll', top, seasons, eps, sim, h('div.end')), el = h('div.layer.bg.det', bg, h('div.shade'), box); box.dataset.pad = '60'; for (const x of [logo, ml, gen, desc, cast, pbar, btns]) top.appendChild(x);
  const layer: Layer = { el, back: () => { alive = false; popLayer(layer); }, resumed: () => drawButtons() }; document.getElementById('stage')!.appendChild(el); pushLayer(layer);
  let playB: HTMLElement, rating = false, at = 0; const toTop = () => { scrollBox(box, 0); at = Math.max(0, Array.from(btns.querySelectorAll('.f')).indexOf(focused() as any)); };
  group(btns, { enter: () => playB, move: (d, cur) => { const l = Array.from(btns.querySelectorAll<HTMLElement>('.f')), i = l.indexOf(cur); if (d === 'left' || d === 'right') return l[i + (d === 'right' ? 1 : -1)] ?? true; if (d === 'up') { toTop(); return true; } return undefined; } });
  const play = async (vid: string, start?: number) => { if (busyPlay) return; busyPlay = true; drawButtons(); await startPick(m, vid, false, start, () => alive && topLayer() === layer); busyPlay = false; if (alive) drawButtons(); };
  function drawButtons() {
    const had = Array.from(btns.querySelectorAll('.f')).indexOf(focused() as any), inside = had >= 0 || !focused(), keep = at; clear(btns); const x = playTarget(m), n = x.ep, label = busyPlay ? t('findingSources') : x.resume ? (m.type === 'series' && n ? tr(`Tiếp tục S${n.season} E${n.episode}`, `Resume S${n.season} E${n.episode}`) : tr('Tiếp tục · ', 'Resume · ') + clock(x.hist!.position)) : m.type === 'series' && n && (n.season !== 1 || n.episode !== 1) ? `${t('play')} S${n.season} E${n.episode}` : t('play');
    pbar.style.display = x.resume ? '' : 'none'; clear(pbar); if (x.resume) { const i = document.createElement('i'); i.style.width = progress(x.hist) * 100 + '%'; pbar.appendChild(i); }
    const f = { focus: toTop }; playB = button(label, 'play', () => void play(x.vid), f); btns.appendChild(playB); if (x.resume) btns.appendChild(button(tr('Xem từ đầu', 'From the start'), 'restart', () => void play(x.vid, 0), f));
    if (hasTrailer) btns.appendChild(button('Trailer', 'trailer', () => openTrailer(hasTrailer!), f));
    const on = inList(state.current?.watchlist, m.id); btns.appendChild(button(t('myList'), on ? 'check' : 'plus', () => { toggleList('watchlist', m as any); drawButtons(); }, f)); const r = state.current?.ratings?.[m.id] ?? 0, ICN = ['up', 'down', 'up', 'love'] as const;
    if (rating) { const opt = [1, 2, 3].map((k) => button(t(['', 'dislike', 'like', 'love'][k]), ICN[k], () => { rate(m as any, r === k ? 0 : k); rating = false; drawButtons(); }, f)); opt.forEach((b, i) => { if (i + 1 === r) (b.firstChild as HTMLElement).style.color = '#6A7BFF'; btns.appendChild(b); }); focus(opt[(r || 2) - 1]); return; }
    btns.appendChild(button(r ? '' : t('rate'), ICN[r || 2], () => { rating = true; drawButtons(); }, f)); if (inside && topLayer() === layer) { const l = btns.querySelectorAll<HTMLElement>('.f'); focus(l[Math.min(had < 0 ? keep : had, l.length - 1)]); }
  }
  let hasTrailer: string | null = null;
  function text(final: boolean) {
    setLogo(logo, m, final); clear(ml); const y = m.releaseInfo || m.year, sn = new Set((m.videos ?? []).map((v) => v.season ?? 0).filter((s) => s > 0)).size; for (const s of [y ? String(y) : '', m.runtime ?? '', sn ? `${sn} ${t('season').toLowerCase()}${lang() === 'en' && sn > 1 ? 's' : ''}` : '']) if (s) ml.appendChild(h('span', s)); if (m.imdbRating) ml.appendChild(h('span', h('span.imdb', 'IMDb'), String(m.imdbRating)));
    gen.textContent = (m.genres ?? []).join(' · '); desc.textContent = m.description ?? ''; cast.textContent = m.cast?.length ? tr('Diễn viên: ', 'Cast: ') + m.cast.slice(0, 4).join(', ') : '';
  }
  const art = () => { if (m.background && !bg.firstChild) bg.appendChild(img(m.background.replace('/w1280/', '/original/'), '', m.background)); };
  function drawSeasons() {
    const all = sortedEps(m), list = [...new Set(all.map((v) => v.season ?? 0))]; if (!all.length) return; if (season === null || !list.includes(season)) { const cur = playTarget(m).ep?.season; season = cur !== undefined && list.includes(cur) ? cur : list.find((s) => s > 0) ?? list[0]; }
    clear(seasons); const chips = list.map((s) => focusable(h('div.chip' + (s === season ? '.sel' : ''), s > 0 ? `${t('season')} ${s}` : t('specials')), { ok: () => {}, focus: () => { const i = list.indexOf(s); if (season !== s) { season = s; chips.forEach((c, k) => c.classList.toggle('sel', k === i)); drawEpisodes(all); } slide(i); } }));
    const slide = (i: number) => { const over = chips[i].offsetLeft + chips[i].offsetWidth - 1560; seasons.style.transform = over > 0 ? `translateX(${-over}px)` : ''; }; chips.forEach((c) => seasons.appendChild(c)); group(seasons, { enter: () => chips[list.indexOf(season!)], move: (d, cur) => (d === 'left' || d === 'right' ? chips[chips.indexOf(cur) + (d === 'right' ? 1 : -1)] ?? true : undefined) }); drawEpisodes(all);
  }
  function drawEpisodes(all: Video[]) {
    clear(eps); const list = all.filter((v) => (v.season ?? 0) === season), tgt = playTarget(m).vid; const cells = list.map((v) => {
      const x = state.current?.history?.find((y) => y.videoID === v.id), th = h('div.th'), c = focusable(h('div.ep', th, h('div.en.one', `${v.episode}. ${v.title ?? ''}`), h('div.eo', v.overview ?? '')), { ok: () => void play(v.id), focus: () => rail.touch(c) }) as any; let shown = false;
      c.show = () => { if (!shown) { shown = true; th.insertBefore(img(v.thumbnail, '', m.background), th.firstChild); } }; if (x) { if (x.completed) { const k = h('div.bdg', '✓'); k.style.cssText = 'position:absolute;right:12px;top:12px;background:rgba(0,0,0,.7);border-radius:10px;padding:2px 14px'; th.appendChild(k); } else if (progress(x) > 0) { const b = h('div.bar'), i = document.createElement('i'); i.style.width = progress(x) * 100 + '%'; b.appendChild(i); th.appendChild(b); } } return c as HTMLElement; });
    const rail = new Rail('div.rail', cells, cells, 120, 5); eps.appendChild(rail.el); const at = list.findIndex((v) => v.id === tgt); if (at > 0) rail.go(at);
  }
  drawButtons(); text(false); art();
  void full(base).then(async (f) => {
    if (!alive) return; m = { ...f, id: base.id, type: base.type }; text(true); art(); drawButtons(); drawSeasons(); if (o.autoPlay && topLayer() === layer) void play(playTarget(m).vid);
    void trailerURL(imdbOf(m.id)).then((u) => { if (alive && u) { hasTrailer = u; if (!rating) drawButtons(); } });
    void similar(m).then(async (l) => { l = unhidden(l); const p = state.current!; if (p.kid) l = await kidFilter(l, p.kidMaxAge ?? 12); if (!alive || !l.length) return; sim.appendChild(h('h3', t('moreLikeThis'))); const cs: HTMLElement[] = l.slice(0, 20).map((x) => { const c: HTMLElement = card(x, { ok: () => openDetail(x), focus: () => r.touch(c) }); return c; }), r = new Rail('div.rail', cs, cs, 120, 8); sim.appendChild(r.el); });
    const w = await withEpisodes(m); if (alive && w !== m) { const inEps = focused() && (eps.contains(focused()) || seasons.contains(focused())), idx = inEps ? Array.from(eps.querySelectorAll('.ep')).indexOf(focused() as any) : -1; m = w; drawSeasons(); if (inEps) focus((eps.querySelectorAll<HTMLElement>('.ep')[idx]) ?? seasons.querySelector<HTMLElement>('.sel')); }
  });
}
