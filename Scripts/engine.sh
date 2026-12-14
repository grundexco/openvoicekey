#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rev=96ec4d9823e9d0211944172da35f9f29134af990 # whisper.cpp v1.9.6
digest=4d46e659151f31535b3947e322a58b0c604d3cbe93dfb284294e989a19d25ad7
base=.build/vendor
mkdir -p "$base"
archive="$base/whisper.tar.gz"
if [[ ! -f "$archive" ]]; then
  curl -fLsS --retry 3 "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/$rev" -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 --check
src="$base/whisper.cpp-$rev"
if [[ ! -f "$src/.extracted" ]]; then
  tar -xzf "$archive" -C "$base"
  touch "$src/.extracted"
fi
cmake -S "$src" -B .build/native -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=OFF \
  -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
  -DCMAKE_C_FLAGS_RELEASE="-O3 -DNDEBUG -ffile-prefix-map=$PWD=." \
  -DCMAKE_CXX_FLAGS_RELEASE="-O3 -DNDEBUG -ffile-prefix-map=$PWD=."
cmake --build .build/native --target whisper --parallel 4
mkdir -p .build/CWhisper
cp "$src"/include/whisper.h "$src"/ggml/include/*.h .build/CWhisper/
echo 'module CWhisper { header "whisper.h" export * }' > .build/CWhisper/module.modulemap
cp "$src/LICENSE" .build/whisper-LICENSE.txt
