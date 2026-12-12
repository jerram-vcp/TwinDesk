#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# -le 1 && ( $# == 0 || "${1:-}" == --live ) ]] || { echo 'Usage: tests/run-updater.sh [--live]' >&2; exit 2; }
stage="$(mktemp -d "${TMPDIR:-/tmp}/TwinDeskClient.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/dist"
cp dist/latest.json dist/latest.sig dist/TwinDesk-Host.zip dist/TwinDesk-Receiver.zip "$stage/dist/"
# Use the shipped Host Info.plist where available. Before the final Host build,
# an equivalent fixture embeds the actual signed three-file distribution.
python3 - "$stage" <<'PY'
from pathlib import Path
import copy,plistlib,sys,zipfile
stage=Path(sys.argv[1]);dist=stage/'dist'
with zipfile.ZipFile(dist/'TwinDesk-Host.zip') as archive:
    info=plistlib.loads(archive.read('TwinDesk Host.app/Contents/Info.plist'))
package=info.get('TDReceiverPackage')
source='shipped Host Info.plist'
if not isinstance(package,dict):
    package={name:(dist/name).read_bytes() for name in ['latest.json','latest.sig','TwinDesk-Receiver.zip']}
    source='equivalent fixture with signed dist files'
for state in ['valid','invalid','missing']:
    fixture=copy.deepcopy(info)
    fixture['CFBundleIdentifier']='local.twindesk.updater-test.'+state
    fixture['CFBundleExecutable']='UpdaterTest'
    fixture['TDUpdaterTestEmbeddedState']=state
    if state=='missing':fixture.pop('TDReceiverPackage',None)
    else:
        embedded=copy.deepcopy(package)
        if state=='invalid':
            signature=bytearray(embedded['latest.sig']);signature[-1]^=1
            embedded['latest.sig']=bytes(signature)
        fixture['TDReceiverPackage']=embedded
    contents=stage/(state+'.app')/'Contents'
    (contents/'MacOS').mkdir(parents=True)
    (contents/'Info.plist').write_bytes(plistlib.dumps(fixture,fmt=plistlib.FMT_BINARY))
print('Embedded Receiver fallback test source: '+source+'.')
PY
xcrun clang -fobjc-arc -fblocks -Wall -Wextra -Werror -Wno-unused-parameter -Wno-deprecated-declarations \
    "-DTD_UPDATE_CACHE_PATH=\"$stage/cache/ReceiverUpdate.bundledata\"" \
    -O1 -g -fsanitize=address,undefined -framework Cocoa -framework CoreServices -framework Security \
    -framework Network Common/Link.m Common/UpdateCache.m Common/UpdateRelay.m tests/updater.m Common/ReleaseSignature.m Common/UpdateFetch.m Common/InstallUpdate.m -o "$stage/valid.app/Contents/MacOS/UpdaterTest"
cp "$stage/valid.app/Contents/MacOS/UpdaterTest" "$stage/invalid.app/Contents/MacOS/UpdaterTest"
cp "$stage/valid.app/Contents/MacOS/UpdaterTest" "$stage/missing.app/Contents/MacOS/UpdaterTest"
args=("$stage/dist")
if [[ "${1:-}" == "--live" ]]; then args+=("$(git rev-parse HEAD)"); fi
ASAN_OPTIONS=detect_leaks=0 "$stage/valid.app/Contents/MacOS/UpdaterTest" "${args[@]}"
ASAN_OPTIONS=detect_leaks=0 "$stage/invalid.app/Contents/MacOS/UpdaterTest" "$stage/dist"
ASAN_OPTIONS=detect_leaks=0 "$stage/missing.app/Contents/MacOS/UpdaterTest" "$stage/dist"
