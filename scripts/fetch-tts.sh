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
  for t in $(gh release list -R k2-fsa/sherpa-onnx -L 40 --json tagName -q '.[].tagName' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$'); do
    if gh release view "$t" -R k2-fsa/sherpa-onnx --json assets -q '.assets[].name' | grep -qE '^sherpa-onnx-v[0-9.]+-ios\.tar\.bz2$'; then TAG=$t; break; fi
  done
  [ -n "$TAG" ] || { echo "no sherpa-onnx release with an iOS tarball found"; exit 1; }
  echo "sherpa-onnx $TAG"
  rm -rf vendor/dl && mkdir vendor/dl
  gh release download "$TAG" -R k2-fsa/sherpa-onnx --pattern 'sherpa-onnx-v*-ios.tar.bz2' -D vendor/dl
  tar xjf vendor/dl/*-ios.tar.bz2 -C vendor/dl
  cp -R "$(find vendor/dl -type d -name sherpa-onnx.xcframework | head -1)" vendor/
  cp -R "$(find vendor/dl -type d -name onnxruntime.xcframework | head -1)" vendor/
  rm -rf vendor/dl
  for f in SherpaOnnx.swift SherpaOnnx-Bridging-Header.h; do
    curl -fsSL "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$TAG/swift-api-examples/$f" -o "vendor/$f"
  done
fi
if [ ! -d vendor/piper-vi ]; then
  git lfs install --skip-repo >/dev/null 2>&1 || true
  git clone --depth 1 https://huggingface.co/csukuangfj/vits-piper-vi_VN-vais1000-medium vendor/piper-vi
  rm -rf vendor/piper-vi/.git vendor/piper-vi/vits-piper.py vendor/piper-vi/vits-piper.sh
fi
ls vendor vendor/piper-vi
