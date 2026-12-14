#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(cat VERSION)"
archive="OpenVoiceKey-$version-macos-arm64.zip"
app="dist/OpenVoiceKey.app"
case "${1:-}" in
  "") bash Scripts/build.sh ;;
  --rehearsal|--distribution) bash Scripts/build.sh "$1" ;;
  *) exit 2 ;;
esac
bash Scripts/smoke.sh
staging="$(mktemp -d "$PWD/.build/archive.XXXXXX")"
ditto -c -k --norsrc --keepParent "$app" "$staging/$archive"
mv "$staging/$archive" "dist/$archive"
rmdir "$staging"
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
(cd dist && shasum -a 256 -c "$archive.sha256")
diff -rq "$app/Contents" "$unpacked/Contents"
[[ -z "${1:-}" ]] || bash Scripts/verify-signature.sh "$unpacked" "$1"
[[ "$(plutil -extract CFBundleIdentifier raw "$unpacked/Contents/Info.plist")" == "io.github.grundexco.openvoicekey" ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$unpacked/Contents/Info.plist")" == "$version" ]]
cmp LICENSE "$unpacked/Contents/Resources/LICENSE"
cmp .build/whisper-LICENSE.txt "$unpacked/Contents/Resources/whisper-LICENSE.txt"
cmp Resources/models.json "$unpacked/Contents/Resources/models.json"
cmp Resources/OpenVoiceKey.icns "$unpacked/Contents/Resources/OpenVoiceKey.icns"
[[ "$(find "$unpacked/Contents/Resources/Sounds" -type f -name '*.wav' | wc -l)" -eq 12 ]]
for asset in Resources/Sounds/{Glass-,Ceramic-}{Start,Stop,Processing,Done,Error,Cancel}.wav; do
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
