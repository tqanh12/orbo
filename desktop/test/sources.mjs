// External sources of the Windows app, off screen: node test/sources.mjs (build first: test/player.mjs). A made-up Jellyfin and Plex server and a real folder with a real film.
import { spawn } from 'node:child_process';
import { copyFileSync, createReadStream, mkdirSync, mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { chromium } from 'playwright-core';
import { browserArgs } from './quiet.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const root = resolve(import.meta.dirname, '..'), FILM = process.env.ORBO_FILM, PORT = 5411, SRV = 5414, CDP = 9573, O = `http://127.0.0.1:${PORT}`, DIR = join(root, 'test/app-player'), EXE = join(DIR, 'orbo-desktop.exe');
copyFileSync(join(root, 'src-tauri/target/release/orbo-desktop.exe'), EXE);
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), ok = (v, what) => { if (!v) throw new Error(what); console.log('  ok', what); };
const until = async (f, what, ms = 15_000) => { const end = Date.now() + ms; for (;;) { const v = await f(); if (v) { console.log('  ok', what); return v; } if (Date.now() > end) throw new Error('timeout: ' + what); await wait(150); } };
const s = await serve({ port: PORT, film: FILM }); s.db.cur = freshDB(O); const db = s.db.cur; Object.assign(db.profiles[0], { preferredSubs: ['en', 'vi'], history: [] }); db.profiles[0].addons[0].base = O + '/x/addon.test';
const SRT = '1\n00:00:00,000 --> 00:01:30,000\nBeside the film\n', size = statSync(FILM).size, seen = [];
const media = (id, name, type, more = {}) => ({ Id: id, Name: name, Type: type, RunTimeTicks: 6e8 * 95, Overview: 'x', MediaSources: [{ Id: 'src-' + id, Container: 'mkv,webm', MediaStreams: [{ Type: 'Subtitle', IsExternal: true, Index: 3, Language: 'eng' }, { Type: 'Subtitle', IsExternal: false, Index: 1 }] }], ...more });
const srv = createServer(async (q, r) => {
  const u = new URL(q.url, 'http://x'), p = u.pathname, json = (o, c = 200) => r.writeHead(c, { 'content-type': 'application/json' }).end(JSON.stringify(o)); let body = ''; for await (const c of q) body += c; seen.push(q.method + ' ' + p);
  const film = () => { const m = /bytes=(\d+)-(\d*)/.exec(q.headers.range ?? ''), a = m ? +m[1] : 0, b = m?.[2] ? +m[2] : size - 1; r.writeHead(m ? 206 : 200, { 'content-type': 'video/x-matroska', 'accept-ranges': 'bytes', 'content-length': b - a + 1, ...(m ? { 'content-range': `bytes ${a}-${b}/${size}` } : {}) }); createReadStream(FILM, { start: a, end: b }).pipe(r); };
  if (p.startsWith('/plex')) { // ---- Plex
    if (p === '/plex/identity') return json({}); if ((q.headers['x-plex-token'] ?? u.searchParams.get('X-Plex-Token')) !== 'px') return json({}, 401); const mc = (o) => json({ MediaContainer: o });
    const film1 = (full) => ({ ratingKey: '7', title: 'Plex Film', type: 'movie', year: 2020, duration: 6e6, Media: [{ container: 'mkv', Part: [{ key: '/library/parts/7/file.mkv', ...(full ? { Stream: [{ streamType: 3, key: '/library/streams/9', codec: 'srt', languageCode: 'eng' }] } : {}) }] }] });
    if (p === '/plex/library/sections') return mc({ Directory: [{ key: '1', title: 'Films', type: 'movie' }, { key: '2', title: 'Songs', type: 'artist' }] }); if (p === '/plex/library/sections/1/all') return mc({ Metadata: [film1(false)] }); if (p === '/plex/library/metadata/7') return mc({ Metadata: [film1(true)] });
    if (p === '/plex/library/parts/7/file.mkv') return film(); if (p === '/plex/library/streams/9') return r.end(SRT); return json({}, 404);
  }
  const auth = q.headers.authorization ?? ''; if (p === '/System/Info/Public') return json({ ServerName: 'Living room' });
  if (p === '/Users/AuthenticateByName') { const b = JSON.parse(body); return /Client="Orbo".*DeviceId="[\w-]{36}"/.test(auth) && b.Username === 'me' && b.Pw === 'test-only' ? json({ AccessToken: 'jf', User: { Id: 'U1' } }) : json({}, 401); }
  if (!auth.includes('Token="jf"') && u.searchParams.get('api_key') !== 'jf') return json({}, 401);
  if (p === '/Users/U1/Views') return json({ Items: [{ Id: 'v1', Name: 'Shows', Type: 'CollectionFolder' }, { Id: 'v2', Name: 'Films', Type: 'CollectionFolder' }] });
  if (p === '/Users/U1/Items') return json({ Items: u.searchParams.get('ParentId') === 'v1' ? [{ Id: 's1', Name: 'Home Show', Type: 'Series' }] : [media('m1', 'Home Film', 'Movie', { ProductionYear: 2021 })] });
  if (p === '/Shows/s1/Episodes') return json({ Items: [media('e1', 'One', 'Episode', { IndexNumber: 1, ParentIndexNumber: 1 }), media('e2', 'Two', 'Episode', { IndexNumber: 2, ParentIndexNumber: 1, UserData: { Played: true } }), media('e0', 'Extra', 'Episode', { IndexNumber: 1, ParentIndexNumber: 0 })] });
  if (/^\/Videos\/\w+\/stream\.mkv$/.test(p)) return film(); if (/\/Subtitles\/3\/0\/Stream\.srt$/.test(p)) return r.end(SRT); json({}, 404);
}).listen(SRV, '127.0.0.1');
const folder = mkdtempSync(join(tmpdir(), 'orbo-src-')), data = join(process.env.APPDATA, 'app.orbo.desktop.quiet'), book = join(data, 'folders.json'), web = mkdtempSync(join(tmpdir(), 'orbo-desk-'));
mkdirSync(join(folder, 'Kỳ nghỉ & 100%'), { recursive: true }); copyFileSync(FILM, join(folder, 'Kỳ nghỉ & 100%', 'Ep 2 #x.mkv')); copyFileSync(FILM, join(folder, 'Kỳ nghỉ & 100%', 'Ep 10.mkv')); writeFileSync(join(folder, 'Kỳ nghỉ & 100%', 'Ep 2 #x.en.srt'), SRT); writeFileSync(join(folder, 'notes.txt'), 'x');
mkdirSync(data, { recursive: true }); writeFileSync(book, JSON.stringify([{ id: 'f1', name: 'My films', path: folder }]));
let app, browser, p, failed = false; const errors = [], go = async (h) => { await p.evaluate((x) => { location.hash = x; }, h); await wait(900); }, names = () => p.evaluate(() => [...document.querySelectorAll('.srcpage [data-n]')].map((x) => (x.querySelector('b') ?? x.querySelector('span'))?.firstChild.textContent)), click = (t) => p.locator('.srcpage [data-n]', { hasText: t }).first().click();
const shot = (n) => p.screenshot({ path: join(root, `test/app-player/sources-${n}.png`) });
const on = () => p.evaluate(() => document.documentElement.classList.contains('playing'));
const plays = async (sub, seek) => { const g = await until(() => p.frames().find((x) => /player\/index/.test(x.url())), 'player page'); await until(() => g.evaluate(() => document.querySelector('.pl .load')?.style.display === 'none'), 'plays', 20_000); if (sub) await until(() => g.evaluate((x) => document.querySelector('.subs')?.textContent.includes(x), sub), 'subtitle shown: ' + sub);
  if (seek) { await p.mouse.move(500, 300); await p.mouse.move(520, 320); const pos = await until(() => g.evaluate(() => /\d+:\d\d/.exec(document.querySelector('.pl .tm')?.textContent ?? '')?.[0]), 'time shown'), [m, sec] = pos.split(':').map(Number); ok(m * 60 + sec >= 6, 'goes on from the place it stopped: ' + pos); } else await wait(9000); await p.keyboard.press('Escape'); await wait(400); for (let i = 0; i < 3 && (await on()); i++) { await p.keyboard.press('Escape'); await wait(500); } await until(async () => !(await on()), 'closed'); };
try {
  app = spawn(EXE, [], { env: { ...process.env, WEBVIEW2_USER_DATA_FOLDER: web, WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: `--remote-debugging-port=${CDP} ${browserArgs}` }, stdio: 'ignore' });
  for (let i = 0; ; i++) { try { browser = await chromium.connectOverCDP(`http://127.0.0.1:${CDP}`); break; } catch (e) { if (i > 60) throw e; await wait(250); } }
  p = await until(() => browser.contexts()[0]?.pages().find((x) => /tauri\.localhost/.test(x.url())), 'app page'); p.setDefaultTimeout(8000); p.on('pageerror', (e) => errors.push(e.stack || e.message));
  await p.waitForSelector('form.card'); await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'test-only-1234'); await p.evaluate(() => localStorage.setItem('orbo.volume', '0')); await p.click('#go'); await p.click('.pf[data-id=P1]'); await until(() => p.evaluate(() => location.hash === '#/home'), 'Home');
  console.log('Jellyfin'); await go('#/sources'); await p.click('[data-add=jellyfin]'); await p.fill('.sform [name=url]', `127.0.0.1:${SRV}/`); await p.fill('.sform [name=user]', 'me'); await p.fill('.sform [name=pass]', 'wrong'); await p.click('.sform .btn'); await until(() => p.evaluate(() => /username or password/i.test(document.querySelector('.serr')?.textContent ?? '')), 'a wrong password is told');
  await p.fill('.sform [name=pass]', 'test-only'); await p.click('.sform .btn'); await until(() => p.evaluate(() => document.querySelector('.srow')?.textContent.includes('Living room')), 'signed in, named by the server'); await shot('root');
  await p.click('.srow a'); await until(async () => (await names()).join() === 'Shows,Films', 'libraries'); await click('Shows'); await until(async () => (await names()).join() === 'Home Show', 'series'); await click('Home Show'); await until(async () => (await names()).join() === '1. Extra,1. One,2. Two', 'episodes by season'); await shot('episodes');
  await click('One'); await plays('Beside the film'); await until(() => p.evaluate(() => !!document.querySelector('.srcc .srcbar')), 'bar on the watched episode'); await click('One'); await plays('Beside the film', true);
  ok(!db.profiles[0].history.length && !JSON.stringify(db.profiles[0].lastLinks ?? {}).includes('api_key'), 'nothing in the account, no server address or key'); 
  console.log('Plex, with a dead first connection'); await p.evaluate((x) => { const l = JSON.parse(localStorage.getItem('orbo.ext.servers')); l.push({ id: 'px1', kind: 'plex', name: 'Attic', url: 'http://127.0.0.1:1', user: 'm', token: 'px', alts: ['http://127.0.0.1:1', x] }); localStorage.setItem('orbo.ext.servers', JSON.stringify(l)); }, `http://127.0.0.1:${SRV}/plex`); await p.reload(); await wait(2500); if (await p.$('.pf[data-id=P1]')) { await p.click('.pf[data-id=P1]'); await wait(1200); }
  await go('#/sources/s/px1'); await until(async () => (await names()).join() === 'Films', 'the other connection answers; only films and shows'); await click('Films'); await until(async () => (await names()).join() === 'Plex Film', 'films'); await click('Plex Film'); await plays('Beside the film');
  console.log('a folder'); await go('#/sources'); await p.locator('.srow a', { hasText: 'My films' }).click(); await until(async () => (await names()).join() === 'Kỳ nghỉ & 100%', 'folders and films only'); await click('Kỳ nghỉ'); await until(async () => (await names()).join() === 'Ep 2 #x,Ep 10', 'in reading order'); await click('Ep 2'); await plays('Beside the film'); await until(() => p.evaluate(() => !!document.querySelector('.srcf .srcbar')), 'bar on the watched file'); await shot('folder');
  const bad = await p.evaluate(() => Promise.all([['f1', '..'], ['f1', '../..'], ['f1', 'C:/Windows'], ['nope', '']].map(([id, path]) => window.__TAURI__.core.invoke('files_list', { id, path }).then(() => 'listed', () => 'refused')))); ok(bad.every((x) => x === 'refused'), 'only inside the picked folder');
  await go('#/sources'); await p.locator('.srow', { hasText: 'My films' }).locator('[data-rm]').click(); await p.click('#cb-yes'); await until(() => p.evaluate(() => !document.body.textContent.includes('My films')), 'folder forgotten'); ok(statSync(join(folder, 'notes.txt')).size === 1, 'files untouched');
} catch (e) { failed = true; console.error(e); await shot('fail').catch(() => {}); console.log(await names().catch(() => ''), seen.slice(-8)); }
if (errors.length) { failed = true; console.log('page errors:', errors); }
app?.kill(); await browser?.close().catch(() => {}); srv.close(); s.close(); await wait(800); rmSync(folder, { recursive: true, force: true }); rmSync(book, { force: true }); console.log(failed ? 'FAILED' : 'passed'); process.exit(failed ? 1 : 0);
