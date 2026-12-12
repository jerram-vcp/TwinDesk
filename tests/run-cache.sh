#!/bin/bash
set -euo pipefail
umask 077
root="$(cd "$(dirname "$0")/.." && pwd -P)"
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskCache.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
python3 - "$stage" <<'PY'
import hashlib,json,pathlib,sys
stage=pathlib.Path(sys.argv[1])
for name,version,payload in [('one','1.0.0',b'PK-receiver-one'),('two','2.0.0',b'PK-receiver-two'),('conflict','2.0.0',b'PK-receiver-conflict'),('bad-version','02.0.0',b'PK-one'),('bad-hash','3.0.0',b'PK-one'),('bad-utf8','3.0.0\x00ignored',b'PK-one'),('bad-json','3.0.0',b'PK-one'),('wrong-key','3.0.0',b'PK-one')]:
    d=stage/name;d.mkdir()
    m={'version':version,'sha256':{'Receiver':hashlib.sha256(payload).hexdigest()}}
    if name=='bad-hash':m['sha256']['Receiver']='A'*64
    raw=b'[]' if name=='bad-json' else json.dumps(m).encode()
    (d/'latest.json').write_bytes(raw)
    (d/'TwinDesk-Receiver.zip').write_bytes(payload)
PY
for fixture in one two conflict bad-version bad-hash bad-utf8 bad-json; do
    "$root/scripts/sign-update.sh" "$stage/$fixture/latest.json" "$stage/$fixture/latest.sig" >/dev/null
done
/usr/bin/openssl ecparam -name prime256v1 -genkey -noout -out "$stage/unrelated.pem"
/usr/bin/openssl dgst -sha256 -sign "$stage/unrelated.pem" -out "$stage/wrong-key/latest.sig" "$stage/wrong-key/latest.json"
cache="$stage/cache/ReceiverUpdate.bundledata"
args=(-fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-deprecated-declarations -O1 -g -fsanitize=address,undefined -framework Foundation -framework Security)
xcrun clang "${args[@]}" "-DTD_UPDATE_CACHE_PATH=\"$cache\"" \
    "$root/tests/cache.m" "$root/Common/UpdateCache.m" "$root/Common/ReleaseSignature.m" -o "$stage/cache-test"
ASAN_OPTIONS=detect_leaks=0 "$stage/cache-test" "$stage" "$cache"
for target in 'x86_64 10.15' 'arm64 14.0'; do
    read -r arch minimum <<< "$target"
    xcrun clang -fobjc-arc -Wall -Wextra -Werror -Wno-deprecated-declarations \
      -arch "$arch" "-mmacosx-version-min=$minimum" -c "$root/Common/UpdateCache.m" -o "$stage/cache-$arch.o"
done
echo 'Receiver cache compiles for both shipped macOS targets.'
