// The web build with what the desktop apps need in files they share with the website. Replaced while building, so web/src stays as it is.
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const web = resolve(import.meta.dirname, '../web'), { loadConfigFromFile, mergeConfig } = await import(pathToFileURL(createRequire(join(web, 'package.json')).resolve('vite')).href.replace(/index\.cjs$/, 'dist/node/index.js'));
// Mac: the page runs in the system's WebKit, which on macOS 13.2 and older (Safari below 16.4) has no look-behind in regular expressions. One of them anywhere
// and the whole file is refused: the window stays black (build-web.mjs looks for them in what was built). Same matches without it; no longer needed once addons.ts has none.
const YEAR = [String.raw`/(?<!\d)(?<!\d[.,])(19\d{2}|20\d{2})`, String.raw`/(?:^|[^\d.,]|(?:^|\D)[.,])(19\d{2}|20\d{2})`];
// Linux only (on the website a computer is a Mac or else Windows); stops the build when one of these lines has changed.
const CHANGES = process.platform !== 'linux' ? {} : {
  'supabase.ts': ["'Windows PC'", "'Linux'"],   // name in the list of signed-in devices
  'glass.ts': ['DESKTOP && /Mac/.test(navigator.userAgent)', 'DESKTOP'],   // trailers open in the browser: YouTube refuses pages without a web address (tauri://)
};
export default async (env) => {
  const own = await loadConfigFromFile(env, join(web, 'vite.config.ts')), done = new Set();
  return mergeConfig(own?.config ?? {}, { root: web, build: { cssTarget: 'safari14' }, plugins: [{ name: 'orbo-old-webkit', enforce: 'pre',
    transform(code, id) { return id.split('?')[0] === join(web, 'src/addons.ts').replaceAll('\\', '/') && code.includes(YEAR[0]) ? { code: code.replace(YEAR[0], () => YEAR[1]), map: null } : null; } }, { name: 'orbo-linux', enforce: 'pre',
    transform(code, id) { const f = id.split('?')[0], c = f.startsWith(join(web, 'src/')) && CHANGES[f.slice(join(web, 'src/').length)]; if (!c) return null; if (code.split(c[0]).length !== 2) this.error(`vite.desktop.mjs: ${c[0]} is not in ${f} exactly once`); done.add(c); return { code: code.replace(c[0], c[1]), map: null }; },
    buildEnd(e) { if (!e && done.size !== Object.keys(CHANGES).length) this.error('vite.desktop.mjs: a file to change was not built'); } }] });
};
