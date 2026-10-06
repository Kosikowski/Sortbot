#!/usr/bin/env bash
#
# The composer draws the menu bar clock as the Mac that took the capture read
# it, on every Mac, whatever its time zone: a panel is meant to come out the
# same from the same captures.
#
#   scripts/screenshots/test-compose.sh
#
set -euo pipefail
readonly COMPOSE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/compose.swift"
readonly TAKEN="2026-09-25T10:41:00+01:00"

for language in en pl; do
    case "$language" in
        en) expected="Fri 25 Sep  10:41" ;;
        pl) expected="pt. 25 wrz  10:41" ;;
    esac
    for zone in Europe/London UTC Europe/Warsaw Asia/Tokyo America/Los_Angeles; do
        clock="$(TZ="$zone" xcrun swift "$COMPOSE" --clock "$language" "$TAKEN")"
        if [[ "$clock" != "$expected" ]]; then
            echo "FAIL: the ${language} clock for ${TAKEN} reads “${clock}” in ${zone}, not “${expected}”" >&2
            exit 1
        fi
    done
    echo "    ${language} clock: ${expected}, in every zone"
done
