#!/usr/bin/env bash
# Opt-in tests against a real Jellyfin server. Nothing here writes library data, favorites,
# playlists or play state (the Phase 06 and 07 probes send GET requests only).
#
# Environment (or a gitignored .env.test at the repo root, sourced and never printed):
#   JF_TEST_URL          server address; enables the unauthenticated checks
#   JF_TEST_USER         } enable sign-in, session probe, legacy-auth matrix and sign-out
#   JF_TEST_PASSWORD     }
#   JF_TEST_ALIAS_URL    optional second address of the same server (ServerId check)
#   JF_ATS_URLS          optional, space-separated base URLs for the ATS matrix, measured
#                        inside the app on the simulator (unauthenticated requests only)
#   LIVE_FILTER          optional swift test filter, e.g. LiveMediaProbeTests (LiveDownloadProbeTests,
#                        the Phase 05 transcode-format probe, runs only when named here; so does
#                        LiveLibraryFormatProbeTests, the Phase 36 count of the library's formats)
#   LIVE_APP=1           also runs the app's live tests on the simulator (LiveArtworkTests, LiveDownloadTests),
#                        with the JF_TEST_* values forwarded as TEST_RUNNER_JF_TEST_*
#   LIVE_DEVICE=<UDID>   with LIVE_APP=1: run them on that iPhone (unlocked) instead
#
# xcodebuild forwards variables to the simulator test runner only with a TEST_RUNNER_ prefix.
# Missing variables mean SKIPPED (NOT VERIFIED), never "passed".

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

if [[ -f "$REPO_ROOT/.env.test" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "$REPO_ROOT/.env.test"
    set +a
fi

if [[ -z "${JF_TEST_URL:-}" && -z "${JF_ATS_URLS:-}" ]]; then
    echo "SKIPPED: live Jellyfin tests need JF_TEST_URL (and JF_TEST_USER/JF_TEST_PASSWORD) or JF_ATS_URLS (NOT VERIFIED)."
    exit 0
fi

status=0
LIVE_FILTER="${LIVE_FILTER:-LiveServerTests|LiveLibraryProbeTests|LiveMediaProbeTests|LiveDownloadEngineTests|LivePersonalizationProbeTests|LiveVisualsProbeTests}"

if [[ -n "${JF_TEST_URL:-}" ]]; then
    echo "==> Live package tests (swift test --filter '$LIVE_FILTER')"
    if [[ -z "${JF_TEST_USER:-}" || -z "${JF_TEST_PASSWORD:-}" ]]; then
        echo "NOTE: JF_TEST_USER/JF_TEST_PASSWORD not set: sign-in checks are SKIPPED (NOT VERIFIED)."
    fi
    # Serial: concurrent sign-ins of several suites got 403 from the 12.1.0 server (2026-10-22).
    # Only result lines and the tests' own LIVE: summaries (which never contain secrets).
    swift test --package-path "$PACKAGE_PATH" --no-parallel --filter "$LIVE_FILTER" 2>&1 \
        | grep -E '^(✔|✘|➜|LIVE:)|error:|recorded an issue' || status=1
    [[ "${PIPESTATUS[0]}" == 0 ]] || status=1
fi

if [[ "${LIVE_APP:-}" == "1" && -n "${JF_TEST_URL:-}" ]]; then
    require_project
    if [[ -n "${LIVE_DEVICE:-}" ]]; then
        DESTINATION="platform=iOS,id=$LIVE_DEVICE"
    else
        DESTINATION="$(simulator_destination)"
    fi
    mkdir -p "$BUILD_DIR"
    rm -rf "$BUILD_DIR/LiveApp.xcresult" "$BUILD_DIR/LiveApp-attachments"
    for name in JF_TEST_URL JF_TEST_USER JF_TEST_PASSWORD; do
        if [[ -n "${!name:-}" ]]; then export "TEST_RUNNER_$name=${!name}"; fi
    done
    echo "==> Live app tests on ${LIVE_DEVICE:+the device }${LIVE_DEVICE:-the simulator} (xcodebuild test -only-testing:FinMusicTests/LiveArtworkTests -only-testing:FinMusicTests/LiveDownloadTests)"
    ( set -x; xcodebuild test \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -destination "$DESTINATION" \
        -parallel-testing-enabled NO \
        -only-testing:FinMusicTests/LiveArtworkTests \
        -only-testing:FinMusicTests/LiveDownloadTests \
        -resultBundlePath "$BUILD_DIR/LiveApp.xcresult" \
        -quiet 2> >(filter_xcodebuild_noise >&2) ) || status=1
    xcrun xcresulttool get test-results tests --path "$BUILD_DIR/LiveApp.xcresult" --compact 2>/dev/null \
        | /usr/bin/python3 -I -c '
import json, sys
def walk(node):
    if node.get("nodeType") == "Test Case":
        print("  {}: {}".format(node.get("name"), node.get("result")))
    for child in node.get("children", []):
        walk(child)
for node in json.load(sys.stdin).get("testNodes", []):
    walk(node)
' || echo "(could not summarize $BUILD_DIR/LiveApp.xcresult)"
    xcrun xcresulttool export attachments --path "$BUILD_DIR/LiveApp.xcresult" \
        --output-path "$BUILD_DIR/LiveApp-attachments" >/dev/null 2>&1 || true
    find "$BUILD_DIR/LiveApp-attachments" -type f ! -name '*.json' -exec grep -h '^LIVE:' {} + 2>/dev/null \
        || echo "(no LIVE attachment in $BUILD_DIR/LiveApp.xcresult)"
fi

if [[ -n "${JF_ATS_URLS:-}" ]]; then
    require_project
    DESTINATION="$(simulator_destination)"
    mkdir -p "$BUILD_DIR"
    rm -rf "$BUILD_DIR/ATS.xcresult"
    export TEST_RUNNER_JF_ATS_URLS="$JF_ATS_URLS"
    echo "==> ATS matrix (xcodebuild test -only-testing:FinMusicTests/ATSMatrixTests)"
    xcodebuild test \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -destination "$DESTINATION" \
        -parallel-testing-enabled NO \
        -only-testing:FinMusicTests/ATSMatrixTests \
        -resultBundlePath "$BUILD_DIR/ATS.xcresult" 2>&1 \
        | grep -E '\*\* TEST|error:' || true
    [[ "${PIPESTATUS[0]}" == 0 ]] || status=1
    rm -rf "$BUILD_DIR/ATS-attachments"
    xcrun xcresulttool export attachments --path "$BUILD_DIR/ATS.xcresult" \
        --output-path "$BUILD_DIR/ATS-attachments" >/dev/null 2>&1 || true
    find "$BUILD_DIR/ATS-attachments" -type f ! -name '*.json' -exec grep -h 'ATS-MATRIX' {} + 2>/dev/null \
        || echo "(no ATS-MATRIX attachment found in $BUILD_DIR/ATS.xcresult)"
fi

exit "$status"
