#!/bin/bash
# Opt-in local-network integration. It only pairs test-prefixed Bonjour services.
set -euo pipefail
[[ "${1:-}" == --live-local && $# == 1 ]] || { echo 'Usage: tests/run-pair-bonjour.sh --live-local' >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd -P)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskBonjour.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
library="$(/bin/bash "$root/scripts/pair-crypto.sh" arm64)"
python3 - "$root" "$stage" <<'PY'
from pathlib import Path
import sys,uuid
root,stage=map(Path,sys.argv[1:])
s=(root/'Host/PairService.m').read_text()
original='NSString *name=[NSString stringWithFormat:@"%@ · %@",clean,[NSUUID.UUID.UUIDString substringToIndex:6]];'
if s.count(original)!=1:
    raise SystemExit('PairService advertisement changed; review test isolation before running.')
prefix='TwinDesk-Test-'+uuid.uuid4().hex+'-'
s=s.replace(original,'NSString *name=[[@"'+prefix+'" stringByAppendingString:([self.code isEqual:@"001234"] ? @"Right-" : @"Wrong-")] stringByAppendingString:NSUUID.UUID.UUIDString];')
s=s.replace('#import "PairService.h"','#import "'+str(root/'Host/PairService.h')+'"')
s=s.replace('#import "../Pairing/PairCrypto.h"','#import "'+str(root/'Pairing/PairCrypto.h')+'"')
(stage/'PairService.m').write_text(s)
(stage/'prefix.h').write_text('#define TD_TEST_PREFIX @"'+prefix+'"\n')
PY
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter \
  -Wno-deprecated-declarations -O1 -g -fsanitize=address,undefined -I"$root/Common" \
  -include "$stage/prefix.h" -DTD_PAIR_CLIENT_TIMEOUT_SECONDS=10 \
  -framework Foundation -framework Network -framework Security \
  "$root/tests/pair-bonjour.m" "$root/Receiver/PairClient.m" "$stage/PairService.m" \
  "$root/Common/Link.m" "$library" -o "$stage/bonjour-test"
ASAN_OPTIONS=detect_leaks=0 "$stage/bonjour-test"
