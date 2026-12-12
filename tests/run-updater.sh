#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskClient.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
    -O1 -g -fsanitize=address,undefined -framework Cocoa -framework CoreServices -framework Security \
    -framework LocalAuthentication tests/updater.m Common/ReleaseSignature.m Common/UpdateFetch.m Common/InstallUpdate.m -o "$stage/test"
args=("$PWD/dist")
if [[ "${1:-}" == "--live" ]]; then args+=("$(git rev-parse HEAD)"); fi
ASAN_OPTIONS=detect_leaks=0 "$stage/test" "${args[@]}"
