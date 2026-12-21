import { defineConfig, loadEnv } from 'vite';
// Build id: shown in Profile and compared with /version.json so a home-screen app resumed from the background reloads itself when a newer build is live.
const BUILD = new Date().toISOString().slice(5, 16).replace(/[-:T]/g, '');
const LIVE = process.env.ORBO_LIVE || 'https://orbo-tv.pages.dev';

/** Cloudflare preview builds (claude/* branches) have no env vars, so the page said "Supabase is not configured".
 *  When the build has none, borrow the PUBLIC values (Supabase URL + anon key, TMDB key, Google web client id) that the live site already ships
 *  in its own bundle. Nothing secret is copied or committed; production builds keep using their own env vars. */
async function borrowLive(): Promise<Record<string, string>> {
  try {
    const html = await (await fetch(LIVE + '/')).text();
    const js = html.match(/\/assets\/main-[\w-]+\.js/)?.[0]; if (!js) return {};
    // the values can sit in a shared chunk (e.g. supabase-*.js): read the entry plus every chunk the page or the entry names
    const main = await (await fetch(LIVE + js)).text();
    const names = new Set([...html.matchAll(/\/assets\/([\w-]+\.js)/g), ...main.matchAll(/["'`/]([\w-]+-[\w-]{6,}\.js)["'`]/g)].map((m) => m[1]));
    const parts = await Promise.all([...names].filter((n) => !/^(ar|de|en|es|fr|hi|id|it|ja|ko|nl|pl|pt|ru|th|tr|vi|zh)-/.test(n)).slice(0, 30).map((n) => fetch(`${LIVE}/assets/${n}`).then((r) => (r.ok ? r.text() : '')).catch(() => '')));
    const code = [main, ...parts].join('\n');
    const out: Record<string, string> = {};
    const url = code.match(/https:\/\/[a-z0-9]+\.supabase\.co/)?.[0]; if (url) out.VITE_SUPABASE_URL = url;
    const jwts = [...new Set(code.match(/eyJ[\w-]{10,}\.[\w-]{10,}\.[\w-]{10,}/g) ?? [])];
    const claims = (t: string) => { try { return JSON.parse(Buffer.from(t.split('.')[1], 'base64url').toString()); } catch { return {}; } };
    const anon = jwts.find((t) => claims(t).role === 'anon') ?? code.match(/sb_publishable_[\w-]+/)?.[0]; if (anon) out.VITE_SUPABASE_ANON_KEY = anon;
    const tmdb = jwts.find((t) => claims(t).aud && claims(t).role !== 'anon'); if (tmdb) out.VITE_TMDB_KEY = tmdb;
    else { const hex = [...new Set([...code.matchAll(/["']([a-f0-9]{32})["']/g)].map((m) => m[1]))]; if (hex.length === 1) out.VITE_TMDB_KEY = hex[0]; } // v3 key
    const g = code.match(/\d+-[a-z0-9]+\.apps\.googleusercontent\.com/)?.[0]; if (g) out.VITE_GOOGLE_WEB_CLIENT_ID = g;
    console.log('[orbo] preview build: using public config of the live site for', Object.keys(out).join(', '));
    return out;
  } catch (e) { console.warn('[orbo] could not read the live config', e); return {}; }
}

export default defineConfig(async ({ command, mode }) => {
  const env = loadEnv(mode, process.cwd(), 'VITE_');
  const define: Record<string, string> = { __BUILD__: JSON.stringify(BUILD) };
  if (command === 'build' && !env.VITE_SUPABASE_URL && !process.env.VITE_SUPABASE_URL) {
    for (const [k, v] of Object.entries(await borrowLive())) if (!env[k] && !process.env[k]) define[`import.meta.env.${k}`] = JSON.stringify(v);
  }
  return {
    define,
    build: { outDir: 'dist', target: 'es2020', rollupOptions: { input: { main: 'index.html', tv: 'tv.html' } } },
    plugins: [{ name: 'version-json', generateBundle() { this.emitFile({ type: 'asset', fileName: 'version.json', source: JSON.stringify({ build: BUILD }) }); } }],
  };
});
