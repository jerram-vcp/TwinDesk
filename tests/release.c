#include "../Common/Release.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    uint64_t a=0,b=0;
    assert(TDReleaseVersion("0.4.0",&a) && TDReleaseVersion("0.10.0",&b) && b>a);
    assert(TDReleaseVersion("1.0.0",&a) && a>b);
    const char *bad[]={"../x","0.4", "v0.4.0", "00.4.0","1.2.3.4", "0.1.1-beta","0.4.-2","0.4.4 ","1234567.0.0","", "1..1"};
    for (unsigned i=0;i<sizeof(bad)/sizeof(*bad);i++) assert(!TDReleaseVersion(bad[i],&a));
    char hex[65]; memset(hex,'1',64); hex[64]=0;
    assert(TDReleaseHash(hex)); hex[5]='g'; assert(!TDReleaseHash(hex));
    assert(!TDReleaseHash("abc"));
    assert(!strcmp(TDReleaseAsset(0),"TwinDesk-Host.zip"));
    assert(!strcmp(TDReleaseAsset(1),"TwinDesk-Receiver.zip"));
    assert(!strcmp(TDReleaseAsset(2),"TwinDesk-Receiver.zip"));
    assert(!TDReleaseAsset(3) && !TDReleaseAsset(-1));
    puts("PASS: numeric upgrades, invalid versions and hashes, allowed model-to-app mappings");
}
