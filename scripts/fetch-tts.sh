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
  TAG=$(gh release view -R k2-fsa/sherpa-onnx --json tagName -q .tagName)
  echo "sherpa-onnx $TAG"
  rm -rf vendor/dl && mkdir vendor/dl
  gh release download "$TAG" -R k2-fsa/sherpa-onnx --pattern '*-ios.tar.bz2' -D vendor/dl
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
