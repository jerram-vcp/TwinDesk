#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskInvitation.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
library="$(/bin/bash "$root/scripts/pair-crypto.sh" arm64)"
port="$(python3 - <<'PY'
import socket
with socket.socket(socket.AF_INET6,socket.SOCK_STREAM) as s:
    s.bind(('::1',0));print(s.getsockname()[1])
PY
)"
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
  -O1 -g -fsanitize=address,undefined -I"$root/Common" -DTD_INVITATION_TIMEOUT_SECONDS=3 \
  "-DTD_INVITATION_PORT=\"$port\"" -framework Foundation -framework Network -framework Security \
  "$root/tests/invitation.m" "$root/Common/Invitation.m" "$root/Receiver/PairClient.m" \
  "$root/Host/PairService.m" "$root/Common/Link.m" "$library" -o "$stage/invitation-test"
ASAN_OPTIONS=detect_leaks=0 "$stage/invitation-test"
for source in Common/Invitation.m Host/PairService.m Receiver/PairClient.m; do
  xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
    -arch x86_64 -mmacosx-version-min=10.15 -I"$root/Common" -c "$root/$source" -o "$stage/$(basename "$source").o"
done
echo 'Invitation and both pairing roles compile for Intel macOS Catalina.'
