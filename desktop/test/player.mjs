// The built-in player of the Windows app, against the mock services: node test/player.mjs [--no-build] [--series] [--screen]
// Without --screen the window stays outside the screen and what only the screen can show (film visible, full screen) is skipped. [--shots=folder] [--keep]
// ORBO_FILM = an MKV of 45 s or more with several sound and subtitle tracks (test5.mkv of the Matroska test files, CC BY). MPV_DLL = libmpv-2.dll.
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { chromium } from 'playwright-core';
import { browserArgs, onScreen, testConfig } from './quiet.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const root = resolve(import.meta.dirname, '..'), args = process.argv.slice(2), shots = resolve(args.find((a) => a.startsWith('--shots='))?.slice(8) ?? join(root, 'test/app-player/shots'));
const PORT = 5411, CDP = 9572, O = `http://127.0.0.1:${PORT}`, DIR = join(root, 'test/app-player'), EXE = join(DIR, 'orbo-desktop.exe'), FILM = process.env.ORBO_FILM, DLL = process.env.MPV_DLL ?? join(root, 'src-tauri/mpv/libmpv-2.dll');
if (!FILM || !existsSync(FILM) || !existsSync(DLL)) { console.error('Set ORBO_FILM to an MKV and MPV_DLL to libmpv-2.dll'); process.exit(2); }
mkdirSync(shots, { recursive: true });
if (!args.includes('--no-build')) {
  const conf = testConfig();
  const r = spawnSync(process.execPath, [join(root, 'node_modules/@tauri-apps/cli/tauri.js'), 'build', '--no-bundle', '--config', conf], { cwd: root, stdio: 'inherit', env: { ...process.env, ORBO_TEST: O } }); if (r.status) process.exit(r.status);
}
copyFileSync(join(root, 'src-tauri/target/release/orbo-desktop.exe'), EXE); if (!existsSync(join(DIR, 'libmpv-2.dll'))) copyFileSync(DLL, join(DIR, 'libmpv-2.dll'));
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), ok = (v, what) => { if (!v) throw new Error(what); console.log('  ok', what); };
const until = async (f, what, ms = 10_000) => { const end = Date.now() + ms; for (;;) { const v = await f(); if (v) { console.log('  ok', what); return v; } if (Date.now() > end) throw new Error('timeout: ' + what); await wait(150); } };
const s = await serve({ port: PORT, film: FILM }); s.db.cur = freshDB(O); const db = s.db.cur; db.profiles[0].addons[0].base = O + '/x/addon.test'; db.profiles[0].preferredSubs = ['en', 'vi']; db.profiles[0].history = [];
const app = spawn(EXE, [], { env: { ...process.env, WEBVIEW2_USER_DATA_FOLDER: mkdtempSync(join(tmpdir(), 'orbo-desk-')), WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: `--remote-debugging-port=${CDP} ${browserArgs}` }, stdio: 'ignore' });
let browser, p, f, failed; const errors = [];
/** The film lies under the page, so only a picture of the screen shows both: returns average brightness, saves the picture. */
const screen = (n) => { if (!onScreen) return 99; const o = execFileSync('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', join(root, 'test/screen.ps1'), '-id', app.pid, '-out', join(shots, n + '.png')], { encoding: 'utf8' }); if (args.includes('--log')) console.log(o); return +/brightness (\d+)/.exec(o)[1]; };
const st = () => f.evaluate(() => ({ load: document.querySelector('.pl .load')?.style.display, time: document.querySelector('.pl .tm')?.textContent, sub: document.querySelector('.pl .subs')?.innerText, ctl: !!document.querySelector('.pl.c'), pl: !!document.querySelector('.pl') }));
const secs = async () => { const m = /^(?:(\d+):)?(\d+):(\d+)/.exec((await st()).time ?? ''); return m ? +(m[1] ?? 0) * 3600 + +m[2] * 60 + +m[3] : -1; };
const key = async (k, n = 1) => { for (let i = 0; i < n; i++) { await p.keyboard.press(k); await wait(120); } };
const play = async (i) => { await p.waitForSelector('#dcard button:has-text("Play"), #dcard button:has-text("Resume")', { timeout: 10_000 }); if (i === undefined) await p.click('#dcard button:has-text("Play"), #dcard button:has-text("Resume")'); else { await p.click('#dcard .gsrc'); await p.click(`.sheet [data-i="${i}"]`); } f = await until(() => p.frames().find((x) => /player\/index/.test(x.url())), 'player page opens'); await until(async () => (await st()).pl && (await st()).load === 'none', 'film starts', 20_000); };
try {
  for (let i = 0; !browser; i++) { try { browser = await chromium.connectOverCDP(`http://127.0.0.1:${CDP}`); } catch (e) { if (i > 40) throw e; await wait(250); } }
  p = await until(() => browser.contexts()[0]?.pages().find((x) => /tauri\.localhost/.test(x.url())), 'app page'); p.on('pageerror', (e) => errors.push(e.stack || e.message)); p.on('console', (m) => { if (m.type() !== 'log' && !/404|inline event handler/.test(m.text())) errors.push(m.text().slice(0, 300)); });
  p.setDefaultTimeout(8000); p.context().setDefaultTimeout(8000);
  await p.waitForSelector('form.card'); await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'test-only-1234'); await p.evaluate((v) => localStorage.setItem('orbo.volume', v), onScreen ? '100' : '0'); await p.click('#go'); await p.click('.pf[data-id=P1]'); await until(() => p.evaluate(() => location.hash === '#/home'), 'Home');
  const gone = () => p.evaluate(() => !document.documentElement.classList.contains('playing'));
  const at = async (q, x = 0.5) => { const r = await (await f.$(q)).boundingBox(); await p.mouse.move(r.x + r.width * x, r.y + r.height / 2, { steps: 3 }); return [r.x + r.width * x, r.y + r.height / 2]; };
  if (!args.includes('--series')) {
  await p.evaluate(() => { location.hash = '#/settings/playback'; }); const row = (x) => p.locator('#view .item', { hasText: x }).first(); await row('Mix audio down').waitFor(); ok((await row('Player').locator('select').inputValue()) === 'orbo', 'Orbo is the player'); await row('Mix audio down').click(); await until(() => db.profiles[0].prefs?.downmixStereo === true, 'player settings are saved'); await row('Reuse last link').click(); await p.evaluate(() => { location.hash = '#/settings/subtitles'; }); await row('Outline').click(); await row('Shadow').click(); await until(() => db.profiles[0].prefs?.sub_shadow === false && db.profiles[0].stream?.reuseLast === true, 'and the subtitle look and the source rules'); await p.evaluate(() => { location.hash = '#/home'; }); await wait(1200);
  await p.evaluate(() => { location.hash = '#/title/movie/tt9900012'; }); await play();   // Play picks the best source by itself
  await wait(1500); ok(!(await st()).ctl, 'starts without controls'); await until(async () => (await st()).sub, 'subtitle appears', 15_000); ok(await f.evaluate(() => getComputedStyle(document.querySelector('.pl .subs span.q')).textShadow) === 'none', 'drawn with the chosen look');
  await key('ArrowUp'); await until(async () => (await st()).ctl, 'controls open'); await wait(300);
  const a = await secs(); await key('Escape'); ok(!(await st()).ctl && (await st()).pl, 'Esc closes the controls first'); await key('ArrowRight', 2); await wait(1200); if (onScreen) ok(screen('1-film') > 25, 'the film is visible under the page'); await key('ArrowUp'); await wait(300); const b = await secs(); ok(b >= a + 18, `▶ jumps: ${a} -> ${b}`); screen('2-controls');
  await key('Space'); await wait(600); const c = await secs(); await wait(1200); ok(await secs() === c, 'space pauses'); await key('Space'); await wait(700); ok(await secs() >= c, 'and plays on');

  console.log('mouse'); 
  await p.mouse.move(500, 300, { steps: 4 }); await until(async () => (await st()).ctl, 'moving the mouse shows the controls'); await p.mouse.click(...await at('.pl .seek .ln', 0.25)); await wait(900); const d = await secs(); ok(d >= 11 && d <= 14, 'a click on the bar seeks: ' + d);
  { const [x, y] = await at('.pl .seek .ln', 0.3); await p.mouse.down(); await p.mouse.move(x + 200, y - 60, { steps: 12 }); await p.mouse.move(x - 60, y, { steps: 12 }); await p.mouse.up(); await wait(900); const v = await secs(); ok(v >= 10 && v <= 13, 'the bar can be dragged: ' + v); await wait(1300); await p.mouse.move(x, y - 90, { steps: 2 }); ok(await secs() > v, 'and the film plays on'); }
  await p.mouse.click(600, 350); await wait(700); await p.mouse.move(610, 360, { steps: 3 }); await wait(300); const g = await secs(); await wait(1400); await p.mouse.move(600, 350, { steps: 3 }); await wait(300); ok(await secs() === g, 'a click on the film pauses'); await p.mouse.click(600, 350); await wait(1800); await p.mouse.move(610, 360, { steps: 3 }); await wait(300); ok(await secs() > g, 'and another plays on');
  if (onScreen) { await p.mouse.dblclick(600, 350); await until(() => p.evaluate(() => innerWidth === screen.width), 'double click = full screen'); await wait(700); ok(screen('3-full') > 25, 'film fills the screen'); await key('Escape'); await until(() => p.evaluate(() => innerHeight < screen.height), 'Esc leaves full screen'); ok((await st()).pl, 'and the film stays'); }
  await p.mouse.wheel(0, onScreen ? 100 : -100); await until(() => f.evaluate(() => /^(95|5)$/.test(localStorage.getItem('orbo.volume'))), 'wheel = volume');

  console.log('panels'); await wait(400); await p.mouse.move(520, 320, { steps: 4 }); await wait(300); await p.mouse.click(...await at('.pl .ib .i:nth-child(3)')); await f.waitForSelector('.subp'); await wait(500); const langs = await f.innerText('.subp'); screen('4-subtitles'); ok(/Built-in|English/.test(langs), 'subtitle panel'); console.log('  ' + langs.replace(/\s+/g, ' ').slice(0, 260));
  await f.click('.subp .pr:has-text("Deutsch")'); await f.click('.subp .co.m .pr:has-text("Built-in")'); await key('Escape'); await p.mouse.move(530, 330, { steps: 4 }); await p.mouse.click(...await at('.pl .seek .ln', 0.5)); await until(async () => { const x = (await st()).sub; return x && !/line/.test(x); }, 'a subtitle track inside the file is drawn by Orbo', 20_000); console.log('  ' + (await st()).sub); screen('5-embedded');
  await key('ArrowUp'); await p.mouse.click(...await at('.pl .ib .i:nth-child(4)')); await f.waitForSelector('.panel .pr'); const au = await f.innerText('.panel'); console.log('  sound: ' + au.replace(/\s+/g, ' ')); screen('6-sound'); ok((await f.$$('.panel .pr')).length >= 2, 'sound tracks listed'); await f.click('.panel .pr >> nth=1'); await wait(800);

  console.log('leave'); await p.mouse.move(540, 330, { steps: 4 }); await p.mouse.click(...await at('.pl .seek .ln', 0.4)); await wait(700); await p.mouse.click(...await at('.dk .bk')); await until(gone, 'back arrow closes the film'); await wait(1500); if (onScreen) ok(screen('7-back') > 5, 'the app is back');
  const hist = db.profiles[0].history.find((x) => x.videoID === 'tt9900012'); ok(hist?.position > 5 && Math.abs(hist.duration - 46.6) < 2, 'place saved: ' + JSON.stringify([hist?.position, hist?.duration]));
  const asked = db.log.filter((l) => /\/stream\//.test(l)).length; await play(); ok(db.log.filter((l) => /\/stream\//.test(l)).length === asked, 'the link that worked is used again'); await key('Escape', 2); await until(gone, 'closed'); await wait(600);
  await play(1); await key('ArrowUp'); await wait(400); ok(await secs() >= Math.floor(hist.position) - 1, 'opens again where it stopped'); await key('Escape', 2); await until(gone, 'Esc closes the film');

  }
  console.log('series, a source that fails, next episode'); db.opt.badFirst = true; await p.evaluate(() => { location.hash = '#/title/series/tt9910012'; }); await p.waitForSelector('#dcard button:has-text("Play")'); await wait(800);  await p.locator('[data-v$=":1:1"]').first().click(); f = await until(() => p.frames().find((x) => /player\/index/.test(x.url())), 'player page');
  await until(async () => (await st()).pl && (await st()).load === 'none', 'a broken source is replaced by the next one', 25_000); ok(db.log.some((l) => /broken\.mp4/.test(l)), 'the broken one was tried'); db.opt.badFirst = false;
  await key('ArrowUp'); await wait(300); const t1 = await f.innerText('.pl .st'); await p.mouse.click(...await at('.pl .ib .i:nth-child(2)')); await until(async () => { const x = await st(); return x.load === 'none' && await f.evaluate(() => document.querySelector('.pl .st').textContent) !== t1; }, 'next episode', 20_000); await key('ArrowUp'); await wait(400); const t2 = await f.innerText('.pl .st'); console.log('  ' + t1 + ' -> ' + t2); ok(/S1 E2/.test(t2), 'it is episode 2');
  const [ex] = JSON.parse(execFileSync('powershell', ['-NoProfile', '-Command', `Add-Type -Name W -Namespace N -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr a,int x,int y,int w,int t,uint f);'; [void][N.W]::SetWindowPos((Get-Process -Id ${app.pid}).MainWindowHandle,0,${onScreen ? '60,40' : '-6000,100'},940,860,0x14); '[1]'`], { encoding: 'utf8' })); await wait(900); await p.mouse.move(400, 300, { steps: 3 }); await wait(400);
  ok(ex && await f.evaluate(() => { const r = document.querySelector('.pl .ib').getBoundingClientRect(), t = document.querySelector('.dk .db:last-child').getBoundingClientRect(); return r.bottom <= innerHeight && r.bottom > innerHeight * 0.8 && r.right <= innerWidth && t.right <= innerWidth; }), 'controls fit a tall window'); screen('8-tall');
  await key('ArrowUp'); await p.mouse.click(...await at('.pl .ib .i:nth-child(8)')); await f.waitForSelector('.panel .epr'); screen('9-episodes'); await key('Escape', 3); await until(gone, 'closed'); await wait(600);
  const s1 = db.profiles[0].history.find((x) => x.videoID.endsWith(':1:1')); ok(s1, 'episode 1 is in the history: ' + JSON.stringify([s1?.position, s1?.completed])); ok(db.profiles[0].seriesPicks && Object.keys(db.profiles[0].seriesPicks).length, 'source remembered for the series');
  if (onScreen) { const left = execFileSync('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', join(root, 'test/screen.ps1'), '-id', app.pid, '-out', join(shots, '10-end.png')], { encoding: 'utf8' }); ok(!/^\s*mpv /m.test(left), 'nothing of the player is left in the window'); }
} catch (e) { failed = e; try { screen('fail'); console.log(await st()); } catch { /* gone */ } }
if (errors.length) console.log('page errors:', errors.slice(0, 8)); if (!args.includes('--keep')) { try { process.kill(app.pid); } catch { /* closed */ } } s.close(); await browser?.close().catch(() => {});
if (failed) { console.error(failed); process.exit(1); } console.log('passed'); process.exit(0);
