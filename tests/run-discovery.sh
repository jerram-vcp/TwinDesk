#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskDiscovery.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun clang -fobjc-arc -fblocks -O1 -g -Wall -Wextra -Werror \
    -fsanitize=address,undefined -framework Foundation -framework Network \
    tests/discovery.m -o "$work/discovery"
ASAN_OPTIONS=detect_leaks=0 "$work/discovery"
