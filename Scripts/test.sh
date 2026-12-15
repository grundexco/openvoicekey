#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -parse-as-library Sources/Core/*.swift Tests/CoreTests.swift -o .build/core-tests
.build/core-tests
swiftc -swift-version 5 -parse-as-library Sources/Core/*.swift Tests/FormattingTests.swift -o .build/formatting-tests
.build/formatting-tests
swiftc -swift-version 5 -parse-as-library Sources/Core/*.swift Sources/Mac/{Capture,Desktop,Feedback}.swift Tests/DesktopTests.swift -o .build/desktop-tests
.build/desktop-tests
swiftc -swift-version 5 -parse-as-library Sources/Core/*.swift Sources/Mac/Secrets.swift Tests/PrivacyTests.swift -o .build/privacy-tests
.build/privacy-tests
swiftc -swift-version 5 -parse-as-library Sources/Core/*.swift Tests/LongTakeTests.swift -o .build/long-take-tests
.build/long-take-tests
