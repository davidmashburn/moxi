// Test object only. Narrow ymo's process-wide crash hook to publication #2.
#define _POSIX_C_SOURCE 200809L
#define YMO_FAULT_TEST
#define ymo_append real_ymo_append
#include "journal.c"
#undef ymo_append

intptr_t ymo_append(intptr_t handle, intptr_t base, intptr_t stream,
        intptr_t actor, intptr_t command, const char *request, intptr_t length,
        const uint8_t *payload, intptr_t size, const char *binding, intptr_t n) {
    const char *point = getenv("INK_TEST_CRASH");
    if (point && base == 1) {
        const char *path = sqlite3_db_filename((sqlite3 *)handle, "main");
        const char *name = path ? strrchr(path, '/') : NULL;
        if (name && !strcmp(name + 1, "sender-1.db")) {
            if (setenv("YMO_CRASH", point, 1)) _exit(76);
        }
    }
    return real_ymo_append(handle, base, stream, actor, command, request, length,
                           payload, size, binding, n);
}
