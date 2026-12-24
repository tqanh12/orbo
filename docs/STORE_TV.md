# TV stores: readiness

✅ done and checked · 🟡 ready, one thing left to check · ❌ not done · 👤 needs Cane

## Both stores

| Item | State | Notes |
|---|---|---|
| Everything reachable with the remote | ✅ | `tv-common/test/run.mjs`, also in CI |
| Back closes the panel, then the page; at Home it asks before leaving | ✅ | |
| No network: message with **Try again**, no crash | ✅ | at start and in the lists |
| Comes back from the background to the same place | ✅ | Samsung emulator: another app opened during a film; back in Orbo the film waits at the same second. LG: 🟡 needs a real TV |
| Privacy policy at a public address | ✅ | `docs/privacy.html` on the landing site. It names email, profiles, watch history and where they are stored |
| Test account for reviewers | 👤 | email: `<fill in>` · password: `<send only in the store form, never here>` |
| Screenshots 1920×1080 without protected posters | ✅ | `docs/tv-shots/`: invented titles and drawn art; the film is Big Buck Bunny (© Blender Foundation, CC BY) |
| Icon and texts | ✅ | below |
| Age rating | 👤 | suggested 12+: no content of its own, but users can add sources |
| Seller account | 👤 | Samsung Seller Office, LG Seller Lounge |

### Texts

**Short (EN)** Your films and series, from your own add-ons, on the TV.
**Short (VI)** Phim và series của bạn, từ addon của chính bạn, ngay trên TV.

**Long (EN)** Orbo is a player and a library for your TV. Sign in with your phone by QR code, choose a profile and carry on where you
stopped. Add your own add-ons to browse catalogs and play streams. Subtitles can be resized, moved, delayed or shown in two languages.
My List, ratings and watch history sync between your devices. **Orbo contains no films, series or channels and does not provide any. You
add your own sources and are responsible for having the right to watch them.**

**Long (VI)** Orbo là trình phát và thư viện phim cho TV. Đăng nhập bằng điện thoại qua mã QR, chọn hồ sơ và xem tiếp chỗ đang dở. Thêm
addon của bạn để duyệt danh mục và phát. Phụ đề chỉnh được cỡ, vị trí, độ trễ, hoặc hiện song ngữ. Danh sách, đánh giá và lịch sử xem
đồng bộ giữa các thiết bị. **Orbo không chứa và không cung cấp phim, series hay kênh nào. Bạn tự thêm nguồn và tự chịu trách nhiệm về
quyền xem.**

**Rights notice** Orbo hosts no media. Title information and images come from TMDB; this product uses the TMDB API but is not endorsed or
certified by TMDB. Available in all regions; what can be played depends only on the add-ons the user adds.

### Notes for reviewers (EN, paste into the form)

> Orbo contains no content of its own. Please sign in with the test account ("Sign in with email and password"). It already contains our own
> add-on "Orbo demo (open films)" with seven open films by the Blender Foundation (Creative Commons Attribution): Big Buck Bunny, Sintel,
> Tears of Steel, Elephants Dream, Cosmos Laundromat, Spring, Caminandes: Gran Dillama. They are in the row "Open films" on Home, and Search finds them too. Open one and press Play. Sintel also
> has English subtitles. Other titles have no source in the test account.
>
> On the first start the app asks for one of two layouts, "Orbo Spotlight" (recommended, used in the screenshots) or "Orbo Cinema". Both have the same functions; Settings > Profile & language > App layout switches between them.

Before submitting: add `https://orbo-tv.pages.dev/demo-addon/manifest.json` to the test account (Orbo web, Add-ons). On the TV an add-on can only
be added through a phone.

## LG Seller Lounge

| Item | State | Notes |
|---|---|---|
| `.ipk` | ✅ | release `latest-webos` |
| Full scenario in LG's simulator | ✅ | webOS TV 26 and 22; pictures in `docs/tv-shots/webos/` |
| Magic Remote pointer and D-pad together | ✅ | hovering moves the focus, a click presses, the seek bar can be clicked |
| Icons 80 and 130, splash 1920×1080 | ✅ | `tv-webos/`. Solid background `#10154A` = tile colour. The form wants its own icon of 400×400 or more: `tv-webos/store/icon-400.png` |
| Back on the first page | ✅ | the TV asks (LG's rule), checked in the webOS 26 simulator |
| Installed on a real LG TV | ❌ | the simulator runs the app folder, not the `.ipk`, and does not have the TV's video decoders |

LG's own forms (scenario document 4.3, self-checklist 5.0) come from https://webostv.developer.lge.com/distribute/app-self-checklist. LG wants
"Pass" or "NA" for every item. 17 items can only be judged on a TV: 1, 3, 8, 13, 17, 20, 26, 27, 28, 30, 36, 38, 42, 43, 50, 51, 53.

## Samsung Seller Office

| Item | State | Notes |
|---|---|---|
| `.wgt` | 🟡 | release `latest-tizen`, not signed. Sign it with the seller's own Samsung certificate (`tv-tizen/README.md`) |
| Full scenario on the TV emulator | ✅ | Tizen 6.5; pictures in `docs/tv-shots/tizen/` |
| Runs on Tizen 5.5 and newer | 🟡 | `required_version` 5.5 (TVs from 2020). On the 5.5 emulator everything up to the title page works; films could not be tried, it shows no picture |
| Samsung certificate (author + distributor) | 👤 | needs a Samsung account; also asked for by TVs and by the Tizen 10 emulator |
| Remote keys, Back and Exit | ✅ | media keys registered, Exit handled by the TV |
| Icon 512×512 | ✅ | `tv-tizen/icon.png`. Keep it a full square: the TV fills transparent corners with white. The store form also asks for its own icon and background sizes |
| Privileges | ✅ | internet, tv.inputdevice, network.public, avplay: nothing else |
| Installed on a real Samsung TV | ❌ | HDR, HEVC, Dolby and changing the audio track can only be judged there |
