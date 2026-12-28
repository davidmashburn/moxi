#define _POSIX_C_SOURCE 200809L
#define _DARWIN_C_SOURCE
#define _DEFAULT_SOURCE
#include "../native/hosts/moxi_ink_journal.h"
#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>
/* Isolated warm-cache comparison; never opens app data. Build from repo root:
 * clang -std=c11 -O3 -Wall -Wextra -Werror -DMOXI_BENCH_BATCH \
 * native/hosts/moxi_ink_journal.c tests/vector_ink_journal_bench.c -lz -lm \
 * -o /tmp/vector_ink_journal_bench
 * /tmp/vector_ink_journal_bench [10000|100000] [noisy] [pressure]
 * Omit MOXI_BENCH_BATCH to link the previous read API as an identical control.
 * One fixture at a time, 180s hard alarm, >6GiB free, a requested 64MiB heap cap in pressure
 * mode plus a touched 24MiB allocation; report unsupported resource caps. Pressure is a deterministic heap bound,
 * not an assertion of system-wide OS memory pressure. zlib only creates/checks
 * independent journal CRCs in this test; production journal has no dependency.
 */
/* Retained evidence, 2026-12-27, Apple M4/macOS27.2.1/clang21, busy shared host:
 * 100k independent noisy paths + actual point/erase/undo/redo = 125003 commands,
 * 29078402 wire bytes. Before: open487.5ms CPU, demand128580.4ms CPU /
 * demand2048612.9ms CPU. After: open23.7-35.4ms CPU; demand318-354ms CPU;
 * batch12852.8-54.9ms CPU; batch204844.2-44.9ms CPU. 128->2048 changes977
 * publications to62, not command/application work. Final batch2048 median1.329ms
 * wall/max53.686ms; earlier max5.292ms: scheduling variation is substantial.
 * Final batch2048 wall241.6ms (earlier78.7); do not interpret as cold-device IO.
 * Peak batch payload436585B, reader heap ~74KiB + 4KiB scan stack; caller arena
 * 512KiB + 2048x16B descriptors. Touched24MiB fixture pressure RSS28.3MB;
 * RLIMIT_DATA64MiB is unsupported (EINVAL) on this macOS, not enforced pressure.
 * All125003 payloads were also compared byte-for-byte against original frames
 * in a separate untimed streaming pass.10k also passed (12504 commands/2.91MB),
 * batch CPU4.4ms plus open2.4-3.2ms. Native production has no zlib dependency.
 * No1m,cold-device,UIKit runtime,Mojo apply/render or power-loss measurement.
 */
enum { MAX_RECORD = 16 * 1024 * 1024, BATCH_BYTES = 512 * 1024, MAX_BATCHES = 16384 };
static const uint64_t max_fixture = UINT64_C(40) * 1024 * 1024;
static char directory[1024];
static uint32_t expected_hash;
static void need(int condition, const char *why) {
    if (!condition) {
        fprintf(stderr, "FAIL %s errno=%d\n", why, errno);
        exit(1);
    }
}
static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000.0 + t.tv_nsec / 1e6;
}
static double cpu_now(void) {
    struct timespec t;
    need(!clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t), "process CPU clock");
    return t.tv_sec * 1000.0 + t.tv_nsec / 1e6;
}
static void path(char *out, const char *leaf) {
    int n = snprintf(out, 1024, "%s/%s", directory, leaf);
    need(n > 0 && n < 1024, "path");
}
static void put32(unsigned char *p, uint32_t n) {
    for (unsigned i = 0; i < 4; ++i)
        p[i] = (unsigned char)(n >> (8 * i));
}
static void put64(unsigned char *p, uint64_t n) {
    put32(p, (uint32_t)n);
    put32(p + 4, (uint32_t)(n >> 32));
}
static void putdouble(unsigned char *p, double x) {
    uint64_t bits;
    memcpy(&bits, &x, 8);
    put64(p, bits);
}
static uint32_t random32(uint32_t n) {
    n ^= n >> 16;
    n *= 0x7feb352d;
    n ^= n >> 15;
    n *= 0x846ca68b;
    n ^= n >> 16;
    return n;
}
static uint64_t file_size(const char *name) {
    struct stat s;
    need(!stat(name, &s), "stat");
    return (uint64_t)s.st_size;
}
static void free_space(void) {
    struct statvfs s;
    need(!statvfs(directory, &s), "statvfs");
    need((uint64_t)s.f_bavail * s.f_frsize > UINT64_C(6) * 1024 * 1024 * 1024, "leave6GiB free");
}
static void record(FILE *f, uint64_t *sequence, const void *payload, uint32_t n) {
    expected_hash = (uint32_t)crc32(expected_hash, payload, n);
    unsigned char h[20], end[4];
    put32(h, 0x314b4e49);
    put32(h + 4, n);
    put64(h + 8, ++*sequence);
    uint32_t crc = (uint32_t)crc32(0, h, 16);
    crc = (uint32_t)crc32(crc, payload, n);
    put32(h + 16, crc);
    put32(end, 0x31444e45);
    need(fwrite(h, 1, 20, f) == 20 && fwrite(payload, 1, n, f) == n && fwrite(end, 1, 4, f) == 4,
         "fixture write");
}
static uint64_t fixture(const char *name, uint32_t n, int noisy) {
    FILE *f = fopen(name, "wb");
    need(f != NULL, "fixture create");
    setvbuf(f, NULL, _IOFBF, 1024 * 1024);
    const unsigned char header[16] = {'M', 'O', 'X', 'I', 'I', 'N', 'K', '1',
                                      1,   0,   0,   0,   16,  0,   0,   0};
    need(fwrite(header, 1, 16, f) == 16, "file header");
    uint64_t seq = 0;
    unsigned char data[1024] = {0};
    put64(data, UINT64_C(0x004b4e4949584f4d));
    data[8] = 1;
    putdouble(data + 16, 4096);
    putdouble(data + 24, 4096);
    record(f, &seq, data, 32);
    for (uint32_t i = 0; i < n; ++i) {
        uint32_t points = 3 + random32(i + 31) % 15, bytes = 16 + 24 * points;
        memset(data, 0, 16);
        put32(data, bytes);
        data[4] = 1;
        put32(data + 8, UINT32_C(0xff000000) | (random32(i) % 6) * 0x20272f);
        put32(data + 12, points);
        double x = (random32(i + 11) % 4000000) / 1024.0, y = (random32(i + 19) % 4000000) / 1024.0;
        for (uint32_t j = 0; j < points; ++j) {
            double vx = (float)(x + j * 1.75), vy = (float)(y + sin(j * .4) * 4),
                   w = (float)(1 + (random32(i * 19 + j) % 3072) / 1024.0);
            if (noisy) {
                vx += (double)random32(i * 37 + j) / UINT32_MAX / 1024;
                vy += (double)random32(i * 73 + j) / UINT32_MAX / 1024;
            }
            putdouble(data + 16 + 24 * j, vx);
            putdouble(data + 24 + 24 * j, vy);
            putdouble(data + 32 + 24 * j, w);
        }
        record(f, &seq, data, bytes);
        if (i % 8 == 0) {
            data[0] = 4;
            put32(data + 1, i);
            put32(data + 5, 1);
            putdouble(data + 9, x + 13.25);
            putdouble(data + 17, y - 2.5);
            putdouble(data + 25, 3.5);
            record(f, &seq, data, 33);
        }
        if (i % 16 == 0) {
            data[0] = 3;
            put32(data + 1, i);
            record(f, &seq, data, 5);
        }
        if (i % 32 == 0) {
            data[0] = 1;
            record(f, &seq, data, 1);
            data[0] = 2;
            record(f, &seq, data, 1);
        }
    }
    /* End with a live redo branch, not merely a final visible snapshot. */
    data[0] = 4;
    put32(data + 1, n - 1);
    put32(data + 5, 1);
    putdouble(data + 9, 123.5);
    putdouble(data + 17, 789.25);
    putdouble(data + 25, 2.5);
    record(f, &seq, data, 33);
    data[0] = 1;
    record(f, &seq, data, 1);
    need(!fflush(f) && !fsync(fileno(f)) && !fclose(f), "fixture sync");
    need(file_size(name) < max_fixture, "fixture size");
    return seq;
}
static int compare_time(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
static void replay(const char *name, uint32_t records_per_batch, int batched, uint64_t expected) {
    MoxiInkJournal *j = NULL;
    double start = now(), cpu_start = cpu_now();
    need(moxi_ink_journal_open(name, MAX_RECORD, &j) == MOXI_INK_JOURNAL_OK, "open");
    double opened = now() - start, open_cpu = cpu_now() - cpu_start;
    MoxiInkJournalInfo info = moxi_ink_journal_info(j);
    need(info.record_count == expected && info.tail == MOXI_INK_JOURNAL_CLEAN, "clean verified fixture");
    unsigned char *arena = malloc(BATCH_BYTES);
    need(arena != NULL, "arena");
    double samples[MAX_BATCHES];
    uint64_t consumed = 0, batches = 0, peak = 0;
    uint32_t hash = 0;
    start = now(); cpu_start = cpu_now();
    while (consumed < expected) {
        double tick = now();
        uint32_t total = 0, count = 0;
#ifdef MOXI_BENCH_BATCH
        if (batched) {
            MoxiInkJournalRecord entries[2048];
            MoxiInkJournalResult result = moxi_ink_journal_read_batch(j, arena, BATCH_BYTES,
                entries, records_per_batch, &count, &total);
            need(result == MOXI_INK_JOURNAL_OK && count, "batch verified");
            for (uint32_t i = 0; i < count; ++i) {
                need(entries[i].sequence == consumed + i + 1 && entries[i].offset + entries[i].bytes <= total,
                    "batch exact order and bounds");
                hash = (uint32_t)crc32(hash, arena + entries[i].offset, entries[i].bytes);
            }
            consumed += count;
        } else
#else
        (void)batched;
#endif
        {
            void *payloads[2048];
            while (count < records_per_batch && total < BATCH_BYTES && consumed < expected) {
                uint32_t bytes = 0; uint64_t sequence = 0;
                need(moxi_ink_journal_read(j, NULL, 0, &bytes, &sequence) == MOXI_INK_JOURNAL_BUFFER_SMALL && bytes,
                    "demand probe");
                unsigned char *payload = malloc(bytes);
                need(payload != NULL, "record allocation");
                need(moxi_ink_journal_read(j, payload, bytes, &bytes, &sequence) == MOXI_INK_JOURNAL_OK &&
                    sequence == consumed + 1, "read exact order");
                hash = (uint32_t)crc32(hash, payload, bytes);
                payloads[count++] = payload; total += bytes; ++consumed;
            }
            for (uint32_t i = 0; i < count; ++i) free(payloads[i]);
        }
        need(batches < MAX_BATCHES, "batch bound");
        samples[batches++] = now() - tick;
        if (total > peak) peak = total;
    }
    double elapsed = now() - start, read_cpu = cpu_now() - cpu_start;
    need(consumed == expected && hash == expected_hash, "all payload bytes and order fingerprint");
    uint32_t bytes; uint64_t sequence;
    need(moxi_ink_journal_read(j, NULL, 0, &bytes, &sequence) == MOXI_INK_JOURNAL_EOF, "EOF");
    qsort(samples, (size_t)batches, sizeof *samples, compare_time);
    printf("{\"mode\":\"%s\",\"cap\":%u,\"records\":%llu,\"open_ms\":%.3f,\"open_cpu_ms\":%.3f,\"read_ms\":%.3f,\"read_cpu_ms\":%.3f,"
        "\"batches\":%llu,\"batch_p50_ms\":%.3f,\"batch_max_ms\":%.3f,\"peak_payload\":%llu,\"hash\":%u}\n",
        batched ? "batch" : "demand", records_per_batch, (unsigned long long)consumed, opened, open_cpu, elapsed, read_cpu,
        (unsigned long long)batches, samples[batches/2], samples[batches-1], (unsigned long long)peak, hash);
    free(arena); moxi_ink_journal_close(j);
}
#ifdef MOXI_BENCH_BATCH
static uint32_t little32(const unsigned char *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static void verify_exact(const char *name, uint64_t expected) {
    MoxiInkJournal *j = NULL;
    need(moxi_ink_journal_open(name, MAX_RECORD, &j) == MOXI_INK_JOURNAL_OK, "exact open");
    FILE *raw = fopen(name, "rb"); need(raw != NULL && !fseek(raw, 16, SEEK_SET), "exact source");
    unsigned char *arena = malloc(BATCH_BYTES); need(arena != NULL, "exact arena");
    MoxiInkJournalRecord entries[2048]; uint64_t seen = 0;
    for (;;) {
        uint32_t count = 0, bytes = 0;
        MoxiInkJournalResult result = moxi_ink_journal_read_batch(j, arena, BATCH_BYTES, entries, 2048, &count, &bytes);
        if (result == MOXI_INK_JOURNAL_EOF) break;
        need(result == MOXI_INK_JOURNAL_OK && count, "exact batch");
        for (uint32_t i = 0; i < count; ++i) {
            unsigned char h[20], payload[1024], end[4];
            need(fread(h, 1, sizeof h, raw) == sizeof h, "exact header");
            uint32_t size = little32(h + 4);
            uint64_t sequence = little32(h + 8) | (uint64_t)little32(h + 12) << 32;
            need(size == entries[i].bytes && size <= sizeof payload && sequence == ++seen &&
                sequence == entries[i].sequence, "exact frame order and size");
            need(fread(payload, 1, size, raw) == size && fread(end, 1, 4, raw) == 4 &&
                !memcmp(payload, arena + entries[i].offset, size), "every original payload byte");
        }
    }
    need(seen == expected && fgetc(raw) == EOF, "exact complete EOF");
    fclose(raw); free(arena); moxi_ink_journal_close(j);
    printf("{\"exact_byte_compare\":true,\"records\":%llu}\n", (unsigned long long)seen);
}
#endif
int main(int argc, char **argv) {
    alarm(180); setvbuf(stdout, NULL, _IONBF, 0);
    need(argc <= 4, "usage [10000|100000] [noisy] [pressure]");
    uint32_t n = argc > 1 ? (uint32_t)strtoul(argv[1], NULL, 10) : 100000;
    need(n == 10000 || n == 100000, "bounded size");
    int noisy = argc > 2, pressure = argc > 3;
    volatile unsigned char *held = NULL;
    int heap_cap_supported = 0;
    if (pressure) {
        struct rlimit limit = {64u * 1024 * 1024, 64u * 1024 * 1024};
        heap_cap_supported = !setrlimit(RLIMIT_DATA, &limit);
        held = malloc(24u * 1024 * 1024); need(held != NULL, "pressure allocation");
        for (size_t i = 0; i < 24u * 1024 * 1024; i += 4096) held[i] = (unsigned char)i;
    }
    char pattern[] = "/tmp/moxi-journal-stream-XXXXXX";
    char *d = mkdtemp(pattern); need(d != NULL, "scratch"); strcpy(directory, d);
    free_space(); char file[1024]; path(file, "fixture");
    printf("{\"heap_cap_supported\":%s,\"held_bytes\":%u}\n", heap_cap_supported ? "true" : "false", pressure ? 24u * 1024 * 1024 : 0);
    uint64_t records = fixture(file, n, noisy);
    need(file_size(file) < 40u * 1024 * 1024, "scratch bounded");
    printf("{\"fixture\":%u,\"records\":%llu,\"bytes\":%llu,\"noisy\":%d,\"pressure\":%d}\n",
        n, (unsigned long long)records, (unsigned long long)file_size(file), noisy, pressure);
    replay(file, 128, 0, records); replay(file, 2048, 0, records);
#ifdef MOXI_BENCH_BATCH
    replay(file, 128, 1, records); replay(file, 2048, 1, records);
    verify_exact(file, records);
#endif
    free((void *)held); need(!unlink(file) && !rmdir(directory), "scratch clean");
    struct rusage use; getrusage(RUSAGE_SELF, &use);
    printf("{\"status\":\"passed\",\"peak_rss_bytes\":%llu,\"scratch_clean\":true}\n", (unsigned long long)use.ru_maxrss);
    return 0;
}
