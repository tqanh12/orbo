// Builds web/ for the desktop app into desktop/dist (VITE_PLATFORM=desktop switches on web/src/desktop.ts).
// ORBO_TEST=http://127.0.0.1:PORT (test/run.mjs only): every service is answered by tv-common/test/server.mjs, output in desktop/dist-test.
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
const web = resolve(import.meta.dirname, '../web'), bin = (p) => join(web, 'node_modules', p), test = process.env.ORBO_TEST, out = resolve(import.meta.dirname, test ? 'dist-test' : 'dist');
if (!existsSync(bin('vite'))) { console.error('Run `npm ci` in web/ first.'); process.exit(1); }
const env = { ...process.env, VITE_PLATFORM: 'desktop', ...(test ? { VITE_SUPABASE_URL: test, VITE_SUPABASE_ANON_KEY: 'test', VITE_TMDB_KEY: 'test', VITE_WETRAKR_CLIENT_ID: 'test' } : {}) };
for (const a of [[bin('typescript/bin/tsc'), '--noEmit'], [bin('vite/bin/vite.js'), 'build', '--config', resolve(import.meta.dirname, 'vite.desktop.mjs'), '--outDir', out, '--emptyOutDir']]) { const r = spawnSync(process.execPath, a, { cwd: web, stdio: 'inherit', env }); if (r.status) process.exit(r.status ?? 1); }
// the built-in player's page
{ const r = spawnSync(process.execPath, [bin('vite/bin/vite.js'), 'build', '--config', resolve(import.meta.dirname, 'player/vite.config.ts'), '--outDir', join(out, 'player'), '--emptyOutDir'], { cwd: web, stdio: 'inherit', env }); if (r.status) process.exit(r.status ?? 1); }
// the Mac app on macOS 13.2 and older: vite.desktop.mjs
for (const d of ['assets', 'player/assets']) for (const f of readdirSync(join(out, d)).filter((f) => f.endsWith('.js'))) if (/\(\?<[=!]/.test(readFileSync(join(out, d, f), 'utf8'))) { console.error(`${d}/${f}: a regular expression with look-behind, "(?<!" or "(?<=", keeps the Mac app black on macOS 13.2 and older. Write it without, or replace it in vite.desktop.mjs.`); process.exit(1); }
if (test) {
  const hosts = /https:\/\/(cinesense\.cinesense\.workers\.dev|cinesense-eta\.vercel\.app|v3-cinemeta\.strem\.io|opensubtitles-v3\.strem\.io|api\.themoviedb\.org|image\.tmdb\.org|images\.metahub\.space|wsrv\.nl|api\.introdb\.app|api\.tiffara\.com|api\.graphql\.imdb\.com|api\.wetrakr\.com|api\.trakt\.tv|api\.simkl\.com|api\.mdblist\.com|tqanh12\.github\.io|api\.github\.com)/g;
  for (const js of [join(out, 'assets'), join(out, 'player/assets')]) for (const f of readdirSync(js).filter((f) => f.endsWith('.js'))) writeFileSync(join(js, f), readFileSync(join(js, f), 'utf8').replace(hosts, `${test}/x/$1`).replaceAll('/^http:/', '/^nohttps:/'));
  // the Mac smoke test cannot be driven from outside: the page drives itself
  if (process.env.ORBO_SELFTEST) { copyFileSync(resolve(import.meta.dirname, 'test/selftest.js'), join(out, 'selftest.js')); const h = join(out, 'index.html'); writeFileSync(h, readFileSync(h, 'utf8').replace('</body>', `<script src="/selftest.js" data-o="${test}"></script></body>`)); }
}
