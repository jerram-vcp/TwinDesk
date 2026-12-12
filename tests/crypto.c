#include "PairCrypto.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <Security/SecRandom.h>

typedef struct { TDPake *client, *server; } Pair;
static bool zero(const uint8_t *p,size_t n) { for(size_t i=0;i<n;i++) if(p[i]) return false; return true; }
static Pair exchange(const char *clientCode,const char *serverCode) {
    Pair p={TDPakeCreate(false,clientCode),TDPakeCreate(true,serverCode)};
    assert(p.client && p.server);
    uint8_t c[512],s[512];
    size_t cn=TDPakeWrite1(p.client,c),sn=TDPakeWrite1(p.server,s);
    assert(cn>0 && cn<=512 && sn>0 && sn<=512);
    assert(TDPakeRead1(p.client,s,sn) && TDPakeRead1(p.server,c,cn));
    cn=TDPakeWrite2(p.client,c); sn=TDPakeWrite2(p.server,s);
    assert(cn>0 && cn<=512 && sn>0 && sn<=512);
    assert(TDPakeRead2(p.server,c,cn) && TDPakeRead2(p.client,s,sn));
    return p;
}
static void release(Pair p) { TDPakeFree(p.client);TDPakeFree(p.server); }
static void valid(void) {
    const char *codes[]={"000000","123456","999999"};
    for(unsigned n=0;n<3;n++) {
        Pair p=exchange(codes[n],codes[n]);
        uint8_t proof[32],secret[32],sealed[60],opened[32];
        assert(SecRandomCopyBytes(kSecRandomDefault,sizeof secret,secret)==errSecSuccess);
        assert(TDPakeProof(p.client,proof));
        assert(TDPakeSeal(p.server,proof,secret,sealed));
        assert(TDPakeOpen(p.client,sealed,opened) && !memcmp(secret,opened,32));
        assert(!TDPakeOpen(p.client,sealed,opened) && zero(opened,32));
        assert(!TDPakeSeal(p.server,proof,secret,sealed) && zero(sealed,60));
        release(p);
    }
}
static void wrong_code(void) {
    Pair p=exchange("123456","123457");
    uint8_t proof[32],secret[32]={0},sealed[60];
    assert(TDPakeProof(p.client,proof));
    memset(sealed,0xa5,sizeof sealed);
    assert(!TDPakeSeal(p.server,proof,secret,sealed) && zero(sealed,60));
    assert(!TDPakeSeal(p.server,proof,secret,sealed));
    release(p);
}
static void tampering(void) {
    for(unsigned offset=0;offset<60;offset++) {
        Pair p=exchange("123456","123456");
        uint8_t proof[32],secret[32]={7},sealed[60],opened[32];
        assert(TDPakeProof(p.client,proof) && TDPakeSeal(p.server,proof,secret,sealed));
        sealed[offset]^=1;
        assert(!TDPakeOpen(p.client,sealed,opened) && zero(opened,32));
        release(p);
    }
    Pair p=exchange("123456","123456");
    uint8_t proof[32],secret[32]={0},sealed[60];
    assert(TDPakeProof(p.client,proof)); proof[31]^=1;
    assert(!TDPakeSeal(p.server,proof,secret,sealed) && zero(sealed,60));
    release(p);
    Pair a=exchange("000001","000001"),b=exchange("000001","000001");
    assert(TDPakeProof(a.client,proof));
    assert(!TDPakeSeal(b.server,proof,secret,sealed));
    release(a);release(b);
}
static void abnormal(void) {
    assert(!TDPakeCreate(false,NULL));
    const char *bad[]={"","12345","1234567","12345x"," 12345","-12345","１２３４５６"};
    for(unsigned i=0;i<sizeof bad/sizeof bad[0];i++) assert(!TDPakeCreate(false,bad[i]));
    uint8_t out[512],junk[513]; memset(junk,0xff,sizeof junk);
    assert(!TDPakeWrite1(NULL,out) && zero(out,sizeof out));
    assert(!TDPakeRead1(NULL,junk,1));TDPakeFree(NULL);
    for(size_t n=0;n<=513;n++) {
        TDPake *p=TDPakeCreate(true,"123456"); assert(p);
        assert(!TDPakeRead1(p,junk,n));
        assert(!TDPakeWrite1(p,out));TDPakeFree(p);
    }
    TDPake *p=TDPakeCreate(false,"123456");
    assert(!TDPakeWrite2(p,out)); assert(!TDPakeWrite1(p,out));TDPakeFree(p);
    p=TDPakeCreate(false,"123456");assert(!TDPakeRead2(p,junk,1));TDPakeFree(p);
    p=TDPakeCreate(false,"123456");assert(!TDPakeProof(p,out));TDPakeFree(p);
    p=TDPakeCreate(true,"123456");assert(!TDPakeProof(p,out));TDPakeFree(p);
    Pair pair=exchange("000123","000123");
    uint8_t proof[32];assert(TDPakeProof(pair.client,proof));
    assert(!TDPakeProof(pair.client,proof));release(pair);
    p=TDPakeCreate(false,"123456");assert(!TDPakeRead1(p,NULL,1));TDPakeFree(p);
    p=TDPakeCreate(false,"123456");assert(!TDPakeWrite1(p,NULL));TDPakeFree(p);
    p=TDPakeCreate(false,"123456");size_t n=TDPakeWrite1(p,out);assert(n);
    assert(!TDPakeWrite1(p,out));TDPakeFree(p);
    for(unsigned round=1;round<=2;round++) {
        TDPake *c=TDPakeCreate(false,"123456"),*s=TDPakeCreate(true,"123456");
        uint8_t cm[512],sm[512];size_t cn=TDPakeWrite1(c,cm),sn=TDPakeWrite1(s,sm);assert(cn && sn);
        if(round==1) {cm[cn-1]^=1;assert(!TDPakeRead1(s,cm,cn));}
        else {assert(TDPakeRead1(c,sm,sn)&&TDPakeRead1(s,cm,cn));cn=TDPakeWrite2(c,cm);assert(cn);cm[cn-1]^=1;assert(!TDPakeRead2(s,cm,cn));}
        TDPakeFree(c);TDPakeFree(s);
    }
}
int main(void) {
    valid();wrong_code();tampering();abnormal();
    puts("EC J-PAKE: correct/wrong codes, client proof, every encrypted byte, cross-session proof, malformed messages and single-use state passed.");
    return 0;
}
