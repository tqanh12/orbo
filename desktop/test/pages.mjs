// Pictures of the app's pages in a headless browser, no window on the screen: node test/pages.mjs [--no-build] [--size=1440x900] [--only=home,detail] [--shots=folder]
// The page is the desktop build with a stand-in for the native part; the account and every title are invented (tv-common/test/server.mjs).
import { spawnSync } from 'node:child_process';
import { createServer } from 'node:http';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { extname, join, resolve } from 'node:path';
import { chromium } from 'playwright-core';
import { art, freshDB, serve } from '../../tv-common/test/server.mjs';
const root = resolve(import.meta.dirname, '..'), arg = (n, d) => process.argv.find((a) => a.startsWith(`--${n}=`))?.slice(n.length + 3) ?? d;
const [W, H] = arg('size', '1440x900').split('x').map(Number), only = arg('only', '').split(',').filter(Boolean), shots = resolve(arg('shots', join(root, 'test/app/pages')));
const PORT = +arg('port', 5421), O = `http://127.0.0.1:${PORT}`, WEB = PORT + 1, dist = join(root, 'dist-test');
if (!process.argv.includes('--no-build')) { const r = spawnSync(process.execPath, [join(root, 'build-web.mjs')], { cwd: root, stdio: ['ignore', 'ignore', 'inherit'], env: { ...process.env, ORBO_TEST: O } }); if (r.status) process.exit(r.status); }
mkdirSync(shots, { recursive: true });
const s = await serve({ port: PORT, film: process.env.ORBO_FILM ?? import.meta.filename }); s.db.cur = freshDB(O); s.db.cur.profiles[0].addons[0].base = O + '/x/addon.test';
const type = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.png': 'image/png', '.json': 'application/json', '.woff2': 'font/woff2' };
const web = createServer((q, r) => { const u = decodeURIComponent(q.url.split('?')[0]), f = join(dist, u === '/' ? 'index.html' : u); if (!f.startsWith(dist) || !existsSync(f)) { r.writeHead(404).end(); return; } r.writeHead(200, { 'content-type': type[extname(f)] ?? 'application/octet-stream' }).end(readFileSync(f)); }).listen(WEB, '127.0.0.1');
const browser = await chromium.launch({ channel: process.platform === 'win32' ? 'msedge' : undefined, headless: true }), p = await browser.newPage({ viewport: { width: W, height: H } }), errors = [];
await p.addInitScript(() => { const cb = {}; window.__calls = []; window.__TAURI__ = { core: { invoke: async (c, a) => { window.__calls.push([c, a]); if (c === 'players') return [{ id: 'orbo', name: 'Orbo' }, { id: 'vlc', name: 'VLC' }]; if (c === 'take_auth') return null; if (c === 'dl_folder') return 'C:\\Users\\you\\Videos\\Orbo'; if (c === 'dl_list') { const d = (n, o) => ({ id: 'demo-000' + n, url: '', headers: {}, subs: [], file: 'x.mkv', epName: '', season: null, episode: null, auto: false, error: '', speed: 0, at: 0, size: 4.2e9, have: 4.2e9, state: 'done', ...o }), meta = (id, type, name) => ({ id, type, name, poster: `https://images.metahub.space/poster/medium/${id}/img` }), a = meta('tt9900012', 'movie', 'Northbound Lights'), b = meta('tt9910003', 'series', 'Slow Comet'); return [d(1, { meta: a, title: a.name, videoId: a.id, state: 'loading', have: 1.6e9, speed: 11e6 }), d(2, { meta: b, title: 'Slow Comet S1E1', videoId: 'tt9910003:1:1', season: 1, episode: 1, epName: 'Chapter 1' }), d(3, { meta: b, title: 'Slow Comet S1E2', videoId: 'tt9910003:1:2', season: 1, episode: 2, epName: 'Chapter 2', state: 'paused', have: 9e8 }), d(4, { meta: b, title: 'Slow Comet S1E3', videoId: 'tt9910003:1:3', season: 1, episode: 3, epName: 'Chapter 3', state: 'failed', error: 'HTTP 404', have: 0 })]; } if (c === 'fetch_api') { const ok = a.auth === 'Bearer good-key'; return new TextEncoder().encode((ok ? 200 : 403) + '\n' + JSON.stringify({ data: { email: 'tv@test.local' } })).buffer; } if (c === 'fetch_json') return (await fetch(a.url)).json(); return null; } }, event: { listen: async (n, f) => { cb[n] = f; return () => {}; } } }; });
await p.route(/images\.metahub\.space\/(background|poster)/, (r) => { const m = /tt99([01])(\d{4})/.exec(r.request().url()), b = /background/.test(r.request().url()); return m ? r.fulfill({ contentType: 'image/svg+xml', body: art(+m[2], m[1] === '1', b ? 1280 : 342, b ? 720 : 513) }) : r.continue(); });
p.on('pageerror', (e) => errors.push(e.stack ?? e.message));
const wait = (ms) => new Promise((r) => setTimeout(r, ms)), go = async (h, ms = 1500) => { await p.evaluate((x) => { location.hash = x; }, h); await wait(ms); };
const pages = {
  downloads: () => go('#/downloads', 1200), storage: () => go('#/settings/advanced', 900),
  homeMid: async () => { await go('#/home', 1500); await p.mouse.move(W / 2, H / 2); await p.mouse.wheel(0, H * 0.45); await wait(900); }, person: () => go('#/person/1', 2000),
  home: () => go('#/home', 2200), homeDown: async () => { await go('#/home', 1500); await p.mouse.move(W / 2, H / 2); await p.mouse.wheel(0, H * 0.9); await wait(900); },
  detail: () => go('#/title/movie/tt9900012', 2500), series: () => go('#/title/series/tt9910003', 2500), seriesDown: async () => { await go('#/title/series/tt9910003', 2000); await p.mouse.move(W / 2, H / 2); await p.mouse.wheel(0, H * 0.7); await wait(900); },
  search: () => go('#/search'), results: async () => { await go('#/search', 800); await p.locator('input:visible').first().fill('test'); await wait(1800); }, library: () => go('#/library'), profile: () => go('#/profile'), settings: () => go('#/settings'), playback: () => go('#/settings/playback'), content: () => go('#/settings/content'), appearance: () => go('#/settings/appearance'), addons: () => go('#/addons'), tracking: () => go('#/settings/tracking'),
  playbackDown: async () => { await go('#/settings/playback'); await p.mouse.move(W - 300, H / 2); await p.mouse.wheel(0, H * 0.8); await wait(500); }, subtitles: () => go('#/settings/subtitles'),
  debrid: async () => { await go('#/settings/debrid'); const k = p.locator('.rx.key').first(); await k.fill('good-key'); await p.locator('.btn.small').first().click(); await p.waitForFunction(() => document.querySelector('.kst').textContent.includes('tv@test.local'), null, { timeout: 5000 }); },
  popup: async () => { await go('#/settings/playback'); await p.locator('.item', { hasText: 'Player' }).first().click(); await wait(400); }, season: async () => { await p.keyboard.press('Escape'); await go('#/title/series/tt9910003', 2000); await p.locator('.gsec h3').first().click(); await wait(400); },
  hover: async () => { await p.keyboard.press('Escape'); await go('#/library'); await p.locator('.card-p').nth(1).hover(); await wait(400); }, keys: async () => { await p.mouse.move(W - 5, H - 5); await p.keyboard.press('?'); await wait(400); },
  me: async () => { await p.evaluate(() => document.querySelectorAll('.scrim').forEach((x) => x.close())); await p.click('#sme'); await wait(400); },
};
let failed = false;
try {
  await p.goto(`http://127.0.0.1:${WEB}/`); await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'test-only-1234'); await p.click('#go'); await p.click('.pf[data-id=P1]'); await p.waitForFunction(() => location.hash === '#/home'); await wait(1500);
  for (const [n, f] of Object.entries(pages)) { if (only.length && !only.includes(n)) continue; await f(); const side = await p.evaluate(() => document.documentElement.scrollWidth > innerWidth); if (side) { failed = true; console.log('  FAIL sideways scroll on', n); } await p.screenshot({ path: join(shots, `${n}-${W}.jpg`), type: 'jpeg', quality: 80 }); console.log('  ok', n); }
} catch (e) { failed = true; console.error(e); await p.screenshot({ path: join(shots, 'fail.jpg'), type: 'jpeg' }).catch(() => {}); }
if (errors.length) { failed = true; console.log('page errors:', errors); }
await browser.close(); web.close(); s.close(); process.exit(failed ? 1 : 0);
