#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/compiler.sh
version="$(cat VERSION)"
app=dist/OpenVoiceKey.app
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources" .build/OpenVoiceKey.iconset
compile Sources/Mac/{App,Capture,Controller,Desktop,Editing,Feedback,Indicator,Recorder,Secrets,Views,WindowSpelling}.swift -o .build/OpenVoiceKey
swift Scripts/Icon.swift
iconutil -c icns .build/OpenVoiceKey.iconset -o "$resources/OpenVoiceKey.icns"
cp .build/OpenVoiceKey "$app/Contents/MacOS/.OpenVoiceKey.new"
mv "$app/Contents/MacOS/.OpenVoiceKey.new" "$app/Contents/MacOS/OpenVoiceKey"
cp Resources/models.json LICENSE .build/whisper-LICENSE.txt "$resources/"
sed "s/>VERSION</>$version</" Resources/Info.plist > "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --verbose "$app"
echo "Built $app · $version"
