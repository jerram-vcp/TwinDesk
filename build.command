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
common=(-fobjc-arc -fobjc-arc-exceptions -fblocks -O2 -ICommon -IHost -IReceiver -framework Cocoa -framework QuartzCore -framework Network -framework Security -framework CoreServices -IPairing)
roles=(Host Receiver)
if [[ "$package" == yes ]]; then roles=(Receiver Host); fi
for role in "${roles[@]}"; do
    root="$out/TwinDesk $role.app"
    bin="$root/Contents/MacOS/TwinDesk$role"
    mkdir -p "$root/Contents/MacOS" "$root/Contents/Resources"
    cp "$role/Info.plist" "$root/Contents/"
    plutil -insert TDMbedTLSLicense -string "$(cat Pairing/NOTICE.md Pairing/MBEDTLS-LICENSE.txt)" "$root/Contents/Info.plist"
    cp "$role/App.icns" "$root/Contents/Resources/"
    if [[ "$role" == Host ]]; then
        lib="$(bash scripts/pair-crypto.sh arm64)"
        xcrun --sdk macosx clang -target arm64-apple-macos14.0 "${common[@]}" -framework ScreenCaptureKit -framework VideoToolbox -framework CoreMedia -framework CoreGraphics -framework CoreVideo Host/*.m Receiver/PairClient.m Common/*.m "$lib" -Wl,-dead_strip -o "$bin"
    else
        lib="$(bash scripts/pair-crypto.sh x86_64)"
        xcrun --sdk macosx clang -target x86_64-apple-macos10.15 "${common[@]}" -framework AVFoundation -framework CoreMedia -framework CoreFoundation Receiver/*.m Host/PairService.m Common/*.m "$lib" -Wl,-dead_strip -o "$bin"
    fi
    if [[ "$package" == yes && "$role" == Host ]]; then
        /bin/bash scripts/embed-receiver.sh "$out"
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
