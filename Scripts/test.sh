#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -parse-as-library Sources/Core/*.swift Tests/CoreTests.swift -o .build/core-tests
.build/core-tests
