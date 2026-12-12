# TwinDesk pairing cryptography

TwinDesk uses Mbed TLS 3.6.8 under the Apache License 2.0 option of its dual licence. Copyright The Mbed TLS Contributors. The complete upstream licence is in MBEDTLS-LICENSE.txt. PairCrypto.c and mbedtls-config.h are TwinDesk integration code and are not upstream Mbed TLS files.

The unmodified source archive is fetched from the official Mbed-TLS organisation and kept in this Mac’s build cache. Source is not vendored into this repository.

- Release https://github.com/Mbed-TLS/mbedtls/releases/tag/mbedtls-3.6.8
- Source https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-3.6.8/mbedtls-3.6.8.tar.bz2
- Official checksum https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-3.6.8/mbedtls-3.6.8-sha256sum.txt
- Pinned source SHA-256 bc54b818e87f49c0b3281dd85d24adaede0e63b4e822e3fbd49c005a38b9595b
- Release published 16 November 2026. The source digest matches both the official checksum file and GitHub release asset digest.

The build includes only EC J-PAKE using P-256 and SHA-256, HMAC-SHA-256, AES-256-GCM and their arithmetic primitives. It includes no TLS, X.509, certificate parser, network transport or embedded random generator. Randomness comes from macOS SecRandomCopyBytes.

Each exchange accepts exactly six ASCII digits. The four round messages are hashed in canonical client/server order. The client proof and credential encryption key are HMAC-SHA-256 derivations with distinct protocol labels and that transcript hash. The server verifies the client proof with a constant-time comparison before encrypting any credential. Encryption uses a fresh 12-byte nonce and transcript-bound additional data. Objects support one credential transfer and fail closed after protocol errors.

The caller must limit online attempts and expire unused codes. A six-digit code is unsuitable for long-term reuse. Mbed TLS 3.6 LTS support ends on 28 March 2027 according to the release notice. Check upstream security releases before updating this pin.
