#define _POSIX_C_SOURCE 200809L
#define _DARWIN_C_SOURCE
#define _DEFAULT_SOURCE
#include "../native/hosts/moxi_ink_journal.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

_Static_assert(sizeof(MoxiInkJournalInfo) == 48, "Mojo info size");
_Static_assert(sizeof(MoxiInkJournalRecord) == 16, "batch record size");
_Static_assert(offsetof(MoxiInkJournalRecord, sequence) == 8, "batch sequence offset");
_Static_assert(offsetof(MoxiInkJournalInfo, tail) == 40, "Mojo tail offset");
_Static_assert(offsetof(MoxiInkJournalInfo, system_error) == 44, "Mojo errno offset");
enum { MAX_RECORD = 16384, FILE_HEADER = 16, RECORD_OVERHEAD = 24 };

static void path(char *out, size_t capacity, const char *dir, const char *leaf) {
    int n = snprintf(out, capacity, "%s/%s", dir, leaf);
    assert(n > 0 && (size_t)n < capacity);
}
static uint64_t size(const char *name) {
    struct stat s; assert(!stat(name, &s)); return (uint64_t)s.st_size;
}
static void write_all(int fd, const void *data, size_t count) {
    const unsigned char *p = data;
    while (count) { ssize_t n = write(fd, p, count); assert(n > 0); p += n; count -= (size_t)n; }
}
static void copy_prefix(const char *source, const char *dest, uint64_t bytes) {
    int in = open(source, O_RDONLY), out = open(dest, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert(in >= 0 && out >= 0);
    unsigned char buffer[4096];
    while (bytes) {
        size_t chunk = bytes < sizeof(buffer) ? (size_t)bytes : sizeof(buffer);
        assert(read(in, buffer, chunk) == (ssize_t)chunk); write_all(out, buffer, chunk); bytes -= chunk;
    }
    assert(!close(in)); assert(!close(out));
}
static void flip(const char *name, uint64_t offset) {
    int fd = open(name, O_RDWR); assert(fd >= 0);
    unsigned char value; assert(pread(fd, &value, 1, (off_t)offset) == 1);
    value ^= 0x80; assert(pwrite(fd, &value, 1, (off_t)offset) == 1); close(fd);
}
static MoxiInkJournal *open_ok(const char *name) {
    MoxiInkJournal *j = NULL;
    assert(moxi_ink_journal_open(name, MAX_RECORD, &j) == MOXI_INK_JOURNAL_OK && j);
    return j;
}
static void prefix_records(MoxiInkJournal *j, unsigned count) {
    unsigned char buffer[MAX_RECORD]; uint32_t bytes; uint64_t sequence;
    moxi_ink_journal_rewind(j);
    for (unsigned i = 1; i <= count; ++i) {
        assert(moxi_ink_journal_read(j, buffer, sizeof(buffer), &bytes, &sequence) == MOXI_INK_JOURNAL_OK);
        assert(sequence == i);
    }
    assert(moxi_ink_journal_read(j, buffer, sizeof(buffer), &bytes, &sequence) == MOXI_INK_JOURNAL_EOF);
    moxi_ink_journal_rewind(j);
    MoxiInkJournalRecord records[4]; uint32_t batch_count, total; unsigned seen = 0;
    while (seen < count) {
        assert(moxi_ink_journal_read_batch(j, buffer, sizeof(buffer), records, 4, &batch_count, &total) == MOXI_INK_JOURNAL_OK);
        assert(batch_count && seen + batch_count <= count && total <= sizeof(buffer));
        for (uint32_t i = 0; i < batch_count; ++i) assert(records[i].sequence == ++seen);
    }
    assert(moxi_ink_journal_read_batch(j, buffer, sizeof(buffer), records, 4, &batch_count, &total) == MOXI_INK_JOURNAL_EOF && !batch_count && !total);
}

static void recovery(const char *dir) {
    char original[1024], damaged[1024]; path(original, sizeof(original), dir, "original");
    path(damaged, sizeof(damaged), dir, "damaged");
    MoxiInkJournal *j = open_ok(original);
    unsigned char payload[9007]; for (size_t i = 0; i < sizeof(payload); ++i) payload[i] = (unsigned char)(i * 7);
    assert(moxi_ink_journal_append(j, "header-v1", 9) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_append(j, payload, sizeof(payload)) == MOXI_INK_JOURNAL_OK);
    uint64_t prefix = moxi_ink_journal_info(j).valid_bytes;
    assert(moxi_ink_journal_append(j, "the final opaque record", 23) == MOXI_INK_JOURNAL_OK);
    uint64_t total = size(original);
    moxi_ink_journal_close(j);
    j = NULL;
    assert(moxi_ink_journal_open(original, 8, &j) == MOXI_INK_JOURNAL_TOO_LARGE && !j);
    assert(size(original) == total);
    // Every cut in the final record must preserve the same two-record prefix.
    for (uint64_t cut = 0; cut < total - prefix; ++cut) {
        copy_prefix(original, damaged, prefix + cut); j = open_ok(damaged);
        MoxiInkJournalInfo info = moxi_ink_journal_info(j);
        assert(info.record_count == 2 && info.valid_bytes == prefix && info.file_bytes == prefix + cut);
        assert(info.tail == (cut ? MOXI_INK_JOURNAL_TRUNCATED : MOXI_INK_JOURNAL_CLEAN));
        prefix_records(j, 2);
        if (cut) assert(moxi_ink_journal_append(j, "x", 1) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
        moxi_ink_journal_close(j); assert(size(damaged) == prefix + cut);
    }
    const uint64_t corruptions[] = {FILE_HEADER + RECORD_OVERHEAD + 9 + 20 + 42, total - 1,
                                    FILE_HEADER + RECORD_OVERHEAD + 9 + 8};
    const unsigned good[] = {1, 2, 1};
    for (unsigned i = 0; i < 3; ++i) {
        copy_prefix(original, damaged, total); flip(damaged, corruptions[i]); j = open_ok(damaged);
        assert(moxi_ink_journal_info(j).tail == MOXI_INK_JOURNAL_CORRUPT);
        assert(moxi_ink_journal_info(j).record_count == good[i]); prefix_records(j, good[i]);
        assert(moxi_ink_journal_append(j, "x", 1) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
        moxi_ink_journal_close(j); assert(size(damaged) == total);
    }
    copy_prefix(original, damaged, total); flip(damaged, 0);
    j = NULL; assert(moxi_ink_journal_open(damaged, MAX_RECORD, &j) == MOXI_INK_JOURNAL_BAD_HEADER && !j);
    assert(size(damaged) == total);
    copy_prefix(original, damaged, FILE_HEADER - 1);
    assert(moxi_ink_journal_open(damaged, MAX_RECORD, &j) == MOXI_INK_JOURNAL_BAD_HEADER && !j);
    assert(size(damaged) == FILE_HEADER - 1);
    unlink(original); unlink(damaged);
    puts("PASS every final-record cut, CRC/footer/sequence corruption, wrong magic, short header; evidence preserved");
}

static void writer_and_bounds(const char *dir) {
    char name[1024]; path(name, sizeof(name), dir, "bounds");
    MoxiInkJournal *j = open_ok(name), *other = NULL;
    assert(moxi_ink_journal_open(name, MAX_RECORD, &other) == MOXI_INK_JOURNAL_LOCKED && !other);
    pid_t child = fork(); assert(child >= 0);
    if (!child) {
        MoxiInkJournalResult result = moxi_ink_journal_open(name, MAX_RECORD, &other);
        _exit(result == MOXI_INK_JOURNAL_LOCKED ? 0 : 1);
    }
    int status; assert(waitpid(child, &status, 0) == child && WIFEXITED(status) && !WEXITSTATUS(status));
    assert(moxi_ink_journal_append(j, "abc", 3) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_append(j, NULL, 0) == MOXI_INK_JOURNAL_OK);
    uint64_t before = size(name);
    assert(moxi_ink_journal_append(j, NULL, 1) == MOXI_INK_JOURNAL_INVALID);
    assert(moxi_ink_journal_append(j, "x", MAX_RECORD + 1) == MOXI_INK_JOURNAL_TOO_LARGE);
    assert(size(name) == before);
    uint32_t bytes; uint64_t sequence; unsigned char buffer[8];
    assert(moxi_ink_journal_read(j, NULL, 0, &bytes, &sequence) == MOXI_INK_JOURNAL_BUFFER_SMALL && bytes == 3);
    assert(moxi_ink_journal_read(j, buffer, sizeof(buffer), &bytes, &sequence) == MOXI_INK_JOURNAL_OK);
    assert(bytes == 3 && sequence == 1 && !memcmp(buffer, "abc", 3));
    assert(moxi_ink_journal_read(j, NULL, 0, &bytes, &sequence) == MOXI_INK_JOURNAL_OK && !bytes && sequence == 2);
    moxi_ink_journal_close(j); j = open_ok(name); prefix_records(j, 2);
    // Detect storage changes that happen after the initial verification scan.
    flip(name, FILE_HEADER + 20); moxi_ink_journal_rewind(j);
    assert(moxi_ink_journal_read(j, buffer, sizeof(buffer), &bytes, &sequence) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
    assert(moxi_ink_journal_info(j).tail == MOXI_INK_JOURNAL_CORRUPT);
    assert(moxi_ink_journal_append(j, "x", 1) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
    moxi_ink_journal_close(j);
    unlink(name); puts("PASS writer exclusion, lock release, buffer retry, empty record, bounds, post-open damage");
}

static void staging(const char *dir) {
    char name[1024], reference[1024];
    path(name, sizeof(name), dir, "stage");
    path(reference, sizeof(reference), dir, "immediate");
    MoxiInkJournal *j = open_ok(name);
    assert(moxi_ink_journal_prepare_publication(j) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_info(j).sync_count == 1);
    assert(moxi_ink_journal_stage_append(j, "x", 1, UINT64_MAX) == MOXI_INK_JOURNAL_INVALID);
    moxi_ink_journal_close(j);
    j = open_ok(name);
    // An existing header-only file may already be a published drawing.
    assert(moxi_ink_journal_stage_append(j, "x", 1, UINT64_MAX) == MOXI_INK_JOURNAL_INVALID);
    assert(moxi_ink_journal_prepare_publication(j) == MOXI_INK_JOURNAL_INVALID);
    assert(moxi_ink_journal_append(j, "x", 1) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_info(j).sync_count == 1);
    moxi_ink_journal_close(j); unlink(name);

    j = open_ok(name);
    MoxiInkJournal *live = open_ok(reference);
    const uint64_t limit = FILE_HEADER + 2 * RECORD_OVERHEAD + 3;
    assert(!moxi_ink_journal_stage_append(j, "abc", 3, limit));
    assert(!moxi_ink_journal_stage_append(j, NULL, 0, limit));
    assert(!moxi_ink_journal_append(live, "abc", 3));
    assert(!moxi_ink_journal_append(live, NULL, 0));
    assert(moxi_ink_journal_info(j).sync_count == 1 && size(name) == limit);
    assert(!moxi_ink_journal_prepare_publication(j));
    assert(!moxi_ink_journal_prepare_publication(live));
    assert(moxi_ink_journal_info(j).sync_count == 2 && moxi_ink_journal_info(live).sync_count == 3);
    assert(moxi_ink_journal_prepare_publication(j) == MOXI_INK_JOURNAL_INVALID);
    assert(moxi_ink_journal_append(j, "x", 1) == MOXI_INK_JOURNAL_INVALID);
    moxi_ink_journal_close(j); moxi_ink_journal_close(live);
    int a = open(name, O_RDONLY), b = open(reference, O_RDONLY);
    unsigned char one[128], two[128];
    assert(a >= 0 && b >= 0 && size(reference) == limit);
    assert(read(a, one, sizeof one) == (ssize_t)limit && read(b, two, sizeof two) == (ssize_t)limit);
    assert(!memcmp(one, two, limit));
    close(a); close(b); unlink(reference);
    j = open_ok(name);
    prefix_records(j, 2);
    assert(!moxi_ink_journal_append(j, "after", 5));
    assert(moxi_ink_journal_info(j).sync_count == 1);
    moxi_ink_journal_close(j); unlink(name);

    j = open_ok(name);
    assert(!moxi_ink_journal_stage_append(j, "abc", 3, limit));
    assert(moxi_ink_journal_stage_append(j, NULL, 0, limit - 1) == MOXI_INK_JOURNAL_FILE_LIMIT);
    assert(moxi_ink_journal_stage_append(j, NULL, 0, limit) == MOXI_INK_JOURNAL_FILE_LIMIT);
    assert(moxi_ink_journal_prepare_publication(j) == MOXI_INK_JOURNAL_FILE_LIMIT);
    assert(moxi_ink_journal_info(j).sync_count == 1 && size(name) == limit - RECORD_OVERHEAD);
    moxi_ink_journal_close(j); unlink(name);
    for (int first = 0; first <= 1; ++first) {
        j = open_ok(name);
        if (first) {
            assert(!moxi_ink_journal_stage_append(j, NULL, 0, limit));
            assert(moxi_ink_journal_append(j, NULL, 0) == MOXI_INK_JOURNAL_INVALID);
        } else {
            assert(!moxi_ink_journal_append(j, NULL, 0));
            assert(moxi_ink_journal_stage_append(j, NULL, 0, limit) == MOXI_INK_JOURNAL_INVALID);
        }
        assert(moxi_ink_journal_prepare_publication(j) == MOXI_INK_JOURNAL_INVALID);
        assert(moxi_ink_journal_info(j).record_count == 1);
        moxi_ink_journal_close(j); unlink(name);
    }
    for (int sync = 0; sync <= 1; ++sync) {
        j = open_ok(name);
        assert(!moxi_ink_journal_stage_append(j, NULL, 0, limit));
        moxi_ink_journal_test_fault(j, sync ? -1 : 21, ENOSPC, sync);
        assert(moxi_ink_journal_stage_append(j, "abc", 3, limit) ==
               (sync ? MOXI_INK_JOURNAL_OK : MOXI_INK_JOURNAL_NO_SPACE));
        assert(moxi_ink_journal_prepare_publication(j) == MOXI_INK_JOURNAL_NO_SPACE);
        moxi_ink_journal_test_fault(j, -1, EIO, 0);
        assert(moxi_ink_journal_prepare_publication(j) == MOXI_INK_JOURNAL_NO_SPACE);
        MoxiInkJournalInfo info = moxi_ink_journal_info(j);
        assert(info.tail == MOXI_INK_JOURNAL_UNCERTAIN && info.system_error == ENOSPC && info.sync_count == 1);
        moxi_ink_journal_close(j); unlink(name);
    }
    puts("PASS private staging, sync count, exact quota, mixed modes, byte identity and sticky failures");
}

static void faults(const char *dir) {
    char name[1024]; path(name, sizeof(name), dir, "fault");
    const int64_t budgets[] = {0, 7, 23, -1};
    const int errors[] = {EDQUOT, EIO, ENOSPC, EIO};
    for (unsigned i = 0; i < 4; ++i) {
        MoxiInkJournal *j = open_ok(name);
        assert(moxi_ink_journal_append(j, "first", 5) == MOXI_INK_JOURNAL_OK);
        uint64_t valid = moxi_ink_journal_info(j).valid_bytes;
        moxi_ink_journal_test_fault(j, budgets[i], errors[i], i == 3);
        MoxiInkJournalResult expected = errors[i] == EIO ? MOXI_INK_JOURNAL_IO : MOXI_INK_JOURNAL_NO_SPACE;
        assert(moxi_ink_journal_append(j, "notfull", 7) == expected);
        MoxiInkJournalInfo info = moxi_ink_journal_info(j);
        assert(info.tail == MOXI_INK_JOURNAL_UNCERTAIN && info.system_error == errors[i] && info.valid_bytes == valid);
        assert(moxi_ink_journal_append(j, "retry", 5) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
        uint64_t evidence = size(name); moxi_ink_journal_close(j); j = open_ok(name);
        info = moxi_ink_journal_info(j);
        if (i == 3) { assert(info.tail == MOXI_INK_JOURNAL_CLEAN); prefix_records(j, 2); }
        else { assert(info.record_count == 1); prefix_records(j, 1); }
        assert(size(name) == evidence);
        moxi_ink_journal_close(j); unlink(name);
    }
    puts("PASS deterministic EDQUOT/ENOSPC, partial header/payload and final-sync failure; no rollback rewrite");
}

static void mutate_after_read(void *context) {
    flip((const char *)context, FILE_HEADER + 20);
}
static void batches(const char *dir) {
    char name[1024]; path(name, sizeof(name), dir, "batch");
    MoxiInkJournal *j = open_ok(name);
    unsigned char payload[9007], out[20000];
    for (size_t i = 0; i < sizeof(payload); ++i) payload[i] = (unsigned char)(i * 29);
    assert(moxi_ink_journal_append(j, "abc", 3) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_append(j, NULL, 0) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_append(j, payload, sizeof(payload)) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_append(j, "last", 4) == MOXI_INK_JOURNAL_OK);
    MoxiInkJournalRecord records[8]; uint32_t count, bytes;
    assert(moxi_ink_journal_read_batch(j, out, 3, records, 8, &count, &bytes) == MOXI_INK_JOURNAL_OK);
    assert(count == 2 && bytes == 3 && records[0].sequence == 1 && records[0].offset == 0 &&
        records[0].bytes == 3 && records[1].sequence == 2 && !records[1].bytes && !memcmp(out, "abc", 3));
    assert(moxi_ink_journal_read_batch(j, out, 3, records, 8, &count, &bytes) == MOXI_INK_JOURNAL_BUFFER_SMALL);
    assert(count == 0 && bytes == sizeof(payload));
    uint64_t sequence;
    assert(moxi_ink_journal_read(j, out, 3, &bytes, &sequence) == MOXI_INK_JOURNAL_BUFFER_SMALL);
    assert(moxi_ink_journal_read(j, out, sizeof(out), &bytes, &sequence) == MOXI_INK_JOURNAL_OK &&
        sequence == 3 && bytes == sizeof(payload) && !memcmp(out, payload, bytes));
    assert(moxi_ink_journal_read_batch(j, out, sizeof(out), records, 1, &count, &bytes) == MOXI_INK_JOURNAL_OK);
    assert(count == 1 && bytes == 4 && records[0].sequence == 4 && !memcmp(out, "last", 4));
    assert(moxi_ink_journal_read_batch(j, out, sizeof(out), records, 8, &count, &bytes) == MOXI_INK_JOURNAL_EOF && !count && !bytes);
    moxi_ink_journal_rewind(j);
    assert(moxi_ink_journal_read_batch(j, out, sizeof(out), records, 8, &count, &bytes) == MOXI_INK_JOURNAL_OK);
    assert(count == 4 && bytes == 9014 && records[2].offset == 3 && records[3].offset == 9010 &&
        !memcmp(out + records[2].offset, payload, sizeof(payload)));
    // Prime read-ahead, then corrupt a later record within that cached page.
    moxi_ink_journal_rewind(j);
    assert(moxi_ink_journal_read(j, out, sizeof(out), &bytes, &sequence) == MOXI_INK_JOURNAL_OK);
    flip(name, FILE_HEADER + 27 + 24 + 20 + 9);
    assert(moxi_ink_journal_read_batch(j, out, sizeof(out), records, 8, &count, &bytes) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
    assert(count == 1 && !bytes && records[0].sequence == 2);
    assert(moxi_ink_journal_info(j).tail == MOXI_INK_JOURNAL_CORRUPT);
    assert(moxi_ink_journal_append(j, "x", 1) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
    moxi_ink_journal_close(j); unlink(name);
    j = open_ok(name);
    assert(moxi_ink_journal_append(j, "abc", 3) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_append(j, payload, sizeof(payload)) == MOXI_INK_JOURNAL_OK);
    // A deterministic mutation after CRC validation must discard the whole batch.
    moxi_ink_journal_test_after_read(j, mutate_after_read, name);
    assert(moxi_ink_journal_read_batch(j, out, sizeof(out), records, 8, &count, &bytes) == MOXI_INK_JOURNAL_IO);
    assert(!count && !bytes && moxi_ink_journal_info(j).tail == MOXI_INK_JOURNAL_UNCERTAIN &&
        moxi_ink_journal_info(j).system_error == EAGAIN);
    assert(moxi_ink_journal_append(j, "x", 1) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
    moxi_ink_journal_close(j); unlink(name);
    j = open_ok(name);
    assert(moxi_ink_journal_append(j, "abc", 3) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_read(j, NULL, 0, &bytes, &sequence) == MOXI_INK_JOURNAL_BUFFER_SMALL);
    flip(name, FILE_HEADER + 20);
    assert(moxi_ink_journal_read(j, out, sizeof(out), &bytes, &sequence) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED);
    moxi_ink_journal_close(j); unlink(name);
    j = open_ok(name);
    assert(moxi_ink_journal_append(j, "abc", 3) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_read(j, out, sizeof(out), &bytes, &sequence) == MOXI_INK_JOURNAL_OK);
    moxi_ink_journal_rewind(j);
    int fd = open(name, O_WRONLY); assert(fd >= 0 && !ftruncate(fd, FILE_HEADER + 21)); close(fd);
    assert(moxi_ink_journal_read_batch(j, out, sizeof(out), records, 8, &count, &bytes) == MOXI_INK_JOURNAL_IO && !count);
    assert(moxi_ink_journal_info(j).tail == MOXI_INK_JOURNAL_UNCERTAIN);
    moxi_ink_journal_close(j); unlink(name);
    puts("PASS strict batch bytes/count, empty record, large retry, cache invalidation, probe mutation, in-call mutation, truncate");
}
static void batch_boundaries(const char *dir) {
    char name[1024]; path(name, sizeof(name), dir, "boundary");
    MoxiInkJournal *j = NULL;
    assert(moxi_ink_journal_open(name, 16 * 1024 * 1024, &j) == MOXI_INK_JOURNAL_OK);
    const uint32_t n = 512 * 1024 + 17, giant = 16 * 1024 * 1024;
    unsigned char *payload = malloc(giant), *out = malloc(giant);
    assert(payload && out);
    for (uint32_t i = 0; i < giant; ++i) payload[i] = (unsigned char)(i * 17 + i / 256);
    const uint32_t sizes[] = {1, 65535, 65536, 65537, n, giant, 7};
    for (unsigned i = 0; i < sizeof(sizes) / sizeof(sizes[0]); ++i)
        assert(moxi_ink_journal_append(j, payload, sizes[i]) == MOXI_INK_JOURNAL_OK);
    MoxiInkJournalRecord records[8]; uint32_t count, bytes;
    assert(moxi_ink_journal_read_batch(j, out, 512 * 1024, records, 8, &count, &bytes) == MOXI_INK_JOURNAL_OK);
    assert(count == 4 && bytes == 196609);
    for (uint32_t i = 0; i < count; ++i) assert(!memcmp(out + records[i].offset, payload, sizes[i]));
    assert(moxi_ink_journal_read_batch(j, out, 512 * 1024, records, 8, &count, &bytes) == MOXI_INK_JOURNAL_BUFFER_SMALL && !count && bytes == n);
    uint64_t sequence;
    assert(moxi_ink_journal_read(j, out, n, &bytes, &sequence) == MOXI_INK_JOURNAL_OK && sequence == 5 && bytes == n && !memcmp(out, payload, n));
    assert(moxi_ink_journal_read_batch(j, out, 512 * 1024, records, 8, &count, &bytes) == MOXI_INK_JOURNAL_BUFFER_SMALL && !count && bytes == giant);
    assert(moxi_ink_journal_read(j, out, giant, &bytes, &sequence) == MOXI_INK_JOURNAL_OK && sequence == 6 && bytes == giant && !memcmp(out, payload, giant));
    assert(moxi_ink_journal_read_batch(j, out, 512 * 1024, records, 8, &count, &bytes) == MOXI_INK_JOURNAL_OK && count == 1 && bytes == 7 && records[0].sequence == 7);
    moxi_ink_journal_close(j); j = NULL;
    assert(moxi_ink_journal_open(name, 16 * 1024 * 1024, &j) == MOXI_INK_JOURNAL_OK);
    assert(moxi_ink_journal_info(j).record_count == 7);
    moxi_ink_journal_close(j); free(out); free(payload); unlink(name);
    puts("PASS payloads across 64KiB boundaries and isolated >512KiB and 16MiB giant records, reopen exact");
}

static double now(void) {
    struct timespec ts; assert(!clock_gettime(CLOCK_MONOTONIC, &ts)); return ts.tv_sec + ts.tv_nsec * 1e-9;
}

static void benchmark(const char *dir) {
    char name[1024], rewrite[1024]; path(name, sizeof(name), dir, "bench");
    path(rewrite, sizeof(rewrite), dir, "rewrite");
    MoxiInkJournal *j = open_ok(name);
    unsigned char mark[64]; memset(mark, 0x31, sizeof(mark));
    double start = now();
    for (unsigned i = 0; i < 1000; ++i) {
        memcpy(mark, &i, sizeof(i)); assert(moxi_ink_journal_append(j, mark, sizeof(mark)) == MOXI_INK_JOURNAL_OK);
    }
    double append_time = now() - start;
    MoxiInkJournalInfo info = moxi_ink_journal_info(j); moxi_ink_journal_close(j);
    assert(info.bytes_written == FILE_HEADER + 1000 * (RECORD_OVERHEAD + sizeof(mark)));
    assert(info.sync_count == 1001);
    int source = open(name, O_RDONLY), dest = open(rewrite, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    assert(source >= 0 && dest >= 0);
    unsigned char buffer[4096]; uint64_t rewrite_bytes = 0;
    start = now();
    for (unsigned i = 1; i <= 1000; ++i) {
        assert(!ftruncate(dest, 0)); assert(lseek(dest, 0, SEEK_SET) == 0);
        uint64_t left = FILE_HEADER + i * (RECORD_OVERHEAD + sizeof(mark)), offset = 0;
        while (left) {
            size_t chunk = left < sizeof(buffer) ? (size_t)left : sizeof(buffer);
            assert(pread(source, buffer, chunk, (off_t)offset) == (ssize_t)chunk);
            write_all(dest, buffer, chunk); left -= chunk; offset += chunk; rewrite_bytes += chunk;
        }
        assert(!fsync(dest));
    }
    double rewrite_time = now() - start;
    close(source); close(dest);
    start = now(); j = open_ok(name);
    uint32_t bytes; uint64_t sequence; unsigned replayed = 0;
    while (moxi_ink_journal_read(j, mark, sizeof(mark), &bytes, &sequence) == MOXI_INK_JOURNAL_OK) ++replayed;
    assert(replayed == 1000); double replay_time = now() - start; moxi_ink_journal_close(j);
    printf("TIMING 1000x64B append+1000fsync=%.3fms/%lluB rewrite+1000fsync=%.3fms/%lluB scan+replay=%.3fms; caller_read64B internal_scan4096B disk_peak=%lluB\n",
        append_time * 1e3, (unsigned long long)info.bytes_written, rewrite_time * 1e3,
        (unsigned long long)rewrite_bytes, replay_time * 1e3, (unsigned long long)(size(name) + size(rewrite)));
    unlink(name); unlink(rewrite);
}

int main(int argc, char **argv) {
    (void)argv;
    char dir[] = "/tmp/moxi-ink-journal-XXXXXX"; assert(mkdtemp(dir));
    recovery(dir); writer_and_bounds(dir); staging(dir); faults(dir); batches(dir); batch_boundaries(dir);
    if (argc == 1) benchmark(dir);
    assert(!rmdir(dir));
}
