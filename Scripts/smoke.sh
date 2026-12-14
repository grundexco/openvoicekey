#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/OpenVoiceKey.app
[[ -x "$app/Contents/MacOS/OpenVoiceKey" ]] || bash Scripts/build.sh
[[ -f .build/smoke/Models/ggml-base.en.bin ]] || bash Scripts/integration.sh
trap 'rm -f .build/smoke/sample.wav' EXIT
/usr/bin/say -o .build/smoke/sample.wav --file-format=WAVE --data-format=LEI16@16000 'The blue bird is sitting by the window.'
"$app/Contents/MacOS/OpenVoiceKey" --self-test "$@"
