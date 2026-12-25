// Linux: does every question of the page to the app get its answer, also while a film opens and closes? test/linux.sh node test/replies.mjs (build first: test/player.mjs).
// Found with it: a film that is drawn too slowly must not keep the page's messages waiting (mpv_linux.rs, wake). Harder: ORBO_MS=60000 taskset -c 0, twice at once.
import * as webkit from './webkit.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
if (!process.env.ORBO_FILM) { console.error('Set ORBO_FILM to a film'); process.exit(2); }
const O = 'http://127.0.0.1:5411', s = await serve({ port: 5411, film: process.env.ORBO_FILM }); s.db.cur = freshDB(O);
const app = await webkit.openApp(webkit.EXE), p = app.p; await p.wd('POST', '/timeouts', { script: 90_000 });
const run = async ({ url, ms }) => {
  const invoke = window.__TAURI__.core.invoke, wait = (n) => new Promise((r) => setTimeout(r, n)), end = Date.now() + ms, out = { films: 0, asked: 0, lost: [], late: 0, errors: [] };
  const ask = (cmd, after, args) => { const at = Date.now(), film = out.films; let done = false; out.asked++; setTimeout(() => { if (!done) out.lost.push(`film ${film}: ${cmd} ${after} ms after closing`); }, 6000); return invoke(cmd, args).catch((e) => out.errors.push(`${cmd}: ${e}`)).then(() => { done = true; if (Date.now() - at > 1000) out.late++; }); };
  while (Date.now() < end) {
    out.films++; await Promise.race([ask('mpv_open', -1, { url, startAt: 0, headers: {}, paused: false, stereo: false, debrid: false }), wait(6000)]); await wait(200 + Math.random() * 500);
    void ask('mpv_close', 0); for (let i = 0; i < 14; i++) { void ask('files_roots', i * 15); await wait(15); } await wait(150);
  }
  await wait(6500); return out;
};
let good = false;
try { const r = await p.evaluate(run, { url: O + '/film.mp4', ms: +(process.env.ORBO_MS ?? 45_000) }); console.log('replies:', JSON.stringify(r)); good = !r.lost.length && !r.errors.length && r.films > 5;
  // what the error screen says about a film that did not start: the last steps, without the address (it may carry a key)
  const why = await p.evaluate(async (u) => { const i = window.__TAURI__.core.invoke; await i('mpv_open', { url: u, startAt: 0, headers: {}, paused: false, stereo: false, debrid: false }); await new Promise((r) => setTimeout(r, 1500)); const w = await i('mpv_why'); await i('mpv_close'); return w; }, 'http://127.0.0.1:1/secretkey/film.mkv'); console.log('why:', JSON.stringify(why)); if (!why.trim() || /secretkey/.test(why)) good = false; } catch (e) { console.log('replies: the page did not answer:', String(e)); }
console.log(good ? 'passed' : 'FAILED'); await app.close(); process.exit(good ? 0 : 1);
