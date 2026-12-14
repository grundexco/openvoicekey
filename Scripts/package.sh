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
retire_test_bundle() {
  rm -f "$testdir/.build/smoke/sample.wav" "$testdir/.build/smoke/Models/ggml-base.en.bin"
  # Renaming the bundle alone leaves it registered by file identity.
  if [[ -d "$unpacked/Contents" && ! -e "$testdir/verified-contents" ]]; then
    mv "$unpacked/Contents" "$testdir/verified-contents"
    rmdir "$unpacked"
  fi
}
trap retire_test_bundle EXIT
codesign --verify --strict "$unpacked"
cmp Resources/OpenVoiceKey.icns "$unpacked/Contents/Resources/OpenVoiceKey.icns"
for asset in Resources/Sounds/{,Glass-,Ceramic-}{Start,Stop,Processing,Done,Error,Cancel}.wav; do
  cmp "$asset" "$unpacked/Contents/$asset"
done
ln .build/smoke/Models/ggml-base.en.bin "$testdir/.build/smoke/Models/"
/usr/bin/say -o "$testdir/.build/smoke/sample.wav" --file-format=WAVE --data-format=LEI16@16000 'The blue bird is sitting by the window.'
# A Launch Services registration for this temporary copy can redirect a
# later macOS Quit & Reopen. Run its real entry point and retire the bundle.
"$unpacked/Contents/MacOS/OpenVoiceKey" --self-test > "$testdir/result.log" 2> "$testdir/errors.log"
cat "$testdir/errors.log" "$testdir/result.log"
grep -q 'PASS · app entry' "$testdir/result.log"
echo "Verified dist/$archive"
