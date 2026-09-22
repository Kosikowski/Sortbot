#!/usr/bin/env bash
#
# Cold-launch smoke test.
#
# The unit tests are hosted on the app, so by the time they run the app has
# already bootstrapped successfully — they structurally cannot catch a crash in
# AppComposition, a decode trap on a malformed state file, or a menu-bar scene
# that dies on launch. This starts the built app the way a user would, waits out
# bootstrap, and asserts it is still alive and quits cleanly.
#
# Quit is asked for the way Cmd-Q asks, with an Apple Event to that process,
# so it goes through applicationShouldTerminate. A SIGTERM would not: AppKit
# installs no handler for it, so the process dies on the spot and "shut down
# cleanly" would pass for an app whose quit path was broken.
#
# The run is pointed at a throwaway HOME so it never reads or writes the real
# Application Support state, and the app is removed from LaunchServices
# afterwards so a temp copy cannot linger as a registered handler.
#
# It runs twice: once in English and once in Polish. A localised app can fail
# on launch in one language only — a format specifier that does not match its
# argument crashes when that string is first read, and never in the language it
# was written in.
#
#   scripts/smoke-test.sh [--no-build] [--seconds=5]
#
set -euo pipefail

readonly REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly BUNDLE_ID="com.mateuszkosikowski.TidyFolder"

BUILD=1
SETTLE_SECONDS=5

for arg in "$@"; do
    case "$arg" in
        --no-build) BUILD=0 ;;
        --seconds=*) SETTLE_SECONDS="${arg#*=}" ;;
        *) echo "unknown flag: $arg" >&2; exit 64 ;;
    esac
done

WORK_DIR="$(mktemp -d)"
APP_PID=""

cleanup() {
    if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
        kill -9 "$APP_PID" 2>/dev/null || true
    fi
    if [[ -d "$WORK_DIR/Tidy Folders.app" ]]; then
        lsregister -u "$WORK_DIR/Tidy Folders.app" 2>/dev/null || true
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

PATH="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support:$PATH"

cd "$REPO_ROOT"

if [[ "$BUILD" -eq 1 ]]; then
    echo "==> building"
    xcodegen generate >/dev/null
    xcodebuild -project TidyFolder.xcodeproj -scheme TidyFolder \
        -destination 'platform=macOS' build >/dev/null
fi

BUILT_APP="$(xcodebuild -project TidyFolder.xcodeproj -scheme TidyFolder \
    -destination 'platform=macOS' -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $2; exit}')/Tidy Folders.app"

if [[ ! -d "$BUILT_APP" ]]; then
    echo "FAIL: no built app at $BUILT_APP" >&2
    exit 1
fi

# Run a copy: the real product directory must not gain launch state.
ditto "$BUILT_APP" "$WORK_DIR/Tidy Folders.app"

launch_in() {
    local language="$1"
    local home="$WORK_DIR/home-$language"

    echo "==> launching in $language"
    mkdir -p "$home"
    HOME="$home" "$WORK_DIR/Tidy Folders.app/Contents/MacOS/Tidy Folders" \
        -AppleLanguages "($language)" &
    APP_PID=$!
    # Detach from job control so the app's exit is not reported as if the run
    # had failed.
    disown "$APP_PID" 2>/dev/null || true

    sleep "$SETTLE_SECONDS"

    if ! kill -0 "$APP_PID" 2>/dev/null; then
        wait "$APP_PID" 2>/dev/null || true
        echo "FAIL: the app exited during bootstrap in $language" >&2
        exit 1
    fi
    echo "    still running after ${SETTLE_SECONDS}s"

    # By process, never by bundle id: a copy of Tidy Folders the user is running
    # has the same id, and must not be the one that quits.
    if ! osascript -l JavaScript -e "ObjC.import('AppKit');
        \$.NSRunningApplication.runningApplicationWithProcessIdentifier($APP_PID).terminate" \
        >/dev/null 2>&1; then
        echo "FAIL: could not ask the app to quit in $language" >&2
        exit 1
    fi
    for _ in $(seq 1 40); do
        kill -0 "$APP_PID" 2>/dev/null || break
        sleep 0.25
    done

    if kill -0 "$APP_PID" 2>/dev/null; then
        echo "FAIL: the app did not quit when asked in $language" >&2
        exit 1
    fi
    APP_PID=""
}

launch_in en
launch_in pl

echo "PASS: cold launch, bootstrap and quit are clean in en and pl"
