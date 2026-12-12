#!/bin/bash
# Build only the pinned pairing cryptography. stdout is one absolute archive path.
set -euo pipefail
umask 077
export LC_ALL=C
root="$(cd "$(dirname "$0")/.." && pwd -P)"
case "${1:-}" in
    arm64) target=arm64-apple-macos14.0 ;;
    x86_64) target=x86_64-apple-macos10.15 ;;
    *) echo 'Usage: scripts/pair-crypto.sh arm64|x86_64' >&2; exit 2 ;;
esac
[[ $# == 1 ]] || exit 2
version=3.6.8
sha256=bc54b818e87f49c0b3281dd85d24adaede0e63b4e822e3fbd49c005a38b9595b
cache="$HOME/Library/Caches/TwinDesk/mbedtls-$version"
mkdir -p "$cache"
archive="$cache/mbedtls-$version.tar.bz2"
check_archive() { [[ -f "$archive" && ! -L "$archive" && "$(/usr/bin/shasum -a 256 "$archive" | /usr/bin/awk '{print $1}')" == "$sha256" ]]; }
if ! check_archive; then
    download="$(mktemp "$cache/.download.XXXXXXXX")"
    trap 'test -z "${download:-}" || /bin/rm -f "$download"' EXIT
    /usr/bin/curl --silent --show-error --fail --location --proto '=https' --tlsv1.2 --retry 3 --connect-timeout 15 --max-time 180 \
        "https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-$version/mbedtls-$version.tar.bz2" -o "$download"
    [[ "$(/usr/bin/shasum -a 256 "$download" | /usr/bin/awk '{print $1}')" == "$sha256" ]] || { echo 'Mbed TLS source checksum failed.' >&2; exit 1; }
    /bin/mv "$download" "$archive"
    download=
fi
fingerprint="$( { /usr/bin/shasum -a 256 "$root/Pairing/PairCrypto.h" "$root/Pairing/PairCrypto.c" "$root/Pairing/mbedtls-config.h" "$root/scripts/pair-crypto.sh"; /usr/bin/xcrun clang --version; } | /usr/bin/shasum -a 256 | /usr/bin/awk '{print $1}')"
output="$cache/$target-$fingerprint"
if [[ -f "$output/libTwinDeskPair.a" && -f "$output/archive.sha256" && "$(/usr/bin/shasum -a 256 "$output/libTwinDeskPair.a" | /usr/bin/awk '{print $1}')" == "$(cat "$output/archive.sha256")" ]]; then
    printf '%s\n' "$output/libTwinDeskPair.a"
    exit 0
fi
stage="$(mktemp -d "$cache/.build.XXXXXXXX")"
trap '/bin/rm -rf "$stage"' EXIT
/usr/bin/tar -xjf "$archive" -C "$stage"
source="$stage/mbedtls-$version"
mkdir "$stage/objects"
flags=(-target "$target" -Os -fno-common -fvisibility=hidden -ffunction-sections -fdata-sections -I"$source/include" -I"$source/library" -I"$root/Pairing" '-DMBEDTLS_CONFIG_FILE="mbedtls-config.h"')
modules=(aes aesni aesce bignum bignum_core bignum_mod bignum_mod_raw block_cipher cipher cipher_wrap constant_time ecjpake ecp ecp_curves ecp_curves_new gcm md platform_util sha256)
echo "Building Mbed TLS $version pairing cryptography for $target…" >&2
for module in "${modules[@]}"; do
    /usr/bin/xcrun --sdk macosx clang "${flags[@]}" -c "$source/library/$module.c" -o "$stage/objects/$module.o" >&2
done
/usr/bin/xcrun --sdk macosx clang "${flags[@]}" -Wall -Wextra -Werror -c "$root/Pairing/PairCrypto.c" -o "$stage/objects/PairCrypto.o" >&2
/usr/bin/xcrun libtool -static -no_warning_for_no_symbols -o "$stage/libTwinDeskPair.a" "$stage/objects/"*.o >&2
/usr/bin/shasum -a 256 "$stage/libTwinDeskPair.a" | /usr/bin/awk '{print $1}' > "$stage/archive.sha256"
mkdir -p "$output"
/bin/mv -f "$stage/libTwinDeskPair.a" "$output/libTwinDeskPair.a"
/bin/mv -f "$stage/archive.sha256" "$output/archive.sha256"
printf '%s\n' "$output/libTwinDeskPair.a"
