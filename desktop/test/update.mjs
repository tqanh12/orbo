// A new version, installed from inside the Linux app: test/linux.sh node test/update.mjs (build first: test/player.mjs, with VITE_DESK_BUILD=1 or more). [--shots=folder]
// APPIMAGE names a stand-in file, so what the app replaces and starts again is a small script; GitHub's answer is made up in the page.
import { createHash } from 'node:crypto';
import http from 'node:http';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { EXE, grab, openApp } from './webkit.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const O = 'http://127.0.0.1:5411', dir = mkdtempSync(join(tmpdir(), 'orbo up-')), APP = join(dir, 'Orbo linux.AppImage'), MARK = join(dir, 'started'), shots = resolve(process.argv.find((a) => a.startsWith('--shots='))?.slice(8) ?? dir); mkdirSync(shots, { recursive: true });
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), ok = (v, what) => { if (!v) throw new Error(what); console.log('  ok', what); };
const until = async (f, what, ms = 15_000) => { const end = Date.now() + ms; for (;;) { const v = await f(); if (v) { console.log('  ok', what); return v; } if (Date.now() > end) throw new Error('timeout: ' + what); await wait(100); } };
const next = Buffer.from(`#!/bin/sh\necho "$APPIMAGE" > "${MARK}"\n#`.padEnd(3_000_000, 'x')), sha = createHash('sha256').update(next).digest('hex'); writeFileSync(APP, 'old'); chmodSync(APP, 0o750);
// the new file, in slow pieces
{ const emit = http.Server.prototype.emit; http.Server.prototype.emit = function (n, q, r, ...a) { if (n !== 'request' || !q.url.startsWith('/update/')) return emit.call(this, n, q, r, ...a); r.writeHead(200, { 'content-length': next.length }); let i = 0; const go = () => { if (i >= next.length) return r.end(); r.write(next.subarray(i, i += 100_000)); setTimeout(go, 100); }; go(); return true; }; }
const s = await serve({ port: 5411 }); s.db.cur = freshDB(O); let failed = false, app, p;
const text = () => p.evaluate(() => document.querySelector('#upbox')?.innerText ?? ''), kept = () => readdirSync(dir).filter((f) => f.startsWith('.orbo')).length === 0 && readFileSync(APP, 'utf8') === 'old';
/** GitHub's answer from now on, and two hours later: the window comes to the front. */
const news = (digest, hours) => p.evaluate(([digest, hours, url]) => { const real = window.fetch0 ??= window.fetch, now = Date.now0 ??= Date.now; Date.now = () => now() + hours * 3600_000;
  window.fetch = (u, o) => (/api\.github\.com/.test(u) ? Promise.resolve(new Response(JSON.stringify({ name: 'Orbo for Linux 9.9.9', body: 'This is build 99999, built from commit abc.', assets: [{ name: 'Orbo-linux.deb', digest: 'sha256:' + 'b'.repeat(64), browser_download_url: url + 'x.deb' }, { name: 'Orbo-linux.AppImage', digest: 'sha256:' + digest, browser_download_url: url + 'Orbo-linux.AppImage' }] }))) : real(u, o)); dispatchEvent(new Event('focus')); }, [digest, hours, O + '/update/']);
try {
  app = await openApp(EXE, { APPIMAGE: APP, APPDIR: join(dir, 'mounted') }); p = app.p; await p.waitForSelector('form.card'); await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'test-only-1234'); await p.click('#go'); await p.waitForSelector('.pf[data-id=P1]');
  const call = (c, a) => p.evaluate(([c, a]) => window.__TAURI__.core.invoke(c, a).then((v) => v ?? 'done', (e) => 'refused: ' + e), [c, a]);
  ok(await call('update_how') === 'self', 'an AppImage can replace itself'); ok(/refused/.test(await call('update_get', { url: O + '/film.mp4', sha256: sha })), 'only files of a release');
  await news('a'.repeat(64), 2); await wait(1500); ok(!(await text()), 'not before a profile is open'); await p.click('.pf[data-id=P1]'); await until(async () => /9\.9\.9/.test(await text()), 'then it asks by itself'); await wait(400); grab(join(shots, 'update-1.png'));
  await p.click('#upgo'); await until(async () => /\d%/.test(await text()), 'progress'); await wait(500); grab(join(shots, 'update-2.png')); await until(async () => /did not match/.test(await text()), 'a file with another SHA-256 is refused'); grab(join(shots, 'update-3.png')); ok(kept(), 'and nothing changed');
  await p.click('#upno'); ok(!(await text()), 'Later'); await news(sha, 4); await wait(4500); ok(!(await text()), 'quiet for a day'); await news(sha, 30); await until(text, 'asks again the next day');
  await p.click('#upgo'); await until(async () => /\d%/.test(await text()), 'loading'); await p.click('#upno'); await wait(1200); ok(kept(), 'Cancel leaves everything as it was');
  await news(sha, 60); await until(text, 'once more'); await wait(300); await p.click('#upgo'); await until(() => readFileSync(APP).equals(next), 'the new version lies in its place'); ok((statSync(APP).mode & 0o777) === 0o750, 'with the same rights');
  await until(() => existsSync(MARK), 'and was started'); ok(readFileSync(MARK, 'utf8').trim() === '', 'without the old one\'s environment'); ok(await p.evaluate(() => 1).then(() => false, () => true), 'the old one has closed');
} catch (e) { failed = true; console.error(e); try { grab(join(shots, 'update-fail.png')); console.log(await text()); } catch { /* gone */ } }
await app?.close().catch(() => {}); s.close(); console.log(failed ? 'FAILED' : 'passed'); process.exit(failed ? 1 : 0);
