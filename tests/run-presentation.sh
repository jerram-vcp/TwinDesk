#!/bin/bash
# Briefly activates a transparent Receiver view twice and returns to the desktop.
set -euo pipefail
[[ "${1:-}" == --live-local ]] || { echo 'Usage: tests/run-presentation.sh --live-local [x86_64|arm64]' >&2; exit 2; }
cd "$(dirname "$0")/.."
case "${2:-$(uname -m)}" in
    x86_64) target=x86_64-apple-macos10.15 ;;
    arm64) target=arm64-apple-macos14.0 ;;
    *) exit 2 ;;
esac
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskPresentation.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
stage="$(cd "$stage" && pwd -P)"
app="$stage/TwinDesk Presentation Test.app"
mkdir -p "$app/Contents/MacOS"
cp Receiver/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.twindesk.presentation-test "$app/Contents/Info.plist"
plutil -replace CFBundleName -string 'TwinDesk Presentation Test' "$app/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string 'TwinDesk Presentation Test' "$app/Contents/Info.plist"
xcrun clang -target "$target" -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
    -O1 -ICommon -IReceiver -framework Cocoa -framework QuartzCore -framework CoreGraphics -framework AVFoundation -framework CoreMedia \
    tests/presentation.m Receiver/Presentation.m Receiver/VideoView.m -o "$app/Contents/MacOS/TwinDeskReceiver"
codesign --sign - --timestamp=none "$app"
"$app/Contents/MacOS/TwinDeskReceiver"
