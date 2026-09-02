#!/bin/bash
# Builds the throwaway spike into a real .app bundle (LSUIElement, ad-hoc signed),
# runs it unattended, and prints the JSON probe report.
set -euo pipefail

cd "$(dirname "$0")"
BUILD_DIR="build"
APP="$BUILD_DIR/MenuBarSpike.app"
REPORT="$PWD/$BUILD_DIR/spike-report.json"

rm -rf "$BUILD_DIR"
mkdir -p "$APP/Contents/MacOS"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>MenuBarSpike</string>
    <key>CFBundleIdentifier</key><string>com.mateuszkosikowski.TidyFolder.MenuBarSpike</string>
    <key>CFBundleName</key><string>MenuBarSpike</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

xcrun swiftc \
    -target arm64-apple-macos26.0 \
    -swift-version 6 \
    -parse-as-library \
    -O \
    -o "$APP/Contents/MacOS/MenuBarSpike" \
    SpikeApp.swift

codesign --force --sign - "$APP" >/dev/null 2>&1

# Launch through LaunchServices (how the app really starts) rather than exec'ing
# the binary — direct exec leaves the app unable to activate, which skews every
# window/activation probe.
echo "== running spike via LaunchServices =="
open -W --env "SPIKE_OUTPUT=$REPORT" "$APP" || true

if [[ -f "$REPORT" ]]; then
    echo "== report =="
    cat "$REPORT"
else
    echo "NO REPORT WRITTEN — spike did not reach the end of its probe sequence" >&2
    exit 1
fi
