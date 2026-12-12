#!/bin/bash
# Embed an already signed Receiver as the Host's offline update fallback.
set -euo pipefail
umask 077
export LC_ALL=C
repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
[[ $# == 1 && -d "$1" && ! -L "$1" ]] || { echo 'Usage: scripts/embed-receiver.sh BUILD_DIRECTORY' >&2; exit 2; }
build_root="$(cd "$1" && pwd -P)"
receiver="$build_root/TwinDesk Receiver.app"
host_plist="$build_root/TwinDesk Host.app/Contents/Info.plist"
[[ -d "$receiver" && ! -L "$receiver" && -f "$host_plist" && ! -L "$host_plist" ]] || { echo 'Both build bundles are required.' >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$receiver"
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDesk-embed.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
# This is the same archive format, ordering and timestamp used by package.sh.
find "$receiver" -exec touch -t 200001010000 {} +
(cd "$build_root"; find 'TwinDesk Receiver.app' -print | sort | /usr/bin/zip -X -q "$stage/TwinDesk-Receiver.zip" -@)
[[ "$(/usr/bin/stat -f '%z' "$stage/TwinDesk-Receiver.zip")" -lt 1048576 ]] || { echo 'Receiver package exceeds its size limit.' >&2; exit 1; }
/usr/bin/python3 - "$host_plist" "$receiver/Contents/Info.plist" "$stage" <<'PY'
import hashlib,json,pathlib,plistlib,sys
host_path,receiver_path,stage=map(pathlib.Path,sys.argv[1:])
host=plistlib.loads(host_path.read_bytes());receiver=plistlib.loads(receiver_path.read_bytes())
version=receiver['CFBundleShortVersionString']
if (version!=host.get('CFBundleShortVersionString') or receiver.get('CFBundleIdentifier')!='local.twindesk.receiver' or
        host.get('CFBundleIdentifier')!='local.twindesk.host' or not isinstance(host.get('TDMbedTLSLicense'),str) or
        not isinstance(receiver.get('TDMbedTLSLicense'),str)):
    raise SystemExit('Receiver/Host identity, version or licence does not match.')
manifest={'version':version,'sha256':{'Receiver':hashlib.sha256((stage/'TwinDesk-Receiver.zip').read_bytes()).hexdigest()}}
(stage/'latest.json').write_bytes(json.dumps(manifest,sort_keys=True,separators=(',',':')).encode())
PY
/bin/bash "$repo_root/scripts/sign-update.sh" "$stage/latest.json" "$stage/latest.sig" >&2
/usr/bin/python3 - "$host_plist" "$stage" <<'PY'
import pathlib,plistlib,sys
path,stage=map(pathlib.Path,sys.argv[1:])
info=plistlib.loads(path.read_bytes())
info['TDReceiverPackage']={name:(stage/name).read_bytes() for name in ['latest.json','latest.sig','TwinDesk-Receiver.zip']}
with path.open('wb') as output: plistlib.dump(info,output,fmt=plistlib.FMT_XML,sort_keys=False)
PY
printf '%s\n' 'Embedded signed Receiver fallback in Host.' >&2
