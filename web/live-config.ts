const LIVE = process.env.ORBO_LIVE || 'https://orbo-tv.pages.dev';

/** Cloudflare preview builds (claude/* branches) have no env vars, so the page said "Supabase is not configured".
 *  When the build has none, borrow the PUBLIC values (Supabase URL + anon key, TMDB key, Google web client id) that the live site already ships
 *  in its own bundle. Nothing secret is copied or committed; production builds keep using their own env vars. */
export async function borrowLive(): Promise<Record<string, string>> {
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
