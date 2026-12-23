# Setting up a Windows PC for the TV apps

Everything here is free and installs without admin rights. The desktop app (`desktop/`) has its own README.

| Tool | Used for | Where |
|---|---|---|
| Git, Node 22 or newer | everything | git-scm.com, nodejs.org |
| Edge or Chrome | `npm test` in `tv-common/` (remote-key tests) | already on Windows |
| Tizen Studio CLI + TV extensions | sign and install on Samsung TVs, TV emulator (Java comes with it) | developer.samsung.com/smarttv |
| `@webos-tools/cli` | package and install on LG TVs | `npm i -g @webos-tools/cli` |
| webOS TV Simulator (22 and 26) | run the LG app without a TV | webostv.developer.lge.com |
| Graphify | code map, see `CLAUDE.md` | `scripts/graphify.sh` (needs Python) |

## Daily use

```
cd tv-common && npm ci
npm run check && npm test                       # types, 12 scenarios, 5 random walks
ORBO_SIZE=3840x2160 npm test                    # the same at 4K (or 1280x720)
npm run build:webos                             # open the folder tv-webos/build in the LG simulator
npm run build:tizen && node ../tv-tizen/pack.mjs --sign PROFILE
```

`npm test` needs an MP4 longer than 45 s in `ORBO_FILM` and `ORBO_BROWSER=msedge` or `chrome`. A build with
`ORBO_TEST=http://ADDRESS:5399` talks only to `node test/server.mjs 5399 FILM APP_FOLDER`: invented titles, no real account. The Samsung
emulator reaches the PC at `10.0.2.2`. Never publish such a build.

## Things that cost time

- The LG simulator counts as hidden when another window covers it completely: animation and screenshots stop. Keep it in view.
- Closing the LG simulator's window can leave copies running; the next start then opens behind them.
- The Tizen 6.5 emulator accepts a public Tizen certificate. Tizen 10 and every real TV need a Samsung certificate (Samsung account).
- The Tizen 5.5 image starts but shows no picture, so films cannot be tried on it.
- AVPlay in the emulator always names the first audio track as the current one.
