// A laptop's small screen: the first window has to lie on it whole. ORBO_SCREEN=1366x768 test/linux.sh node test/small.mjs (build first: test/player.mjs)
import { execFileSync } from 'node:child_process';
import { EXE, openApp } from './webkit.mjs';
const run = (...a) => execFileSync('xwininfo', a, { encoding: 'utf8' }), box = (t) => ['Absolute upper-left X', 'Absolute upper-left Y', 'Width', 'Height'].map((k) => +new RegExp(k + ':\\s+(-?\\d+)').exec(t)[1]);
const app = await openApp(EXE), [, , W, H] = box(run('-root')); let at = [], fits = false;
for (let i = 0; i < 30 && !fits; i++) { await new Promise((r) => setTimeout(r, 200)); try { at = box(run('-name', 'Orbo')); } catch { continue; } const [x, y, w, h] = at; fits = w >= 900 && h >= 600 && x >= 0 && y >= 0 && x + w <= W && y + h <= H; }
await app.close(); console.log(fits ? '  ok' : '  FAIL', `the window ${at} lies on a screen of ${W}x${H}`); process.exit(fits ? 0 : 1);
