// From "Play" to a running film: same choice of source as Android TV (startPick, launchContinue).
import { noSource } from './nosource';
import { state, type Hist } from '@web/store';
import type { Meta, Stream } from '@web/addons';
import { t } from '@web/i18n';
import { h, clear, spinner } from './dom';
import { pushLayer, popLayer, focus, firstIn, type Layer } from './focus';
import { line } from './widgets';
import { full, collect, order, streamPrefs, seriesPick, lastLink, streamLabel, progress } from './data';
import { openPlayer } from './playerui';
import { openDetail } from './detail';

const startOf = (vid: string) => { const x = state.current?.history?.find((y) => y.videoID === vid); return x && progress(x) < 0.95 ? x.position : 0; };
/** true = a player opened; the source list opens instead when nothing plays by itself. */
export async function startPick(m: Meta, vid: string, manual = false, start = startOf(vid), alive = () => true): Promise<boolean> {
  const pf = streamPrefs(); if (!manual && pf.reuseLast) { const u = lastLink(vid); if (u) { openPlayer({ meta: m, vid, url: u, start, streams: [], stream: null, fallback: true }); return true; } }
  if (!manual && pf.mode !== 'manual') { const all = await collect(m, vid, pf.timeout); if (!alive()) return false; const l = order(all, pf, seriesPick(m)); if (l[0]?.url) { openPlayer({ meta: m, vid, url: l[0].url, start, streams: l, stream: l[0], fallback: pf.fallback }); return true; } sourceList(m, vid, start, all); return false; }
  sourceList(m, vid, start); return false;
}
function sourceList(m: Meta, vid: string, start: number, known?: Stream[]) {
  const box = h('div.scroll'), el = h('div.layer.scrim', h('div.side', h('h2', t('streams')), box)), layer: Layer = { el, back: () => popLayer(layer) }; document.getElementById('stage')!.appendChild(el); pushLayer(layer);
  const draw = (all: Stream[]) => { clear(box); const l = order(all, { ...streamPrefs(), mode: 'highest' }, seriesPick(m)).slice(0, 80); if (!l.length) { box.appendChild(h('div.dim', noSource())); return; } for (const s of l) box.appendChild(line(`${s.addon} · ${streamLabel(s) || s.name}`, null, s.detail.split('\n').slice(0, 3).join('\n'), () => { popLayer(layer); openPlayer({ meta: m, vid, url: s.url!, start, streams: l, stream: s, fallback: streamPrefs().fallback }); })); focus(firstIn(box)); };
  if (known) draw(known); else { box.appendChild(h('div.center', spinner())); void collect(m, vid, 25).then((l) => { if (el.isConnected) draw(l); }); }
}
/** OK on a Continue watching card: the link that worked last time, else a fresh pick; the title page when nothing plays. */
export async function continueWatching(x: Hist, base: Meta) {
  const m = await full(base), start = progress(x) < 0.95 ? x.position : 0, u = lastLink(x.videoID); if (u) { openPlayer({ meta: m, vid: x.videoID, url: u, start, streams: [], stream: null, fallback: true }); return; }
  const pf = streamPrefs(), l = order(await collect(m, x.videoID, pf.timeout), pf, seriesPick(m)); if (l[0]?.url) openPlayer({ meta: m, vid: x.videoID, url: l[0].url, start, streams: l, stream: l[0], fallback: pf.fallback }); else openDetail(base);
}
