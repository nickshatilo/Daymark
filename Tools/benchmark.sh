#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-${HOME}/Library/Caches}/daymark-benchmark.XXXXXX")
trap 'rm -rf "$work"' EXIT
xcrun swiftc -parse-as-library -O -j 7 -swift-version 6 -D DAYMARK_BENCHMARK \
    -module-cache-path "$work/modules" App/*.swift Core/*.swift Shared/*.swift \
    Tools/Performance.swift -o "$work/benchmark"
"$work/benchmark" --demo
