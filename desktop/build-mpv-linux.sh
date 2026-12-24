#!/bin/bash
# libmpv for the built-in player on Linux, into src-tauri/mpv/ (not in git). Called by get-mpv.mjs when no release carries the archive.
# Built here because distributions ship GPL builds of many different ages: this one is LGPL (gpl=false, FFmpeg without GPL parts) and the same everywhere.
# FFmpeg, libplacebo, libass, dav1d are inside the file; it uses the system's fontconfig, freetype, fribidi, harfbuzz, GnuTLS, VA-API, ALSA and PulseAudio.
# Graphics chips decode through VA-API (Intel, AMD; the pictures are copied, which needs no Wayland or X11 code here) and NVDEC (NVIDIA).
# Needs: git curl meson(>=1.3) ninja nasm pkg-config python3-jinja2 and the -dev packages in .github/workflows/build-desktop.yml. About 6 minutes on 4 cores.
set -euo pipefail
OUT=$(realpath -m "$1"); W=${2:-$(mktemp -d)}; mkdir -p "$OUT" "$W"; cd "$W"; P=$W/prefix; J=$(nproc)
FFMPEG=n8.1.2 MPV=v0.42.0 PLACEBO=v7.387.0 ASS=0.17.5 DAV1D=1.5.5 NVDEC=n13.0.19.0
get() { [ -d "$1" ] || git -c advice.detachedHead=false clone -q --depth 1 -b "$3" ${4:-} "https://github.com/$2" "$1"; }
get nv FFmpeg/nv-codec-headers $NVDEC & get dav1d videolan/dav1d $DAV1D & get ass libass/libass $ASS & get ffmpeg FFmpeg/FFmpeg $FFMPEG & get mpv mpv-player/mpv $MPV & get placebo haasn/libplacebo $PLACEBO "--recurse-submodules --shallow-submodules" & wait
export PKG_CONFIG_PATH=$P/lib/pkgconfig CFLAGS="-O2 -fPIC -ffunction-sections -fdata-sections"
M="--prefix=$P --libdir=lib --buildtype=release -Ddefault_library=static --wrap-mode=nodownload"
make -C nv PREFIX="$P" LIBDIR=lib install >/dev/null
meson setup b-dav1d dav1d $M -Denable_tools=false -Denable_tests=false >/dev/null && ninja -C b-dav1d install >/dev/null
meson setup b-ass ass $M -Dfontconfig=enabled -Dlibunibreak=disabled >/dev/null && ninja -C b-ass install >/dev/null
meson setup b-placebo placebo $M -Dvulkan=disabled -Dopengl=enabled -Dd3d11=disabled -Dglslang=disabled -Dshaderc=disabled -Dlcms=disabled -Dlibdovi=disabled -Ddemos=false -Dtests=false -Dxxhash=disabled -Dunwind=disabled >/dev/null && ninja -C b-placebo install >/dev/null
mkdir -p b-ffmpeg && (cd b-ffmpeg && ../ffmpeg/configure --prefix="$P" --enable-static --disable-shared --enable-pic --disable-programs --disable-doc --disable-debug --disable-autodetect \
  --disable-encoders --enable-encoder=png,mjpeg --disable-muxers --disable-devices --enable-gnutls --enable-zlib --enable-libdav1d --enable-vaapi --enable-libdrm --enable-iconv --enable-ffnvcodec --enable-nvdec >/dev/null && make -j"$J" >/dev/null 2>&1 && make install >/dev/null)
meson setup b-mpv mpv --prefix="$P" --libdir=lib --buildtype=release --wrap-mode=nodownload -Dprefer_static=false -Dgpl=false -Dlibmpv=true -Dcplayer=false -Dbuild-date=false -Dgl=enabled -Dplain-gl=enabled -Degl=enabled \
  -Dvaapi=disabled -Ddrm=disabled -Dcuda-hwaccel=enabled -Dcuda-interop=enabled -Dwayland=disabled -Dpulse=enabled -Dalsa=enabled -Dpipewire=disabled -Djack=disabled -Dsdl2-audio=disabled -Dopenal=disabled -Dvulkan=disabled -Dx11=disabled -Dgbm=disabled \
  -Dlua=disabled -Djavascript=disabled -Dlcms2=disabled -Dlibarchive=disabled -Dlibbluray=disabled -Drubberband=disabled -Dzimg=disabled -Dvapoursynth=disabled -Duchardet=disabled -Djpeg=disabled -Dcplugins=disabled -Dmanpage-build=disabled \
  -Dc_link_args="-Wl,-Bsymbolic,--gc-sections,--exclude-libs,ALL -Wl,--no-as-needed -lstdc++ -Wl,--as-needed" >/dev/null
ninja -C b-mpv >/dev/null
cp -L b-mpv/libmpv.so.2 "$OUT/libmpv.so.2"; strip --strip-unneeded "$OUT/libmpv.so.2"
readelf -d "$OUT/libmpv.so.2" | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p' | tr '\n' ' '; ls -la "$OUT/libmpv.so.2"
