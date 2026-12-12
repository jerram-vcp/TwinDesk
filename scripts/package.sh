#!/bin/bash
# Assemble or verify the exact update format accepted by the apps.
set -euo pipefail
umask 077
export LC_ALL=C
cd "$(dirname "$0")/.."
repo_root="$PWD"
fail() { printf '%s\n' "$*" >&2; exit 1; }
case "${1:-}" in
    --verify) [[ $# == 1 ]] || fail 'Usage: scripts/package.sh --verify' ;;
    --from-build) [[ $# == 2 && -d "$2" && ! -L "$2" ]] || fail 'Usage: scripts/package.sh --from-build BUILD_DIRECTORY' ;;
    *) fail 'Usage: scripts/package.sh --verify | --from-build BUILD_DIRECTORY' ;;
esac
scratch="$(mktemp -d "${TMPDIR:-/tmp}/TwinDesk-package.XXXXXXXX")"
cleanup() { /bin/rm -rf "$scratch"; }
trap cleanup EXIT
if [[ "$1" == --from-build ]]; then
    build_root="$(cd "$2" && pwd -P)"
    version="$(plutil -extract CFBundleShortVersionString raw -o - Host/Info.plist)"
    [[ "$version" == "$(plutil -extract CFBundleShortVersionString raw -o - Receiver/Info.plist)" ]] || fail 'Host and Receiver versions differ.'
    mkdir "$scratch/dist"
    for role in Host Receiver; do
        bundle="TwinDesk $role.app"
        app="$build_root/$bundle"
        [[ -d "$app" && ! -L "$app" ]] || fail "Missing $role app."
        [[ "$version" == "$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")" ]] || fail "The $role build has the wrong version."
        codesign --verify --deep --strict "$app"
        # Stable timestamps, ordering and no ZIP extra fields. These archives
        # contain only the bundle entries allowed by the app's installer.
        find "$app" -exec touch -t 200001010000 {} +
        (cd "$build_root"; find "$bundle" -print | sort | /usr/bin/zip -X -q "$scratch/dist/TwinDesk-$role.zip" -@)
    done
    plutil -create xml1 "$scratch/dist/latest.json"
    plutil -insert version -string "$version" "$scratch/dist/latest.json"
    plutil -insert sha256 -json '{}' "$scratch/dist/latest.json"
    for role in Host Receiver; do
        checksum="$(shasum -a 256 "$scratch/dist/TwinDesk-$role.zip" | awk '{print $1}')"
        plutil -insert "sha256.$role" -string "$checksum" "$scratch/dist/latest.json"
    done
    plutil -convert json "$scratch/dist/latest.json"
    # Sign from the repository root, but only replace dist after all four
    # staged update files have passed the verifier below.
    if [[ -e dist && ( ! -d dist || -L dist ) ]]; then fail 'dist must be a real directory.'; fi
    mkdir -p dist
    # The signer accepts an explicit manifest and signature output path.
    /bin/bash scripts/sign-update.sh "$scratch/dist/latest.json" "$scratch/dist/latest.sig"
    release_root="$scratch/dist"
else
    release_root="$repo_root/dist"
fi
cat > "$scratch/verify.m" <<'OBJC'
#import <Cocoa/Cocoa.h>
#import "ReleaseSignature.h"
#import "Release.h"
#import "InstallUpdate.m"
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2 && argc != 3) return 2;
        NSString *root = @(argv[1]);
        NSData *raw = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"latest.json"]];
        NSData *sig = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"latest.sig"]];
        if (!TDVerifyRelease(raw, sig)) { fprintf(stderr, "The update signature is invalid.\n"); return 1; }
        NSDictionary *manifest = [NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL];
        uint64_t version = 0;
        if (![manifest isKindOfClass:NSDictionary.class] || ![manifest[@"version"] isKindOfClass:NSString.class] ||
            !TDReleaseVersion([manifest[@"version"] UTF8String], &version) || ![manifest[@"sha256"] isKindOfClass:NSDictionary.class]) return 1;
        for (NSString *role in @[@"Host", @"Receiver"]) {
            NSString *bundle = [NSString stringWithFormat:@"TwinDesk %@.app/", role];
            NSString *base = [bundle stringByAppendingString:@"Contents/"];
            NSSet *dirs = [NSSet setWithObjects:bundle, base, [base stringByAppendingString:@"MacOS/"], [base stringByAppendingString:@"Resources/"], [base stringByAppendingString:@"_CodeSignature/"], nil];
            NSSet *files = [NSSet setWithObjects:[base stringByAppendingString:@"Info.plist"], [base stringByAppendingFormat:@"MacOS/TwinDesk%@", role], [base stringByAppendingString:@"Resources/App.icns"], [base stringByAppendingString:@"_CodeSignature/CodeResources"], nil];
            NSData *zip = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:[NSString stringWithFormat:@"TwinDesk-%@.zip", role]]];
            NSString *hash = manifest[@"sha256"][role];
            if (![hash isKindOfClass:NSString.class] || !DigestMatches(zip, hash) || !CheckZIP(zip, files, dirs)) {
                fprintf(stderr, "The %s update archive is invalid.\n", role.UTF8String); return 1;
            }
        }
        if (argc==3) {
            NSDictionary *info=[NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:@(argv[2])] error:NULL];
            NSDictionary *package=info[@"TDReceiverPackage"];
            if (![info[@"TDMbedTLSLicense"] isKindOfClass:NSString.class] || ![info[@"TDMbedTLSLicense"] length] ||
                ![package isKindOfClass:NSDictionary.class] || package.count!=3) return 1;
            NSData *embedded=package[@"latest.json"], *signature=package[@"latest.sig"], *archive=package[@"TwinDesk-Receiver.zip"];
            if (![embedded isKindOfClass:NSData.class] || ![signature isKindOfClass:NSData.class] ||
                ![archive isKindOfClass:NSData.class] || !TDVerifyRelease(embedded,signature)) {
                fprintf(stderr,"The embedded Receiver signature is invalid.\n");return 1;
            }
            NSDictionary *receiver=[NSJSONSerialization JSONObjectWithData:embedded options:0 error:NULL];
            NSDictionary *hashes=[receiver isKindOfClass:NSDictionary.class]?receiver[@"sha256"]:nil;
            NSData *standalone=[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"TwinDesk-Receiver.zip"]];
            if (![receiver isKindOfClass:NSDictionary.class] || receiver.count!=2 ||
                ![receiver[@"version"] isEqual:manifest[@"version"]] ||
                ![hashes isKindOfClass:NSDictionary.class] || hashes.count!=1 ||
                ![hashes[@"Receiver"] isKindOfClass:NSString.class] ||
                !DigestMatches(archive,hashes[@"Receiver"]) || ![archive isEqualToData:standalone]) {
                fprintf(stderr,"The embedded Receiver does not match its release.\n");return 1;
            }
        }
        return 0;
    }
}
OBJC
xcrun --sdk macosx clang -fobjc-arc -fblocks -O2 -ICommon "$scratch/verify.m" Common/ReleaseSignature.m \
    -framework Cocoa -framework Security -framework CoreServices -o "$scratch/verify"
"$scratch/verify" "$release_root"
for role in Host Receiver; do
    archive_bytes="$(/usr/bin/stat -f '%z' "$release_root/TwinDesk-$role.zip")"
    [[ "$archive_bytes" -lt 1048576 ]] || fail "$role update exceeds the GitHub Contents API compatibility limit."
    unzip -p "$release_root/TwinDesk-$role.zip" "TwinDesk $role.app/Contents/Info.plist" > "$scratch/$role.plist"
    [[ "$(plutil -extract CFBundleShortVersionString raw -o - "$scratch/$role.plist")" == "$(plutil -extract version raw -o - "$release_root/latest.json")" ]] || fail "Wrong $role archive version."
    [[ "$(plutil -extract CFBundleIdentifier raw -o - "$scratch/$role.plist")" == "local.twindesk.$(echo "$role" | tr A-Z a-z)" ]] || fail "Wrong $role archive identity."
    mkdir "$scratch/$role"
    unzip -qq -n "$release_root/TwinDesk-$role.zip" -d "$scratch/$role"
    codesign --verify --deep --strict "$scratch/$role/TwinDesk $role.app"
done
"$scratch/verify" "$release_root" "$scratch/Host/TwinDesk Host.app/Contents/Info.plist"
if [[ "$1" == --from-build ]]; then
    for name in latest.json latest.sig TwinDesk-Host.zip TwinDesk-Receiver.zip; do
        [[ ! -L "dist/$name" ]] || fail "Unsafe destination dist/$name."
        cp "$scratch/dist/$name" "dist/$name"
    done
fi
printf '%s\n' 'Verified signed TwinDesk update packages.'
