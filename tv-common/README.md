# tv-common

The Orbo app for Samsung (Tizen) and LG (webOS) TVs: one remote-control interface, two players. Behaviour: `docs/APP_SPEC.md` section 18.

- `ORBO_TV=tizen npm run build` writes `tv-tizen/build`, `ORBO_TV=webos` writes `tv-webos/build`.
- Keys come from `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`, `VITE_TMDB_KEY`, as for `web/`.
- `npm test` drives the app with remote keys against a local test server. Set `ORBO_FILM` to any MP4 longer than 45 s and `ORBO_BROWSER` to `msedge` or `chrome`.
