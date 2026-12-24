**Windows 10/11:** run `Orbo-windows-setup.exe` (or `Orbo-windows.msi` to install for all users). If "Windows protected your PC" appears: **More info › Run anyway** (the app is not signed with a paid certificate).

**Mac (macOS 11 or later, Apple and Intel chips):** open `Orbo-mac.dmg` and drag Orbo to Applications. The app is not notarised by Apple, so the first start is blocked:
- right-click Orbo › **Open** › **Open**; or, on newer macOS, System Settings › Privacy & Security › **Open Anyway**;
- or in Terminal: `xattr -cr /Applications/Orbo.app`

**Linux (64-bit PC):**
- Ubuntu 22.04, Debian 12, Mint 21 or later: `sudo apt install ./Orbo-linux.deb`
- Fedora: `sudo dnf install ./Orbo-linux.rpm`
- Other systems, or without installing: `chmod +x Orbo-linux.AppImage && ./Orbo-linux.AppImage`

**Playing a film:** Orbo has its own player on Windows, Mac and Linux (MKV, MP4, every common format, your subtitles). Another player installed on the computer can be chosen instead in Settings › Playback: VLC, mpv, PotPlayer (Windows), IINA (Mac), Celluloid (Linux).
