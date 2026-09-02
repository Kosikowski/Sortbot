#!/bin/bash
# Runs every test under Thread Sanitizer.
#
# The app's own bundle holds 4 tests; the rest live in the packages, and that is
# where the concurrency is — the coordinator, the watch service, the suggestion
# pipeline. Sanitising only the scheme's test plan would sanitise almost nothing,
# so the packages are run explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."

MODULES=(
    TidyDomain TidyApplication TidyFileSystem TidyIntelligence
    TidyLoginItem TidyNotifications TidyPersistence TidyUI TidyWatch
)

failed=0
for module in "${MODULES[@]}"; do
    printf '==> %s\n' "$module"
    if ! xcrun swift test --package-path "Modules/$module" --sanitize=thread; then
        failed=1
    fi
done

printf '==> app test bundle\n'
xcodebuild -project TidyFolder.xcodeproj -scheme TidyFolder \
    -destination 'platform=macOS' -testPlan Sanitised test || failed=1

if [ "$failed" -ne 0 ]; then
    echo "FAIL: sanitised run reported problems"
    exit 1
fi
echo "PASS: no races or undefined behaviour reported"
