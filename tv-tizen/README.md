# Orbo for Samsung TV

The app itself is in [`tv-common/`](../tv-common). This folder holds what Samsung needs: `config.xml`, the icon and `pack.mjs`.

```
cd tv-common && npm ci && npm run build:tizen     # needs the VITE_* values, writes tv-tizen/build
node ../tv-tizen/pack.mjs                         # Orbo-tizen.wgt, not signed
node ../tv-tizen/pack.mjs --sign PROFILE          # tv-tizen/signed/Orbo-tizen.wgt
```

**Signing.** A TV only installs a signed app. Install Tizen Studio with the *TV Extensions* and *Samsung Certificate Extension*, then in
Certificate Manager create a *Samsung* certificate: sign in with a Samsung account and add the TV's DUID. Its name is `PROFILE` above.
Set `TIZEN_TZ` if `tz` is not in `C:/tizen-studio`. Never commit certificates or their passwords.

**Installing on a TV.** Guide for users: `docs/tv-install.html` (on the website). With Tizen Studio: Apps → press 1 2 3 4 5 → Developer mode on, with this computer's address; restart the TV. Then
`sdb connect TV_ADDRESS` and `tz install` (or `tizen install -n Orbo-tizen.wgt`).

GitHub Actions (`build-tizen.yml`) builds `Orbo-tizen.wgt` for each pull request and publishes main as release `latest-tizen`. It is not
signed, because a certificate belongs to one developer and to the TVs listed in it.

Video runs in AVPlay (the TV's own player); subtitles are drawn by the app. Limits are listed in `docs/APP_SPEC.md` 18.3.
