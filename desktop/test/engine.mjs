// The player's engine (player/engine.ts) against an app that answers slowly: a film opened right after closing another one must start. node test/engine.mjs (no build needed)
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const { build } = createRequire(new URL('../../web/package.json', import.meta.url))('esbuild');
const store = { name: 'store', setup(b) { b.onResolve({ filter: /^@web\/store$/ }, () => ({ path: 'store', namespace: 'store' })); b.onLoad({ filter: /.*/, namespace: 'store' }, () => ({ contents: 'export const pref = (_, d) => d;' })); } };
const out = await build({ entryPoints: [fileURLToPath(new URL('../player/engine.ts', import.meta.url))], bundle: true, format: 'esm', write: false, plugins: [store], logLevel: 'error' });

const wait = (n) => new Promise((r) => setTimeout(r, n));
let film = null, took = {}, asked = [];   // the app: one mpv, each command works on its own thread
globalThis.parent = { __TAURI__: { event: { listen: async () => () => {} }, core: { invoke: async (cmd, a) => { asked.push(cmd); await wait(took[cmd] ?? 0); if (took.fails === cmd) throw new Error('failed'); if (cmd === 'mpv_open') { film = a.url; return asked.length; } if (cmd === 'mpv_close') film = null; } } } };
const { createPlayer } = await import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].contents).toString('base64'));
const open = (url) => { const p = createPlayer(null, () => {}); p.open(url, { start: 0 }); return p; };

for (const [name, t, watched] of [['closed while it runs, the app closes slowly', { mpv_close: 80 }, 40], ['closed while it still opens', { mpv_open: 80 }, 20], ['closing fails', { mpv_close: 20, fails: 'mpv_close' }, 40]]) {
  film = null; asked = []; took = t;
  const first = open('one'); await wait(watched); first.close(); const second = open('two'); await wait(400);
  assert.equal(film, 'two', name); assert.deepEqual(asked.filter((c) => c !== 'mpv_set'), ['mpv_open', 'mpv_close', 'mpv_open'], name);
  second.close(); await wait(150); if (!t.fails) assert.equal(film, null, name); console.log('ok:', name);
}
console.log('passed');
