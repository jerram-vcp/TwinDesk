#!/bin/bash
# Optional local build on a recent Mac with Xcode command line tools.
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d "$PWD/Build.XXXXXX")"
common=(-fobjc-arc -fobjc-arc-exceptions -fblocks -O2 -ICommon -framework Cocoa -framework QuartzCore -framework Network -framework Security -framework CoreServices)
for role in Host Receiver; do
    root="$out/TwinDesk $role.app"
    bin="$root/Contents/MacOS/TwinDesk$role"
    mkdir -p "$root/Contents/MacOS" "$root/Contents/Resources"
    cp "$role/Info.plist" "$root/Contents/"
    cp "$role/App.icns" "$root/Contents/Resources/"
    if [[ "$role" == Host ]]; then
        xcrun --sdk macosx clang -target arm64-apple-macos14.0 "${common[@]}" -framework ScreenCaptureKit -framework VideoToolbox -framework CoreMedia -framework CoreGraphics -framework CoreVideo Host/*.m Common/*.m -o "$bin"
    else
        xcrun --sdk macosx clang -target x86_64-apple-macos10.15 "${common[@]}" -framework AVFoundation -framework CoreMedia -framework CoreFoundation Receiver/*.m Common/*.m -o "$bin"
    fi
    codesign --sign - "$root"
    codesign --verify --strict "$root"
done
open "$out"
