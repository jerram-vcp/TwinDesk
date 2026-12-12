#!/bin/bash
# Build locally. --package also creates and verifies a signed update in dist/.
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
    '') package=no ;;
    --package) package=yes ;;
    *) echo 'Usage: ./build.command [--package]' >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo 'Usage: ./build.command [--package]' >&2; exit 2; }
out="$(mktemp -d "$PWD/Build.XXXXXX")"
common=(-fobjc-arc -fobjc-arc-exceptions -fblocks -O2 -ICommon -framework Cocoa -framework QuartzCore -framework Network -framework Security -framework CoreServices -framework LocalAuthentication)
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
    codesign --sign - --timestamp=none "$root"
    codesign --verify --strict "$root"
done
if [[ "$package" == yes ]]; then
    /bin/bash scripts/package.sh --from-build "$out"
    /bin/rm -rf "$out"
else
    open "$out"
fi
