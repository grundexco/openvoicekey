#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/compiler.sh
version="$(cat VERSION)"
app=dist/OpenVoiceKey.app
case "${1:-}" in
  "") ;;
  --development) app=dist/Development/OpenVoiceKey.app ;;
  *) echo "Usage: bash Scripts/build.sh [--development]" >&2; exit 2 ;;
esac
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
compile Sources/Mac/{App,Capture,Controller,Desktop,Editing,Feedback,Indicator,OVKTheme,Recorder,Secrets,Views,WindowSpelling}.swift -o .build/OpenVoiceKey
cp Resources/OpenVoiceKey.icns "$resources/OpenVoiceKey.icns"
mkdir -p "$resources/Sounds"
cp Resources/Sounds/{,Glass-,Ceramic-}{Start,Stop,Processing,Done,Error,Cancel}.wav Resources/Sounds/CREDITS.md "$resources/Sounds/"
cmp Resources/OpenVoiceKey.icns "$resources/OpenVoiceKey.icns"
cp .build/OpenVoiceKey "$app/Contents/MacOS/.OpenVoiceKey.new"
mv "$app/Contents/MacOS/.OpenVoiceKey.new" "$app/Contents/MacOS/OpenVoiceKey"
cp Resources/models.json LICENSE .build/whisper-LICENSE.txt "$resources/"
sed "s/>VERSION</>$version</" Resources/Info.plist > "$app/Contents/Info.plist"
if [[ "${1:-}" == "--development" ]]; then
  # A single stable identity separates local runs from the release in
  # Launch Services. Never reuse another installation’s privacy grants.
  plutil -replace CFBundleIdentifier -string io.github.grundexco.openvoicekey.dev "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
# Set this only for a deliberately selected, existing signing identity.
# Ad hoc signing is tied to a single binary and may lose privacy grants.
codesign --force --sign "${OPENVOICEKEY_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --verbose "$app"
echo "Built $app · $version"
