#!/bin/bash
# Builds and runs the List reentrancy spike, and says whether AppKit logged its
# "reentrant operation in its NSTableView delegate" warning. Shows a window for
# two seconds.
#
#   Spikes/ListReentrancy/run.sh          400 rows
#   Spikes/ListReentrancy/run.sh 200      as many rows as asked
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p build

xcrun swiftc \
    -target arm64-apple-macos26.0 \
    -swift-version 6 \
    -parse-as-library \
    -o build/ListReentrancy \
    ListReentrancy.swift

output=$(build/ListReentrancy "$@" 2>&1 || true)
echo "$output" | grep -E "rows arrive ==|reentrant operation" || true

if echo "$output" | grep -q "reentrant operation in its NSTableView delegate"; then
    echo "REPRODUCED: AppKit logged the reentrant NSTableView warning"
else
    echo "not reproduced"
fi
