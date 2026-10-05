#!/usr/bin/env bash
#
# The UI tests: the Debug-Screenshots build, on the invented Mac of DemoMac,
# driven through Settings by XCUITest.
#
# Takes over the mouse and keyboard for a minute or two, so it is kept out of
# the Sortbot scheme's tests. macOS asks once for the test runner to control
# the computer (Privacy & Security › Accessibility).
#
#   scripts/ui-tests.sh
#   scripts/ui-tests.sh --only=testTickingARuleForOneFolderLeavesTheOthersAlone
#
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

ONLY=()
for arg in "$@"; do
    case "$arg" in
        # A test name, or Class/test for one outside RuleScopeUITests.
        --only=*/*) ONLY+=("-only-testing:SortbotUITests/${arg#*=}") ;;
        --only=*) ONLY+=("-only-testing:SortbotUITests/RuleScopeUITests/${arg#*=}") ;;
        *) echo "unknown flag: $arg" >&2; exit 64 ;;
    esac
done

xcodegen generate >/dev/null
exec xcodebuild -project Sortbot.xcodeproj -scheme SortbotUITests \
    -destination 'platform=macOS' "${ONLY[@]+"${ONLY[@]}"}" test
