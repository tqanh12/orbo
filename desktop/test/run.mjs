// Runs the built Windows app against the mock services of tv-common/test/server.mjs: node test/run.mjs --screen [--no-build] [--shots=folder]
// ORBO_FILM = an MP4 of 45 s or more. No real account, no real title. VLC must be installed for the playback part.
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { chromium } from 'playwright-core';
import http from 'node:http';
import { testConfig } from './quiet.mjs';
import { art, freshDB, serve } from '../../tv-common/test/server.mjs';

if (!process.argv.includes('--screen')) { console.error('This test opens windows (the app, VLC) on the screen for about a minute. Say so to whoever uses the computer, then add --screen.'); process.exit(2); }
const root = resolve(import.meta.dirname, '..'), args = process.argv.slice(2), shots = args.find((a) => a.startsWith('--shots='))?.slice(8);
const PORT = 5411, CDP = 9571, O = `http://127.0.0.1:${PORT}`, EXE = join(root, 'test', 'app', 'orbo-desktop.exe'), FILM = process.env.ORBO_FILM;
if (!FILM || !existsSync(FILM)) { console.error('Set ORBO_FILM to an MP4'); process.exit(2); }
if (!args.includes('--no-build')) {
  const conf = testConfig();
  const r = spawnSync(process.execPath, [join(root, 'node_modules/@tauri-apps/cli/tauri.js'), 'build', '--no-bundle', '--config', conf], { cwd: root, stdio: 'inherit', env: { ...process.env, ORBO_TEST: O } }); if (r.status) process.exit(r.status);
  mkdirSync(join(root, 'test', 'app'), { recursive: true }); cpSync(join(root, 'src-tauri/target/release/orbo-desktop.exe'), EXE);
}
const ps = (s) => execFileSync('powershell', ['-NoProfile', '-Command', s], { encoding: 'utf8' }).trim();
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), ok = (v, what) => { if (!v) throw new Error(what); console.log('  ok', what); };
const until = async (f, what, ms = 10_000) => { const end = Date.now() + ms; for (;;) { const v = await f(); if (v) { console.log('  ok', what); return v; } if (Date.now() > end) throw new Error('timeout: ' + what); await wait(150); } };
const data = mkdtempSync(join(tmpdir(), 'orbo-desk-')), errors = [], missing = new Set(); let app, browser, p;
const start = async () => {
  app = spawn(EXE, [], { env: { ...process.env, WEBVIEW2_USER_DATA_FOLDER: data, WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: `--remote-debugging-port=${CDP}` }, stdio: 'ignore' });
  for (let i = 0; !browser?.isConnected(); i++) { try { browser = await chromium.connectOverCDP(`http://127.0.0.1:${CDP}`); } catch (e) { if (i > 40) throw e; await wait(250); } }
  p = await until(() => browser.contexts()[0]?.pages().find((x) => /tauri\.localhost/.test(x.url())), 'window with the app page'); 
  await p.route(/images\.metahub\.space\/(background|poster)/, (r) => { const m = /tt99([01])(\d{4})/.exec(r.request().url()), b = /background/.test(r.request().url()); return m ? r.fulfill({ contentType: 'image/svg+xml', headers: { 'access-control-allow-origin': '*' }, body: art(+m[2], m[1] === '1', b ? 1280 : 342, b ? 720 : 513) }) : r.continue(); });
  p.on('response', (r) => { if (r.status() >= 400) missing.add(r.status() + ' ' + r.url().slice(0, 140)); }); p.on('pageerror', (e) => errors.push(e.stack || e.message));
};
// like the X button: the window saves its place and size
const stop = async () => { ps(`(Get-Process -Id ${app.pid}).CloseMainWindow()`); await until(() => app.exitCode !== null, 'closes with the window'); await browser.close().catch(() => {}); browser = null; };
const win = (js) => ps(`Add-Type -Name W -Namespace N -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr a,int x,int y,int w,int t,uint f); [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r); [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); public struct R{public int l,t,r,b;}'; [void][N.W]::SetProcessDPIAware(); $h=(Get-Process -Id ${app.pid}).MainWindowHandle; $r=New-Object N.W+R; ${js}; [void][N.W]::GetWindowRect($h,[ref]$r); "$($r.r-$r.l)x$($r.b-$r.t)"`);
const size = (w, h) => win(`[void][N.W]::SetWindowPos($h,0,60,40,${w},${h},4)`);
const shot = async (n) => { if (shots) { mkdirSync(shots, { recursive: true }); await p.screenshot({ path: join(shots, n + '.jpg'), type: 'jpeg', quality: 88 }); } };
const noSideScroll = () => p.evaluate(() => document.documentElement.scrollWidth <= innerWidth);

const s = await serve({ port: PORT, film: FILM }); s.db.cur = freshDB(O);
// second add-on: subtitles without CORS headers, only reachable through the app's own fetch
const plain = http.createServer((q, r) => r.end(JSON.stringify({ subtitles: [{ id: 'n', lang: 'fre', url: O + '/sub/de.srt' }] }))).listen(PORT + 1, '127.0.0.1');
s.db.cur.profiles[0].addons = [{ ...s.db.cur.profiles[0].addons[0], base: O + '/x/addon.test' }, { id: 'plain', name: 'No CORS', base: `http://127.0.0.1:${PORT + 1}`, catalogs: [], provides: ['subtitles'] }];
s.db.cur.profiles[0].preferredSubs = ['en', 'vi', 'fr'];
let failed;
try {
  console.log('sign in'); await start();
  await p.waitForSelector('form.card'); await shot('01-login');
  await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'wrong-one'); await p.click('#go'); await until(async () => (await p.innerText('#err')).trim(), 'a wrong password says so');
  await p.fill('[name=password]', 'test-only-1234'); await p.click('#go'); await p.waitForSelector('.pf[data-id=P1]'); await wait(1500); await shot('02-profiles');
  await p.click('.pf[data-id=P1]'); await until(() => p.evaluate(() => location.hash === '#/home'), 'Home'); await wait(2500); await shot('03-home'); ok(await noSideScroll(), 'no sideways scroll at 1280');

  console.log('detail and play'); await p.evaluate(() => { location.hash = '#/title/movie/tt9900012'; }); 
  const play = '#dcard button:has-text("Play")';
  await p.waitForSelector(play, { timeout: 10_000 }); await wait(1200); await shot('04-detail'); if (args.includes('--log')) console.log(JSON.stringify(await p.evaluate(() => [...document.querySelectorAll('#dcard .card-p')].slice(0, 3).map((x) => x.outerHTML.slice(0, 700) + ' | ' + x.querySelector('img')?.naturalWidth)), null, 1)); ok(await p.evaluate(() => [...document.querySelectorAll('.card-p.has img.ld')].some((i) => i.closest('#dcard') && getComputedStyle(i).opacity === '1')), 'posters are visible');
  const vlcs = () => JSON.parse(ps(`ConvertTo-Json @(Get-CimInstance Win32_Process -Filter 'ParentProcessId=${app.pid}' | Where-Object Name -eq 'vlc.exe' | ForEach-Object { @{ id = $_.ProcessId; line = $_.CommandLine } })`) || '[]');
  await p.click('#dcard .gsrc'); await p.waitForSelector('.sheet [data-i="0"]'); await shot('05-sources'); await p.click('.sheet [data-i="0"]');
  await until(async () => /subtitle/i.test(await p.innerText('.sheet h3')) && (await p.$$('.sheet button')).length > 1, 'subtitle list'); await wait(800); ok(/Français \(1\)/.test(await p.innerText('.sheet')), 'add-on without CORS headers answers'); await shot('06-subtitles');
  await p.click('.sheet [data-gh]:has-text("English")'); await p.click('.sheet .gl:not([hidden]) [data-o]'); const v = await until(() => vlcs()[0], 'VLC opens', 15_000); console.log('  ' + v.line);
  ok(/film\.mp4/.test(v.line) && /--sub-file=/.test(v.line), 'VLC gets the film and the subtitle');
  const f = /--sub-file=([^"]+?\.srt)/.exec(v.line)?.[1]; ok(f && /-->/.test(readFileSync(f, 'utf8')), 'subtitle file is on disk');
  await until(() => s.db.cur.log.some((l) => /film\.mp4/.test(l)), 'VLC reads the film', 15_000); await wait(9000); ps(`Stop-Process -Id ${v.id}`);
  await until(() => p.$('#ext-no'), 'asks "finished?" when the player closes'); await wait(700); await shot('07-finished'); await p.click('#ext-no'); await p.waitForSelector('#ext-r');
  await p.evaluate(() => { const r = document.querySelector('#ext-r'); r.value = '1800'; r.dispatchEvent(new Event('input')); }); await p.click('#ext-save');
  await until(() => s.db.cur.profiles[0].history.find((h) => h.videoID === 'tt9900012' && h.position === 1800), 'place saved to the account');

  console.log('notices'); await p.evaluate(() => { location.hash = '#/home'; }); await p.waitForSelector('#sbell'); await wait(600); ok(await p.evaluate(() => { const r = document.querySelector('#sbell').getBoundingClientRect(); return r.width > 20 && r.right <= innerWidth && !!document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)?.closest('#sbell'); }), 'the bell is free to click'); await shot('08-bell');
  console.log('  ' + JSON.stringify(await p.evaluate(async () => ({ has: 'Notification' in window, now: Notification.permission, sw: !!(await navigator.serviceWorker?.getRegistration().catch(() => null)) }))));
  await p.click('#sbell'); await p.waitForSelector('.sheet h3'); await p.keyboard.press('Escape'); await p.evaluate(() => document.querySelector('.sheet')?.parentElement?.click()); await wait(500);

  console.log('window'); await p.keyboard.press('F11'); await until(() => p.evaluate(() => innerWidth === screen.width && innerHeight === screen.height), 'F11 fills the screen'); await wait(500);
  await p.keyboard.press('F11'); await until(() => p.evaluate(() => innerHeight < screen.height), 'F11 again leaves it');
  await p.evaluate(() => { location.hash = '#/home'; }); size(916, 639); await wait(900); ok(await noSideScroll(), 'no sideways scroll at 900'); await shot('08-small');
  for (const h of ['search', 'library', 'settings', 'settings/addons']) { await p.evaluate((x) => { location.hash = '#/' + x; }, h); await wait(900); ok(await noSideScroll(), h); await shot('09-' + h.replace('/', '-')); }

  console.log('second start'); const before = size(1400, 900); await wait(400);
  const second = spawn(EXE, [], { stdio: 'ignore' }); await until(() => second.exitCode !== null, 'a second start hands over to the open window');
  await p.evaluate(() => { window.__mark = 1; });
  const link = async () => { const l = spawn(EXE, ['orbo://auth?code=abc'], { stdio: 'ignore' }); await until(() => l.exitCode !== null, 'link handed over'); await wait(1200); };
  await link(); ok(await p.evaluate(() => window.__mark === 1), 'a sign-in link nobody asked for is ignored');
  await p.evaluate(() => localStorage.setItem('orbo.desk.pkce', JSON.stringify({ verifier: 'v', at: Date.now() })));
  await link(); await until(() => p.evaluate(() => window.__mark !== 1).catch(() => false), 'orbo://auth signs in and reloads');
  ok(s.db.cur.log.filter((l) => /auth\/v1\/token/.test(l)).length >= 3, 'code redeemed');

  console.log('close and reopen'); await stop(); await start(); await p.waitForSelector('.pf[data-id=P1]', { timeout: 15_000 }); ok(true, 'still signed in');
  ok(win('') === before, 'same window size: ' + win('') + ' / ' + before);
} catch (e) { failed = e; if (p) await p.screenshot({ path: join(root, 'test', 'fail.png') }).catch(() => {}); console.log(await p?.evaluate(() => [location.hash, document.body.innerText.slice(0, 600)]).catch(() => '')); }
console.log(win('')); if (args.includes('--log')) console.log([...missing], await p.evaluate(() => [...document.images].filter((i) => !i.naturalWidth).map((i) => i.src + ' ' + i.loading + ' ' + i.className).slice(0, 12)).catch(() => ''));
if (errors.length) console.log('page errors:', errors);
if (!args.includes('--keep')) { ps(`Stop-Process -Id ${app.pid} -ErrorAction SilentlyContinue`); }
s.close(); plain.close(); await browser?.close().catch(() => {});
if (failed) { console.error(failed); process.exit(1); } console.log('passed'); process.exit(0);
