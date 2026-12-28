/* Run against the real Foundation reader, using an isolated working journal.
 * scripts/test_vector_editor.sh builds and exercises normal, giant and torn
 * tails. The main run loop drains each publication immediately. These timings
 * exclude display pacing, Mojo application and render work.
 */
#define main moxi_journal_c_benchmark_unused
#include "vector_ink_journal_bench.c"
#undef main
#import <CoreFoundation/CoreFoundation.h>
#import "../native/ios/MoxiRecoveryLog.m"
@implementation MoxiRecoveryLog (Trial)
- (instancetype)initWithTrialPath:(const char *)path refresh:(void (^)(void))refresh {
    if (!(self = [super init])) return nil;
    _queue = dispatch_queue_create("org.moxi.test", DISPATCH_QUEUE_SERIAL);
    _refresh = [refresh copy];
    _state = MoxiRecoveryWaiting;
    _fileLimit = 128 * 1024 * 1024;
    NSString *copy = [NSString stringWithUTF8String:path];
    dispatch_async(_queue, ^{
        if (moxi_ink_journal_open(copy.fileSystemRepresentation, maxRecord, &self->_journal) != MOXI_INK_JOURNAL_OK) {
            [self publish:nil count:0 payloadOffset:0 status:MoxiRecoveryFailed];
            return;
        }
        [self readBatch];
    });
    return self;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        alarm(180); setvbuf(stdout, NULL, _IONBF, 0);
        need(argc <= 3, "usage [10000|100000] [giant|torn]");
        uint32_t n = argc > 1 ? (uint32_t)strtoul(argv[1], NULL, 10) : 100000;
        need(n == 10000 || n == 100000, "bounded host fixture");
        char pattern[] = "/tmp/moxi-journal-host-XXXXXX";
        char *d = mkdtemp(pattern); need(d != NULL, "host scratch"); strcpy(directory, d);
        free_space(); char file[1024]; path(file, "fixture");
        uint64_t expected = fixture(file, n, 1);
        BOOL giant = argc > 2 && !strcmp(argv[2], "giant");
        BOOL torn = argc > 2 && !strcmp(argv[2], "torn");
        need(argc < 3 || giant || torn, "host mode");
        if (giant) {
            MoxiInkJournal *j = NULL;
            need(moxi_ink_journal_open(file, MAX_RECORD, &j) == MOXI_INK_JOURNAL_OK, "giant open");
            const uint32_t points = 87382, size = 16 + 24 * points;
            unsigned char *payload = calloc(1, size); need(payload != NULL, "giant payload");
            put32(payload, size); payload[4] = 1; put32(payload + 8, 0xff336699); put32(payload + 12, points);
            for (uint32_t i = 0; i < points; ++i) putdouble(payload + 16 + i * 24 + 16, 1.0);
            expected_hash = (uint32_t)crc32(expected_hash, payload, size);
            need(moxi_ink_journal_append(j, payload, size) == MOXI_INK_JOURNAL_OK, "giant append");
            free(payload); moxi_ink_journal_close(j); ++expected;
        }
        if (torn) {
            need(!truncate(file, (off_t)file_size(file) - 1), "torn final footer");
            --expected; expected_hash = 0;
            FILE *raw = fopen(file, "rb"); need(raw && !fseek(raw, 16, SEEK_SET), "verified prefix hash");
            for (uint64_t i = 0; i < expected; ++i) {
                unsigned char h[20], payload[1024], end[4];
                need(fread(h, 1, 20, raw) == 20, "prefix header");
                uint32_t size = (uint32_t)h[4] | (uint32_t)h[5] << 8 | (uint32_t)h[6] << 16 | (uint32_t)h[7] << 24;
                need(size <= sizeof payload && fread(payload, 1, size, raw) == size && fread(end, 1, 4, raw) == 4, "prefix bytes");
                expected_hash = (uint32_t)crc32(expected_hash, payload, size);
            }
            fclose(raw);
        }
        __block MoxiRecoveryLog *log;
        __block uint64_t consumed = 0, publications = 0, peak_records = 0, peak_payload = 0, giant_batches = 0;
        __block uint32_t hash = 0;
        __block BOOL done = NO;
        double start = now(), cpu = cpu_now();
        log = [[MoxiRecoveryLog alloc] initWithTrialPath:file refresh:^{
            @autoreleasepool {
                need(NSThread.isMainThread, "publication is on main");
                ++publications;
                uint64_t count = 0, payload_bytes = 0;
                int32_t size;
                while ((size = [log nextSize]) > 0) {
                    unsigned char *payload = malloc((size_t)size); need(payload != NULL, "consume allocation");
                    if (count == 0) {
                        need(![log consume:NULL length:size] && ![log consume:payload length:size-1]
                            && [log nextSize] == size, "failed consumption keeps same record");
                    }
                    need([log consume:payload length:size], "host consumes exact size");
                    hash = (uint32_t)crc32(hash, payload, (uint32_t)size);
                    free(payload); ++consumed; ++count; payload_bytes += (uint32_t)size;
                }
                need(count <= maxBatchRecords && (payload_bytes <= BATCH_BYTES || count == 1), "strict publication limits");
                if (payload_bytes > BATCH_BYTES) ++giant_batches;
                if (count > peak_records) peak_records = count;
                if (payload_bytes > peak_payload) peak_payload = payload_bytes;
                if (size != MoxiRecoveryWaiting) {
                    need(size == (torn ? MoxiRecoveryReadOnly : MoxiRecoveryReady), "host completion preserves tail status");
                    done = YES; CFRunLoopStop(CFRunLoopGetMain());
                }
            }
        }];
        CFRunLoopRun();
        need(done && consumed == expected && hash == expected_hash, "host complete bytes/order fingerprint");
        need(giant_batches == (giant ? 1u : 0u), "giant isolation");
        double elapsed = now() - start, elapsed_cpu = cpu_now() - cpu;
        log = nil;
        need(!unlink(file) && !rmdir(directory), "host scratch clean");
        struct rusage use; getrusage(RUSAGE_SELF, &use);
        printf("{\"host_objects\":%u,\"torn_tail\":%s,\"records\":%llu,\"publications\":%llu,\"peak_records\":%llu,\"peak_payload\":%llu,"
            "\"giant_batches\":%llu,\"wall_ms\":%.3f,\"cpu_ms\":%.3f,\"peak_rss_bytes\":%llu,\"status\":\"passed\"}\n",
            n, torn ? "true" : "false", (unsigned long long)consumed, (unsigned long long)publications, (unsigned long long)peak_records,
            (unsigned long long)peak_payload, (unsigned long long)giant_batches, elapsed, elapsed_cpu,
            (unsigned long long)use.ru_maxrss);
        return 0;
    }
}
