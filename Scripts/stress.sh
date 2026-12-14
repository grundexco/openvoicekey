#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-pilot}"
shift || true
case "$mode" in pilot|full|negative|replay) ;; *) exit 2 ;; esac
mkdir -p .build
inputs=(Sources/Core/*.swift Sources/Mac/Desktop.swift Tests/Stress.swift)
fingerprint="$(shasum -a 256 Sources/{Core,Mac}/*.swift Tests/Stress.swift Scripts/stress.sh Resources/{Info.plist,models.json} VERSION | shasum -a 256 | cut -d' ' -f1)"
head="$(git rev-parse HEAD 2>/dev/null || echo archive)"
arch="$(uname -m)-$(sw_vers -productVersion)-$(swiftc -version 2>&1 | shasum -a 256 | cut -c1-12)"
identity="$head-$fingerprint-$arch"
run="${OVK_RUN:-first}"
[[ "$run" =~ ^[a-zA-Z0-9_-]+$ ]] || exit 2
dir="${OVK_REPORT_ROOT:-.build/stress}/$identity/$mode-$run"
exe=".build/stress-$fingerprint-$arch"
if [[ ! -x "$exe" ]]; then
  nice -n 12 swiftc -O -swift-version 5 -parse-as-library "${inputs[@]}" -o "$exe.tmp"
  mv "$exe.tmp" "$exe"
fi
if [[ "$mode" == negative ]]; then
  status=0
  nice -n 12 "$exe" "$dir" "$identity" "$mode" || status=$?
  [[ "$status" == 42 ]] || exit 1
else
  nice -n 12 "$exe" "$dir" "$identity" "$mode" "$@"
fi
