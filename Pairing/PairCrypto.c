#include "PairCrypto.h"
#include <Security/SecRandom.h>
#include <stdlib.h>
#include <string.h>
#include "mbedtls/ecjpake.h"
#include "mbedtls/gcm.h"
#include "mbedtls/md.h"
#include "mbedtls/platform_util.h"
#include "mbedtls/sha256.h"

struct TDPake {
    mbedtls_ecjpake_context exchange;
    uint8_t hashes[4][32], shared[32], transcript[32];
    bool server, wrote1, read1, wrote2, read2, ready, proofSent, finished, failed;
};
static int random_bytes(void *unused, unsigned char *bytes, size_t length) {
    (void)unused;
    return SecRandomCopyBytes(kSecRandomDefault,length,bytes)==errSecSuccess ? 0 : -1;
}
static bool fail(TDPake *p) {
    if (p) {
        p->failed=true;
        mbedtls_ecjpake_free(&p->exchange);
        mbedtls_ecjpake_init(&p->exchange);
        mbedtls_platform_zeroize(p->shared,sizeof p->shared);
        mbedtls_platform_zeroize(p->transcript,sizeof p->transcript);
    }
    return false;
}
static bool usable(TDPake *p) { return p && !p->failed && !p->finished; }
static bool save_hash(TDPake *p, unsigned slot, const uint8_t *bytes, size_t length) {
    return mbedtls_sha256(bytes,length,p->hashes[slot],0)==0 || fail(p);
}
TDPake *TDPakeCreate(bool server,const char *sixDigits) {
    if (!sixDigits || strnlen(sixDigits,7)!=6) return NULL;
    for (unsigned i=0;i<6;i++) if (sixDigits[i]<'0' || sixDigits[i]>'9') return NULL;
    TDPake *p=calloc(1,sizeof *p);
    if (!p) return NULL;
    p->server=server;
    mbedtls_ecjpake_init(&p->exchange);
    if (mbedtls_ecjpake_setup(&p->exchange,server?MBEDTLS_ECJPAKE_SERVER:MBEDTLS_ECJPAKE_CLIENT,
        MBEDTLS_MD_SHA256,MBEDTLS_ECP_DP_SECP256R1,(const unsigned char *)sixDigits,6)!=0) {
        TDPakeFree(p); return NULL;
    }
    return p;
}
void TDPakeFree(TDPake *p) {
    if (!p) return;
    mbedtls_ecjpake_free(&p->exchange);
    mbedtls_platform_zeroize(p,sizeof *p);
    free(p);
}
size_t TDPakeWrite1(TDPake *p,uint8_t *out) {
    if (out) mbedtls_platform_zeroize(out,512);
    if (!usable(p) || !out || p->wrote1) { fail(p); return 0; }
    size_t length=0;
    if (mbedtls_ecjpake_write_round_one(&p->exchange,out,512,&length,random_bytes,NULL)!=0 ||
        !length || length>512 || !save_hash(p,p->server?1:0,out,length)) {
        mbedtls_platform_zeroize(out,512); fail(p); return 0;
    }
    p->wrote1=true;
    return length;
}
bool TDPakeRead1(TDPake *p,const uint8_t *in,size_t len) {
    if (!usable(p) || !in || !len || len>512 || p->read1 || p->wrote2 || p->read2) return fail(p);
    if (mbedtls_ecjpake_read_round_one(&p->exchange,in,len)!=0 || !save_hash(p,p->server?0:1,in,len)) return fail(p);
    p->read1=true; return true;
}
size_t TDPakeWrite2(TDPake *p,uint8_t *out) {
    if (out) mbedtls_platform_zeroize(out,512);
    if (!usable(p) || !out || !p->wrote1 || !p->read1 || p->wrote2) { fail(p); return 0; }
    size_t length=0;
    if (mbedtls_ecjpake_write_round_two(&p->exchange,out,512,&length,random_bytes,NULL)!=0 ||
        !length || length>512 || !save_hash(p,p->server?3:2,out,length)) {
        mbedtls_platform_zeroize(out,512); fail(p); return 0;
    }
    p->wrote2=true;
    return length;
}
bool TDPakeRead2(TDPake *p,const uint8_t *in,size_t len) {
    if (!usable(p) || !in || !len || len>512 || !p->wrote1 || !p->read1 || p->read2) return fail(p);
    if (mbedtls_ecjpake_read_round_two(&p->exchange,in,len)!=0 || !save_hash(p,p->server?2:3,in,len)) return fail(p);
    p->read2=true; return true;
}
static bool derive(TDPake *p) {
    if (!usable(p) || !p->wrote1 || !p->read1 || !p->wrote2 || !p->read2) return fail(p);
    if (p->ready) return true;
    size_t length=0;
    if (mbedtls_ecjpake_derive_secret(&p->exchange,p->shared,sizeof p->shared,&length,random_bytes,NULL)!=0 || length!=32 ||
        mbedtls_sha256((const uint8_t *)p->hashes,sizeof p->hashes,p->transcript,0)!=0) return fail(p);
    mbedtls_ecjpake_free(&p->exchange);
    mbedtls_ecjpake_init(&p->exchange);
    p->ready=true;
    return true;
}
static bool keyed(TDPake *p,const char *domain,uint8_t out[32]) {
    uint8_t input[128];
    size_t length=strlen(domain);
    if (length>sizeof input-32 || !derive(p)) return fail(p);
    memcpy(input,domain,length); memcpy(input+length,p->transcript,32);
    int result=mbedtls_md_hmac(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256),p->shared,32,input,length+32,out);
    mbedtls_platform_zeroize(input,sizeof input);
    return result==0 || fail(p);
}
bool TDPakeProof(TDPake *p,uint8_t *out32) {
    if (out32) mbedtls_platform_zeroize(out32,32);
    if (!usable(p) || p->server || !out32 || p->proofSent) return fail(p);
    if (!keyed(p,"TwinDesk pair client proof v1",out32)) { mbedtls_platform_zeroize(out32,32); return false; }
    p->proofSent=true;
    return true;
}
bool TDPakeSeal(TDPake *p,const uint8_t *proof32,const uint8_t *secret32,uint8_t *out60) {
    if (out60) mbedtls_platform_zeroize(out60,60);
    if (!usable(p) || !p->server || !proof32 || !secret32 || !out60) return fail(p);
    uint8_t expected[32]={0}, key[32]={0};
    bool ok=keyed(p,"TwinDesk pair client proof v1",expected);
    volatile unsigned difference=0;
    for (unsigned i=0;i<32;i++) difference|=expected[i]^proof32[i];
    ok=ok && difference==0;
    if (ok) ok=keyed(p,"TwinDesk pair credential key v1",key);
    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    if (ok) ok=random_bytes(NULL,out60,12)==0 && mbedtls_gcm_setkey(&gcm,MBEDTLS_CIPHER_ID_AES,key,256)==0 &&
        mbedtls_gcm_crypt_and_tag(&gcm,MBEDTLS_GCM_ENCRYPT,32,out60,12,p->transcript,32,secret32,out60+12,16,out60+44)==0;
    mbedtls_gcm_free(&gcm);
    mbedtls_platform_zeroize(expected,sizeof expected);
    mbedtls_platform_zeroize(key,sizeof key);
    if (!ok) { mbedtls_platform_zeroize(out60,60); return fail(p); }
    p->finished=true; mbedtls_platform_zeroize(p->shared,sizeof p->shared);
    return true;
}
bool TDPakeOpen(TDPake *p,const uint8_t *in60,uint8_t *secret32) {
    if (secret32) mbedtls_platform_zeroize(secret32,32);
    if (!usable(p) || p->server || !p->proofSent || !in60 || !secret32) return fail(p);
    uint8_t key[32]={0};
    bool ok=keyed(p,"TwinDesk pair credential key v1",key);
    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    if (ok) ok=mbedtls_gcm_setkey(&gcm,MBEDTLS_CIPHER_ID_AES,key,256)==0 &&
        mbedtls_gcm_auth_decrypt(&gcm,32,in60,12,p->transcript,32,in60+44,16,in60+12,secret32)==0;
    mbedtls_gcm_free(&gcm);
    mbedtls_platform_zeroize(key,sizeof key);
    if (!ok) { mbedtls_platform_zeroize(secret32,32); return fail(p); }
    p->finished=true; mbedtls_platform_zeroize(p->shared,sizeof p->shared);
    return true;
}
