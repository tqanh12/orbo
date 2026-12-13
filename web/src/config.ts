/** Build-time config. On Cloudflare Pages set VITE_SUPABASE_URL, VITE_SUPABASE_ANON_KEY (public by design) and optionally VITE_TMDB_KEY. */
const env = import.meta.env;
export const SUPABASE_URL: string = String(env.VITE_SUPABASE_URL ?? '').trim().replace(/\/+$/, '');
export const SUPABASE_ANON: string = String(env.VITE_SUPABASE_ANON_KEY ?? '').trim();
export const TMDB_KEY: string = String(env.VITE_TMDB_KEY ?? '').trim();
export const CINESENSE = 'https://cinesense-eta.vercel.app';
export const CINEMETA = 'https://v3-cinemeta.strem.io';
