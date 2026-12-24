// The first seconds of a film on Linux: every picture of it has to fill its place from the start. test/linux.sh node test/first.mjs, after a test build. ORBO_FILM = a film that is bright everywhere (e.g. ffmpeg's testsrc2), 20 s or more.
// SLOW=ms delays every answer of the film server. SHOTS=folder keeps the pictures. START=s begins inside the film.
import http from 'node:http';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { EXE, grab, openApp } from './webkit.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const O = 'http://127.0.0.1:5411', wait = (ms) => new Promise((r) => setTimeout(r, ms)), shots = process.env.SHOTS ?? mkdtempSync(join(tmpdir(), 'orbo-first-')); mkdirSync(shots, { recursive: true });
if (process.env.SLOW) { const emit = http.Server.prototype.emit; http.Server.prototype.emit = function (n, q, ...a) { if (n === 'request' && /film\.mp4/.test(q.url)) { setTimeout(() => emit.call(this, n, q, ...a), +process.env.SLOW); return true; } return emit.call(this, n, q, ...a); }; }
const s = await serve({ port: 5411, film: process.env.ORBO_FILM }); s.db.cur = freshDB(O); const db = s.db.cur; Object.assign(db.profiles[0], { preferredSubs: ['en'], history: process.env.START ? [{ id: 'tt9900012', videoID: 'tt9900012', type: 'movie', name: 'Velvet Static', position: +process.env.START, duration: 60, watchedAt: Date.now() }] : [] }); db.profiles[0].addons[0].base = O + '/x/addon.test';
/** Brightness (0-255) of the film at five heights, right of the middle. */
const look = (f) => execFileSync('convert', [f, '-gravity', 'East', '-crop', '40%x100%+0+0', '+repage', '-resize', '1x10!', '-colorspace', 'Gray', '-depth', '8', 'gray:-']);
let bad = 0; const app = await openApp(EXE), p = app.p; p.setDefaultTimeout(15000);
try {
  await p.waitForSelector('form.card'); await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'test-only-1234'); await p.click('#go'); await p.click('.pf[data-id=P1]'); await p.waitForFunction(() => location.hash === '#/home');
  await p.evaluate(() => { location.hash = '#/title/movie/tt9900012'; }); await p.waitForSelector('#dcard .gplay, #dcard button:has-text("Play")'); await wait(800); await p.click('#dcard button:has-text("Play")');
  const f1 = p.frames()[1]; for (let i = 0; ; i++) { if (await f1.evaluate(() => document.querySelector('.pl .load')?.style.display === 'none').catch(() => false)) break; if (i > 300) throw new Error('film did not start'); await wait(80); }
  const t0 = Date.now(); let seen = 0; await wait(150);   // one drawing of the page
  for (let i = 0; Date.now() < t0 + 8000; i++) {
    const at = ((Date.now() - t0) / 1000).toFixed(1), f = join(shots, String(i).padStart(3, '0') + '.png'); grab(f); const v = [...look(f)], whole = v.slice(2, 8).every((x) => x > 45); seen++; console.log(at + ' s', v.join(' '), whole ? '' : 'NOT WHOLE ' + f); if (!whole) bad++; await wait(120);
  }
  if (!bad) console.log(`  ok whole in all ${seen} pictures`);
} catch (e) { bad = 1; console.log(e); }
await app.close(); s.close(); console.log(bad ? 'FAILED' : 'passed', shots); process.exit(bad ? 1 : 0);
