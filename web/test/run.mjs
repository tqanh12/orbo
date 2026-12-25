// Website checks in a real browser against ../tv-common/test/server.mjs (no real service is called): node test/run.mjs [--shots=folder]
// ORBO_BROWSER = msedge | chrome | empty (Playwright's own Chromium).
import { spawnSync } from 'node:child_process';
import { join, dirname, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import { tmpdir } from 'node:os';
import { serve } from '../../tv-common/test/server.mjs';
const root = resolve(import.meta.dirname, '..'), APP = join(tmpdir(), 'orbo-web-test'), PORT = 5401, o = `http://localhost:${PORT}`, shots = process.argv.find((a) => a.startsWith('--shots='))?.slice(8);
const tv = createRequire(resolve(root, '../tv-common/package.json')), { chromium } = await import(process.env.ORBO_PLAYWRIGHT || pathToFileURL(tv.resolve('playwright')).href).then((m) => m.default ?? m);
const built = spawnSync(process.execPath, [join(dirname(createRequire(join(root, 'package.json')).resolve('vite/package.json')), 'bin/vite.js'), 'build', '--logLevel', 'error', '--outDir', APP, '--emptyOutDir', '--base', '/app/'], { cwd: root, stdio: 'inherit', env: { ...process.env, VITE_SUPABASE_URL: o, VITE_SUPABASE_ANON_KEY: 'test', VITE_TMDB_KEY: 'test' } }); if (built.status) process.exit(1);
const s = await serve({ port: PORT, app: APP, opt: {} }), browser = await chromium.launch({ channel: process.env.ORBO_BROWSER || undefined, headless: true }), errors = [];
const token = JSON.stringify({ access: ['{"alg":"none"}', JSON.stringify({ exp: 4000000000 }), 'x'].map((x) => Buffer.from(x).toString('base64url')).join('.'), refresh: 'r', exp: 4000000000000, email: 'web@test.local' });
const ok = (v, what) => { if (!v) throw new Error(what); }, set = (q) => fetch(`${o}/test/opt?${q}`), state = async () => (await fetch(o + '/test/state')).json(), until = async (f, what, ms = 8000) => { const end = Date.now() + ms; for (;;) { const v = await f(); if (v) return v; if (Date.now() > end) throw new Error(what); await new Promise((r) => setTimeout(r, 100)); } };
const ctx = await browser.newContext({ viewport: { width: 430, height: 930 }, serviceWorkers: 'block', locale: 'en-US' }), p = await ctx.newPage(); p.setDefaultTimeout(8000); p.on('pageerror', (e) => errors.push(e.stack || e.message));
await ctx.route(/^https:\/\//, (r) => { const q = r.request(); return fetch(`${o}/x/${q.url().slice(8)}`, { method: q.method(), headers: { ...q.headers(), host: '' }, body: q.postData() ?? undefined }).then(async (a) => r.fulfill({ status: a.status, headers: { 'content-type': a.headers.get('content-type') ?? '', 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' }, body: Buffer.from(await a.arrayBuffer()) })).catch(() => r.abort().catch(() => {})); });
await p.addInitScript((t) => { if (!localStorage.getItem('orbo.session')) localStorage.setItem('orbo.session', t); }, token);
await p.addInitScript(() => { window.shown = []; window.Notification = class { static permission = localStorage.getItem('perm') ?? 'default'; static async requestPermission() { localStorage.setItem('perm', 'granted'); return (Notification.permission = 'granted'); } constructor(t, o) { window.shown.push(t + '|' + o.body); } close() {} }; });
const out = async () => (await state()).out, shot = (n) => shots && p.screenshot({ path: join(shots, n + '.png') });
const go = (h) => p.evaluate((x) => { location.hash = x; }, h), T = {
  /** Logins of Trakt & co. travel with the account in both directions (APP_SPEC 8.3). */
  async trackers() {
    await set('services=1'); await p.goto(o + '/app/'); await p.getByText('Alex', { exact: true }).first().click(); await p.waitForFunction(() => location.hash.startsWith('#/home'));
    await until(async () => (await state()).profiles[0].trackerSecrets?.trakt?.token === 'test-fresh', 'an expired Trakt login from the phone is renewed and goes back to the account');
    await until(async () => (await state()).profiles[0].history.some((h) => h.imdb === 'tt9900009'), 'something paused in another app is in the history');
    await p.evaluate(() => { location.hash = '#/settings/tracking'; }); await p.getByText(/Connected · tester/).waitFor(); await shot('web-tracking');
    await p.evaluate(() => { location.hash = '#/title/movie/tt9900012'; }); await p.locator('#rate').click(); await p.locator('.ratepop [data-r="3"]').click();
    const r = await until(async () => (await out()).find((x) => x[1] === 'api.trakt.tv/sync/ratings'), 'a rating goes to Trakt'); ok(JSON.parse(r[2]).movies[0].rating === 10, 'Love this! = 10'); ok((await out()).filter((x) => x[1] === 'api.trakt.tv/sync/history' && x[0] === 'POST').length === 1, 'and the film once as watched');
    await p.evaluate(() => { location.hash = '#/settings/tracking'; }); await p.locator('.trk[data-s=trakt] [data-a=off]').click(); await until(async () => !(await state()).profiles[0].trackerSecrets?.trakt, 'disconnecting removes the login from the account');
  },
  /** A new episode with a source is announced once, only after the person allowed it (APP_SPEC 8.2). */
  async notices() {
    await set('services=0&fresh=1'); await go('#/settings/notifications'); await p.locator('#nnew').waitFor(); ok(!(await p.locator('#nnew .sw.on').count()), 'off until the browser allows it'); await p.locator('#nnew').click(); await p.locator('#nnew .sw.on').waitFor(); await shot('web-notices-set');
    const seen = await until(async () => { const l = await p.evaluate(() => window.shown); return l.length ? l : null; }, 'the new episode is announced', 20000); ok(/S1E8/.test(seen[0]), 'wrong episode: ' + seen[0]); await p.locator('#nscan').click(); await p.getByText('Checked', { exact: false }).or(p.locator('#nst', { hasText: /\w/ })).first().waitFor(); await p.waitForTimeout(1500); ok((await p.evaluate(() => window.shown.length)) === 1, 'announced only once');
    await go('#/home'); await p.locator('.bell.new').waitFor(); await p.waitForTimeout(500); await shot('web-bell'); await p.locator('.bell').click(); await p.locator('.ntc').first().waitFor(); await p.waitForTimeout(500); await shot('web-notices'); ok(!(await p.locator('.bell.new').count()), 'the dot goes once read'); await p.locator('.ntc').first().click(); await p.locator('#play').waitFor();
  },
  /** Rows moved by hand: Home shows exactly that order, also when films and series stand in two blocks (APP_SPEC 4.5). */
  async rows() {
    await go('#/home'); const listed = () => p.locator('#rowlist .item').evaluateAll((l) => l.map((x) => x.querySelector('.lbl').textContent)), saved = async () => (await state()).profiles[0], on = (x) => x.homeRows.filter((r) => r.on).map((r) => r.key);
    const drag = async (from, to) => { const h = p.locator('#rowlist .item .ahandle'), a = await h.nth(from).boundingBox(), b = await h.nth(to).boundingBox(); await p.mouse.move(a.x + 5, a.y + a.height / 2); await p.mouse.down(); await p.mouse.move(b.x + 5, b.y + (to < from ? -8 : b.height + 8), { steps: 12 }); await p.waitForTimeout(150); await p.mouse.up(); await p.waitForTimeout(500); };
    await go('#/settings/catalogs'); await p.locator('#rowlist .item').first().waitFor(); const before = await listed(); const at = (w) => listed().then((l) => l.findIndex((x) => w.test(x)));
    await drag(await at(/Top 10.*Series/i), 0); await drag(await at(/Top 10.*(Movies|Films)/i), 0); const want = await listed(); ok(want.join() !== before.join(), 'the list has the new order'); ok(/Top 10/.test(want[0]) && /Top 10/.test(want[1]), 'both Top 10 rows on top: ' + want.join(' | '));
    await until(async () => (await saved()).prefs?.rowsCustom === true, 'the account knows the rows were moved by hand'); await until(async () => /^topMovies,topSeries,/.test(on(await saved()).join()), 'and has the new order');
    await go('#/home'); await p.locator('#rows .rowtitle').nth(1).waitFor(); const seen = await p.locator('#rows .rowtitle').allTextContents(); ok(/Top 10/.test(seen[0]) && /Top 10/.test(seen[1]), 'Home has the same order: ' + seen.join(' | ')); await shot('web-rows');
    await go('#/settings/catalogs'); await p.locator('#rowlist .item').first().waitFor(); ok((await listed()).join() === want.join(), 'and Settings still lists it');
    // an order from before the rowsCustom flag: it differs from the default one, so it was made by hand and stays; the untouched default list is put in the default order
    const rows = (await saved()).homeRows, swapped = [rows.find((r) => r.key === 'topSeries'), rows.find((r) => r.key === 'topMovies'), ...rows.filter((r) => !/^top/.test(r.key))];
    const old = async (homeRows) => { await p.goto(o + '/test/state'); const x = structuredClone(await saved()); x.homeRows = homeRows; delete x.prefs.rowsCustom; x.history = []; await fetch(o + '/rest/v1/profiles', { method: 'POST', body: JSON.stringify([{ id: x.id.toLowerCase(), data: x }]) }); await p.goto(o + '/app/#/settings/catalogs'); await p.locator('#rowlist .item').first().waitFor(); await p.waitForTimeout(500); return listed(); };
    const kept = await old(swapped); ok(/Top 10.*Series/i.test(kept[0]) && /Top 10/.test(kept[1]), 'an older order made by hand stays: ' + kept.join(' | '));
    const fresh = await old([{ key: 'continue', on: true }, { key: 'topMovies', on: true }, { key: 'topSeries', on: true }]); ok(!/Top 10/.test(fresh[1]), 'a new list gets the default order: ' + fresh.join(' | ')); ok(/Empty for now/.test(fresh[0]), 'an empty row says why Home leaves it out');
  },
  /** IMDb switched off: no score on the big picture of Home either (Cane 25/12). */
  async imdb() {
    const n = () => p.locator('.ghero .imdb').count();
    await go('#/home'); await p.waitForSelector('.ghero .gmeta'); await until(async () => (await n()) > 0, 'the score is on the big picture');
    await go('#/settings/appearance'); await p.locator('[data-rt=imdb]').click(); await go('#/home'); await p.waitForSelector('.ghero .gmeta'); await until(async () => (await n()) === 0, 'switched off: no score on the big picture'); await shot('imdb-off');
    await until(async () => (await state()).profiles[0].prefs?.rate_imdb === false, 'the switch goes to the account');
    await go('#/settings/appearance'); await p.locator('[data-rt=imdb]').click(); await go('#/home'); await until(async () => (await n()) > 0, 'and back on');
  },
  /** Title page > actor > a film of theirs, back again; company page; reviews (APP_SPEC 5.4, 5.5). */
  async people() {
    await go('#/home'); await go('#/title/movie/tt9900014'); await p.getByText('Some doors open twice.').waitFor(); const rv = p.locator('[data-row=rev] .grev'); await rv.first().scrollIntoViewIfNeeded(); await shot('web-title'); ok((await rv.count()) === 2, 'two reviews'); await rv.first().click(); await p.locator('.sheet .grev.open').waitFor(); await p.mouse.click(10, 10);
    await p.locator('.gperson', { hasText: 'Ada Vale' }).click(); await p.locator('.ppbio').waitFor(); await p.locator('.ppgrid .card-p').first().waitFor(); await p.locator('.spin').waitFor({ state: 'detached' }); await shot('web-person'); ok((await p.locator('.ppk .card-p, .ppgrid .card-p').count()) === 20, 'every acting role once, none as themselves'); ok(/16 .*6 /.test(await p.locator('.pphead small').innerText()), 'numbers of films and series');
    await p.locator('.ppmore').click(); await p.locator('.ppbio.open').waitFor(); await p.locator('.ppk .card-p').first().click(); await p.locator('#play').waitFor(); await p.goBack(); await p.locator('.ppbio').waitFor(); await p.locator('#bk').click(); await p.locator('#play').waitFor();
    await p.locator('.gcomp').click(); await p.getByRole('heading', { name: 'Lantern Works' }).waitFor(); await p.locator('.ppk').first().waitFor(); await shot('web-company');
    await p.setViewportSize({ width: 1440, height: 900 }); await go('#/person/5'); await p.locator('.ppgrid .card-p').first().waitFor(); await p.waitForTimeout(400); await shot('web-person-wide'); await go('#/home'); await p.waitForTimeout(700); await shot('web-home-wide'); await p.setViewportSize({ width: 430, height: 930 });
  },
};
let bad = 0; for (const [n, f] of Object.entries(T)) { errors.length = 0; try { await f(); ok(!errors.length, 'script errors: ' + errors.join('\n')); console.log('ok   ', n); } catch (e) { bad++; console.log('FAIL ', n, String(e.message).slice(0, 900)); await p.screenshot({ path: join(tmpdir(), `orbo-web-fail-${n}.png`) }); } }
await browser.close(); s.close(); process.exit(bad ? 1 : 0);
