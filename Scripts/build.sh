#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(cat VERSION)"
app=dist/OpenVoiceKey.app
identity="${OPENVOICEKEY_SIGN_IDENTITY:--}"
signing=()
case "${1:-}" in
  "") ;;
  --development) app=dist/Development/OpenVoiceKey.app ;;
  --fixture) app=dist/Fixture/OpenVoiceKey.app ;;
  --rehearsal)
    identity=-
    signing=(--options runtime --entitlements Resources/Distribution.entitlements)
    ;;
  --distribution)
    [[ "$identity" == "Developer ID Application: "* && "${OPENVOICEKEY_TEAM_ID:-}" =~ ^[A-Z0-9]{10}$ &&
       "$identity" == *"($OPENVOICEKEY_TEAM_ID)" ]] || {
      echo "Distribution requires an explicit Developer ID Application identity and matching team ID." >&2
      exit 2
    }
    signing=(--options runtime --timestamp --entitlements Resources/Distribution.entitlements)
    ;;
  *) echo "Usage: bash Scripts/build.sh [--development|--fixture|--rehearsal|--distribution]" >&2; exit 2 ;;
esac
source Scripts/compiler.sh
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
compile -D WINDOW_SPELLING Sources/Mac/{App,Capture,Controller,Desktop,Editing,Feedback,Indicator,OVKTheme,Recorder,Secrets,Views,WindowSpelling}.swift -o .build/OpenVoiceKey
cp Resources/OpenVoiceKey.icns "$resources/OpenVoiceKey.icns"
source Scripts/sounds.sh
sound_stage="$(mktemp -d "$PWD/.build/sounds.XXXXXX")"
mkdir "$sound_stage/Sounds"
cp "${sound_files[@]}" "$sound_stage/Sounds/"
if [[ -e "$resources/Sounds" ]]; then mv "$resources/Sounds" "$sound_stage/previous"; fi
mv "$sound_stage/Sounds" "$resources/Sounds"
verify_sounds "$app/Contents"
rm -rf "$sound_stage"
cmp Resources/OpenVoiceKey.icns "$resources/OpenVoiceKey.icns"
cp .build/OpenVoiceKey "$app/Contents/MacOS/.OpenVoiceKey.new"
mv "$app/Contents/MacOS/.OpenVoiceKey.new" "$app/Contents/MacOS/OpenVoiceKey"
cp Resources/models.json LICENSE .build/whisper-LICENSE.txt "$resources/"
sed "s/>VERSION</>$version</" Resources/Info.plist > "$app/Contents/Info.plist"
if [[ "${1:-}" == "--fixture" ]]; then
  # Launch Services can prefer a temporary, newer build over the user's
  # working copy. The fixture has no access to the live app profile.
  plutil -replace CFBundleIdentifier -string io.github.grundexco.openvoicekey.fixture "$app/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "OpenVoiceKey Test" "$app/Contents/Info.plist"
elif [[ "${1:-}" == "--development" ]]; then
  # A single stable identity separates local runs from the release in
  # Launch Services. Never reuse another installation’s privacy grants.
  plutil -replace CFBundleIdentifier -string io.github.grundexco.openvoicekey.dev "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
# Set this only for a deliberately selected, existing signing identity.
# Ad hoc signing is tied to a single binary and may lose privacy grants.
if (( ${#signing[@]} )); then
  codesign --force --sign "$identity" "${signing[@]}" "$app"
  bash Scripts/verify-signature.sh "$app" "$1"
else
  codesign --force --sign "$identity" "$app"
fi
codesign --verify --strict --verbose "$app"
echo "Built $app · $version"
