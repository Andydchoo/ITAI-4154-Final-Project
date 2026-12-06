#!/usr/bin/env bash
# Phase 03 data-store benchmark: SwiftData vs Core Data vs SQLite + FTS5, ~50k synthetic tracks.
# Each candidate runs in its own test process (separate memory numbers). Release build with
# testability, so the measured code is optimized like the shipping app. Only the hosted
# FinMusicTests bundle is built: on a device it is signed with the app's profile, while the
# UI-test runner would need its own provisioning profile.
#
# Usage: scripts/benchmark.sh                     (simulator; SIMULATOR_NAME to pick one)
#        scripts/benchmark.sh --device <UDID>     (physical iPhone, unlocked; see `xcrun devicectl list devices`)
#        CANDIDATES="sqlite coredata" scripts/benchmark.sh
#        CANDIDATES=app scripts/benchmark.sh     (the shipping LibraryModel/LibrarySync at 50k songs)
#        CANDIDATES=fuzzy scripts/benchmark.sh   (Phase 16 typo-tolerance options at 50k songs)
#        CONFIGURATION=Debug scripts/benchmark.sh

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_project

if [[ "${1:-}" == "--device" ]]; then
    [[ -n "${2:-}" ]] || { echo "error: --device needs a UDID" >&2; exit 2; }
    DESTINATION="platform=iOS,id=$2"
    LABEL="device"
else
    DESTINATION="$(simulator_destination)"
    LABEL="simulator"
fi
CANDIDATES="${CANDIDATES:-sqlite coredata swiftdata}"
CONFIGURATION="${CONFIGURATION:-Release}"
DERIVED="$BUILD_DIR/BenchmarkDerivedData"
mkdir -p "$BUILD_DIR"

echo "==> Build for testing ($CONFIGURATION, $LABEL)"
( set -x; xcodebuild build-for-testing \
    -project "$PROJECT" -scheme "$SCHEME" -destination "$DESTINATION" \
    -configuration "$CONFIGURATION" ENABLE_TESTABILITY=YES \
    -derivedDataPath "$DERIVED" -only-testing:FinMusicTests \
    -quiet 2> >(filter_xcodebuild_noise >&2) )

status=0
for candidate in $CANDIDATES; do
    result="$BUILD_DIR/Benchmark-$LABEL-$candidate.xcresult"
    rm -rf "$result" "$result-attachments"
    echo "==> Benchmark $candidate"
    export TEST_RUNNER_FINMUSIC_BENCHMARK="$candidate"
    ( set -x; xcodebuild test-without-building \
        -project "$PROJECT" -scheme "$SCHEME" -destination "$DESTINATION" \
        -configuration "$CONFIGURATION" -derivedDataPath "$DERIVED" \
        -parallel-testing-enabled NO \
        -only-testing:FinMusicTests/StoreBenchmarkTests -only-testing:FinMusicTests/AppSyncBenchmarkTests \
        -only-testing:FinMusicTests/FuzzySearchBenchmarkTests \
        -resultBundlePath "$result" -quiet 2> >(filter_xcodebuild_noise >&2) ) || status=1
    xcrun xcresulttool export attachments --path "$result" --output-path "$result-attachments" >/dev/null 2>&1 || true
    find "$result-attachments" -type f ! -name '*.json' -exec grep -h '^BENCH:' {} + 2>/dev/null \
        || echo "(no BENCH attachment in $result)"
done
exit "$status"
