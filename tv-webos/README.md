# Orbo for LG TV

The app itself is in [`tv-common/`](../tv-common). This folder holds what LG needs: `appinfo.json`, icons and the splash image.

```
cd tv-common && npm ci && npm run build:webos      # needs the VITE_* values, writes tv-webos/build
ares-package tv-webos/build -o out                 # app.orbo.tv_1.0.0_all.ipk
ares-setup-device && ares-install --device TV out/app.orbo.tv_1.0.0_all.ipk && ares-launch --device TV app.orbo.tv
```

GitHub Actions (`build-webos.yml`) builds `Orbo-webos.ipk` for each pull request and publishes it as release `latest-webos`.

What the player can open depends on the TV: MP4, HLS and MKV with H.264 or HEVC work on most sets, DTS and some EAC3 tracks do not on
several model years. When a stream fails, the app goes to the next one. Subtitles are drawn by the app.
