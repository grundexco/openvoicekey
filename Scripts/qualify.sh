#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/OpenVoiceKey.app/Contents/MacOS/OpenVoiceKey
test -x "$app" && test -f .build/smoke/Models/ggml-base.en.bin || { echo "Build and run integration first."; exit 2; }
dir=.build/smoke/phrases
mkdir -p "$dir"
n=0
while IFS=$'\t' read -r phrase expected; do
  n=$((n+1))
  /usr/bin/say -r 165 -o "$dir/$n.wav" --file-format=WAVE --data-format=LEI16@16000 -- "$phrase"
done < Tests/Phrases.tsv
test "$n" -eq 50
shasum -a 256 "$dir"/*.wav > .build/smoke/clips.sha256
/usr/bin/time -l "$app" --self-test --qualify | tee .build/smoke/trials.log
python3 Scripts/score.py .build/smoke/trials.log
