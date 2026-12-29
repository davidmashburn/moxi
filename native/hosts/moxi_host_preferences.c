/* Small UI preferences. The app domain scopes the keys across windows. */
#include "moxi_app.h"
#include <CoreFoundation/CoreFoundation.h>
#include <string.h>

static CFStringRef slot(int32_t key) {
    if (!moxi_preference_capacity(key)) return NULL;
    return CFStringCreateWithFormat(NULL, NULL, CFSTR("moxi.preference.%d"), (int)key);
}

int32_t moxi_host_preference_read(int32_t key, uint8_t *data, int32_t limit) {
    if (!data || limit <= 0 || limit > moxi_preference_capacity(key)) return -1;
    CFStringRef name = slot(key);
    if (!name) return -1;
    CFPropertyListRef item = CFPreferencesCopyAppValue(name, kCFPreferencesCurrentApplication);
    CFRelease(name);
    if (!item) return 0;
    CFIndex n = CFGetTypeID(item) == CFDataGetTypeID() ? CFDataGetLength(item) : -1;
    if (n > 0 && n <= limit) memcpy(data, CFDataGetBytePtr(item), (size_t)n);
    CFRelease(item);
    if (n > 0 && n <= limit) return (int32_t)n;
    return limit == moxi_preference_capacity(key) ? MOXI_PREFERENCE_DAMAGED : -1;
}

int32_t moxi_host_preference_write(int32_t key, const uint8_t *data, int32_t size) {
    if (size < 0 || size > moxi_preference_capacity(key) || (size && !data)) return 0;
    CFStringRef name = slot(key);
    if (!name) return 0;
    CFDataRef item = size ? CFDataCreate(NULL, data, size) : NULL;
    if (!size || item) CFPreferencesSetAppValue(name, item, kCFPreferencesCurrentApplication);
    CFRelease(name);
    if (item) CFRelease(item);
    return !size || item != NULL;
}
