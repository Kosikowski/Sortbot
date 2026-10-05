#!/bin/bash
# Runs every test under Thread Sanitizer.
#
# The app's own bundle holds 4 tests; the rest live in the packages, and that is
# where the concurrency is — the coordinator, the watch service, the suggestion
# pipeline. Sanitising only the scheme's test plan would sanitise almost nothing,
# so the packages are run explicitly.
#
# Flags after the script's name go to scripts/test-modules.sh — on CI,
# --allow-failure=TidyIntelligence, which needs what a hosted runner lacks.
set -euo pipefail
cd "$(dirname "$0")/.."

failed=0
scripts/test-modules.sh --sanitize --limit=25 "$@" || failed=1

printf '==> app test bundle\n'
xcodebuild -project Sortbot.xcodeproj -scheme Sortbot \
    -destination 'platform=macOS' -testPlan Sanitised test || failed=1

if [ "$failed" -ne 0 ]; then
    echo "FAIL: sanitised run reported problems"
    exit 1
fi
echo "PASS: no races or undefined behaviour reported"
