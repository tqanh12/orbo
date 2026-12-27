// Title page (APP_SPEC 5, 16.4).
import { state, toggleList, inList, rate } from '@web/store';
import { t, lang } from '@web/i18n';
import type { Meta, Video } from '@web/addons';
import { h, clear, icon, img, clock, tr, seasonCount } from './dom';
import { pushLayer, popLayer, focus, focused, focusable, group, reveal, topLayer, type Layer } from './focus';
import { button, card, logoBox, setLogo, Rail, imdb } from './widgets';
import { full, withEpisodes, playTarget, progress, sortedEps, unhidden, imdbOf } from './data';
import { similar, trailerURL } from './tmdb';
import { kidFilter } from '@web/kids';
import { startPick } from './play';
import { weak } from './platform';
import { openTrailer } from './playerui';

export function openDetail(base: Meta, o: { autoPlay?: boolean } = {}) {
  let m: Meta = { ...base }, alive = true, season: number | null = null, busyPlay = false;
  const bg = h('div.dbg'), top = h('div.top'), logo = logoBox(), ml = h('div.ml'), gen = h('div.gen'), desc = h('div.desc'), cast = h('div.cast.one'), pbar = h('div.pb'), btns = h('div.btns'), seasons = h('div.chips'), eps = h('div'), sim = h('div.sim');
  let fullText = '';
  const info = () => { const e = h('div.layer.scrim2', h('div.side.more', h('h2', m.name), h('div.ml2', [m.releaseInfo || m.year, m.runtime, ...(m.genres ?? []).slice(0, 4)].filter(Boolean).join('  ·  ')), h('div.ft', fullText), h('div.cl', tr('Diễn viên', 'Cast', 'Besetzung')), h('div.cv', (m.cast ?? []).join(', ')), focusable(h('div.btn', h('span', tr('Đóng', 'Close', 'Schließen'))), { ok: () => popLayer(l) }))), l: Layer = { el: e, back: () => popLayer(l) }; document.getElementById('stage')!.appendChild(e); pushLayer(l); focus(e.querySelector<HTMLElement>('.btn')); };
  const wrap = h('div.dw', desc); focusable(wrap, { ok: info });
  const clampText = () => { if (!fullText) return; const max = 2 * 46 + 4, put = (n: number) => { clear(desc); desc.appendChild(document.createTextNode(n >= fullText.length ? fullText : fullText.slice(0, n).replace(/[\s,.;:]+\S*$/, '') + '… ')); if (n < fullText.length) desc.appendChild(h('b.xt', tr('Xem thêm', 'More', 'Mehr'))); return desc.offsetHeight <= max; };
    if (put(fullText.length)) return; let a = 0, z = fullText.length; while (z - a > 1) { const k = (a + z) >> 1; if (put(k)) a = k; else z = k; } put(a); };
  const box = h('div.scroll', top, seasons, eps, sim, h('div.end')), el = h('div.layer.bg.det', bg, h('div.shade'), box); box.dataset.pad = '60'; top.dataset.head = '1'; el.classList.add('vnew'); for (const x of [logo, ml, wrap, pbar, btns]) top.appendChild(x); const dpost = h('div.dpost'); top.appendChild(dpost); const postr = () => { if (m.poster && !dpost.firstChild) dpost.appendChild(img(m.poster.replace('/poster/small/', '/poster/medium/'), '', m.poster)); };
  const layer: Layer = { el, back: () => { if (rating) { unrate(); return; } alive = false; popLayer(layer); }, resumed: () => { const s = layer.saved, away = !!s && s.isConnected && !btns.contains(s); drawButtons(!away); marks.forEach((f) => f()); if (away) focus(s!); } }; let marks: (() => void)[] = []; document.getElementById('stage')!.appendChild(el); pushLayer(layer);
  let playB: HTMLElement, rateB: HTMLElement, rating = false, at = 0; const unrate = () => { rating = false; drawButtons(); focus(rateB); }; /** With the focus on the buttons the page is at its top: logo, facts and text in full. */
  const settle = () => { const f = focused(); if (f && btns.contains(f)) reveal(f); }, noteAt = () => { at = Math.max(0, Array.from(btns.querySelectorAll('.f')).indexOf(focused() as any)); };
  group(btns, { enter: () => playB, move: (d, cur) => { if (rating) { const o = Array.from(btns.querySelectorAll<HTMLElement>('.o')), k = o.indexOf(cur); if (d === 'right') return o[k + 1] ?? true; if (d === 'left' && k > 0) return o[k - 1]; unrate(); cur = rateB; }   // ◀ past the first choice, ▲ and ▼ close the choices and move on; ▶ past the last stays
    const l = Array.from(btns.querySelectorAll<HTMLElement>('.f')), i = l.indexOf(cur); if (d === 'left' || d === 'right') return l[i + (d === 'right' ? 1 : -1)] ?? true; if (d === 'up') { return wrap; } return undefined; } });
  const play = async (vid: string, start?: number) => { if (busyPlay) return; busyPlay = true; drawButtons(); await startPick(m, vid, false, start, () => alive && topLayer() === layer); busyPlay = false; if (alive) drawButtons(); };
  function drawButtons(take = true) {
    const had = Array.from(btns.querySelectorAll('.f')).indexOf(focused() as any), inside = take && (had >= 0 || !focused()), keep = at; clear(btns); const x = playTarget(m), n = x.ep, label = busyPlay ? t('findingSources') : x.resume ? (m.type === 'series' && n ? tr(`Tiếp tục S${n.season} E${n.episode}`, `Resume S${n.season} E${n.episode}`, `Fortsetzen S${n.season} E${n.episode}`) : tr('Tiếp tục · ', 'Resume · ') + clock(x.hist!.position)) : m.type === 'series' && n && (n.season !== 1 || n.episode !== 1) ? `${t('play')} S${n.season} E${n.episode}` : t('play');
    pbar.style.display = x.resume ? '' : 'none'; clear(pbar); if (x.resume) { const i = document.createElement('i'); i.style.width = progress(x.hist) * 100 + '%'; pbar.appendChild(i); }
    const f = { focus: noteAt }; playB = button(label, 'play', () => void play(x.vid), f); btns.appendChild(playB); if (x.resume) btns.appendChild(button(tr('Xem từ đầu', 'From the start'), 'restart', () => void play(x.vid, 0), f));
    if (hasTrailer) btns.appendChild(button('Trailer', 'trailer', () => openTrailer(hasTrailer!), f));
    const on = inList(state.current?.watchlist, m.id); btns.appendChild(button(t('myList'), on ? 'check' : 'plus', () => { toggleList('watchlist', m as any); drawButtons(); }, f)); const r = state.current?.ratings?.[m.id] ?? 0, ICN = ['up', 'thumbDown', 'thumb', 'heart'] as const;
    if (rating) { const lb = ['', tr('Không hợp', 'Not for me'), tr('Thích', 'I like this'), tr('Rất thích', 'I love this')], opt = [1, 2, 3].map((k) => focusable(h('div.o' + (k === r ? '.cur' : ''), icon(ICN[k]), h('span', lb[k])), { ok: () => { rate(m as any, r === k ? 0 : k); rating = false; drawButtons(); focus(rateB); }, ...f })); btns.appendChild(h('div.rate3', ...opt)); focus(opt[(r || 2) - 1]); return; }
    rateB = button('', ICN[r], () => { rating = true; drawButtons(); }, f); btns.appendChild(rateB); if (inside && topLayer() === layer) { const l = btns.querySelectorAll<HTMLElement>('.f'); focus(l[Math.min(had < 0 ? keep : had, l.length - 1)]); }
  }
  let hasTrailer: string | null = null;
  function text(final: boolean) {
    setLogo(logo, m, final); clear(ml); const y = m.releaseInfo || m.year, sn = new Set((m.videos ?? []).map((v) => v.season ?? 0).filter((s) => s > 0)).size; for (const s of [y ? String(y) : '', m.runtime ?? '']) if (s) ml.appendChild(h('span', s)); const r = imdb(m); if (r) ml.appendChild(r); if (sn) ml.appendChild(h('span', seasonCount(sn)));
    gen.textContent = (m.genres ?? []).slice(0, 4).join(' · '); desc.textContent = fullText = m.description ?? ''; if (m.genres?.length) ml.appendChild(h('span', m.genres.slice(0, 3).join(' · '))); clampText(); void document.fonts?.ready.then(clampText); cast.textContent = m.cast?.length ? tr('Diễn viên: ', 'Cast: ') + m.cast.slice(0, 4).join(', ') : '';
  }
  const art = () => { if (m.background && !bg.firstChild) bg.appendChild(img(weak ? m.background : m.background.replace('/w1280/', '/original/'), '', m.background)); };
  function drawSeasons() {
    const all = sortedEps(m), list = [...new Set(all.map((v) => v.season ?? 0))]; if (!all.length) return; if (season === null || !list.includes(season)) { const cur = playTarget(m).ep?.season; season = cur !== undefined && list.includes(cur) ? cur : list.find((s) => s > 0) ?? list[0]; }
    clear(seasons); const chips = list.map((s) => focusable(h('div.chip' + (s === season ? '.sel' : ''), s > 0 ? `${t('season')} ${s}` : t('specials')), { ok: () => {}, focus: () => { const i = list.indexOf(s); if (season !== s) { season = s; chips.forEach((c, k) => c.classList.toggle('sel', k === i)); drawEpisodes(all); } slide(i); } }));
    const slide = (i: number) => { const over = chips[i].offsetLeft + chips[i].offsetWidth - 1560; seasons.style.transform = over > 0 ? `translateX(${-over}px)` : ''; }; chips.forEach((c) => seasons.appendChild(c)); group(seasons, { enter: () => chips[list.indexOf(season!)], move: (d, cur) => (d === 'left' || d === 'right' ? chips[chips.indexOf(cur) + (d === 'right' ? 1 : -1)] ?? true : undefined) }); drawEpisodes(all); settle();
  }
  function drawEpisodes(all: Video[]) {
    clear(eps); marks = []; const list = all.filter((v) => (v.season ?? 0) === season); const cells = list.map((v) => {
      const th = h('div.th'), b = h('div.bar'), bi = document.createElement('i'), mark = () => { const x = state.current?.history?.find((y) => y.videoID === v.id); b.style.display = x ? '' : 'none'; if (x) bi.style.width = (x.completed ? 1 : progress(x)) * 100 + '%'; }, c = focusable(h('div.ep', th, h('div.en.one', `${v.episode}. ${v.title ?? ''}`), h('div.eo', v.overview ?? '')), { ok: () => void play(v.id), focus: () => rail.touch(c) }) as any; let shown = false;
      c.show = () => { if (!shown) { shown = true; th.insertBefore(img(v.thumbnail, '', m.background), th.firstChild); } }; b.appendChild(bi); th.appendChild(b); mark(); marks.push(mark); return c as HTMLElement; });
    const rail = new Rail('div.rail', cells, cells, 120, 5, true); eps.appendChild(rail.el);
  }
  drawButtons(); text(false); art(); postr();
  void full(base).then(async (f) => {
    if (!alive) return; m = { ...f, id: base.id, type: base.type }; text(true); art(); postr(); drawButtons(); drawSeasons(); if (o.autoPlay && topLayer() === layer) void play(playTarget(m).vid);
    void trailerURL(imdbOf(m.id)).then((u) => { if (alive && u) { hasTrailer = u; if (!rating) drawButtons(); } });
    void similar(m).then(async (l) => { l = unhidden(l); const p = state.current!; if (p.kid) l = await kidFilter(l, p.kidMaxAge ?? 12); if (!alive || !l.length) return; sim.appendChild(h('h3', t('moreLikeThis'))); const cs: HTMLElement[] = l.slice(0, 20).map((x) => { const c: HTMLElement = card(x, { ok: () => openDetail(x), focus: () => r.touch(c) }); return c; }), r = new Rail('div.rail', cs, cs, 120, 8, true); sim.appendChild(r.el); settle(); });
    const w = await withEpisodes(m); if (alive && w !== m) { const inEps = focused() && (eps.contains(focused()) || seasons.contains(focused())), idx = inEps ? Array.from(eps.querySelectorAll('.ep')).indexOf(focused() as any) : -1; m = w; drawSeasons(); if (inEps) focus((eps.querySelectorAll<HTMLElement>('.ep')[idx]) ?? seasons.querySelector<HTMLElement>('.sel')); }
  });
}

