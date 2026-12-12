#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// One six-digit exchange per object. All outgoing round buffers need 512 bytes.
// Calls fail closed after any protocol error. Free objects after use.
typedef struct TDPake TDPake;
TDPake *TDPakeCreate(bool server, const char *sixDigits);
void TDPakeFree(TDPake *);
size_t TDPakeWrite1(TDPake *, uint8_t *out);
bool TDPakeRead1(TDPake *, const uint8_t *in, size_t len);
size_t TDPakeWrite2(TDPake *, uint8_t *out);
bool TDPakeRead2(TDPake *, const uint8_t *in, size_t len);
// Only the client produces this proof, after both rounds. It sends 32 bytes.
bool TDPakeProof(TDPake *, uint8_t *out32);
// Server authenticates the client proof before sealing the 32-byte credential.
// out60 contains nonce[12], ciphertext[32], authentication tag[16].
bool TDPakeSeal(TDPake *server, const uint8_t *proof32, const uint8_t *secret32, uint8_t *out60);
bool TDPakeOpen(TDPake *client, const uint8_t *in60, uint8_t *secret32);
#ifdef __cplusplus
}
#endif
