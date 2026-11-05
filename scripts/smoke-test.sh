#!/usr/bin/env bash
#
# Cold-launch smoke test.
#
# The unit tests are hosted on the app, so by the time they run the app has
# already bootstrapped successfully — they structurally cannot catch a crash in
# AppComposition, a decode trap on a malformed state file, or a menu-bar scene
# that dies on launch. This starts the built app the way a user would, waits
# until it says it has bootstrapped, and asserts it is still alive a few seconds
# later and quits cleanly.
#
# Bootstrapped means the app logged "Bootstrapped", which it does once its
# composition root is built and registered; a process that is merely alive is
# not enough. When the root cannot be built, the app puts up its "Sortbot can't
# start" alert and stays running behind it, and a quit asked for then is
# answered at once, there being no root to wait for — so a check that the
# process lived and then quit passed a launch that had failed.
#
# Quit is asked for the way Cmd-Q asks, with an Apple Event to that process,
# so it goes through applicationShouldTerminate. A SIGTERM would not: AppKit
# installs no handler for it, so the process dies on the spot and "shut down
# cleanly" would pass for an app whose quit path was broken. A clean quit is
# exit status 0, which the script collects: the app is its own child, kept
# under job control. Watching only for the process to go, as this used to,
# passed an app that crashed in applicationShouldTerminate — a SIGABRT ends
# the process just as surely as a quit does.
#
# Each launch runs a copy of the app re-signed under a bundle identifier of its
# own, one per language, so that it has a sandbox container of its own. A
# throwaway HOME, which this used to set, does nothing for a sandboxed app: the
# sandbox makes its home the container, whatever the environment says, so the
# "cold" launch read and wrote the development build's real container —
# withdrawing that build's reminders as it quit — and the Polish launch read
# what the English one had left. The containers are emptied before and after
# each launch. macOS does not let a script remove a container outright: what
# stays is containermanagerd's own record, and the next launch makes a fresh
# container from it. The copies are removed from LaunchServices afterwards so
# none can linger as a registered handler.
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
# Fixed rather than fresh for each run, so a Mac gains two containers and two
# Notifications entries at most, and never the development build's.
readonly SMOKE_ID="com.mateuszkosikowski.Sortbot.smoke-test"
readonly LANGUAGES=(en pl de fr es it pt-BR nl sv tr ja ko zh-Hans zh-Hant)
# AppLog's subsystem (Sources/Sortbot/Logging.swift), which the bootstrap line
# is logged under whatever the bundle identifier.
readonly SUBSYSTEM="com.mateuszkosikowski.Sortbot"

BUILD=1
SETTLE_SECONDS=5
# How long bootstrap may take: generous, for a first launch on a fresh runner,
# where the container is made from nothing.
readonly BOOT_SECONDS=60
# How long a quit may take: applicationShouldTerminate waits for work in
# flight, and a cold launch has none.
readonly QUIT_SECONDS=10

for arg in "$@"; do
    case "$arg" in
        --no-build) BUILD=0 ;;
        --seconds=*) SETTLE_SECONDS="${arg#*=}" ;;
        *) echo "unknown flag: $arg" >&2; exit 64 ;;
    esac
done

WORK_DIR="$(mktemp -d)"
APP_PID=""
STREAM_PID=""

# SIGINT rather than TERM: log stream finishes quietly on it, and bash says
# nothing about a job ended that way.
stop_stream() {
    if [[ -n "$STREAM_PID" ]]; then
        kill -INT "$STREAM_PID" 2>/dev/null || true
        wait "$STREAM_PID" 2>/dev/null || true
        STREAM_PID=""
    fi
}

# Empties the container of one smoke identifier, as far as macOS allows.
empty_container() {
    local id="$1"
    local container="$HOME/Library/Containers/$id"
    [[ -d "$container/Data" ]] || return 0
    # Through cfprefsd first, which would otherwise go on serving the next
    # launch the preferences it has cached for a file that is gone.
    defaults delete "$container/Data/Library/Preferences/$id" >/dev/null 2>&1 || true
    rm -rf "$container/Data" 2>/dev/null || true
    if [[ -d "$container/Data" ]]; then
        echo "FAIL: could not empty $container, so a launch there would not be cold" >&2
        return 1
    fi
}

cleanup() {
    if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
        kill -9 "$APP_PID" 2>/dev/null || true
    fi
    stop_stream
    local language
    for language in "${LANGUAGES[@]}"; do
        if [[ -d "$WORK_DIR/$language/Sortbot.app" ]]; then
            lsregister -u "$WORK_DIR/$language/Sortbot.app" 2>/dev/null || true
        fi
        empty_container "$SMOKE_ID.$language" || true
    done
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

PATH="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support:$PATH"

cd "$REPO_ROOT"

if [[ "$BUILD" -eq 1 ]]; then
    echo "==> building"
    xcodegen generate >/dev/null
    # -quiet, not >/dev/null: a nightly failure has to say what failed.
    xcodebuild -project Sortbot.xcodeproj -scheme Sortbot \
        -destination 'platform=macOS' build -quiet
fi

BUILT_APP="$(xcodebuild -project Sortbot.xcodeproj -scheme Sortbot \
    -destination 'platform=macOS' -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $2; exit}')/Sortbot.app"

if [[ ! -d "$BUILT_APP" ]]; then
    echo "FAIL: no built app at $BUILT_APP" >&2
    exit 1
fi

# A copy of the built app under the given bundle identifier, so the product
# directory gains no launch state and the copy a container of its own. Signed
# ad hoc, as the build signs it to run locally, keeping the entitlements — the
# sandbox among them — and the flags. The signature's identifier is taken from
# the new bundle identifier, and the container is named after it.
copy_as() {
    local id="$1" app="$2"
    mkdir -p "$(dirname "$app")"
    ditto "$BUILT_APP" "$app"
    plutil -replace CFBundleIdentifier -string "$id" "$app/Contents/Info.plist"
    codesign --force --sign - --preserve-metadata=entitlements,flags "$app" 2>/dev/null
    local signed
    signed="$(codesign -dv "$app" 2>&1 | awk -F= '/^Identifier=/{print $2}')"
    if [[ "$signed" != "$id" ]]; then
        echo "FAIL: the copy is signed as ${signed:-nothing}, not $id" >&2
        exit 1
    fi
}

launch_in() {
    local language="$1"
    local id="$SMOKE_ID.$language"
    local app="$WORK_DIR/$language/Sortbot.app"

    echo "==> launching in $language, as $id"
    copy_as "$id" "$app"
    # Cold even when an earlier run was stopped before it could tidy up.
    empty_container "$id"

    # Listening before the launch, so the line cannot come and go unheard.
    # Every app built from this source logs it, so it is told apart by pid.
    local stream="$WORK_DIR/$language/bootstrap.ndjson"
    /usr/bin/log stream --style ndjson \
        --predicate "subsystem == \"$SUBSYSTEM\" AND eventMessage == \"Bootstrapped\"" \
        >"$stream" 2>&1 &
    STREAM_PID=$!
    until grep -q '^Filtering' "$stream"; do
        if ! kill -0 "$STREAM_PID" 2>/dev/null; then
            echo "FAIL: log stream did not start:" >&2
            cat "$stream" >&2
            exit 1
        fi
        sleep 0.1
    done

    "$app/Contents/MacOS/Sortbot" -AppleLanguages "($language)" &
    APP_PID=$!

    local status=0
    local bootstrapped="\"processID\":$APP_PID[,}]"
    for _ in $(seq 1 $((BOOT_SECONDS * 4))); do
        grep -q "$bootstrapped" "$stream" && break
        if ! kill -0 "$APP_PID" 2>/dev/null; then
            wait "$APP_PID" || status=$?
            echo "FAIL: the app exited during bootstrap in $language (status $status)" >&2
            exit 1
        fi
        sleep 0.25
    done
    stop_stream
    if ! grep -q "$bootstrapped" "$stream"; then
        echo "FAIL: the app never said it had bootstrapped in $language, ${BOOT_SECONDS}s" \
            "after launch: stuck behind its \"can't start\" alert, or hung" >&2
        exit 1
    fi
    echo "    bootstrapped"

    sleep "$SETTLE_SECONDS"

    if ! kill -0 "$APP_PID" 2>/dev/null; then
        wait "$APP_PID" || status=$?
        echo "FAIL: the app exited after bootstrap in $language (status $status)" >&2
        exit 1
    fi
    echo "    still running ${SETTLE_SECONDS}s later"

    # By process, never by bundle id: an earlier run's copy, still running
    # under the same id, must not be the one that quits.
    if ! osascript -l JavaScript -e "ObjC.import('AppKit');
        \$.NSRunningApplication.runningApplicationWithProcessIdentifier($APP_PID).terminate" \
        >/dev/null 2>&1; then
        echo "FAIL: could not ask the app to quit in $language" >&2
        exit 1
    fi
    # Bounded: wait on its own would wait for ever on an app that never quits.
    for _ in $(seq 1 $((QUIT_SECONDS * 4))); do
        kill -0 "$APP_PID" 2>/dev/null || break
        sleep 0.25
    done
    if kill -0 "$APP_PID" 2>/dev/null; then
        echo "FAIL: the app did not quit within ${QUIT_SECONDS}s of being asked in $language" >&2
        exit 1
    fi
    wait "$APP_PID" || status=$?
    APP_PID=""
    if [[ "$status" -ne 0 ]]; then
        # 128 + n is death by signal n: 134 is an abort, 139 a crash.
        echo "FAIL: the app quit with status $status in $language, not 0" >&2
        exit 1
    fi
    echo "    quit cleanly"
    lsregister -u "$app" 2>/dev/null || true
    empty_container "$id"
}

for language in "${LANGUAGES[@]}"; do
    launch_in "$language"
done

echo "PASS: cold launch, bootstrap and quit are clean in every language"
