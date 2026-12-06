#!/usr/bin/env bash
# The quick test run for everyday work: the package tests on macOS (the whole package suite).
# It first runs scripts/test_pass_lines.py (the test of scripts/pass_lines.py, on a generated
# export); a failing test fails this script before the package tests start.
# It is not the end-of-phase gate: that stays scripts/test.sh.
#
# Usage: scripts/test-fast.sh [--hosted] [--filter <regex>]
#   --filter <regex>  only the package tests that match (passed to swift test --filter).
#   --hosted          also run the app's hosted unit tests (FinMusicTests) on the simulator.
#                     This INSTALLS AND LAUNCHES the app there: ask whether the simulator is
#                     free first. SIMULATOR_NAME must name it. The UI tests are not run.

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

hosted=0
filter=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --hosted) hosted=1 ;;
        --filter)
            [[ -n "${2:-}" && "${2:-}" != --* ]] || { echo "error: --filter needs a regular expression" >&2; exit 2; }
            filter="$2"
            shift
            ;;
        *) echo "error: unknown option $1 (see the top of scripts/test-fast.sh)" >&2; exit 2 ;;
    esac
    shift
done

arguments=(--package-path "$PACKAGE_PATH" --quiet)
if [[ -n "$filter" ]]; then
    arguments+=(--filter "$filter")
fi

echo "==> Export-to-table script test (scripts/test_pass_lines.py)"
( set -x; /usr/bin/python3 -I "$REPO_ROOT/scripts/test_pass_lines.py" )

echo "==> Package tests (swift test)"
( set -x; swift test "${arguments[@]}" )

if [[ "$hosted" == 0 ]]; then
    exit 0
fi

[[ -n "${SIMULATOR_NAME:-}" ]] || { echo "error: --hosted needs SIMULATOR_NAME (the simulator it may install on)" >&2; exit 2; }
require_project
DESTINATION="$(simulator_destination)"
mkdir -p "$BUILD_DIR"
rm -rf "$BUILD_DIR/TestsFast.xcresult"

echo "==> Hosted unit tests (xcodebuild test, FinMusicTests only)"
status=0
( set -x; xcodebuild test \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "$DESTINATION" \
    -parallel-testing-enabled NO \
    -only-testing:FinMusicTests \
    -resultBundlePath "$BUILD_DIR/TestsFast.xcresult" \
    -quiet 2> >(filter_xcodebuild_noise >&2) ) || status=$?

xcrun xcresulttool get test-results summary --path "$BUILD_DIR/TestsFast.xcresult" --compact 2>/dev/null \
    | /usr/bin/python3 -I -c '
import json, sys
s = json.load(sys.stdin)
print("Result: {result}  total={totalTestCount} passed={passedTests} failed={failedTests} skipped={skippedTests}".format(**s))
for f in s.get("testFailures", []):
    print("  FAILED:", f.get("testIdentifierString"), "-", f.get("failureText"))
' || echo "(could not summarize $BUILD_DIR/TestsFast.xcresult)"

exit "$status"
