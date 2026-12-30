#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#import "../native/ios/MoxiRecoveryLog.m"
static void need(BOOL ok, const char *why) {
    if (!ok) {
        fprintf(stderr, "FAIL %s\n", why);
        abort();
    }
}
static double now(void) {
    struct timespec t;
    need(!clock_gettime(CLOCK_MONOTONIC, &t), "clock");
    return t.tv_sec + t.tv_nsec * 1e-9;
}
static uint64_t file_size(const char *path) {
    struct stat s;
    need(!stat(path, &s), "stat");
    return (uint64_t)s.st_size;
}
static NSString *scratch;
static NSString *name(const char *leaf) {
    return [scratch stringByAppendingPathComponent:[NSString stringWithUTF8String:leaf]];
}
static void erase(NSString *path) {
    need(!unlink(path.fileSystemRepresentation), "remove own fixture");
}
static uint64_t recovered(NSString *path, uint32_t *tail) {
    MoxiInkJournal *j = NULL;
    need(moxi_ink_journal_open(path.fileSystemRepresentation, maxRecord, &j) == MOXI_INK_JOURNAL_OK,
         "reopen");
    MoxiInkJournalInfo i = moxi_ink_journal_info(j);
    if (tail)
        *tail = i.tail;
    moxi_ink_journal_close(j);
    return i.record_count;
}
@interface MoxiRecoveryLog (Trial)
- (instancetype)initTrial:(NSString *)path cap:(uint64_t)cap;
- (void)trialPause;
- (void)trialResume;
- (void)trialClose;
- (NSUInteger)trialPending;
- (void)trialFault:(int64_t)bytes error:(int)error sync:(BOOL)sync;
- (MoxiInkJournalInfo)trialInfo;
- (void)trialWaitWorker;
- (void)trialPayloadLimit:(uint64_t)limit records:(uint32_t)records;
@end
@implementation MoxiRecoveryLog (Trial)
- (instancetype)initTrial:(NSString *)path cap:(uint64_t)cap {
    if (!(self = [super init]))
        return nil;
    _queue = dispatch_queue_create("org.moxi.quota.test", DISPATCH_QUEUE_SERIAL);
    _refresh = ^{
    };
    _state = MoxiRecoveryWaiting;
    _fileLimit = cap;
    dispatch_async(_queue, ^{
      need(moxi_ink_journal_open(path.fileSystemRepresentation, maxRecord, &self->_journal) ==
               MOXI_INK_JOURNAL_OK,
           "worker opens");
      [self readBatch];
    });
    return self;
}
- (void)trialPause {
    dispatch_sync(_queue, ^{
                  });
    dispatch_suspend(_queue);
}
- (void)trialResume {
    dispatch_resume(_queue);
}
- (void)trialWaitWorker {
    dispatch_sync(_queue, ^{
                  });
}
- (void)trialClose {
    dispatch_sync(_queue, ^{
      moxi_ink_journal_close(self->_journal);
      self->_journal = NULL;
    });
}
- (NSUInteger)trialPending {
    return _pending;
}
- (void)trialFault:(int64_t)bytes error:(int)error sync:(BOOL)sync {
    dispatch_sync(_queue, ^{
      moxi_ink_journal_test_fault(self->_journal, bytes, error, sync);
    });
}
- (MoxiInkJournalInfo)trialInfo {
    __block MoxiInkJournalInfo i;
    dispatch_sync(_queue, ^{
      i = moxi_ink_journal_info(self->_journal);
    });
    return i;
}
- (void)trialPayloadLimit:(uint64_t)limit records:(uint32_t)records {
    _quota.payload_limit = limit;
    _quota.record_limit = records;
}
@end
static MoxiRecoveryLog *open_log(NSString *path, uint64_t cap, BOOL damaged) {
    MoxiRecoveryLog *log = [[MoxiRecoveryLog alloc] initTrial:path cap:cap];
    double end = now() + 5;
    for (;;) {
        int32_t n = [log nextSize];
        if (n > 0) {
            void *p = malloc((size_t)n);
            need(p != NULL, "replay payload");
            need([log consume:p length:n], "consume prefix");
            free(p);
        } else if (n == MoxiRecoveryWaiting) {
            need(now() < end, "ready deadline");
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, .002, true);
        } else {
            need(n == (damaged ? MoxiRecoveryReadOnly : MoxiRecoveryReady), "ready/tail status");
            break;
        }
    }
    return log;
}
static void drain(MoxiRecoveryLog *log) {
    double end = now() + 5;
    while (log.trialPending) {
        need(now() < end, "drain deadline");
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, .002, true);
    }
}
static void burst(void) {
    NSString *p = name("burst");
    MoxiRecoveryLog *log = open_log(p, 4096, NO);
    unsigned char data[64];
    memset(data, 0x31, sizeof data);
    unsigned admitted = 0;
    [log trialPause];
    double start = now();
    for (unsigned i = 0; i < 64; ++i)
        admitted += [log append:data length:sizeof data];
    double admission_ms = (now() - start) * 1e3;
    need(!log.canLeave && log.nextSize == MoxiRecoverySaving,
         "accepted pending stays Saving, cannot leave");
    need(admitted == 46 && log.lastAdmission == MIQ_LIMIT,
         "synchronous capacity denial counts every pending frame");
    need(log.quota.pending_wire == 46 * 88 && moxi_ink_quota_remaining(&((MoxiInkQuota){0})) == 0,
         "pending framing");
    need(log.quota.durable_bytes == 16 && !log.quota.failed, "acceptance does not imply fsync");
    [log trialResume];
    drain(log);
    MoxiInkJournalInfo i = log.trialInfo;
    need(i.record_count == 46 && log.nextSize == MoxiRecoveryReady && log.canLeave,
         "denial doesn't poison admitted saves");
    need(log.quota.durable_bytes == 4064 && log.quota.pending_wire == 0, "exact final accounting");
    uint64_t n = i.record_count;
    [log trialClose];
    log = nil;
    need(recovered(p, NULL) == n, "burst reopens exact successful count");
    printf("{\"case\":\"queued_burst\",\"baseline\":%s,\"attempts\":64,\"admitted\":%u,\"durable\":"
           "%llu,\"bytes\":%llu,\"admission_ms\":%.6f}\n",
           "false",
           admitted, (unsigned long long)n,
           (unsigned long long)file_size(p.fileSystemRepresentation), admission_ms);
    erase(p);
}
static MoxiInkCapacity capacity(MoxiInkQuota q, uint64_t warning) {
    return moxi_ink_quota_capacity(&q, warning);
}
static void exact_fit(void) {
    NSString *p = name("exact");
    MoxiRecoveryLog *log = open_log(p, 4096, NO);
    unsigned char data[4056];
    memset(data, 0x27, sizeof data);
    need([log admissionForLength:4056 headerBytes:0] == MIQ_ACCEPTED,
         "exact boundary preflight");
    need([log admissionForLength:4056 headerBytes:32] == MIQ_LIMIT,
         "optional real32B header has own24B frame");
    need([log admissionForLength:4000 headerBytes:32] == MIQ_ACCEPTED,
         "combined exact header budget");
    need([log append:data length:sizeof data], "exact-fit append");
    drain(log);
    need(log.quota.durable_bytes == 4096 && capacity(log.quota, 410) == MIQ_FULL,
         "full exact byte boundary");
    need([log admissionForLength:1 headerBytes:0] == MIQ_LIMIT && log.canLeave,
         "full is clean capacity state");
    need(![log append:data length:1] && log.nextSize == MoxiRecoveryReady,
         "full denial preserves Ready");
    [log trialClose];
    log = nil;
    need(recovered(p, NULL) == 1, "exact-fit reopens");
    erase(p);
    puts("PASS exact cap and optional32B header accounting; clean full remains Ready/canLeave");
}
static void combined_header(void) {
    NSString *p = name("header-action");
    MoxiRecoveryLog *log = open_log(p, 4096, NO);
    unsigned char data[4000] = {9}, header[32] = {0};
    need([log admissionForLength:4000 headerBytes:32] == MIQ_ACCEPTED,
         "whole synchronous action preflight");
    [log trialPause];
    need([log append:header length:32] && [log append:data length:4000],
         "header and command reserve without yielding");
    need(log.quota.pending_records == 2 && log.quota.pending_wire == 4080 &&
             log.remainingBytes == 0,
         "both frames reserved exactly");
    [log trialResume];
    drain(log);
    need(log.canLeave && log.quota.durable_bytes == 4096, "both durably acknowledged");
    [log trialClose];
    log = nil;
    need(recovered(p, NULL) == 2, "both records reopen");
    erase(p);
    puts(
        "PASS atomic main-action preflight covers header+command; both native records fit exactly");
}
static void producer_burst(void) {
    NSString *p = name("producers");
    MoxiRecoveryLog *log = open_log(p, 4096, NO);
    [log trialPause];
    __block unsigned attempted = 0, accepted = 0;
    __block BOOL posted = NO;
    unsigned char *expected = calloc(64, 64);
    need(expected != NULL, "expected capture");
    dispatch_group_t producers = dispatch_group_create();
    for (unsigned producer = 0; producer < 4; ++producer) {
        dispatch_group_async(producers, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
          for (unsigned item = 0; item < 16; ++item)
              dispatch_async(dispatch_get_main_queue(), ^{
                unsigned char mark[64];
                memset(mark, (int)attempted, sizeof mark);
                ++attempted;
                if ([log append:mark length:64]) {
                    memcpy(expected + 64 * accepted, mark, 64);
                    ++accepted;
                } else
                    need(log.lastAdmission == MIQ_LIMIT, "producer denial is only capacity");
              });
        });
    }
    dispatch_group_notify(producers, dispatch_get_main_queue(), ^{
      posted = YES;
    });
    double end = now() + 5;
    while (!posted) {
        need(now() < end, "producer deadline");
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, .002, true);
    }
    need(attempted == 64 && accepted == 46, "concurrent producers serialize main admission");
    [log trialResume];
    [log trialWaitWorker];
    // Native has fsynced everything, but main has not applied any completion.
    need(file_size(p.fileSystemRepresentation) == 4064 && log.quota.durable_bytes == 16 &&
             log.quota.pending_wire == 4048,
         "delayed main acknowledgement retains exactly one reservation per write");
    need(log.remainingBytes == 32 && log.nextSize == MoxiRecoverySaving && !log.canLeave,
         "no false Ready before acknowledgement");
    need([log admissionForLength:64 headerBytes:0] == MIQ_LIMIT,
         "no double spending while main is behind writer");
    drain(log);
    need(log.quota.durable_bytes == 4064 && !log.quota.pending_wire && log.remainingBytes == 32,
         "FIFO acknowledgements conserve projected bytes");
    unsigned char tiny = 1;
    need([log append:&tiny length:1], "smaller legal command fits after a larger denial");
    drain(log);
    need(log.remainingBytes == 7 && log.capacity == MIQ_FULL && log.canLeave,
         "minimum-frame full warning");
    [log trialClose];
    log = nil;
    MoxiInkJournal *j = NULL;
    need(!moxi_ink_journal_open(p.fileSystemRepresentation, maxRecord, &j),
         "reopen producer fixture");
    for (unsigned k = 0; k < accepted; ++k) {
        unsigned char mark[64];
        uint32_t n;
        uint64_t seq;
        need(!moxi_ink_journal_read(j, mark, sizeof mark, &n, &seq) && n == 64 && seq == k + 1 &&
                 !memcmp(mark, expected + 64 * k, 64),
             "exact serialized producer bytes and order");
    }
    need(moxi_ink_journal_info(j).record_count == 47, "no rejected producer reaches disk");
    moxi_ink_journal_close(j);
    free(expected);
    erase(p);
    puts("PASS four concurrent producers, delayed-main acknowledgements, exact bytes/order, "
         "smaller retry after denial");
}
static void transient_pressure(void) {
    NSString *p = name("pressure");
    MoxiRecoveryLog *log = open_log(p, 4096, NO);
    [log trialPayloadLimit:128 records:2];
    [log trialPause];
    unsigned char data[64] = {1};
    need([log append:data length:64] && [log append:data length:64], "two under memory cap");
    need(![log append:data length:1] && log.lastAdmission == MIQ_BUSY,
         "pressure synchronously retryable");
    need(!log.quota.failed && log.nextSize == MoxiRecoverySaving, "pressure not fatal");
    [log trialResume];
    drain(log);
    need([log append:data length:1], "retry after durable acknowledgement");
    drain(log);
    need(log.canLeave && log.quota.pending_records == 0, "pressure retry drained");
    [log trialClose];
    log = nil;
    need(recovered(p, NULL) == 3, "retry reopens");
    erase(p);
    puts("PASS pending-payload/record pressure retries without poisoning writer");
}
static void errors(int error, BOOL sync) {
    NSString *p = name(sync ? "sync" : error == EIO ? "io" : error == EDQUOT ? "edquot" : "enospc");
    MoxiRecoveryLog *log = open_log(p, 4096, NO);
    [log trialFault:sync ? -1 : 25 error:error sync:sync];
    [log trialPause];
    unsigned char data[64] = {3};
    need([log append:data length:64] && [log append:data length:64],
         "accepted before device failure");
    [log trialResume];
    drain(log);
    BOOL no_space = error == ENOSPC || error == EDQUOT;
    need(log.nextSize == (no_space ? MoxiRecoveryNoSpace : MoxiRecoveryFailed),
         "device error distinguished");
    need(!log.canLeave && log.quota.failed && log.quota.pending_records == 0,
         "failed admission not saved after memory drains");
    need(log.quota.durable_bytes == 16 && log.quota.file_bytes == (sync ? 104u : 41u),
         "durable prefix distinct from physical partial/uncertain bytes");
    need([log admissionForLength:1 headerBytes:0] == MIQ_FAILED, "failed writer not admitting");
    MoxiInkJournalInfo i = log.trialInfo;
    need(i.system_error == error && i.tail == MOXI_INK_JOURNAL_UNCERTAIN,
         "preserve errno and uncertain tail");
    [log trialClose];
    log = nil;
    uint32_t tail;
    need(recovered(p, &tail) == (sync ? 1u : 0u),
         "failed fsync may replay a complete record; partial write not promoted");
    need(tail == (sync ? MOXI_INK_JOURNAL_CLEAN : MOXI_INK_JOURNAL_TRUNCATED),
         "native reopened tail");
    erase(p);
    printf("PASS injected errno%d sync%d: no false durability; later writes skipped\n", error,
           sync);
}
static void torn_copy(void) {
    NSString *p = name("torn"), *copy = name("recovered-copy");
    MoxiInkJournal *j = NULL;
    need(moxi_ink_journal_open(p.fileSystemRepresentation, maxRecord, &j) == 0, "tail source open");
    unsigned char data[64] = {5};
    need(moxi_ink_journal_append(j, data, 64) == 0, "tail source mark");
    moxi_ink_journal_close(j);
    int fd = open(p.fileSystemRepresentation, O_WRONLY | O_APPEND);
    need(fd >= 0 && write(fd, "damage!", 7) == 7 && !close(fd), "append own seven tail bytes");
    MoxiRecoveryLog *log = open_log(p, 4096, YES);
    need(log.quota.durable_bytes == 104 && log.quota.file_bytes == 111,
         "valid tail and physical occupancy preserved");
    need([log admissionForLength:1 headerBytes:0] == MIQ_READ_ONLY && log.canLeave,
         "damaged prefix read-only");
    [log trialClose];
    log = nil;
    need(file_size(p.fileSystemRepresentation) == 111, "no destructive source repair");
    MoxiInkJournal *src = NULL, *dst = NULL;
    need(!moxi_ink_journal_open(p.fileSystemRepresentation, maxRecord, &src) &&
             !moxi_ink_journal_open(copy.fileSystemRepresentation, maxRecord, &dst),
         "new prefix copy");
    uint32_t n;
    uint64_t seq;
    need(!moxi_ink_journal_read(src, data, sizeof data, &n, &seq) && n == 64 && seq == 1,
         "read verified source prefix");
    need(!moxi_ink_journal_append_limited(dst, data, n, 4096), "copy prefix to clean path");
    moxi_ink_journal_close(src);
    moxi_ink_journal_close(dst);
    log = open_log(copy, 4096, NO);
    need(log.quota.file_bytes == 104 && log.quota.durable_bytes == 104,
         "fresh copy restores clean valid tail accounting");
    need([log append:data length:1], "copy writable despite original damaged tail");
    drain(log);
    [log trialClose];
    log = nil;
    need(recovered(copy, NULL) == 2 && file_size(p.fileSystemRepresentation) == 111,
         "new document independent; original untouched");
    erase(p);
    erase(copy);
    puts("PASS damaged tail preserves physical/valid bytes; copy of verified prefix restores "
         "independent writable journal");
}
static void warning_and_check(void) {
    MoxiInkQuota q;
    MoxiInkJournalInfo i = {.valid_bytes = 16, .file_bytes = 16};
    moxi_ink_quota_init(&q, i, 4096, 1000000, 8192, 16 * 1024 * 1024);
    MoxiInkQuota before = q;
    for (unsigned k = 0; k < 1000; ++k)
        need(moxi_ink_quota_check(&q, 4000, 1) == MIQ_ACCEPTED, "repeated check accepted");
    need(!memcmp(&q, &before, sizeof q), "preflight no side effects");
    need(moxi_ink_quota_reserve(&q, 3672) == MIQ_ACCEPTED, "reserve warning region");
    need(moxi_ink_quota_remaining(&q) == 384 && moxi_ink_quota_capacity(&q, 410) == MIQ_LOW,
         "warning counts queued bytes early");
    need(moxi_ink_quota_check(&q, UINT64_MAX, 2) == MIQ_INVALID &&
             moxi_ink_quota_check(&q, 0, 1) == MIQ_INVALID,
         "overflow/empty checks");
    puts("PASS side-effect-free aggregate preflight, overflow checks and early pending-inclusive "
         "warning");
}
static void native_limit(void) {
    NSString *p = name("native-limit");
    MoxiInkJournal *j = NULL;
    need(!moxi_ink_journal_open(p.fileSystemRepresentation, maxRecord, &j), "native cap open");
    unsigned char data[64] = {7};
    MoxiInkJournalInfo before = moxi_ink_journal_info(j);
    need(moxi_ink_journal_record_bytes(64) == 88 &&
             moxi_ink_journal_record_bytes(UINT32_MAX) == UINT64_C(4294967319),
         "exact widened framing");
    need(moxi_ink_journal_append_limited(j, data, 64, 103) == MOXI_INK_JOURNAL_FILE_LIMIT,
         "one byte under cap rejected");
    MoxiInkJournalInfo after = moxi_ink_journal_info(j);
    need(!memcmp(&before, &after, sizeof before) && file_size(p.fileSystemRepresentation) == 16,
         "policy denial writes no bytes and keeps error/tail/sync stats");
    need(!moxi_ink_journal_append_limited(j, data, 64, 104),
         "same handle can write smaller/exact fit");
    need(moxi_ink_journal_append_limited(j, data, 1, 103) == MOXI_INK_JOURNAL_FILE_LIMIT,
         "already over caller cap fails safely");
    moxi_ink_journal_close(j);
    erase(p);
    puts("PASS native limited append exact24B framing, no-write denial and clean retry");
}
int main(int argc, char **argv) {
    @autoreleasepool {
        need(argc == 2, "pass private scratch directory");
        alarm(25);
        setvbuf(stdout, NULL, _IONBF, 0);
        scratch = [NSString stringWithUTF8String:argv[1]];
        NSArray *contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:scratch error:NULL];
        need(contents && !contents.count, "requires an empty test directory");
        burst();
        exact_fit();
        combined_header();
        producer_burst();
        transient_pressure();
        errors(ENOSPC, NO);
        errors(EDQUOT, NO);
        errors(EIO, NO);
        errors(EIO, YES);
        torn_copy();
        warning_and_check();
        native_limit();
        printf("Recovery admission checks passed, ledger_bytes=%zu\n", sizeof(MoxiInkQuota));
        need([[NSFileManager defaultManager] contentsOfDirectoryAtPath:scratch error:NULL].count ==
                 0,
             "all fixture bytes cleaned");
        struct rusage r;
        getrusage(RUSAGE_SELF, &r);
        printf("peak_rss_bytes=%llu\n", (unsigned long long)r.ru_maxrss);
    }
    return 0;
}
