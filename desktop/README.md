# Orbo for Windows and Mac

The web app (`../web`) in a [Tauri v2](https://v2.tauri.app) window. What differs from the web and why: `docs/APP_SPEC.md` 19. How users install it: [INSTALL.md](INSTALL.md).

Needs Node 20+, Rust stable, and on Windows the Visual Studio C++ build tools.

```
npm ci && npm ci --prefix ../web
npm run mpv                      # Windows, once: libmpv for the built-in player
npm run dev                      # window with the current web code
npm run build                    # installers in src-tauri/target/release/bundle
npm run web && npm test          # Rust unit tests
```

Whole-app test on Windows, with VLC installed and a mock account (no real service): `ORBO_FILM=film.mp4 node test/run.mjs --screen [--no-build] [--shots=folder]`. The built-in player: `ORBO_FILM=film.mkv node test/player.mjs [--no-build] [--series] [--screen]` (outside the screen and silent unless `--screen`).

Built-in player (Windows): `src-tauri/src/mpv.rs` runs libmpv in a child window under the page, `player/` is the film screen of the TV apps (`../tv-common`) with mouse, volume and full screen added. libmpv is LGPL 2.1, see `src-tauri/licenses/libmpv.txt`.

Without `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` and `VITE_TMDB_KEY` the build borrows the public values of the live site.
