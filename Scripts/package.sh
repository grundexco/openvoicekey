#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(cat VERSION)"
archive="OpenVoiceKey-$version-macos-arm64.zip"
app="dist/OpenVoiceKey.app"
bash Scripts/build.sh
bash Scripts/smoke.sh
ditto -c -k --norsrc --keepParent "$app" "dist/$archive"
(cd dist && shasum -a 256 "$archive" > "$archive.sha256")
testdir="$(mktemp -d "$PWD/.build/package.XXXXXX")"
mkdir -p "$testdir/dist" "$testdir/.build/smoke/Models"
ditto -x -k "dist/$archive" "$testdir/dist"
unpacked="$testdir/dist/OpenVoiceKey.app"
codesign --verify --strict "$unpacked"
cmp Resources/OpenVoiceKey.icns "$unpacked/Contents/Resources/OpenVoiceKey.icns"
for asset in Resources/Sounds/{Start,Stop,Processing,Done,Error,Cancel}.wav; do
  cmp "$asset" "$unpacked/Contents/$asset"
done
ln .build/smoke/Models/ggml-base.en.bin "$testdir/.build/smoke/Models/"
trap 'rm -f "$testdir/.build/smoke/sample.wav" "$testdir/.build/smoke/Models/ggml-base.en.bin"' EXIT
/usr/bin/say -o "$testdir/.build/smoke/sample.wav" --file-format=WAVE --data-format=LEI16@16000 'The blue bird is sitting by the window.'
open -g -n -W --stdout "$testdir/result.log" --stderr "$testdir/errors.log" "$unpacked" --args --self-test
cat "$testdir/errors.log" "$testdir/result.log"
grep -q 'PASS · app entry' "$testdir/result.log"
echo "Verified dist/$archive"
