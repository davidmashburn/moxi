// A single worker owns the file and does all scanning, replay I/O and fsync.
// The UI borrows one batch at a time and reserves queue space before returning.
#include "storage.h"
#include "moxi_app.h"
#include "moxi_ink_quota.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

enum { READY = 0, WAITING = -1, READ_ONLY = -2, FAILED = -3, NO_SPACE = -4, SAVING = -5 };
enum { BATCH = 256, PAGE = 1024 * 1024 };
typedef struct Entry {
    struct Entry *next;
    uint32_t size;
    unsigned char data[];
} Entry;
struct Storage {
    pthread_t worker;
    pthread_mutex_t lock;
    pthread_cond_t changed;
    char *path;
    int started, stop, status, refresh;
    uint64_t limit;
    MoxiInkQuota quota;
    Entry *head, *tail;
    MoxiInkJournalRecord records[BATCH];
    unsigned char *data;
    uint32_t index, count;
};

Storage *storage_create(const char *path) {
    Storage *s = calloc(1, sizeof(*s));
    if (!s) return NULL;
    s->path = strdup(path);
    if (!s->path) { free(s); return NULL; }
    pthread_mutex_init(&s->lock, NULL);
    pthread_cond_init(&s->changed, NULL);
    s->status = WAITING;
    return s;
}

static void *run(void *arg) {
    Storage *s = arg;
    MoxiInkJournal *j = NULL;
    int result = moxi_ink_journal_open(s->path, MAX_RECORD, &j);
    pthread_mutex_lock(&s->lock);
    if (result != MOXI_INK_JOURNAL_OK) {
        s->status = result == MOXI_INK_JOURNAL_NO_SPACE ? NO_SPACE : FAILED;
        goto close;
    }
    MoxiInkJournalInfo info = moxi_ink_journal_info(j);
    moxi_ink_quota_init(&s->quota, info, s->limit, 20 * PAGE, 512, MAX_RECORD);
    uint32_t capacity = PAGE;
    while (!s->stop) {
        pthread_mutex_unlock(&s->lock);
        uint32_t count = 0, bytes = 0;
        unsigned char *data = realloc(s->data, capacity);
        if (data) {
            s->data = data;
            result = moxi_ink_journal_read_batch(j, data, capacity, s->records, BATCH, &count, &bytes);
        } else result = MOXI_INK_JOURNAL_NO_MEMORY;
        pthread_mutex_lock(&s->lock);
        if (result == MOXI_INK_JOURNAL_BUFFER_SMALL && bytes > capacity && bytes <= MAX_RECORD) {
            capacity = bytes;
            continue;
        }
        s->index = 0;
        s->count = count;
        while (s->index < s->count && !s->stop) pthread_cond_wait(&s->changed, &s->lock);
        if (result != MOXI_INK_JOURNAL_OK) break;
        capacity = PAGE;
    }
    free(s->data);
    s->data = NULL;
    s->status = result != MOXI_INK_JOURNAL_EOF || info.tail ? READ_ONLY : READY;
    for (;;) {
        while (!s->head && !s->stop) pthread_cond_wait(&s->changed, &s->lock);
        if (!s->head) break;
        Entry *e = s->head;
        s->head = e->next;
        if (!s->head) s->tail = NULL;
        int writable = s->status == READY;
        pthread_mutex_unlock(&s->lock);
        if (writable) result = moxi_ink_journal_append_limited(j, e->data, e->size, s->limit);
        pthread_mutex_lock(&s->lock);
        moxi_ink_quota_complete(&s->quota, e->size, result, moxi_ink_journal_info(j));
        free(e);
        if (result != MOXI_INK_JOURNAL_OK)
            s->status = result == MOXI_INK_JOURNAL_NO_SPACE ? NO_SPACE : FAILED;
    }
close:
    pthread_mutex_unlock(&s->lock);
    moxi_ink_journal_close(j);
    return NULL;
}

void storage_close(Storage *s) {
    if (!s) return;
    if (s->started) {
        pthread_mutex_lock(&s->lock);
        s->stop = 1;
        pthread_cond_signal(&s->changed);
        pthread_mutex_unlock(&s->lock);
        pthread_join(s->worker, NULL);
    }
    pthread_cond_destroy(&s->changed);
    pthread_mutex_destroy(&s->lock);
    free(s->path);
    free(s);
}

void moxi_host_open_library(int64_t limit, int32_t restore, int32_t create) {
    Storage *s = current_storage();
    if (s->started) return;
    s->limit = limit;
    // The activity supplies an already selected private library path.
    if (!restore || !create || limit <= 0 || pthread_create(&s->worker, NULL, run, s))
        s->status = FAILED;
    else s->started = 1;
}

int storage_refresh(Storage *s) { return s->refresh; }

int32_t moxi_host_recovery_next(void) {
    Storage *s = current_storage();
    pthread_mutex_lock(&s->lock);
    int status = s->status;
    if (s->index < s->count) {
        status = (int)s->records[s->index].bytes;
        if (!status) status = READ_ONLY;
    } else if (status == READY && s->quota.pending_records) status = SAVING;
    s->refresh = status == SAVING || status == WAITING;
    pthread_mutex_unlock(&s->lock);
    return status;
}

int32_t moxi_host_recovery_read(void *bytes, int32_t size) {
    Storage *s = current_storage();
    pthread_mutex_lock(&s->lock);
    int ok = size > 0 && s->index < s->count && s->records[s->index].bytes == (uint32_t)size;
    if (ok) {
        memcpy(bytes, s->data + s->records[s->index++].offset, size);
        if (s->index == s->count) pthread_cond_signal(&s->changed);
    }
    pthread_mutex_unlock(&s->lock);
    return ok;
}

int64_t moxi_host_recovery_remaining(void) {
    Storage *s = current_storage();
    pthread_mutex_lock(&s->lock);
    int64_t bytes = moxi_ink_quota_remaining(&s->quota);
    pthread_mutex_unlock(&s->lock);
    return bytes;
}

int32_t moxi_host_recovery_admit(int32_t size, int32_t header) {
    Storage *s = current_storage();
    if (size <= 0 || size > MAX_RECORD || header < 0 || header > MAX_RECORD) return MIQ_INVALID;
    pthread_mutex_lock(&s->lock);
    int result = s->status == READY ? moxi_ink_quota_check(&s->quota, size + header, 1 + !!header) : MIQ_READ_ONLY;
    pthread_mutex_unlock(&s->lock);
    return result;
}

int32_t moxi_host_recovery_write(const void *bytes, int32_t size) {
    if (size <= 0 || size > MAX_RECORD) return 0;
    Storage *s = current_storage();
    Entry *e = malloc(sizeof(*e) + size);
    if (!e) return 0;
    e->next = NULL;
    e->size = size;
    memcpy(e->data, bytes, size);
    pthread_mutex_lock(&s->lock);
    int ok = s->status == READY && moxi_ink_quota_reserve(&s->quota, size) == MIQ_ACCEPTED;
    if (ok) {
        if (s->tail) s->tail->next = e;
        else s->head = e;
        s->tail = e;
        s->refresh = 1;
        pthread_cond_signal(&s->changed);
    } else free(e);
    pthread_mutex_unlock(&s->lock);
    return ok;
}

uint64_t storage_limit(Storage *s) { return s->limit; }
