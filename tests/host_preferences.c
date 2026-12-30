/* Run as a standalone process with its own preferences domain. */
#include "moxi_app.h"
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    uint8_t src[MOXI_PREFERENCE_BYTES], dst[MOXI_PREFERENCE_BYTES];
    for (size_t i=0; i<sizeof src; i++) src[i] = (uint8_t)i;
    int a = 0, b = MOXI_PREFERENCE_KEYS-1;
    assert(!moxi_host_preference_write(-1,src,1));
    assert(!moxi_host_preference_write(b+1,src,1));
    assert(!moxi_host_preference_write(a,src,sizeof src+1));
    assert(moxi_host_preference_read(a,dst,sizeof dst) == 0);
    assert(moxi_host_preference_read(b,dst,sizeof dst) == 0);
    CFPreferencesSetAppValue(CFSTR("moxi.preference.0"),CFSTR("wrong type"),kCFPreferencesCurrentApplication);
    assert(moxi_host_preference_read(a,dst,sizeof dst) == MOXI_PREFERENCE_DAMAGED);
    assert(moxi_host_preference_write(a,NULL,0));
    assert(moxi_host_preference_read(a,dst,sizeof dst) == 0);
    assert(moxi_host_preference_write(a,src,sizeof src));
    assert(moxi_host_preference_write(b,src+1,1));
    assert(moxi_host_preference_read(a,dst,sizeof dst-1) == -1);
    assert(moxi_host_preference_read(a,dst,sizeof dst) == sizeof src);
    assert(!memcmp(src,dst,sizeof src));
    assert(moxi_host_preference_write(a,NULL,0));
    assert(moxi_host_preference_read(a,dst,sizeof dst) == 0);
    assert(moxi_host_preference_read(b,dst,sizeof dst) == 1 && dst[0] == 1);
    assert(moxi_host_preference_write(b,NULL,0));
    static uint8_t preset[MOXI_PRESET_BYTES], got[MOXI_PRESET_BYTES];
    for (size_t i=0; i<sizeof preset; i++) preset[i] = (uint8_t)(i*13);
    int p = MOXI_PRESET_BASE;
    assert(!moxi_host_preference_write(p-1,NULL,0));
    assert(!moxi_host_preference_write(p+MOXI_PRESET_KEYS,NULL,0));
    assert(!moxi_host_preference_write(p,preset,sizeof preset+1));
    assert(moxi_host_preference_write(p,preset,sizeof preset));
    assert(moxi_host_preference_read(p,got,sizeof got-1) == -1);
    assert(moxi_host_preference_read(p,got,sizeof got) == sizeof got);
    assert(!memcmp(preset,got,sizeof got));
    assert(moxi_host_preference_read(a,dst,sizeof dst) == 0);
    assert(moxi_host_preference_write(p,NULL,0));
    assert(moxi_host_preference_read(p,got,sizeof got) == 0);
    puts("App preference bounds, isolation, binary values and clearing passed");
}
