# Orbo Web

Web version of the Orbo iOS app (same Supabase account/profiles, same Cinesense link, same Stremio addon protocol).
Playback has no internal player: streams open in an external app (Outplayer / VLC / Infuse) or a link is copied.

- Dev: `npm install && npm run dev` (add `?demo` to the URL to skip login with a local profile; dev only)
- Build: `npm run build` → `dist/` (Cloudflare Pages: root `web`, build `npm run build`, output `dist`)
- Env vars (Cloudflare Pages → Settings → Variables): `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` (public), optional `VITE_TMDB_KEY`
- UI strings: `python3 scripts/gen-i18n.py` regenerates `src/i18n/*.json` from the iOS Swift string tables.
- Supabase → Auth → Redirect URLs must include the site URL (`https://orbo-tv.pages.dev/**`).

