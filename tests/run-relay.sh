#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskRelay.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun clang -fobjc-arc -fblocks -O1 -g -Wall -Wextra -Werror \
    -Wno-unused-parameter -Wno-deprecated-declarations -fsanitize=address,undefined \
    -ICommon -framework Foundation -framework Network -framework Security \
    tests/relay.m Common/Link.m -o "$work/relay"
ASAN_OPTIONS=detect_leaks=0 "$work/relay"
