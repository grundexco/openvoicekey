#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/compiler.sh
test -f .build/smoke/phrases/50.wav || { echo "Run the offline qualification fixtures first."; exit 77; }
compile Tests/StreamTests.swift -o .build/stream-tests
/usr/bin/time -l /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network-outbound (remote ip "*:*"))' .build/stream-tests "$@"
