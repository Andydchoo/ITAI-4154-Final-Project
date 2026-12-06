#!/usr/bin/env bash
# Runs the package tests on macOS, then the app's unit and UI tests on the iOS Simulator.
# Usage: scripts/test.sh [--package-only]

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "==> Package tests (swift test)"
( set -x; swift test --package-path "$PACKAGE_PATH" --quiet )

if [[ "${1:-}" == "--package-only" ]]; then
    exit 0
fi

require_project
DESTINATION="$(simulator_destination)"
mkdir -p "$BUILD_DIR"
rm -rf "$BUILD_DIR/Tests.xcresult"

echo "==> App tests (xcodebuild test)"
status=0
# Parallel testing runs on "Clone N of …" simulators. On 2026-10-21 (Xcode 27.1, iOS 27.0) the
# clones booted but the test runner never launched the app, twice in a row (stopped after
# 11 and 12 minutes); the same suite passed in under 3 minutes on the booted device itself.
( set -x; xcodebuild test \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "$DESTINATION" \
    -parallel-testing-enabled NO \
    -resultBundlePath "$BUILD_DIR/Tests.xcresult" \
    -quiet 2> >(filter_xcodebuild_noise >&2) ) || status=$?

xcrun xcresulttool get test-results summary --path "$BUILD_DIR/Tests.xcresult" --compact 2>/dev/null \
    | /usr/bin/python3 -I -c '
import json, sys
s = json.load(sys.stdin)
print("Result: {result}  total={totalTestCount} passed={passedTests} failed={failedTests} skipped={skippedTests}".format(**s))
for f in s.get("testFailures", []):
    print("  FAILED:", f.get("testIdentifierString"), "-", f.get("failureText"))
' || echo "(could not summarize $BUILD_DIR/Tests.xcresult)"

exit "$status"
