// libmpv for the built-in player, into src-tauri/mpv/ (not in git). LGPL builds: https://github.com/zhongfly/mpv-winbuild (Windows, 104 MB), https://github.com/media-kit/libmpv-darwin-build (Mac, both chips, 49 MB)
// The first deletes builds after a month, so every release of the desktop app carries the archive too and the next build takes it from there. For a newer one change NAME, SHA256, UPSTREAM.
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
const MAC = process.platform === 'darwin';
if (process.platform === 'linux') { linux(); process.exit(0); }
const [NAME, SHA256, UPSTREAM] = MAC ? ['libmpv-libs_v0.7.3_macos-universal-video-full.tar.gz', 'f570695d8ba8534835dd4cba0b6e275579c1c22c01a9da0442748ca37e2daac1', 'https://github.com/media-kit/libmpv-darwin-build/releases/download/v0.7.3/']
  : ['mpv-dev-lgpl-x86_64-20261223-git-af4a2cd749.7z', '832335f33d41f659cd246e0497b931c7ce3c315dd6cb76718ba999bedf9c7774', 'https://github.com/zhongfly/mpv-winbuild/releases/download/2026-12-23-af4a2cd749/'];
if (!MAC && process.platform !== 'win32') { console.log('mpv: only for Windows, Mac and Linux'); process.exit(0); }
const dir = resolve(import.meta.dirname, 'src-tauri/mpv'), stamp = join(dir, 'version.txt');
if (existsSync(join(dir, MAC ? 'libmpv.dylib' : 'libmpv-2.dll')) && existsSync(stamp) && readFileSync(stamp, 'utf8') === SHA256) { console.log('mpv: already here'); process.exit(0); }
const tmp = mkdtempSync(join(tmpdir(), 'orbo-mpv-')), file = join(tmp, NAME);
const own = spawnSync('gh', ['release', 'download', 'latest-desktop', '-R', process.env.GITHUB_REPOSITORY ?? 'tqanh12/orbo', '-p', NAME, '-D', tmp], { stdio: 'inherit' });
if (own.status !== 0) { console.log('mpv: not in latest-desktop, asking its own project'); const r = await fetch(UPSTREAM + NAME); if (!r.ok) throw new Error(`mpv: ${r.status} ${UPSTREAM + NAME}`); writeFileSync(file, Buffer.from(await r.arrayBuffer())); }
const got = createHash('sha256').update(readFileSync(file)).digest('hex'); if (got !== SHA256) throw new Error('mpv: unexpected file ' + got);
mkdirSync(dir, { recursive: true });
if (MAC) execFileSync('tar', ['-xzf', file, '-C', dir, '--strip-components=1']);
else { execFileSync(join(process.env.SystemRoot, 'System32/tar.exe'), ['-xf', file, '-C', tmp, 'libmpv-2.dll']); copyFileSync(join(tmp, 'libmpv-2.dll'), join(dir, 'libmpv-2.dll')); }
copyFileSync(file, join(dir, NAME)); writeFileSync(stamp, SHA256); console.log('mpv: ready');
/** Linux: there is no ready-made LGPL build, so build-mpv-linux.sh makes one (about 6 minutes). The name carries that script's fingerprint: a changed script means a new build. */
function linux() {
  const script = resolve(import.meta.dirname, 'build-mpv-linux.sh'), key = createHash('sha256').update(readFileSync(script)).digest('hex').slice(0, 12), name = `libmpv-linux-x86_64-${key}.tar.gz`;
  const dir = resolve(import.meta.dirname, 'src-tauri/mpv'), stamp = join(dir, 'version.txt'), lib = join(dir, 'libmpv.so.2'); mkdirSync(dir, { recursive: true });
  if (existsSync(lib) && existsSync(join(dir, name)) && existsSync(stamp) && readFileSync(stamp, 'utf8') === key) { console.log('mpv: already here'); return; }
  const own = spawnSync('gh', ['release', 'download', 'latest-desktop', '-R', process.env.GITHUB_REPOSITORY ?? 'tqanh12/orbo', '-p', name, '-D', dir, '--clobber'], { stdio: 'inherit' });
  if (own.status === 0) execFileSync('tar', ['-xzf', join(dir, name), '-C', dir, 'libmpv.so.2']);
  else { console.log('mpv: not in latest-desktop, building it'); execFileSync('bash', [script, dir], { stdio: 'inherit' }); execFileSync('tar', ['-czf', join(dir, name), '-C', dir, 'libmpv.so.2']); }
  writeFileSync(stamp, key); console.log('mpv: ready');
}
