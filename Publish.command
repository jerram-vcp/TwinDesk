#!/bin/bash
# Publish to the existing public repository using the active GitHub CLI account.
# Bash 3.2 and the stock macOS tools suffice once gh and Git are installed.
set -euo pipefail
umask 077
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" LC_ALL=C
unset GH_DEBUG GH_REPO GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY \
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT \
      GIT_TRACE GIT_TRACE_PACKET GIT_TRACE_CURL GIT_CURL_VERBOSE GIT_ASKPASS SSH_ASKPASS
export GH_HOST=github.com GH_PROMPT_DISABLED=1 GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=https
export GIT_AUTHOR_NAME=jerram-vcp GIT_AUTHOR_EMAIL=jerram-vcp@users.noreply.github.com
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
owner=jerram-vcp
repo="$owner/TwinDesk"
repository_id=1493782450
url="https://github.com/$repo.git"
cd "$(dirname "$0")"
src="$(pwd -P)"
version="$(plutil -extract CFBundleShortVersionString raw -o - Host/Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid release version." >&2; exit 1; }
tag="v$version"
fail() { printf '\nStopped. %s\n' "$*" >&2; exit 1; }
command -v gh >/dev/null || fail 'Install GitHub CLI from https://cli.github.com, then run gh auth login in Terminal.'
git --version >/dev/null || fail 'Install Git with xcode-select --install in Terminal.'
tmp="$(mktemp -d "${TMPDIR:-/tmp}/TwinDesk-publish.XXXXXXXX")"
cleanup() {
    local result=$?
    cd /
    if [[ "$tmp" = /*/TwinDesk-publish.???????? && -d "$tmp" ]]; then
        find "$tmp" -depth -delete
    fi
    if [[ $result != 0 ]]; then printf '\nPublication did not finish. Check the message above.\n' >&2; fi
}
trap cleanup EXIT
work="$tmp/tree"
mkdir -p "$work"
# Never copy arbitrary files, untracked build output, dotfiles, keys or .git.
files=(
    README.md build.command Publish.command .gitignore scripts/package.sh scripts/sign-update.sh
    Common/Link.h Common/Link.m Common/Pointer.h Common/UI.h Common/UI.m Common/Wire.h
    Common/Release.h Common/ReleaseSignature.h Common/ReleaseSignature.m Common/UpdateFetch.h Common/UpdateFetch.m Common/InstallUpdate.h Common/InstallUpdate.m Common/Updater.h Common/Updater.m
    Common/Discovery.h Common/Discovery.m Common/Invitation.h Common/Invitation.m Common/Placement.h Common/Placement.m
    tests/discovery.m tests/run-discovery.sh tests/invitation.m tests/run-invitation.sh tests/menu.m tests/run-menu.sh
    Widget/.gitignore Widget/App-Info.plist Widget/App.entitlements Widget/ConnectIntent.swift Widget/ControlsApp.swift
    Widget/Extension-Info.plist Widget/Extension.entitlements Widget/README.md Widget/TwinDeskWidgets.swift Widget/build-controls.sh Widget/const-protocols.json
    Common/UpdateCache.h Common/UpdateCache.m Common/UpdateRelay.h Common/UpdateRelay.m
    Host/PairService.h Host/PairService.m Receiver/PairClient.h Receiver/PairClient.m
    Pairing/PairCrypto.c Pairing/PairCrypto.h Pairing/mbedtls-config.h Pairing/MBEDTLS-LICENSE.txt Pairing/NOTICE.md
    scripts/embed-receiver.sh tests/pair-bonjour.m tests/run-pair-bonjour.sh
    scripts/pair-crypto.sh tests/crypto.c tests/run-crypto.sh tests/cache.m tests/run-cache.sh
    tests/pair-client.m tests/run-pair-client.sh tests/pair-service.m tests/run-pair-service.sh tests/relay.m tests/run-relay.sh
    Host/App.icns Host/Capture.h Host/Capture.m Host/DisplayState.h Host/Info.plist Host/Pacing.h
    Host/PointerSender.h Host/PointerSender.m Host/VirtualDisplays.h Host/VirtualDisplays.m Host/main.m
    Receiver/AnnexB.h Receiver/App.icns Receiver/Info.plist Receiver/PointerOverlay.h
    Receiver/Presentation.h Receiver/Presentation.m tests/presentation.m tests/run-presentation.sh
    Receiver/PointerOverlay.m Receiver/VideoView.h Receiver/VideoView.m Receiver/main.m
    tests/avc.c tests/bench_avc.c tests/check_zips.py tests/displays.c tests/response.c
    tests/run.sh tests/video.py tests/wire.c tests/release.c tests/publisher.py
    tests/signature.m tests/signature.sh tests/update.m tests/run-update.sh tests/updater.m tests/run-updater.sh
    dist/latest.json dist/latest.sig dist/TwinDesk-Host.zip dist/TwinDesk-Receiver.zip
)
assets=(dist/latest.json dist/latest.sig dist/TwinDesk-Host.zip dist/TwinDesk-Receiver.zip)
echo "Checking TwinDesk $tag before publishing to public $repo…"
for path in "${files[@]}"; do
    dir="$(dirname "$path")"
    [[ ! -L "$dir" && ! -L "$path" && -f "$path" && -s "$path" ]] || fail "Missing or unsafe package file: $path"
    mkdir -p "$work/$dir"
    cp "$path" "$work/$path"
    # Catch common accidental GitHub tokens and private keys without printing any.
    if grep -aEq 'gh[pousr]_[a-zA-Z0-9_]{30,}|github_pat_[a-zA-Z0-9_]{30,}|BEGIN ([A-Z]+ )?PRIVATE KEY-----' "$work/$path"; then
        fail "Possible credential in $path. Inspect the file before publishing."
    fi
done
cd "$work"
chmod +x Publish.command build.command tests/run.sh scripts/package.sh scripts/sign-update.sh
/bin/bash scripts/package.sh --verify
field() { plutil -extract "$2" raw -o - "$1"; }
[[ "$(field dist/latest.json version)" = "$version" ]] || fail 'Wrong release version.'
for role in Host Receiver; do
    zip="dist/TwinDesk-$role.zip"
    expected="$(field dist/latest.json "sha256.$role")"
    actual="$(shasum -a 256 "$zip" | awk '{print $1}')"
    [[ "$expected" = "$actual" ]] || fail "$role archive does not match latest.json."
    bundle="TwinDesk $role.app/Contents"
    unzip -Z1 "$zip" | sed '/\/$/d' | sort > "$tmp/entries"
    printf '%s\n' "$bundle/Info.plist" "$bundle/MacOS/TwinDesk$role" "$bundle/Resources/App.icns" \
        "$bundle/_CodeSignature/CodeResources" | sort | cmp -s - "$tmp/entries" || fail "$zip has unexpected contents."
    unzip -p "$zip" "$bundle/Info.plist" > "$tmp/archived.plist"
    for plist in "$role/Info.plist" "$tmp/archived.plist"; do
        [[ "$(field "$plist" CFBundleIdentifier)" = "local.twindesk.$(echo "$role" | tr A-Z a-z)" &&
           "$(field "$plist" CFBundleShortVersionString)" = "$version" ]] || fail "Unexpected $role bundle or version."
    done
done
account() {
    [[ "$(gh api user --jq .login)" = "$owner" ]] ||
        fail "Use gh auth login or gh auth switch to sign in as $owner on github.com."
}
identity() {
    gh api "repos/$repo" --jq "if .id == $repository_id and .full_name == \"jerram-vcp/TwinDesk\" and .owner.login == \"jerram-vcp\" and .private == false and .visibility == \"public\" and .permissions.admin == true and .fork == false and .archived == false then .id else \"blocked\" end"
}
account
rid="$(identity)" || fail 'Cannot inspect the existing public TwinDesk repository. No repository was created.'
[[ "$rid" = "$repository_id" ]] || fail "The existing repository must be public $repo with its recorded identity and administrator access."
guard() {
    account
    [[ "$(identity)" = "$repository_id" ]] || fail 'The repository identity, owner or public visibility changed.'
}
# Do all staging, fetching and committing inside an isolated scratch repository.
# No credential is placed in a URL, a file, or a command argument.
g() { git -c credential.helper= -c 'credential.helper=!gh auth git-credential' -c core.hooksPath=/dev/null "$@"; }
g init -q
g add -- "${files[@]}"
tree="$(g write-tree)"
refs="$(g ls-remote --refs "$url")"
refsha() { awk -v name="$1" '$2==name {print $1}' <<< "$refs"; }
head="$(refsha refs/heads/main)"
previous="$(refsha "refs/tags/$tag")"
commit=
parents=()
if [[ -n "$refs" ]]; then
    [[ "$head" =~ ^[0-9a-f]{40}$ ]] || fail 'Existing repository has no main branch.'
    g fetch -q --no-tags "$url" refs/heads/main
    [[ "$(g rev-parse FETCH_HEAD)" = "$head" ]] || fail 'Remote main changed. No update was pushed.'
    if [[ "$(g rev-parse 'FETCH_HEAD^{tree}')" = "$tree" ]]; then
        commit="$head"  # Retry a completed push without duplicating it.
    else
        [[ -e "$src/.git" && "$(g -C "$src" symbolic-ref --short HEAD)" = main &&
           "$(g -C "$src" rev-parse HEAD)" = "$head" ]] ||
            fail 'Existing main differs. Use a current main checkout of this exact TwinDesk repository.'
        case "$(g -C "$src" config --local --get remote.origin.url)" in
            "$url"|"${url%.git}"|"git@github.com:$repo.git") ;;
            *) fail 'The source checkout does not track the required repository.' ;;
        esac
        # Only update known TwinDesk paths. Never delete unrelated remote files.
        g ls-tree -r --name-only FETCH_HEAD | sort > "$tmp/remote"
        printf '%s\n' "${files[@]}" | sort > "$tmp/allowed"
        [[ -z "$(comm -23 "$tmp/remote" "$tmp/allowed")" ]] || fail 'Remote contains unrelated files.'
        g ls-tree -r FETCH_HEAD > "$tmp/modes"
        if grep -Evq '^100(644|755) blob ' "$tmp/modes"; then fail 'Remote contains unsupported entries.'; fi
        for role in Host Receiver; do
            g show "FETCH_HEAD:$role/Info.plist" > "$tmp/old.plist"
            [[ "$(field "$tmp/old.plist" CFBundleIdentifier)" = "$(field "$role/Info.plist" CFBundleIdentifier)" ]] ||
                fail 'Existing repository does not match TwinDesk.'
            g cat-file -e "FETCH_HEAD:$role/main.m"
        done
        parents=(-p "$head")
    fi
fi
if [[ -n "$previous" && "$previous" != "$commit" ]]; then fail "Existing $tag points to different code."; fi
if [[ -z "$commit" ]]; then
    # Bash 3.2 under nounset cannot expand an empty array.
    if [[ -n "$head" ]]; then
        commit="$(g commit-tree "$tree" "${parents[@]}" -m "TwinDesk $tag")"
    else
        commit="$(g commit-tree "$tree" -m "TwinDesk $tag")"
    fi
    guard
    [[ "$(g ls-remote --refs "$url")" = "$refs" ]] || fail 'Remote changed during preparation.'
    g push "$url" "$commit:refs/heads/main"
fi
guard
refs="$(g ls-remote --refs "$url")"
[[ "$(refsha refs/heads/main)" = "$commit" ]] || fail 'Remote main verification failed.'
if [[ -z "$previous" ]]; then
    [[ -z "$(refsha "refs/tags/$tag")" ]] || fail 'A release tag appeared during publication.'
    cat > "$tmp/release-notes.md" <<'NOTES'
Fixes Receiver full screen behaviour on the iMac. Host and Receiver get signed public updates without a GitHub account, with native menu bar controls and six-digit pairing. Optional TwinDesk Controls source is included.
NOTES
    guard
    gh release create "$tag" --repo "$repo" --target "$commit" --title "TwinDesk $tag" \
        --notes-file "$tmp/release-notes.md" "${assets[@]}"
fi
guard
refs="$(g ls-remote --refs "$url")"
[[ "$(refsha "refs/tags/$tag")" = "$commit" && "$(refsha refs/heads/main)" = "$commit" ]] ||
    fail 'The main branch and release tag must point to the same source.'
result="$(gh release view "$tag" --repo "$repo" --json isDraft,isPrerelease,assets --jq \
    'if .isDraft == false and .isPrerelease == false and ([.assets[].name] | sort) == ["TwinDesk-Host.zip","TwinDesk-Receiver.zip","latest.json","latest.sig"] then "ok" else "blocked" end')"
[[ "$result" = ok ]] || fail 'Release is not a complete, published stable build.'
mkdir "$tmp/downloads"
gh release download "$tag" --repo "$repo" --dir "$tmp/downloads"
for file in "${assets[@]}"; do
    cmp -s "$file" "$tmp/downloads/${file##*/}" || fail "Uploaded $file did not verify."
done
echo "Verified public release https://github.com/$repo/releases/tag/$tag"
