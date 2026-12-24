#!/bin/sh
# Takes the App Store screenshots in the simulators, on a Mac with Xcode, after `xcodegen generate`:
#   ios/screenshots.sh
# Writes ios/screenshots/iphone-*.png (6.9-inch, 1320 x 2868) and ipad-*.png (13-inch, 2064 x 2752).
# The audio screenshot downloads John's recordings from GitHub, so it needs an internet connection.
set -eu
cd "$(dirname "$0")"
OUT="$PWD/screenshots"
mkdir -p "$OUT"

# The newest installed iOS simulator runtime.
RUNTIME=$(xcrun simctl list runtimes | grep -E '^iOS ' | tail -1 | sed -E 's/.* - //')

shoot() { # simulator name, device type
    udid=$(xcrun simctl list devices | grep -F "    $1 (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
    [ -n "$udid" ] || udid=$(xcrun simctl create "$1" "$2" "$RUNTIME")
    xcrun simctl boot "$udid" 2>/dev/null || true
    xcrun simctl bootstatus "$udid" -b >/dev/null
    xcrun simctl ui "$udid" appearance light
    xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active \
        --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
    TEST_RUNNER_SCREENSHOTS_DIR="$OUT" xcodebuild test -project KJVBible.xcodeproj \
        -scheme KJVBibleScreenshots -destination "id=$udid" -derivedDataPath build -quiet
    xcrun simctl shutdown "$udid"
}

shoot "Screenshots iPhone" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max
shoot "Screenshots iPad" com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB
ls -1 "$OUT"
