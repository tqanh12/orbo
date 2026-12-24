// The sidebar opens and closes in one movement: icons stay where they are, the content is laid out once, nothing jumps. test/linux.sh node test/fold.mjs, after a test build. SHOTS=folder keeps pictures. Prints how even the movement is.
import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { EXE, grab, openApp } from './webkit.mjs';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const O = 'http://127.0.0.1:5411', wait = (ms) => new Promise((r) => setTimeout(r, ms)); let failed = false; const ok = (v, what) => { console.log(v ? '  ok' : '  WRONG', what); if (!v) failed = true; };
const s = await serve({ port: 5411 }); s.db.cur = freshDB(O); s.db.cur.profiles[0].addons[0].base = O + '/x/addon.test'; const app = await openApp(process.env.ORBO_EXE ?? EXE), p = app.p; p.setDefaultTimeout(15000);
const shot = (n) => { if (process.env.SHOTS) { mkdirSync(process.env.SHOTS, { recursive: true }); grab(join(process.env.SHOTS, n + '.png')); } };
/** Clicks the button and notes on every frame where things are, until they stand still (a busy machine takes its time). */
const run = () => p.evaluate(() => new Promise((done) => {
  const q = (x) => document.querySelector(x), x = (e) => e.getBoundingClientRect(), out = [], t0 = performance.now(), root = q('#dview.on') ?? q('#view'); let layouts = 0, last = 0; const ro = new ResizeObserver(() => { layouts++; }); ro.observe(root);
  const look = () => { const t = performance.now() - t0; out.push({ t: Math.round(t), side: x(q('#side')).width, icons: [...document.querySelectorAll('#side .si > svg')].map((e) => x(e).left), me: x(q('.sme img')).left, page: x(root).left, label: +getComputedStyle(q('#side .si span')).opacity }); const l = out.slice(-5), still = l.every((o) => o.side === l[0].side && o.page === l[0].page && o.label === l[0].label) && l[0].side !== out[0].side; t < 900 || (!still && t < 8000) ? requestAnimationFrame(look) : (ro.disconnect(), done({ out, layouts: layouts - 1 })); };
  q('#sfold').click(); requestAnimationFrame(look);
}));
const check = (what, { out, layouts }, side, beside = 0) => {
  const icons = new Set(out.flatMap((o) => [...o.icons, o.me + 7.5].map((v) => v.toFixed(1)))), end = out.at(-1), go = out.findIndex((o) => o.side !== out[0].side), stop = out.findIndex((o) => o.side === end.side), steps = out.slice(Math.max(1, go), stop + 1).map((o, i) => o.t - out[Math.max(1, go) + i - 1].t);
  console.log(what, `starts after ${out[go]?.t} ms, moves in ${steps.length} frames, longest ${Math.max(...steps)} ms, content laid out ${layouts}x`); console.log('   ', out.filter((_, i) => i % 3 === 0 || i === out.length - 1).map((o) => `${o.t}:${Math.round(o.side)}/${Math.round(o.page)}`).join(' '));
  ok(icons.size === 1, 'every icon stays at the same place: ' + [...icons].join()); ok(end.side === side && end.page === side + beside, `ends at ${side}: ${end.side}/${end.page}`); ok(layouts <= 1, 'the content is laid out once'); ok(end.label === (side === 72 ? 0 : 1), 'labels');
  const d = Math.sign(end.side - out[0].side); ok(out.slice(1).every((o, i) => (o.page - out[i].page) * d >= -0.5), 'the content moves one way only');
};
try {
  await p.waitForSelector('form.card'); await p.fill('[name=email]', 'tv@test.local'); await p.fill('[name=password]', 'test-only-1234'); await p.click('#go'); await p.click('.pf[data-id=P1]'); await p.waitForFunction(() => location.hash === '#/home'); await wait(3000);
  for (const h of ['#/home', '#/title/movie/tt9900012', '#/settings/playback']) { await p.evaluate((x) => { location.hash = x; }, h); await wait(1800); const n = h.split('/')[1]; shot(n + '-open'); check(n + ' close', await run(), 72, n === 'settings' ? 262 : 0); await wait(400); shot(n + '-shut'); check(n + ' open', await run(), 232, n === 'settings' ? 262 : 0); await wait(300); shot(n + '-again'); }
  await p.evaluate(() => { const b = () => document.querySelector('#sfold').click(); b(); setTimeout(b, 60); setTimeout(b, 120); }); let shut; for (let i = 0; i < 12 && !shut; i++) { await wait(900); shut = await p.evaluate(() => document.querySelector('#side').offsetWidth === 72 && document.querySelector('#setnav').getBoundingClientRect().left === 72 && !document.documentElement.classList.contains('opening') && !document.getAnimations().some((a) => a.effect?.target?.id === 'view')); } ok(shut, 'three quick clicks end collapsed');
} catch (e) { failed = true; console.log(e); }
await app.close(); s.close(); console.log(failed ? 'FAILED' : 'passed'); process.exit(failed ? 1 : 0);
