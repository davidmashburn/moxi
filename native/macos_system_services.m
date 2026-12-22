#import <Cocoa/Cocoa.h>
#include "moxi_system_services.h"
#include <string.h>

int64_t moxi_system_application_support_directory(uint8_t *buffer, int64_t capacity) {
    if (!buffer || capacity <= 0) return -1;
    NSString *path = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    const char *utf8 = path.UTF8String;
    if (!utf8) return -1;
    size_t length = strlen(utf8);
    if (length >= (size_t)capacity) return -1;
    memcpy(buffer, utf8, length + 1);
    return (int64_t)length;
}

int32_t moxi_system_reduced_motion(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 1 : 0;
}
