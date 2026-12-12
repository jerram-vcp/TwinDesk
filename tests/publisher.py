"""Offline smoke tests. No Git, GitHub, keychain or network calls."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
publisher = root / "Publish.command"
paths = publisher.read_text().split("\nfiles=(\n", 1)[1].split("\n)", 1)[0].split()
mocks = {
    "git": r"""
while [[ $1 == -c ]]; do shift 2; done
localrepo=no
if [[ $1 == -C ]]; then localrepo=yes; shift 2; fi
echo "git $1" >> "$log"
[[ "$*" != *--force* && "$*" != *--clobber* ]]
case "$1" in
  --version|init|fetch|cat-file) ;;
  add) [[ ! -e leak && ! -e .env && "$*" != *leak* && "$*" != *".env"* ]] ;;
  write-tree) echo CANDIDATE ;;
  ls-remote)
    [[ "$3" == https://github.com/jerram-vcp/TwinDesk.git ]]
    if [[ -e "$state/push" ]]; then echo "$new refs/heads/main"
    elif [[ "$scenario" == update || "$scenario" == drift || "$scenario" == foreign || "$scenario" == retry ]]; then
      echo "$old refs/heads/main"
    fi
    if [[ -e "$state/released" ]]; then echo "$new refs/tags/v0.5.0"
    elif [[ "$scenario" == retry ]]; then echo "$old refs/tags/v0.5.0"; fi ;;
  rev-parse)
    if [[ "$localrepo" == yes && "$scenario" == drift ]]; then echo "$new"
    elif [[ "$2" == 'FETCH_HEAD^{tree}' ]]; then
        if [[ "$scenario" == retry ]]; then echo CANDIDATE; else echo PRIOR; fi
    else echo "$old"; fi ;;
  symbolic-ref) echo main ;;
  config) echo https://github.com/jerram-vcp/TwinDesk.git ;;
  ls-tree)
    if [[ "$3" == --name-only ]]; then
      printf '%s\n' Host/main.m Receiver/main.m
      if [[ "$scenario" == foreign ]]; then echo unrelated.txt; fi
    else echo "100644 blob $old Host/main.m"; fi ;;
  show) cat "${2#FETCH_HEAD:}" ;;
  commit-tree)
    if [[ "$scenario" == update ]]; then [[ "$3" == -p && "$4" == "$old" ]]; fi
    echo "$new" ;;
  push) [[ "$2" == https://github.com/jerram-vcp/TwinDesk.git && "$3" == "$new:refs/heads/main" ]]; touch "$state/push" ;;
  *) echo "Unmocked Git operation $1"; exit 10 ;;
esac
""",
    "gh": r"""
echo "gh $1 $2" >> "$log"
case "$1 $2" in
  "api user") if [[ "$scenario" == account ]]; then echo stranger; else echo jerram-vcp; fi ;;
  "api repos/jerram-vcp/TwinDesk")
    [[ "$4" == *'.private == true'* && "$4" == *'.owner.login == "jerram-vcp"'* ]]
    if [[ "$scenario" == create && ! -e "$state/repo" ]]; then echo 'HTTP 404' >&2; exit 1; fi
    if [[ "$scenario" == public ]]; then echo blocked; else echo 1234; fi ;;
  "repo create") [[ "$3" == jerram-vcp/TwinDesk && "$4" == --private ]]; touch "$state/repo" ;;
  "release create")
    [[ "$3" == v0.5.0 && "$5" == jerram-vcp/TwinDesk && "$7" == "$new" ]]
    [[ "$*" == *"dist/latest.json dist/latest.sig dist/TwinDesk-Host.zip dist/TwinDesk-Receiver.zip" ]]
    [[ "$*" != *--clobber* && "$*" != *--force* ]]
    touch "$state/released" ;;
  "release view") echo ok ;;
  "release download")
    cp dist/* "$7"
    if [[ "$scenario" == mismatch ]]; then echo bad > "$7/latest.json"; fi ;;
  *) echo "Unmocked GitHub operation $1 $2"; exit 10 ;;
esac
""",
}
plutil = """
import sys, json, plistlib
from pathlib import Path
p = Path(sys.argv[-1])
d = json.loads(p.read_text()) if p.suffix == '.json' else plistlib.loads(p.read_bytes())
for k in sys.argv[2].split('.'):
    d = d[k]
print(d)
"""

def fixture(path):
    for name in paths:
        f = path / name
        f.parent.mkdir(exist_ok=True, parents=True)
        f.write_text("TwinDesk")
    shutil.copy2(publisher, path / publisher.name)
    (path / "scripts/package.sh").write_text('#!/bin/bash\n[[ "$1" == --verify ]] && [[ "${scenario:-}" != bad_signature ]]\n')
    (path / ".env").write_text("DO NOT COPY")
    (path / "leak").write_text("DO NOT COPY")
    hashes = {}
    for role in ("Host", "Receiver"):
        data = plistlib.dumps({"CFBundleIdentifier": "local.twindesk." + role.lower(),
                               "CFBundleShortVersionString": "0.5.0"})
        (path / role / 'Info.plist').write_bytes(data)
        z = path / "dist" / f"TwinDesk-{role}.zip"
        prefix = f"TwinDesk {role}.app/Contents/"
        with ZipFile(z, "w") as bundle:
            bundle.writestr(prefix + 'Info.plist', data)
            for name in (f'MacOS/TwinDesk{role}', 'Resources/App.icns', '_CodeSignature/CodeResources'):
                bundle.writestr(prefix + name, b'placeholder')
        hashes[role] = hashlib.sha256(z.read_bytes()).hexdigest()
    (path / 'dist/latest.json').write_text(json.dumps({'version':'0.5.0','sha256':hashes}))

def check(scenario):
    with tempfile.TemporaryDirectory() as tmp:
        state = Path(tmp)
        path = state / "source folder"
        fixture(path)
        for name, mock in mocks.items():
            (state / name).write_text("#!/bin/bash\nset -eu\n" + mock)
        (state / "plutil").write_text("#!" + sys.executable + "\n" + plutil)
        for name in (*mocks.keys(), "plutil"):
            (state / name).chmod(0o700)
        if scenario in ("update", "drift", "foreign"):
            (path / ".git").mkdir()  # Empty marker in this synthetic fixture only.
        if scenario == "tampered":
            (path / "dist/TwinDesk-Host.zip").write_text("damaged")
        elif scenario == "leak":
            (path / "README.md").write_text("ghp_" + "x"*40)
        elif scenario == "symlink":
            (path / "README.md").unlink()
            (path / "README.md").symlink_to(".env")
        log = state / "events"
        log.touch()
        env = dict(PATH=tmp+":/usr/bin:/bin", TMPDIR=tmp, HOME=tmp, state=tmp, log=str(log),
                   old="a"*40, new="b"*40, scenario=scenario)
        run = subprocess.run(["/bin/bash", "Publish.command"], cwd=path, env=env,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        events = log.read_text()
        verified = scenario in ("create", "update", "retry")
        pushed = scenario in ("create", "update", "mismatch")
        trace = (scenario, run.returncode, run.stdout, events)
        assert (run.returncode == 0) == verified, trace
        assert ("Verified private release" in run.stdout) == verified, trace
        assert ("git push" in events) == pushed, trace
        assert ("gh release create" in events) == pushed, trace
        assert ("gh repo create" in events) == (scenario == "create"), trace
        assert not list(state.glob("TwinDesk-publish.*")), trace
        print(scenario, "ok")

for case in ("create", "update", "retry", "drift", "foreign", "public", "account",
             "tampered", "leak", "symlink", "mismatch", "bad_signature"):
    check(case)
