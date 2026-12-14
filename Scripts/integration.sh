#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/compiler.sh
mkdir -p .build/smoke
trap 'rm -f .build/smoke/sample.wav' EXIT
/usr/bin/say -o .build/smoke/sample.wav --file-format=WAVE --data-format=LEI16@16000 'The blue bird is sitting by the window.'
compile Tests/EngineTests.swift -o .build/engine-tests
.build/engine-tests "$@"
