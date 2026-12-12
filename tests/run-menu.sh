#!/bin/bash
# Uses a visible, disposable native panel. Never starts a display or touches app preferences.
set -euo pipefail
[[ "${1:-}" == --live-local ]] || { echo 'Usage: tests/run-menu.sh --live-local [preview-directory]' >&2; exit 2; }
shift
cd "$(dirname "$0")/.."
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskMenu.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
library="$(/bin/bash scripts/pair-crypto.sh arm64)"
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
  -O1 -g -fsanitize=address,undefined -ICommon -IHost -IReceiver -framework Cocoa -framework QuartzCore -framework Network -framework Security \
  tests/menu.m Common/UI.m Common/Placement.m Common/Discovery.m Host/PairService.m Receiver/PairClient.m Common/Link.m "$library" -o "$stage/menu"
ulimit -c 0
ASAN_OPTIONS=detect_leaks=0 "$stage/menu" "$@"
