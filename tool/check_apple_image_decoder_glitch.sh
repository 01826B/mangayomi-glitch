#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
check_dir=$(mktemp -d)
trap 'rm -rf "$check_dir"' EXIT
clang++ -std=c++17 tool/test_apple_image_decoder_glitch.cpp \
  -framework CoreGraphics -framework ImageIO -framework CoreFoundation \
  -o "$check_dir/decoder"
"$check_dir/decoder" "$check_dir/long-page.png"
swiftc -O -parse-as-library tool/check_coreml_glitch.swift native_glitch/apple/CoreMLUpscaleGlitch.swift \
  -framework Accelerate -framework CoreML -framework CoreGraphics -framework ImageIO \
  -o "$check_dir/coreml"
"$check_dir/coreml" assets/coreml_glitch
