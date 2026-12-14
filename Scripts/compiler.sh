#!/bin/bash
# Shared compiler and link options for the app and its integration tests.
set -euo pipefail
if [[ ! -f .build/CWhisper/module.modulemap ]]; then
  bash Scripts/engine.sh
fi
lib=.build/native/ggml/src
compile() {
  swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 \
    -I .build/CWhisper -Xcc -I.build/CWhisper -Osize \
    -file-prefix-map "$PWD=." -Xlinker -dead_strip \
    .build/native/src/libwhisper.a "$lib"/libggml{,-base,-cpu}.a "$lib/ggml-metal/libggml-metal.a" \
    -lc++ -framework Accelerate -framework Metal -framework MetalKit -framework Foundation \
    Sources/Core/*.swift Sources/Mac/Engine.swift "$@"
}
