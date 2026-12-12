#pragma once
// Only EC J-PAKE P-256/SHA-256, HMAC and AES-GCM are compiled.
#define MBEDTLS_AES_C
#define MBEDTLS_BIGNUM_C
#define MBEDTLS_CIPHER_C
#define MBEDTLS_ECJPAKE_C
#define MBEDTLS_ECP_C
#define MBEDTLS_ECP_DP_SECP256R1_ENABLED
#define MBEDTLS_GCM_C
#define MBEDTLS_MD_C
#define MBEDTLS_SHA256_C
#define MBEDTLS_ECP_WINDOW_SIZE 3
#define MBEDTLS_ECP_FIXED_POINT_OPTIM 0
#if defined(__x86_64__)
#define MBEDTLS_AESNI_C
#define MBEDTLS_HAVE_ASM
#elif defined(__aarch64__)
#define MBEDTLS_AESCE_C
#endif
