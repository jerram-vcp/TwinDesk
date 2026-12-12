#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskPairClient.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
library="$(/bin/bash "$root/scripts/pair-crypto.sh" arm64)"
port="$(python3 - <<'PY'
import socket
with socket.socket(socket.AF_INET6,socket.SOCK_STREAM) as s:
    s.bind(('::1',0));print(s.getsockname()[1])
PY
)"
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
  -Wno-deprecated-declarations -O1 -g -fsanitize=address,undefined -I"$root/Common" \
  -DTD_PAIR_CLIENT_TESTING -DTD_PAIR_ATTEMPT_TIMEOUT_SECONDS=2 -DTD_PAIR_CLIENT_TIMEOUT_SECONDS=3 \
  "-DTD_PAIR_PORT=\"$port\"" -framework Foundation -framework Network -framework Security \
  "$root/tests/pair-client.m" "$root/Receiver/PairClient.m" "$root/Host/PairService.m" \
  "$root/Common/Link.m" "$library" -o "$stage/pair-client-test"
ASAN_OPTIONS=detect_leaks=0 "$stage/pair-client-test"
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
  -arch x86_64 -mmacosx-version-min=10.15 -I"$root/Common" \
  -c "$root/Receiver/PairClient.m" -o "$stage/pair-client-intel.o"
echo 'Pair client compiles for Intel macOS Catalina.'
