#!/bin/bash
# Sign exact manifest bytes with the private TwinDesk publishing key on this Mac.
set -euo pipefail
umask 077
publisher_key="${TWINDESK_PUBLISHING_KEY:-${HOME}/Library/Application Support/TwinDesk Publisher/update-signing-key.pem}"
script_root="$(cd "$(dirname "$0")/.." && pwd -P)"
manifest="${1:-${script_root}/dist/latest.json}"
signature="${2:-${script_root}/dist/latest.sig}"
expected_public_sha256="0facaef1578b002d74dbce5b9e78e590820c0522df4f9a58551545b6c658ac92"
if [[ ! -f "$publisher_key" || -L "$publisher_key" ]]; then
    echo 'TwinDesk publishing key is unavailable.' >&2
    exit 1
fi
if [[ "$(/usr/bin/stat -f '%u' "$publisher_key")" != "$(/usr/bin/id -u)" || "$(/usr/bin/stat -f '%Lp' "$publisher_key")" != 600 ]]; then
    echo 'TwinDesk publishing key requires current ownership and mode 600.' >&2
    exit 1
fi
if [[ ! -f "$manifest" || -L "$manifest" || -L "$signature" ]]; then
    echo 'Manifest must be a regular file and signature must not be a symlink.' >&2
    exit 1
fi
manifest_bytes="$(/usr/bin/stat -f '%z' "$manifest")"
if [[ "$manifest_bytes" -lt 1 || "$manifest_bytes" -gt 65536 ]]; then
    echo 'Manifest must contain 1 to 65536 bytes.' >&2
    exit 1
fi
signature_directory="$(cd "$(dirname "$signature")" && pwd -P)"
stage="$(/usr/bin/mktemp -d "${signature_directory}/.twindesk-sign.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
/usr/bin/openssl ec -in "$publisher_key" -pubout -outform DER -out "$stage/public.der" 2>/dev/null
actual_public_sha256="$(/usr/bin/shasum -a 256 "$stage/public.der" | /usr/bin/awk '{print $1}')"
if [[ "$actual_public_sha256" != "$expected_public_sha256" ]]; then
    echo 'Publishing key does not match the key trusted by TwinDesk.' >&2
    exit 1
fi
/usr/bin/openssl ec -pubin -inform DER -in "$stage/public.der" -pubout -out "$stage/public.pem" 2>/dev/null
/bin/cp "$manifest" "$stage/latest.json"
/usr/bin/openssl dgst -sha256 -sign "$publisher_key" -out "$stage/latest.sig" "$stage/latest.json"
/usr/bin/openssl dgst -sha256 -verify "$stage/public.pem" -signature "$stage/latest.sig" "$stage/latest.json" >/dev/null
if ! /usr/bin/cmp -s "$manifest" "$stage/latest.json"; then
    echo 'Manifest changed during signing.' >&2
    exit 1
fi
/bin/chmod 644 "$stage/latest.sig"
/bin/mv -f "$stage/latest.sig" "$signature"
echo 'TwinDesk manifest signature verified and saved.'
