// The web build with what the Linux app needs in files it shares with the website (there, a computer is a Mac or else Windows).
// Replaced while building, so web/src stays as it is; stops the build when one of these lines has changed.
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const web = resolve(import.meta.dirname, '../web'), { loadConfigFromFile, mergeConfig } = await import(pathToFileURL(createRequire(join(web, 'package.json')).resolve('vite')).href.replace(/index\.cjs$/, 'dist/node/index.js'));
const CHANGES = {
  'supabase.ts': ["'Windows PC'", "'Linux'"],   // name in the list of signed-in devices
  'glass.ts': ['DESKTOP && /Mac/.test(navigator.userAgent)', 'DESKTOP'],   // trailers open in the browser: YouTube refuses pages without a web address (tauri://)
};
export default async (env) => {
  const own = await loadConfigFromFile(env, join(web, 'vite.config.ts')), done = new Set();
  return mergeConfig(own?.config ?? {}, { root: web, plugins: [{ name: 'orbo-linux', enforce: 'pre',
    transform(code, id) { const f = id.split('?')[0], c = f.startsWith(join(web, 'src/')) && CHANGES[f.slice(join(web, 'src/').length)]; if (!c) return null; if (code.split(c[0]).length !== 2) this.error(`vite.linux.mjs: ${c[0]} is not in ${f} exactly once`); done.add(c); return { code: code.replace(c[0], c[1]), map: null }; },
    buildEnd(e) { if (!e && done.size !== Object.keys(CHANGES).length) this.error('vite.linux.mjs: a file to change was not built'); } }] });
};
