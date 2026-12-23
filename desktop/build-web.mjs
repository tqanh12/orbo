// Builds web/ for the desktop app into desktop/dist (VITE_PLATFORM=desktop switches on web/src/desktop.ts).
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
const web = resolve(import.meta.dirname, '../web'), bin = (p) => join(web, 'node_modules', p); if (!existsSync(bin('vite'))) { console.error('Run `npm ci` in web/ first.'); process.exit(1); }
for (const a of [[bin('typescript/bin/tsc'), '--noEmit'], [bin('vite/bin/vite.js'), 'build', '--outDir', resolve(import.meta.dirname, 'dist'), '--emptyOutDir']]) { const r = spawnSync(process.execPath, a, { cwd: web, stdio: 'inherit', env: { ...process.env, VITE_PLATFORM: 'desktop' } }); if (r.status) process.exit(r.status ?? 1); }
