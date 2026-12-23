// Makes Orbo-tizen.wgt from tv-tizen/build. Without a signing profile the file is an unsigned zip: a TV or the emulator only
// installs it after signing (tv-tizen/README.md). node pack.mjs [--sign PROFILE] [--out FILE]
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync, mkdirSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { crc32, deflateRawSync } from 'node:zlib';
const here = import.meta.dirname, arg = (n) => { const i = process.argv.indexOf(n); return i > 0 ? process.argv[i + 1] : null; }, out = resolve(arg('--out') ?? join(here, 'Orbo-tizen.wgt')), sign = arg('--sign'), build = join(here, 'build');
if (!existsSync(join(build, 'index.html'))) { console.error('Run `npm run build:tizen` in tv-common first.'); process.exit(1); }
for (const f of ['config.xml', 'icon.png']) cpSync(join(here, f), join(build, f));
export function zip(dir) {
  const files = []; const walk = (d) => { for (const n of readdirSync(d).sort()) { const p = join(d, n); statSync(p).isDirectory() ? walk(p) : files.push(p); } }; walk(dir); const parts = [], cen = []; let at = 0;
  for (const p of files) {
    const name = Buffer.from(relative(dir, p).replace(/\\/g, '/')), raw = readFileSync(p), z = deflateRawSync(raw, { level: 9 }), h = Buffer.alloc(30); h.writeUInt32LE(0x04034b50, 0); h.writeUInt16LE(20, 4); h.writeUInt16LE(0x800, 6); h.writeUInt16LE(8, 8); h.writeUInt32LE(0x5b970000, 10); h.writeUInt32LE(crc32(raw), 14); h.writeUInt32LE(z.length, 18); h.writeUInt32LE(raw.length, 22); h.writeUInt16LE(name.length, 26);
    const c = Buffer.alloc(46); c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(20, 4); h.copy(c, 6, 4, 30); c.writeUInt32LE(at, 42); parts.push(h, name, z); cen.push(c, name); at += 30 + name.length + z.length;
  }
  const dirBuf = Buffer.concat(cen), e = Buffer.alloc(22); e.writeUInt32LE(0x06054b50, 0); e.writeUInt16LE(files.length, 8); e.writeUInt16LE(files.length, 10); e.writeUInt32LE(dirBuf.length, 12); e.writeUInt32LE(at, 16); return Buffer.concat([...parts, dirBuf, e]);
}
rmSync(out, { force: true }); writeFileSync(out, zip(build)); console.log(`${out}  ${(statSync(out).size / 1e6).toFixed(1)} MB${sign ? '' : '  (unsigned)'}`);
if (sign) {
  const tz = process.env.TIZEN_TZ || 'C:/tizen-studio/tools/tizen-core/tz.exe', done = join(here, 'signed'); mkdirSync(done, { recursive: true });
  const r = spawnSync(tz, ['pack', '-t', 'wgt', '-s', sign, '-b', out, '-o', join(done, 'Orbo-tizen.wgt')], { stdio: 'inherit' }); process.exit(r.status ?? 1);
}
