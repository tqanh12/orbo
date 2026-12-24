/** Build-time config. On Cloudflare Pages set VITE_SUPABASE_URL, VITE_SUPABASE_ANON_KEY (public by design) and optionally VITE_TMDB_KEY. */
export const SUPABASE_URL: string = String(import.meta.env.VITE_SUPABASE_URL ?? '').trim().replace(/\/+$/, '');
export const SUPABASE_ANON: string = String(import.meta.env.VITE_SUPABASE_ANON_KEY ?? '').trim();
export const TMDB_KEY: string = String(import.meta.env.VITE_TMDB_KEY ?? '').trim();
/** Google "Web application" OAuth client ID (public). When set, the login uses Google's own button (Google Identity Services) so the consent screen shows this site's name instead of the Supabase address. */
export const GOOGLE_WEB_CLIENT_ID: string = String(import.meta.env.VITE_GOOGLE_WEB_CLIENT_ID ?? '').trim();
export const CINESENSE = 'https://cinesense.cinesense.workers.dev';
/** Addon links saved before the move to Cloudflare still carry the old host: only the host is rewritten. */
export const cineHost = (u: string) => u.replace(/^https:\/\/cinesense-eta\.vercel\.app(?=[\/?]|$)/, CINESENSE);
/** The reverse, used when a profile is saved to the account: apps released before the move find the Cinesense link by its old host. Remove once those apps are gone. */
export const cineLegacy = (u: string) => (u.startsWith(CINESENSE) ? 'https://cinesense-eta.vercel.app' + u.slice(CINESENSE.length) : u);
export const CINEMETA = 'https://v3-cinemeta.strem.io';
/** Which build this is: 'web' (default), or the apps built from this code: 'tizen' | 'webos' | 'desktop' (set with VITE_PLATFORM at build time). */
export const PLATFORM: string = String(import.meta.env.VITE_PLATFORM ?? '').trim() || 'web';
export const DESKTOP = import.meta.env.VITE_PLATFORM === 'desktop';
/** Where e-mail links and hand-overs lead: this site, or the live one for the desktop app (its own address only exists inside the app). */
export const SITE: string = DESKTOP ? 'https://orbo-tv.pages.dev' : location.origin;
