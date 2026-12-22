#ifndef MOXI_SYSTEM_SERVICES_H
#define MOXI_SYSTEM_SERVICES_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* System-selected per-user application data location; callers append their own
 * app/folder names. Returns UTF-8 length or -1 for invalid input/capacity. */
int64_t moxi_system_application_support_directory(uint8_t *buffer, int64_t capacity);
int32_t moxi_system_reduced_motion(void);
#ifdef __cplusplus
}
#endif
#endif
