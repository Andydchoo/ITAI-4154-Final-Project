#!/usr/bin/env bash
# Shared helpers for scripts/*.sh. Source it; don't run it directly.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$REPO_ROOT/FinMusic.xcodeproj"
SCHEME="${SCHEME:-FinMusic}"
PACKAGE_PATH="$REPO_ROOT/Packages/JellyfinMusicCore"
BUILD_DIR="$REPO_ROOT/build"

require_project() {
    if [[ ! -d "$PROJECT" ]]; then
        echo "error: $PROJECT not found. Create it with the Xcode New Project wizard (see phases/01-foundation.md)." >&2
        exit 2
    fi
}

# Prints "<udid>|<name>|<runtime version>" for the simulator to use.
# Prefers an iPhone on an iOS 18.x runtime (matches the test iPhone), otherwise the
# iPhone on the newest installed runtime >= 18.0. SIMULATOR_NAME narrows the choice.
resolve_simulator() {
    xcrun simctl list devices available -j | /usr/bin/python3 -I -c '
import json, os, re, sys
wanted = os.environ.get("SIMULATOR_NAME")
candidates = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    m = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    if version < (18, 0):
        continue
    for d in devices:
        if not d.get("isAvailable", True) or not d["name"].startswith("iPhone"):
            continue
        if wanted and d["name"] != wanted:
            continue
        # A standard "iPhone NN Pro" is closest to the iPhone 15 Pro test device.
        is_standard_pro = re.fullmatch(r"iPhone \d+ Pro", d["name"]) is not None
        candidates.append((version[0] == 18, is_standard_pro, version, d["name"], d["udid"]))
if not candidates:
    sys.exit("error: no available iPhone simulator with iOS >= 18.0")
# iOS 18.x first, then a standard Pro model, then newest runtime, then a stable name order.
candidates.sort(key=lambda c: (not c[0], not c[1], tuple(-v for v in c[2]), c[3]))
is18, is_standard_pro, version, name, udid = candidates[0]
print(f"{udid}|{name}|{version[0]}.{version[1]}")
'
}

simulator_destination() {
    local resolved udid name os
    resolved="$(resolve_simulator)"
    IFS="|" read -r udid name os <<<"$resolved"
    echo "Simulator: $name (iOS $os) [$udid]" >&2
    echo "platform=iOS Simulator,id=$udid"
}

# Drops xcodebuild's internal "[MT]" diagnostics (e.g. "invalidDigitCount" for iOS 27.1 build
# numbers), which don't affect results. Real errors still reach stderr.
filter_xcodebuild_noise() {
    grep -v '\[MT\]' || true
}
