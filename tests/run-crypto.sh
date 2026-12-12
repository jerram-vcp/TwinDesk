#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskCrypto.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
arm="$(/bin/bash "$root/scripts/pair-crypto.sh" arm64)"
intel="$(/bin/bash "$root/scripts/pair-crypto.sh" x86_64)"
/usr/bin/xcrun clang -arch arm64 -mmacosx-version-min=14.0 -std=c11 -Wall -Wextra -Werror -O1 -g \
    -fsanitize=address,undefined -I"$root/Pairing" "$root/tests/crypto.c" "$arm" -framework Security -o "$stage/crypto-arm64"
ASAN_OPTIONS=detect_leaks=0 "$stage/crypto-arm64"
/usr/bin/xcrun clang -arch x86_64 -mmacosx-version-min=10.15 -std=c11 -Wall -Wextra -Werror -O1 \
    -I"$root/Pairing" "$root/tests/crypto.c" "$intel" -framework Security -o "$stage/crypto-intel"
/usr/bin/lipo -verify_arch arm64 "$arm"
/usr/bin/lipo -verify_arch x86_64 "$intel"
/usr/bin/stat -f '%z bytes %N' "$arm" "$intel" "$stage/crypto-arm64" "$stage/crypto-intel"
echo 'Both deployment targets linked. ARM64 native tests passed.'
