// The Linux app on a real desktop (WSL, a PC), against the fake services: signs in, plays a film, measures time and sound, and holds each picture for a look. ORBO_FILM=film.mkv [VOL=30] node test/real.mjs, after a test build (ORBO_TEST).
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { EXE, openApp } from './webkit.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const O = 'http://127.0.0.1:5411', wait = (ms) => new Promise((r) => setTimeout(r, ms)), say = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);
rmSync('/tmp/orbo-mpv.log', { force: true }); const s = await serve({ port: 5411, film: process.env.ORBO_FILM }); s.db.cur = freshDB(O); const db = s.db.cur; Object.assign(db.profiles[0], { preferredSubs: ['en', 'vi'], history: [] }); db.profiles[0].addons[0].base = O + '/x/addon.test';
const app = await openApp(EXE, { XDG_DATA_HOME: mkdtempSync(join(tmpdir(), 'orbo-real-')) }), p = app.p; let bad = 0; const errs = []; p.on('pageerror', (e) => errs.push(e.message)); p.setDefaultTimeout(15000);
try {
  await p.waitForSelector('form.card'); await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'test-only-1234'); await p.evaluate((v) => localStorage.setItem('orbo.volume', v), process.env.VOL ?? '30'); await p.click('#go'); await p.click('.pf[data-id=P1]'); await p.waitForFunction(() => location.hash === '#/home'); say('HOME-ON-SCREEN (8 s)'); await wait(8000);
  await p.evaluate(() => { location.hash = '#/title/movie/tt9900012'; }); await p.waitForSelector('#dcard button:has-text("Play")'); say('TITLE-ON-SCREEN (4 s)'); await wait(4000); await p.click('#dcard button:has-text("Play")');
  let f; for (let i = 0; i < 150 && !f; i++) { const x = p.frames()[1]; if (await x.evaluate(() => document.querySelector('.pl .load')?.style.display === 'none').catch(() => false)) f = x; else await wait(100); } if (!f) throw new Error('film did not start');
  const pos = () => f.evaluate(() => document.querySelector('.pl .tm')?.textContent); say('FILM-ON-SCREEN (20 s)');
  await wait(4000); const rec = spawnSync('timeout', ['3', 'parec', '-d', '@DEFAULT_MONITOR@', '--format=s16le', '--rate=48000', '--channels=2'], { maxBuffer: 1 << 26 }).stdout; let sum = 0; for (let i = 0; i + 1 < rec.length; i += 2) sum += (rec.readInt16LE(i) / 32768) ** 2;
  say('sound at the output: bytes', rec.length, 'rms', Math.sqrt(sum / (rec.length / 2)).toFixed(4)); try { say(execFileSync('pactl', ['list', 'sink-inputs'], { encoding: 'utf8' }).split('\n').filter((l) => /State|Corked|Mute|Volume:|Sample Spec|application.name/.test(l)).join(' |')); } catch (e) { say('pactl', e.message); }
  await wait(9000); say('subtitle:', await f.evaluate(() => document.querySelector('.pl .subs')?.innerText));
  const n = await f.evaluate(() => new Promise((r) => { let n = 0; const t = performance.now(), k = () => { n++; performance.now() - t < 2000 ? requestAnimationFrame(k) : r(n / 2); }; requestAnimationFrame(k); })); say('page frames per second', n);
  await p.keyboard.press('ArrowUp'); await wait(400); { const a = await pos(), t = Date.now(); await wait(2000); say('film time', a, '->', await pos(), 'in', ((Date.now() - t) / 1000).toFixed(1), 's'); } await f.click('.pl .ib .i:nth-child(3)').catch((e) => say('popup:', e.message)); say('SUBTITLE-POPUP-ON-SCREEN (5 s)'); await wait(5000); await p.keyboard.press('Escape');
  await p.keyboard.press('F11'); await wait(1500); say('full screen', await p.evaluate(() => [innerWidth, innerHeight, screen.width, screen.height, devicePixelRatio].join())); say('FULLSCREEN (4 s)'); await wait(4000); await p.keyboard.press('F11'); await wait(1000);
} catch (e) { bad = 1; console.log(e); }
say('page errors', errs); await app.close(); s.close();
say('mpv:', readFileSync('/tmp/orbo-mpv.log', 'utf8').split('\n').filter((l) => /GL_VENDOR|GL_RENDERER|Using hardware|hwdec|\bAO:|VO:|rror|underrun|dropp|out of sync/i.test(l)).slice(0, 40).join('\n')); process.exit(bad);
