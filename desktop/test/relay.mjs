// Linux: a film still starts when something between this computer and the net answers nothing new while an earlier connection waits unread (seen on a Mac: the
// second connection, for the jump to the film's index, never got a word). test/linux.sh node test/relay.mjs (build first: test/player.mjs). mpv.rs rescue, tune.rs relay.
import { createReadStream, readFileSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import * as webkit from './webkit.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const film = process.env.ORBO_FILM; if (!film) { console.error('Set ORBO_FILM to an mkv film'); process.exit(2); }
const O = 'http://127.0.0.1:5411', size = statSync(film).size, all = readFileSync(film), wait = (ms) => new Promise((r) => setTimeout(r, ms)), asked = [];
const s = await serve({ port: 5411, film }); s.db.cur = freshDB(O);
// an open-ended answer dribbles, like one nobody reads; as long as one is open, every other question waits. A bounded one is sent at once.
let open = 0; const strict = createServer(async (q, r) => {
  const m = /bytes=(\d*)-(\d*)/.exec(q.headers.range ?? 'bytes=0-'), a = m[1] ? +m[1] : Math.max(0, size - m[2]), z = m[1] && m[2] ? Math.min(+m[2], size - 1) : size - 1; let gone = false; r.on('close', () => { gone = true; }); asked.push(m[0]);
  if (q.url.startsWith('/strict')) while (open && !gone) await wait(50); if (gone) return;
  if (q.url.startsWith('/whole')) { r.writeHead(200, { 'Content-Type': 'video/x-matroska', 'Content-Length': size }); return createReadStream(film).pipe(r); }
  r.writeHead(206, { 'Content-Type': 'video/x-matroska', 'Accept-Ranges': 'bytes', 'Content-Length': z - a + 1, 'Content-Range': `bytes ${a}-${z}/${size}` }); if (m[2] || q.url.startsWith('/easy')) return createReadStream(film, { start: a, end: z }).pipe(r);
  open++; r.on('close', () => { open--; }); r.write(all.subarray(a, a + 1500)); for (let i = a + 1500; i <= z && !gone; i += 1500) { await wait(100); r.write(all.subarray(i, Math.min(i + 1500, z + 1))); } r.end();
}).listen(5412);
let app = await webkit.openApp(webkit.EXE), p = app.p; await p.wd('POST', '/timeouts', { script: 60_000 }); let failed = false; const ok = (c, t) => { console.log(c ? '  ok  ' : '  FAIL', t); if (!c) failed = true; };
const run = async ({ url, at }) => {
  const T = window.__TAURI__, t0 = Date.now(), out = { error: '' }; let gen = 0; const off = await T.event.listen('mpv', ({ payload: m }) => { if (m.name === 'error') out.error = m.value; if (gen && m.gen === gen && m.name === 'restart') out.ms ??= Date.now() - t0; if (out.ms !== undefined && m.name === 'time-pos' && m.value) out.pos = m.value; });
  gen = await T.core.invoke('mpv_open', { url, startAt: at, headers: {}, paused: false, stereo: false, debrid: false }); for (const end = Date.now() + 25_000; Date.now() < end && !(out.pos > at + 1) && !out.error;) await new Promise((r) => setTimeout(r, 100)); out.why = await T.core.invoke('mpv_why'); await T.core.invoke('mpv_close'); off(); return out;
};
try {
  let r = await p.evaluate(run, { url: 'http://127.0.0.1:5412/easy/film.mkv', at: 20 }); ok(r.ms < 6000 && r.pos >= 20 && !asked.some((x) => /-\d/.test(x)), 'an ordinary server: mpv\'s own connections, ' + r.ms + ' ms');
  r = await p.evaluate(run, { url: 'http://localhost:5412/strict/film.mkv', at: 20 }); ok(r.ms > 6000 && r.ms < 18_000 && r.pos >= 20, `a blocked one starts before the screen gives up: ${r.ms} ms, at ${r.pos}`); if (failed) console.log(r.why, asked);
  r = await p.evaluate(run, { url: 'http://localhost:5412/strict/film.mkv', at: 10 }); ok(r.ms < 6000 && r.pos >= 10, `the next one at once: ${r.ms} ms`);
  await app.close(); app = await webkit.openApp(webkit.EXE); p = app.p; await p.wd('POST', '/timeouts', { script: 60_000 });
  r = await p.evaluate(run, { url: 'http://localhost:5412/strict/film.mkv', at: 20 }); ok(r.ms < 6000 && r.pos >= 20, `after a new start of the app too: ${r.ms} ms`);
  r = await p.evaluate(run, { url: 'http://localhost:5412/whole/film.mkv', at: 0 }); ok(r.ms < 6000, `a server without parts is asked by mpv itself: ${r.ms} ms`);
} catch (e) { failed = true; console.log(String(e)); }
console.log(failed ? 'FAILED' : 'passed'); await app.close(); process.exit(failed ? 1 : 0);
