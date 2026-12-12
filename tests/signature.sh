#!/bin/bash
# Requires the private publisher key on this Mac. Creates no files in dist/.
set -euo pipefail
umask 077
root="$(cd "$(dirname "$0")/.." && pwd -P)"
stage="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/twindesk-signature-test.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
printf '%s\n' '{"version":"1.2.3","sha256":{"Host":"0123456789abcdef"}}' > "$stage/latest.json"
"$root/scripts/sign-update.sh" "$stage/latest.json" "$stage/latest.sig"
/usr/bin/openssl ecparam -name prime256v1 -genkey -noout -out "$stage/other.pem"
/usr/bin/openssl dgst -sha256 -sign "$stage/other.pem" -out "$stage/other.sig" "$stage/latest.json"
/usr/bin/xcrun clang -fobjc-arc -Wall -Wextra -Werror -mmacosx-version-min=14.0 \
    -framework Foundation -framework Security "$root/tests/signature.m" \
    "$root/Common/ReleaseSignature.m" -o "$stage/signature-test"
"$stage/signature-test" "$stage/latest.json" "$stage/latest.sig" "$stage/other.sig"
# The same verifier must compile for both shipped targets.
/usr/bin/xcrun clang -fobjc-arc -Wall -Wextra -Werror -arch x86_64 -mmacosx-version-min=10.15 \
    -c "$root/Common/ReleaseSignature.m" -o "$stage/signature-intel.o"
/usr/bin/xcrun clang -fobjc-arc -Wall -Wextra -Werror -arch arm64 -mmacosx-version-min=14.0 \
    -c "$root/Common/ReleaseSignature.m" -o "$stage/signature-arm.o"
# A different HOME has no publishing key and must leave no signature behind.
mkdir "$stage/no-key"
if TWINDESK_PUBLISHING_KEY="$stage/no-key/update-signing-key.pem" "$root/scripts/sign-update.sh" "$stage/latest.json" "$stage/rejected.sig" 2>/dev/null; then
    echo 'Signing unexpectedly accepted a missing key.' >&2
    exit 1
fi
cp "$stage/other.pem" "$stage/no-key/update-signing-key.pem"
chmod 600 "$stage/no-key/update-signing-key.pem"
if TWINDESK_PUBLISHING_KEY="$stage/no-key/update-signing-key.pem" "$root/scripts/sign-update.sh" "$stage/latest.json" "$stage/rejected.sig" 2>/dev/null; then
    echo 'Signing unexpectedly accepted a different key.' >&2
    exit 1
fi
test ! -e "$stage/rejected.sig"
echo 'Both target compilations and signing refusal tests passed.'
