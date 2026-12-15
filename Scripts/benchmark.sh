#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/toolchain.sh
mkdir -p .build
/usr/bin/xcrun swiftc -O -whole-module-optimization -swift-version 6 -parse-as-library \
    Sources/StudioCore/Models/*.swift Sources/StudioCore/Services/*.swift \
    Scripts/Benchmark.swift -o .build/StudioBenchmark
.build/StudioBenchmark
