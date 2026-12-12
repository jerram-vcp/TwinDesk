#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
static inline bool TDReleaseVersion(const char *s, uint64_t *code) {
    if (!s || !code) return false;
    uint64_t value=0;
    for (int part=0;part<3;part++) {
        const char *start=s;
        unsigned component=0;
        while (*s>='0' && *s<='9') {
            if (s-start==6) return false;
            component=component*10+(unsigned)(*s++-'0');
        }
        if (s==start || (s-start>1 && *start=='0')) return false;
        value=value*1000000+component;
        if (part!=2 && *s++!='.') return false;
    }
    if (*s) return false;
    *code=value;
    return true;
}
static inline bool TDReleaseHash(const char *s) {
    return s && strlen(s)==64 && strspn(s,"0123456789abcdef")==64;
}
static inline const char *TDReleaseAsset(int target) {
    return target==0?"TwinDesk-Host.zip":(target==1 || target==2)?"TwinDesk-Receiver.zip":NULL;
}
