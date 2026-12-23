// Windows: libmpv for the built-in player, into src-tauri/mpv/ (not in git, 104 MB). The build is LGPL: https://github.com/zhongfly/mpv-winbuild
// That project deletes builds after a month, so every release of the desktop app carries the archive too and the next build takes it from there. For a newer one change NAME, SHA256, UPSTREAM.
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
const NAME = 'mpv-dev-lgpl-x86_64-20261223-git-af4a2cd749.7z', SHA256 = '832335f33d41f659cd246e0497b931c7ce3c315dd6cb76718ba999bedf9c7774', UPSTREAM = 'https://github.com/zhongfly/mpv-winbuild/releases/download/2026-12-23-af4a2cd749/' + NAME;
if (process.platform !== 'win32') { console.log('mpv: only needed on Windows'); process.exit(0); }
const dir = resolve(import.meta.dirname, 'src-tauri/mpv'), stamp = join(dir, 'version.txt');
if (existsSync(join(dir, 'libmpv-2.dll')) && existsSync(stamp) && readFileSync(stamp, 'utf8') === SHA256) { console.log('mpv: already here'); process.exit(0); }
const tmp = mkdtempSync(join(tmpdir(), 'orbo-mpv-')), file = join(tmp, NAME);
const own = spawnSync('gh', ['release', 'download', 'latest-desktop', '-R', process.env.GITHUB_REPOSITORY ?? 'tqanh12/orbo', '-p', NAME, '-D', tmp], { stdio: 'inherit' });
if (own.status !== 0) { console.log('mpv: not in latest-desktop, asking its own project'); const r = await fetch(UPSTREAM); if (!r.ok) throw new Error(`mpv: ${r.status} ${UPSTREAM}`); writeFileSync(file, Buffer.from(await r.arrayBuffer())); }
const got = createHash('sha256').update(readFileSync(file)).digest('hex'); if (got !== SHA256) throw new Error('mpv: unexpected file ' + got);
execFileSync(join(process.env.SystemRoot, 'System32/tar.exe'), ['-xf', file, '-C', tmp, 'libmpv-2.dll']);
mkdirSync(dir, { recursive: true }); copyFileSync(join(tmp, 'libmpv-2.dll'), join(dir, 'libmpv-2.dll')); copyFileSync(file, join(dir, NAME)); writeFileSync(stamp, SHA256); console.log('mpv: ready');
