#!/usr/bin/env bash
#
# The composer draws the same menu bar clock on every Mac, whatever its time
# zone: a panel is meant to come out the same from the same captures.
#
#   scripts/screenshots/test-compose.sh
#
set -euo pipefail
readonly COMPOSE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/compose.swift"

for language in en pl; do
    expected=""
    for zone in Europe/London UTC Europe/Warsaw Asia/Tokyo America/Los_Angeles; do
        clock="$(TZ="$zone" xcrun swift "$COMPOSE" --clock "$language")"
        if [[ -z "$expected" ]]; then
            expected="$clock"
        elif [[ "$clock" != "$expected" ]]; then
            echo "FAIL: the ${language} clock reads “${clock}” in ${zone}, “${expected}” in Europe/London" >&2
            exit 1
        fi
    done
    echo "    ${language} clock: ${expected}, in every zone"
done
