// Linux: does every question of the page to the app get its answer, also while a film opens and closes? test/linux.sh node test/replies.mjs (build first: test/player.mjs).
// Only reports: on GitHub (WebKitGTK 2.50) the page sometimes waited for ever right after a film was closed, in sources.mjs and downloads.mjs; not seen with 2.52.
import * as webkit from './webkit.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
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
try { console.log('replies:', JSON.stringify(await p.evaluate(run, { url: O + '/film.mp4', ms: +(process.env.ORBO_MS ?? 45_000) }))); } catch (e) { console.log('replies: the page did not answer:', String(e)); }
await app.close(); process.exit(0);
