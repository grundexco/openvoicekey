#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Explicit integration test. Requires a GUI session and existing permissions.
mkdir -p .build
swiftc -swift-version 5 -parse-as-library Sources/Core/*.swift Sources/Mac/Desktop.swift Tests/DeliveryTests.swift -o .build/delivery-tests
.build/delivery-tests
