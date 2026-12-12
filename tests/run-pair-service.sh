#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskPairService.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# Build the same PAKE implementation used by the apps.
library="$(bash scripts/pair-crypto.sh arm64)"
xcrun clang -fobjc-arc -fblocks -O1 -g -Wall -Wextra -Werror \
    -Wno-unused-parameter -Wno-deprecated-declarations -fsanitize=address,undefined \
    -ICommon -framework Foundation -framework Network -framework Security \
    tests/pair-service.m Common/Link.m "$library" -o "$work/pair-service"
ASAN_OPTIONS=detect_leaks=0 "$work/pair-service"
