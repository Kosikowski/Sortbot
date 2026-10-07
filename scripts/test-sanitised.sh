#!/bin/bash
# Runs every test under Thread Sanitizer.
#
# The app's own bundle holds about two hundred tests; some two thousand more live
# in the packages, and that is where the concurrency is — the coordinator, the
# watch service, the suggestion pipeline. Sanitising only the scheme's test plan
# would leave most of it out, so the packages are run explicitly, then the app's
# bundle.
#
# Flags after the script's name go to scripts/test-modules.sh. On a Mac without
# Apple Intelligence, set SORTBOT_SKIP_ON_DEVICE_AI=1, as the nightly run does:
# see that script.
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
echo "PASS: Thread Sanitizer reported no races"
