// node build.mjs tizen|webos : type check, then the packaged TV build in tv-<name>/build.
import { spawnSync } from 'node:child_process';
import { cpSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
const tv = process.argv[2]; if (!['tizen', 'webos'].includes(tv)) { console.error('tizen or webos?'); process.exit(1); }
const at = (m, f) => join(dirname(createRequire(import.meta.url).resolve(m + '/package.json')), f), run = (...a) => { const r = spawnSync(process.execPath, a, { cwd: import.meta.dirname, stdio: 'inherit', env: { ...process.env, ORBO_TV: tv } }); if (r.status) process.exit(r.status ?? 1); };
run(at('typescript', 'bin/tsc'), '--noEmit'); run(at('vite', 'bin/vite.js'), 'build');
const own = resolve(import.meta.dirname, '../tv-' + tv); for (const f of tv === 'tizen' ? ['config.xml', 'icon.png'] : ['appinfo.json', 'icon.png', 'largeIcon.png', 'bg.png', 'splash.png']) cpSync(join(own, f), join(own, 'build', f));
