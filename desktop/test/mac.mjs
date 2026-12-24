// On a Mac (GitHub Actions): opens the self-test build and follows it through the mock server. node test/mac.mjs <Orbo.app> <shots folder>
// Needs ORBO_FILM. Uses a stand-in for VLC that writes down its arguments, so no player has to be installed.
import { execFileSync, spawnSync } from 'node:child_process';
import { copyFileSync, chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { freshDB, serve } from '../../tv-common/test/server.mjs';
const [, , app, shots] = process.argv, PORT = 5411, O = `http://127.0.0.1:${PORT}`, wait = (ms) => new Promise((r) => setTimeout(r, ms));
const vlc = '/Applications/VLC.app/Contents/MacOS', seen = '/tmp/orbo-vlc-args.txt';
if (!existsSync(vlc)) { mkdirSync(vlc, { recursive: true }); writeFileSync(join(vlc, 'VLC'), `#!/bin/sh\nprintf '%s\\n' "$@" > ${seen}\nsleep 10\n`); chmodSync(join(vlc, 'VLC'), 0o755); }
mkdirSync(shots, { recursive: true }); const shot = (n) => spawnSync('screencapture', ['-x', join(shots, n + '.png')]);
const s = await serve({ port: PORT, film: process.env.ORBO_FILM }); s.db.cur = freshDB(O); const db = s.db.cur; db.profiles[0].addons[0].base = O + '/x/addon.test';
execFileSync('open', [app]); let at = 0, failed = false, done = false; const end = Date.now() + 420_000;
while (!done && !failed && Date.now() < end) {
  await wait(300);
  for (; at < db.log.length; at++) {
    const m = /^GET \/selftest\/([^/]+)\/(ok|fail)\/(.*)$/.exec(db.log[at]); if (!m) continue;
    console.log(m[2] === 'ok' ? '  ok  ' : '  FAIL', m[1], decodeURIComponent(m[3])); shot(m[1]); if (m[2] === 'fail') failed = true; if (m[1] === 'done') done = true;
    if (m[1] === 'want-link') execFileSync('open', ['orbo://auth?code=abc']);
  }
}
const a = existsSync(seen) ? readFileSync(seen, 'utf8') : ''; console.log('player arguments:\n' + a);
if (!/film\.mp4/.test(a) || !/--sub-file=/.test(a)) { console.log('  FAIL the player did not get the film and the subtitle'); failed = true; }
if (!db.log.some((l) => /POST \/auth\/v1\/token/.test(l))) failed = true;
shot('end'); if (existsSync('/tmp/orbo-mpv.log')) copyFileSync('/tmp/orbo-mpv.log', join(shots, 'orbo-mpv.log')); if (!done || failed) { spawnSync('sample', ['orbo-desktop', '2', '-file', join(shots, 'orbo-sample.txt')]); console.error('failed; last requests:', db.log.slice(-15)); process.exit(1); } console.log('passed'); process.exit(0);
