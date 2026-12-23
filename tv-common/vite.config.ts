import { defineConfig, loadEnv, type Plugin } from 'vite';
import { cpSync, mkdirSync, readdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { borrowLive } from '../web/live-config';

/** One build for every TV: ORBO_TV=tizen|webos picks the platform name and the output folder (tv-tizen/build, tv-webos/build). */
const TV = process.env.ORBO_TV || 'tizen';
const OUT = process.env.ORBO_OUT || resolve(__dirname, '..', 'tv-' + TV, 'build');
const WEB = resolve(__dirname, '../web');
const BUILD = new Date().toISOString().slice(5, 16).replace(/[-:T]/g, '');

/** Packaged TV apps are opened from file://, where module scripts are refused: the page loads one classic script. */
const classicScript = (): Plugin => ({
  name: 'orbo-classic-script', enforce: 'post',
  transformIndexHtml: { order: 'post', handler: (html) => html.replace(/<script type="module" crossorigin src="([^"]+)"><\/script>/, '').replace('</body>', '<script src="./app.js"></script>\n</body>').replace(/ crossorigin/g, '')
    .replace('<title>', TV === 'tizen' ? '<script src="$WEBAPIS/webapis/webapis.js"></script>\n<title>' : '<title>') },
});
/** Avatars are the web app's own files. Fonts are in fonts/: the web app's include Apple's SF Pro, which must not be in a TV package. */
const webAssets = (): Plugin => ({
  name: 'orbo-web-assets',
  closeBundle() {
    mkdirSync(resolve(OUT, 'mascots'), { recursive: true });
    for (const f of readdirSync(resolve(WEB, 'public/mascots'))) if (f !== 'm16.jpg') cpSync(resolve(WEB, 'public/mascots', f), resolve(OUT, 'mascots', f));
    cpSync(resolve(__dirname, 'fonts'), OUT, { recursive: true });
  },
});

export default defineConfig(async ({ mode }) => {
  const env = { ...loadEnv(mode, WEB, 'VITE_'), ...loadEnv(mode, __dirname, 'VITE_') };
  const define: Record<string, string> = { __TEST__: JSON.stringify(process.env.ORBO_TEST || ''), __BUILD__: JSON.stringify(BUILD), 'import.meta.env.VITE_PLATFORM': JSON.stringify(TV) };
  if (!env.VITE_SUPABASE_URL) Object.assign(env, await borrowLive());
  for (const [k, v] of Object.entries(env)) if (k.startsWith('VITE_') && k !== 'VITE_PLATFORM') define[`import.meta.env.${k}`] = JSON.stringify(v);
  return {
    base: './', define, publicDir: false as const,
    resolve: { alias: { '@web': resolve(WEB, 'src') } },
    build: {
      outDir: OUT, emptyOutDir: true, target: 'chrome68', cssTarget: 'chrome68', modulePreload: false as const, assetsInlineLimit: 0,
      rollupOptions: { output: { format: 'iife' as const, inlineDynamicImports: true, entryFileNames: 'app.js', assetFileNames: '[name][extname]' } },
    },
    plugins: [classicScript(), webAssets()],
  };
});
