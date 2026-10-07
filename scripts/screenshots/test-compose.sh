#!/usr/bin/env bash
#
# The composer draws the menu bar clock as the Mac that took the capture read
# it, on every Mac, whatever its time zone: a panel is meant to come out the
# same from the same captures.
#
# And it fails when a panel has no capture, naming it, rather than leaving the
# panel out of a set it still calls whole: a set short of a panel once went to
# composing with a count of eight and an exit status of 0.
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

# A two-panel set with one capture, then with both.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/spec/captions" "$work/captures"
cat >"$work/spec/panels.json" <<'JSON'
{
  "size": [640, 400],
  "locales": ["en"],
  "panels": [
    { "name": "01-first", "capture": "first", "appearance": "light", "caption": "first" },
    { "name": "02-second", "capture": "second", "appearance": "light", "caption": "second" }
  ]
}
JSON
cat >"$work/spec/captions/en.json" <<'JSON'
{ "first": { "title": "First" }, "second": { "title": "Second" } }
JSON
# A plain 160 x 100 PNG, with nothing but Python's standard library.
capture() {
    python3 - "$1" <<'PY'
import struct, sys, zlib
width, height = 160, 100
rows = b"".join(b"\x00" + b"\x70\x90\xc0" * width for _ in range(height))
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
with open(sys.argv[1], "wb") as png:
    png.write(b"\x89PNG\r\n\x1a\n"
              + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
              + chunk(b"IDAT", zlib.compress(rows))
              + chunk(b"IEND", b""))
PY
}
capture "$work/captures/first__en__light.png"

status=0
output="$(xcrun swift "$COMPOSE" "$work/spec/panels.json" "$work/captures" "$work/short" 2>&1)" || status=$?
if [[ "$status" -eq 0 ]]; then
    echo "FAIL: the composer passed a set with a panel missing its capture:" >&2
    echo "$output" >&2
    exit 1
fi
for said in "en: 1 of 2 panels" "second__en__light.png"; do
    if [[ "$output" != *"$said"* ]]; then
        echo "FAIL: the composer did not say “${said}” of a set short of a capture:" >&2
        echo "$output" >&2
        exit 1
    fi
done
echo "    a missing capture fails the set, and is named"

capture "$work/captures/second__en__light.png"
output="$(xcrun swift "$COMPOSE" "$work/spec/panels.json" "$work/captures" "$work/whole" 2>&1)" || {
    echo "FAIL: the composer refused a whole set:" >&2
    echo "$output" >&2
    exit 1
}
for panel in 01-first 02-second; do
    size="$(sips -g pixelWidth -g pixelHeight "$work/whole/en/$panel.png" | awk '/pixel/{printf "%s ", $2}')"
    if [[ "$size" != "640 400 " ]]; then
        echo "FAIL: $panel.png is ${size:-missing}, not 640 x 400" >&2
        exit 1
    fi
done
if [[ "$output" != *"en: 2 of 2 panels"* ]]; then
    echo "FAIL: the composer did not count a whole set as 2 of 2:" >&2
    echo "$output" >&2
    exit 1
fi
echo "    a whole set composes, every panel at its size"
