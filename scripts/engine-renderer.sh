#!/usr/bin/env bash
# Phase 35 (increment 1c): FinMusic's own engine on Apple's real AVSampleBufferAudioRenderer and
# AVSampleBufferRenderSynchronizer (FinMusicTests/EngineRendererDeviceTests), muted, against a
# loopback range server inside the test process (127.0.0.1 only, generated FLAC fixtures and a 5.1
# WAV made by the test, a fake token). Debug build, simulator only.
#
# It INSTALLS AND LAUNCHES the app (the test host) on the simulator named by SIMULATOR_NAME:
# ask the user before each run.
#
# Usage: SIMULATOR_NAME="iPhone 18 Pro Max" scripts/engine-renderer.sh
#        ENGINE_RENDERER_TEST='aSlowLinkStallsAndResumesWithoutASkip()' SIMULATOR_NAME=… scripts/engine-renderer.sh
#                                                                             (one test of the suite)
#
# Prints only the ENGINE-RENDERER: lines from the result bundle's attachments
# (build/EngineRenderer-simulator.xcresult).

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_project

[[ -n "${SIMULATOR_NAME:-}" ]] || { echo "error: SIMULATOR_NAME must name the simulator this may install on" >&2; exit 2; }
DESTINATION="$(simulator_destination)" || true
# The substitution runs with -e off: a name that matches no simulator gives an empty id.
[[ "$DESTINATION" =~ id=[0-9A-F-]{36}$ ]] || { echo "error: no available simulator named by SIMULATOR_NAME" >&2; exit 2; }

export TEST_RUNNER_FINMUSIC_ENGINE_RENDERER=1

mkdir -p "$BUILD_DIR"
ONLY="FinMusicTests/EngineRendererDeviceTests${ENGINE_RENDERER_TEST:+/$ENGINE_RENDERER_TEST}"
result="$BUILD_DIR/EngineRenderer-simulator.xcresult"
rm -rf "$result" "$result-attachments"
echo "==> Engine on the real renderer (simulator)"
status=0
( set -x; xcodebuild test \
    -project "$PROJECT" -scheme "$SCHEME" -destination "$DESTINATION" \
    -configuration Debug -parallel-testing-enabled NO \
    -only-testing:"$ONLY" \
    -resultBundlePath "$result" -quiet 2> >(filter_xcodebuild_noise >&2) ) || status=$?
xcrun xcresulttool export attachments --path "$result" --output-path "$result-attachments" >/dev/null 2>&1 || true
find "$result-attachments" -type f ! -name '*.json' -exec grep -h '^ENGINE-RENDERER:' {} + 2>/dev/null \
    || echo "(no ENGINE-RENDERER attachment in $result)"
exit "$status"
