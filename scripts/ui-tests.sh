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
#   scripts/ui-tests.sh --only=PlanKeyboardUITests
#   scripts/ui-tests.sh --only=PlanKeyboardUITests/testEscapeLeavesAnUntouchedPlanAndAsksAboutOneWithChoices
#
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

ONLY=()
for arg in "$@"; do
    case "$arg" in
        # Class/test, a whole class, or a test of RuleScopeUITests by name. A
        # class named alone used to be read as a RuleScopeUITests test that
        # does not exist, and the run passed having run nothing.
        --only=*/*) ONLY+=("-only-testing:SortbotUITests/${arg#*=}") ;;
        --only=*UITests) ONLY+=("-only-testing:SortbotUITests/${arg#*=}") ;;
        --only=*) ONLY+=("-only-testing:SortbotUITests/RuleScopeUITests/${arg#*=}") ;;
        *) echo "unknown flag: $arg" >&2; exit 64 ;;
    esac
done

xcodegen generate >/dev/null
exec xcodebuild -project Sortbot.xcodeproj -scheme SortbotUITests \
    -destination 'platform=macOS' "${ONLY[@]+"${ONLY[@]}"}" test
