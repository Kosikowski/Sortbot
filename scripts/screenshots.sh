#!/usr/bin/env bash
#
# App Store screenshots (docs/06-app-store-screenshots.md).
#
# Builds the Debug-Screenshots configuration, drives it into every scene with
# the SortbotScreenshots UI tests, exports the captures from the result
# bundle and composes the 2880 x 1800 panels App Store Connect takes.
#
#   scripts/screenshots.sh                      shoot everything, then compose
#   scripts/screenshots.sh --build-only         compile the configuration and its
#                                               tests; launches nothing
#   scripts/screenshots.sh --compose-only       compose again from kept captures;
#                                               fails, keeping the last panels, when
#                                               a panel has no capture
#   scripts/screenshots.sh --only=testReceipt --locales=en --appearances=light
#
# The run takes over the mouse and keyboard for a few minutes. Turn on Do Not
# Disturb first: a notification banner lands in whatever is being captured.
#
# Captures go under build/screenshots (ignored by git), panels under Design:
#   captures/<scene>__<locale>__<appearance>.png   raw captures, kept between runs
#   captures/<scene>__<locale>__<appearance>.json  when each was taken, for the
#                                                  menu bar clock
#   Design/Screenshots/<locale>/NN-<panel>.png     what goes to App Store Connect
#
set -euo pipefail

readonly REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly OUT="$REPO_ROOT/build/screenshots"
readonly CAPTURES="$OUT/captures"
readonly PANELS="$REPO_ROOT/Design/Screenshots"
readonly SPEC="$REPO_ROOT/scripts/screenshots"
readonly XCODEBUILD=(xcodebuild -project Sortbot.xcodeproj -scheme SortbotScreenshots
    -destination 'platform=macOS')

MODE=all
ONLY=()
# The first release ships English, light panels only. Polish and dark still
# shoot and compose — ask for them with --locales=en,pl --appearances=light,dark
# and add "pl" to panels.json.
LOCALES="en"
APPEARANCES="light"

for arg in "$@"; do
    case "$arg" in
        --build-only) MODE=build ;;
        --compose-only) MODE=compose ;;
        --only=*) ONLY+=("-only-testing:SortbotScreenshots/AppStoreScreenshots/${arg#*=}") ;;
        --locales=*) LOCALES="${arg#*=}"; LOCALES="${LOCALES//,/ }" ;;
        --appearances=*) APPEARANCES="${arg#*=}"; APPEARANCES="${APPEARANCES//,/ }" ;;
        *) echo "unknown flag: $arg" >&2; exit 64 ;;
    esac
done

cd "$REPO_ROOT"

# Composes into a folder of its own, and puts it in place of the panels only
# when every panel was made. A capture that is missing fails the composer; the
# whole folder used to be replaced regardless, so a panel with no capture
# simply dropped out of the set with the run exiting 0. Now the last complete
# set stays where it is.
compose() {
    echo "==> composing panels"
    local fresh="$OUT/panels.new"
    rm -rf "$fresh"
    if ! xcrun swift "$SPEC/compose.swift" "$SPEC/panels.json" "$CAPTURES" "$fresh"; then
        rm -rf "$fresh"
        echo "FAIL: panels not replaced; $PANELS keeps the last complete set" >&2
        return 1
    fi
    rm -rf "$PANELS"
    # Explicit: errexit is off inside a function called before ||.
    mv "$fresh" "$PANELS" || return 1
    echo "    $PANELS"
}

if [[ "$MODE" == compose ]]; then
    compose
    exit $?
fi

if [[ "$MODE" == all ]]; then
    xcrun swift "$SPEC/check-screen.swift"
fi

# Built before anything is cleared, so a compile error costs a build and not the
# captures already kept. Xcode's build rewrites the string catalogue it
# extracts into, which would leave a screenshot run with a dirty tree.
echo "==> building the screenshot configuration"
catalogue="$(mktemp)"
cp Resources/Localizable.xcstrings "$catalogue"
restore_catalogue() {
    cmp -s "$catalogue" Resources/Localizable.xcstrings || cp "$catalogue" Resources/Localizable.xcstrings
    rm -f "$catalogue"
}
trap restore_catalogue EXIT

xcodegen generate >/dev/null
"${XCODEBUILD[@]}" build-for-testing -quiet
restore_catalogue
trap - EXIT

echo "==> checking the composer"
"$SPEC/test-compose.sh"

if [[ "$MODE" == build ]]; then
    echo "==> built; nothing launched"
    exit 0
fi

echo "==> shooting ($LOCALES / $APPEARANCES)"
readonly RESULT="$OUT/results/Screenshots.xcresult"
rm -rf "$RESULT"
mkdir -p "$(dirname "$RESULT")"
status=0
TEST_RUNNER_SCREENSHOT_LOCALES="$LOCALES" TEST_RUNNER_SCREENSHOT_APPEARANCES="$APPEARANCES" \
    "${XCODEBUILD[@]}" test-without-building -resultBundlePath "$RESULT" ${ONLY[@]+"${ONLY[@]}"} \
    >"$OUT/results/test.log" 2>&1 || status=$?
grep -E "^Test Case .*(passed|failed)|error:|\*\* TEST" "$OUT/results/test.log" || true

echo "==> exporting captures"
exported="$(mktemp -d)"
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$exported" >/dev/null
mkdir -p "$CAPTURES"
# Each file is renamed to the attachment's own name, the part before the
# index and UUID xcresulttool appends to it. Beside it goes when it was taken,
# in this Mac's time and with its offset, so the composer's clock agrees with
# the invented Mac — which dates everything from launch — wherever it composes.
python3 - "$exported" "$CAPTURES" <<'PY'
import json, re, shutil, sys, pathlib
from datetime import datetime
exported, captures = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
count = 0
for test in json.loads((exported / "manifest.json").read_text()):
    for attachment in test.get("attachments", []):
        name = re.match(r"(.+?__[a-z]+__[a-z]+)", attachment["suggestedHumanReadableName"])
        if name:
            shutil.copy(exported / attachment["exportedFileName"], captures / f"{name.group(1)}.png")
            taken = datetime.fromtimestamp(attachment["timestamp"]).astimezone()
            (captures / f"{name.group(1)}.json").write_text(
                json.dumps({"takenAt": taken.isoformat(timespec="seconds")}) + "\n"
            )
            count += 1
print(f"    {count} captures in {captures}")
PY
rm -rf "$exported"

composed=0
compose || composed=$?

if [[ "$status" -ne 0 ]]; then
    echo "Some scenes failed; their panels use whatever captures earlier runs kept." >&2
    exit 1
fi
exit "$composed"
