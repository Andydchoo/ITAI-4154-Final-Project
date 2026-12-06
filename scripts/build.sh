#!/usr/bin/env bash
# Builds the app for the iOS Simulator.
# Usage: scripts/build.sh            (SIMULATOR_NAME="iPhone 17" to pick a device)

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_project

DESTINATION="$(simulator_destination)"
mkdir -p "$BUILD_DIR"
rm -rf "$BUILD_DIR/Build.xcresult"

set -x
xcodebuild build \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "$DESTINATION" \
    -resultBundlePath "$BUILD_DIR/Build.xcresult" \
    -quiet 2> >(filter_xcodebuild_noise >&2)
