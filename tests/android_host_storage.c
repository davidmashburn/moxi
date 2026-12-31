// Exercise the Android host's actual POSIX worker without requiring a device.
#include "../native/android/hosted/storage.h"
#include "moxi_app.h"
#include "moxi_ink_quota.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static Storage *current;
static const char *selected;
static int calls, last_restore, last_create;
int storage_select(int restore, int create, char **path) {
    ++calls;
    last_restore = restore;
    last_create = create;
    if (selected && restore) *path = strdup(selected);
    return 1;
}
Storage *current_storage(void) { return current; }
enum { READY = 0, WAITING = -1, READ_ONLY = -2, FAILED = -3, SAVING = -5 };
enum { BIG = 1024 * 1024 + 1, RECORDS = 300, LIMIT = 4 * BIG };

static int next_record(void) {
    const struct timespec delay = {0, 1000000};
    for (int n = 0; n < 10000; ++n) {
        int result = moxi_host_recovery_next();
        if (result != WAITING && result != SAVING) return result;
        assert(storage_refresh(current));
        nanosleep(&delay, NULL);
    }
    assert(!"Android storage worker stalled");
    return FAILED;
}
static void start(const char *path) {
    selected = path;
    current = storage_create();
    assert(current);
    moxi_host_open_library(LIMIT, 1, 1);
}
static void replay(unsigned char *large) {
    for (int i = 0; i < RECORDS; ++i) {
        int value = -1;
        assert(next_record() == sizeof(value));
        assert(!moxi_host_recovery_read(&value, 1));
        assert(moxi_host_recovery_read(&value, sizeof(value)) && value == i);
    }
    assert(next_record() == BIG);
    memset(large, 0, BIG);
    assert(moxi_host_recovery_read(large, BIG));
    for (int i = 0; i < BIG; ++i) assert(large[i] == 42);
}
int main(void) {
    char path[] = "/tmp/moxi-host-XXXXXX";
    int fd = mkstemp(path);
    assert(fd >= 0);
    close(fd);
    for (int flags = 0; flags < 4; ++flags) {
        current = storage_create();
        assert(current && calls == flags);
        moxi_host_open_library(LIMIT, flags >> 1, flags & 1);
        assert(last_restore == flags >> 1 && last_create == (flags & 1));
        assert(next_record() == READ_ONLY);
        assert(moxi_host_recovery_admit(1, 0) == MIQ_READ_ONLY);
        storage_close(current);
    }
    selected = path;
    current = storage_create();
    moxi_host_open_library(LIMIT, 1, 0);
    assert(next_record() == READY);
    storage_close(current);
    unsigned char *large = malloc(BIG);
    assert(large);
    memset(large, 42, BIG);
    start(path);
    assert(next_record() == READY);
    assert(moxi_host_recovery_admit(1, 1) == MIQ_ACCEPTED);
    assert(moxi_host_recovery_admit(LIMIT, 0) == MIQ_LIMIT);
    int64_t available = moxi_host_recovery_remaining();
    for (int i = 0; i < RECORDS; ++i) assert(moxi_host_recovery_write(&i, sizeof(i)));
    assert(moxi_host_recovery_write(large, BIG));
    available -= RECORDS * moxi_ink_journal_record_bytes(sizeof(int)) + moxi_ink_journal_record_bytes(BIG);
    assert(moxi_host_recovery_remaining() == available);
    storage_close(current); // Drain queued records even if the view closes immediately.
    start(path);
    replay(large);
    assert(next_record() == READY && !storage_refresh(current));
    assert(moxi_host_recovery_remaining() == available);
    storage_close(current);
    FILE *file = fopen(path, "ab");
    assert(file && fputc(1, file) == 1 && fclose(file) == 0);
    start(path);
    replay(large);
    assert(next_record() == READ_ONLY);
    assert(!moxi_host_recovery_write(large, 10));
    storage_close(current);
    start(path);
    assert(next_record() > 0);
    storage_close(current); // Interrupt a worker awaiting batch consumption.
    unlink(path);
    free(large);
    puts("Android worker passed queue drain, quota, paged replay, large record and torn tail");
}
