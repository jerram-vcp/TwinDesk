#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
archives="${1:-$PWD/dist}"
archives="$(cd "$archives" && pwd)"
# The test executable is packaged as an old app entirely inside this folder.
work_parent="${TWINDESK_TEST_WORK:-${TMPDIR:-/tmp}}"
work="$(mktemp -d "$work_parent/TwinDeskInstaller.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun clang -fobjc-arc -fblocks -O1 -g -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -fsanitize=address,undefined -framework Cocoa -framework CoreServices \
    tests/update.m -o "$work/test-update"
python3 - "$archives" "$work" <<'PY'
import sys, pathlib, zipfile, plistlib, shutil
archives, work = map(pathlib.Path,sys.argv[1:])
for role in ('Host','Receiver'):
    archive=archives/f'TwinDesk-{role}.zip'
    with zipfile.ZipFile(archive) as z:
        info=plistlib.loads(z.read(f'TwinDesk {role}.app/Contents/Info.plist'))
        version=info['CFBundleShortVersionString']
        root=work/role/f'Old {role}.app/Contents'
        (root/'MacOS').mkdir(parents=True)
        info['CFBundleShortVersionString']='0.0.0'
        (root/'Info.plist').write_bytes(plistlib.dumps(info))
        shutil.copy2(work/'test-update',root/'MacOS'/info['CFBundleExecutable'])
        (work/f'{role}.version').write_text(version)
        with zipfile.ZipFile(work/f'{role}-unexpected.zip','w') as bad:
            for item in z.infolist():
                bad.writestr(item,z.read(item))
            bad.writestr('unexpected.txt',b'not part of the application')
PY
for role in Host Receiver; do
    other=Host
    [[ "$role" == Host ]] && other=Receiver
    ASAN_OPTIONS=detect_leaks=0 "$work/$role/Old $role.app/Contents/MacOS/TwinDesk$role" \
        "$archives/TwinDesk-$role.zip" "$archives/TwinDesk-$other.zip" \
        "$work/$role-unexpected.zip" "$(cat "$work/$role.version")"
done
