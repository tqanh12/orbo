#!/usr/bin/env bash
# Fetches what the offline Vietnamese AI voice needs but git should not hold (CI runs this before xcodegen):
#   vendor/sherpa-onnx.xcframework + vendor/onnxruntime.xcframework  (sherpa-onnx iOS release, runs the voice model)
#   vendor/SherpaOnnx.swift + vendor/SherpaOnnx-Bridging-Header.h      (its Swift API, same release tag)
#   vendor/piper-vi/                                                   (Piper vi_VN-vais1000-medium, CC BY 4.0, ~80 MB with espeak-ng-data)
# Needs the gh CLI (pre-installed on GitHub runners, GH_TOKEN set by the workflow) and git-lfs.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p vendor
if [ ! -d vendor/sherpa-onnx.xcframework ]; then
  # newest version release that carries the iOS framework (the repo's "latest" tag is often a model-only release)
  TAG=""
  for page in 1 2 3 4 5 6; do
    TAG=$(gh api "repos/k2-fsa/sherpa-onnx/releases?per_page=100&page=$page" --jq '[.[]|select(.tag_name|test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))|select(any(.assets[]; .name|test("^sherpa-onnx-v[0-9.]+-ios\\.tar\\.bz2$")))][0].tag_name // empty')
    [ -n "$TAG" ] && break
  done
  [ -n "$TAG" ] || { echo "no sherpa-onnx release with an iOS tarball found"; exit 1; }
  echo "sherpa-onnx $TAG"
  rm -rf vendor/dl && mkdir vendor/dl
  gh release download "$TAG" -R k2-fsa/sherpa-onnx --pattern 'sherpa-onnx-v*-ios.tar.bz2' -D vendor/dl
  tar xjf vendor/dl/*-ios.tar.bz2 -C vendor/dl
  cp -R "$(find vendor/dl -type d -name sherpa-onnx.xcframework | head -1)" vendor/
  cp -R "$(find vendor/dl -type d -name onnxruntime.xcframework | head -1)" vendor/
  rm -rf vendor/dl
  for f in SherpaOnnx.swift; do
    curl -fsSL "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$TAG/swift-api-examples/$f" -o "vendor/$f"
  done
fi
if [ ! -d vendor/piper-vi ]; then
  git lfs install --skip-repo >/dev/null 2>&1 || true
  git clone --depth 1 https://huggingface.co/csukuangfj/vits-piper-vi_VN-vais1000-medium vendor/piper-vi
  rm -rf vendor/piper-vi/.git vendor/piper-vi/vits-piper.py vendor/piper-vi/vits-piper.sh
fi
ls vendor vendor/piper-vi

# ---- VieNeu-TTS v3 Turbo (Apache-2.0): model files + sea-g2p (Rust, Apache-2.0) built for iOS, read by native/vieneu ----
HF=https://huggingface.co
get() { curl -fsSL --retry 4 --retry-delay 5 "$1" -o "$2"; }
if [ ! -d vendor/vieneu ]; then
  rm -rf vendor/vieneu.tmp vendor/dl2 && mkdir -p vendor/vieneu.tmp/voices vendor/dl2
  for f in vieneu_prefill.onnx vieneu_decode_step.onnx vieneu_acoustic_cached.onnx vieneu_backbone_shared.data vieneu_v3_heads.npz tokenizer.json; do
    get "$HF/pnnbao-ump/VieNeu-TTS-v3-Turbo/resolve/main/onnx_int8/$f" "vendor/dl2/$f"
  done
  for f in moss_audio_tokenizer_decode_step.onnx moss_audio_tokenizer_decode_shared.data; do
    get "$HF/OpenMOSS-Team/MOSS-Audio-Tokenizer-Nano-ONNX/resolve/main/$f" "vendor/vieneu.tmp/$f"
  done
  for v in thuc_doan thai_son mai_anh minh_duc; do
    mkdir -p "vendor/vieneu.tmp/voices/$v"
    for f in ref_codes.txt speaker.emb.txt; do get "$HF/pnnbao-ump/VieNeu-TTS-v3-Turbo/resolve/main/gguf/voices/$v/$f" "vendor/vieneu.tmp/voices/$v/$f"; done
  done
  python3 -m venv vendor/dl2/venv && vendor/dl2/venv/bin/pip install -q numpy
  vendor/dl2/venv/bin/python scripts/vieneu-convert.py vendor/dl2 vendor/vieneu.tmp
  for f in vieneu_prefill.onnx vieneu_decode_step.onnx vieneu_acoustic_cached.onnx vieneu_backbone_shared.data; do mv "vendor/dl2/$f" vendor/vieneu.tmp/; done
  mkdir -p vendor/sea-g2p
  SEA=0.13.1
  get "https://files.pythonhosted.org/packages/source/s/sea-g2p/sea_g2p-$SEA.tar.gz" vendor/dl2/sea.tgz
  tar xzf vendor/dl2/sea.tgz -C vendor/dl2
  cp "vendor/dl2/sea_g2p-$SEA/python/sea_g2p/sea_g2p.bin" vendor/vieneu.tmp/sea_g2p.bin
  cp "vendor/dl2/sea_g2p-$SEA/include/sea_g2p.h" vendor/sea-g2p/
  rustup target add aarch64-apple-ios
  ( cd "vendor/dl2/sea_g2p-$SEA" && IPHONEOS_DEPLOYMENT_TARGET=16.0 cargo rustc --release --lib --no-default-features --features capi --target aarch64-apple-ios --crate-type staticlib )
  cp "vendor/dl2/sea_g2p-$SEA/target/aarch64-apple-ios/release/libsea_g2p_rs.a" vendor/sea-g2p/
  rm -rf vendor/dl2
  mv vendor/vieneu.tmp vendor/vieneu
fi
# ONNX Runtime's C header, the one that belongs to the library inside sherpa-onnx's onnxruntime.xcframework
mkdir -p vendor/ort-include
H=$(find vendor/onnxruntime.xcframework -name onnxruntime_c_api.h | head -1)
if [ -n "$H" ]; then cp "$(dirname "$H")"/*.h vendor/ort-include/; else echo "no onnxruntime_c_api.h inside the xcframework"; exit 1; fi
grep -m1 "define ORT_API_VERSION" vendor/ort-include/onnxruntime_c_api.h || true
du -sh vendor/* || true
