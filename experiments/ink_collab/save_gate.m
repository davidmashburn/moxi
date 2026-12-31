// Host-only experiment. Reuse the test category on the actual iOS log,
// including its private journal opener, queue controls and fault injection.
#define main unused_quota_suite
#import "../../tests/vector_ink_quota.m"
#undef main

// Fixed little-endian fixtures per moxi_vector/archive.mojo, color_wire.mojo
// and recovery.mojo. The log itself only knows about opaque byte strings.
#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error "The native fixture structs require a little-endian target"
#endif
static const struct {
    char magic[8];
    uint16_t version, reserved;
    uint32_t count;
    double width, height;
} page = {"MOXIINK", 1, 0, 0, 320, 200};
static const struct {
    uint32_t bytes;
    uint16_t version, kind;
    uint32_t rgba, count;
    double vertices[3][3];
} triangle = {88, 2, 1, 0xe69d237f, 3, {{10,10,1}, {55,10,1}, {22,45,1}}};
_Static_assert(sizeof page == 32 && sizeof triangle == 88, "archive frame sizes");
typedef uint8_t ColorRecord[10];
static const ColorRecord gold = {13, 0, 0x7f, 0x23, 0x9d, 0xe6, 0, 0, 0, 0};
static const ColorRecord teal = {13, 0, 0x7f, 0x81, 0x7f, 0x08, 0, 0, 0, 0};
static const uint8_t undo[] = {1};
static const uint8_t redo[] = {2};

typedef NS_ENUM(int, Scenario) {
    Save, UndoWhileSaving, PartialWrite, FailedSync, Busy, UndoRedo,
    Pause, Reshare, Replacement, Reopen, Duplicate
};

// Only the last write's refresh is observed. Earlier fixture writes have drained.
@interface MoxiRecoveryLog (SaveGate)
- (dispatch_block_t)observeDrain:(void (^)(int32_t status))callback;
@end
@implementation MoxiRecoveryLog (SaveGate)
- (dispatch_block_t)observeDrain:(void (^)(int32_t))callback {
    __weak MoxiRecoveryLog *source = self;
    _refresh = ^{
        MoxiRecoveryLog *log = source;
        if (log) callback(log.nextSize);
    };
    return _refresh;
}
@end

// The log cannot supply these identities. Model one host-owned review at
// a time, with unique command IDs and generation counters that never rewind.
typedef struct {
    uint64_t opening, command, revision, share;
    BOOL sharing;
} Context;
typedef struct {
    Context live, bound;
    BOOL armed;
    int naive, guarded;
} Comparison;

static void observe(Comparison *c, int32_t status) {
    if (status == MoxiRecoverySaving) return;
    Context now = c->live, then = c->bound;
    BOOL ready = status == MoxiRecoveryReady && now.sharing;
    if (ready) ++c->naive;
    BOOL publish = ready && c->armed && then.sharing &&
        then.opening == now.opening && then.command == now.command &&
        then.revision == now.revision && then.share == now.share;
    c->armed = NO;  // Consume before attempting, including on error or stale state.
    if (publish) ++c->guarded;
}

static BOOL queueReview(MoxiRecoveryLog *log, Comparison *c, const ColorRecord color) {
    c->armed = NO;
    if ([log admissionForLength:sizeof(ColorRecord) headerBytes:0] != MIQ_ACCEPTED) return NO;
    ++c->live.revision;  // Model the local recolor before Recovery.write.
    if (![log append:color length:sizeof(ColorRecord)]) return NO;
    c->bound = c->live;
    c->armed = YES;
    return YES;
}

static void submit(MoxiRecoveryLog *log, const void *bytes, int32_t size) {
    need([log admissionForLength:size headerBytes:0] == MIQ_ACCEPTED, "admit");
    need([log append:bytes length:size], "enqueue");
    need(log.nextSize == MoxiRecoverySaving && !log.canLeave, "pending");
}

static int32_t nextAfterReplayWait(MoxiRecoveryLog *log) {
    double end = now() + 5;
    while (log.nextSize == MoxiRecoveryWaiting) {
        need(now() < end, "replay timeout");
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, .002, true);
    }
    return log.nextSize;
}

static BOOL emit;
static void expectRecord(MoxiRecoveryLog *log, const void *bytes, int32_t size) {
    uint8_t buffer[sizeof triangle];
    need(nextAfterReplayWait(log) == size && size <= (int32_t)sizeof buffer, "replay length");
    need([log consume:buffer length:size] && !memcmp(buffer, bytes, size), "replay bytes");
    if (emit) {
        need(fwrite(&size, sizeof size, 1, stdout) == 1 &&
             fwrite(buffer, size, 1, stdout) == 1, "emit length-prefixed replay");
    }
}

static void runCase(Scenario scenario, const char *label) {
    NSString *path = name(label);
    MoxiRecoveryLog *log = open_log(path, 4096, NO);
    submit(log, &page, sizeof page);
    drain(log);
    need(log.nextSize == MoxiRecoveryReady, "page committed");

    __block Comparison trial = {.live = {1, 1, 1, 1, YES}};
    BOOL withUndo = scenario == UndoWhileSaving || scenario == UndoRedo;
    // In Busy the earlier mark alone fills the queue. All other cases
    // start from the same already committed page and mark.
    if (scenario == Busy) {
        [log trialPayloadLimit:1024 records:1];
        [log trialPause];
        submit(log, &triangle, sizeof triangle);
        need([log admissionForLength:sizeof teal headerBytes:0] == MIQ_BUSY, "retry later");
        need(!queueReview(log, &trial, teal) && !trial.armed, "busy review rejected");
        need(log.nextSize == MoxiRecoverySaving, "only earlier mark is pending");
    } else {
        submit(log, &triangle, sizeof triangle);
        drain(log);
        need(log.nextSize == MoxiRecoveryReady, "mark committed");
        if (scenario == PartialWrite) [log trialFault:21 error:ENOSPC sync:NO];
        if (scenario == FailedSync) [log trialFault:-1 error:EIO sync:YES];
        [log trialPause];
        need(queueReview(log, &trial, teal) && log.nextSize == MoxiRecoverySaving, "queued review");
        if (withUndo) {
            submit(log, undo, sizeof undo);
            ++trial.live.revision;
        }
        if (scenario == UndoRedo) {
            submit(log, redo, sizeof redo);
            ++trial.live.revision;
        }
        if (scenario == Pause || scenario == Reshare) {
            trial.live.sharing = NO;
            ++trial.live.share;
        }
        if (scenario == Reshare) {
            trial.live.sharing = YES;
            ++trial.live.share;
        }
        if (scenario == Replacement) ++trial.live.command;
    }
    __block int callbacks = 0;
    [log observeDrain:^(int32_t result) {
        ++callbacks;
        if (scenario != Reopen) observe(&trial, result);
    }];
    [log trialResume];
    [log trialWaitWorker];  // No main-queue completion has run yet.
    int32_t workerDone = log.nextSize;
    need(workerDone == MoxiRecoverySaving && !log.canLeave, "delayed acknowledgement");
    observe(&trial, workerDone);
    need(!callbacks && !trial.naive && !trial.guarded, "no attempt while saving");
    drain(log);
    need(callbacks == 1 && trial.armed == (scenario == Reopen), "one terminal refresh");
    int32_t status = log.nextSize;
    int32_t expected = scenario == PartialWrite ? MoxiRecoveryNoSpace :
                       scenario == FailedSync ? MoxiRecoveryFailed : MoxiRecoveryReady;
    need(status == expected && log.canLeave == (status == MoxiRecoveryReady), "drain status");
    if (scenario == Duplicate) observe(&trial, status);  // Simulated duplicate delivery.
    uint64_t durable = log.quota.durable_bytes;
    uint64_t physical = log.quota.file_bytes;
    need(durable == 16 + (24 + sizeof page) + (24 + sizeof triangle)
            + (status == MoxiRecoveryReady && scenario != Busy ? 24 + sizeof teal : 0)
            + (withUndo ? 24 + sizeof undo : 0)
            + (scenario == UndoRedo ? 24 + sizeof redo : 0), "acknowledged bytes");
    need(physical == file_size(path.fileSystemRepresentation), "on-disk byte count");
    [log trialClose];

    log = [[MoxiRecoveryLog alloc] initTrial:path cap:4096];
    expectRecord(log, &page, sizeof page);
    expectRecord(log, &triangle, sizeof triangle);
    BOOL hasColor = scenario != PartialWrite && scenario != Busy;
    if (hasColor) expectRecord(log, teal, sizeof teal);
    if (withUndo) expectRecord(log, undo, sizeof undo);
    if (scenario == UndoRedo) expectRecord(log, redo, sizeof redo);
    int32_t reopened = nextAfterReplayWait(log);
    need(reopened == (scenario == PartialWrite ? MoxiRecoveryReadOnly : MoxiRecoveryReady),
         "exact replay end");
    // Simulate a delayed decision crossing an opening, or retry after EIO.
    // Only opening changes, even though the same command bytes came back.
    if (scenario == Reopen || scenario == FailedSync) {
        ++trial.live.opening;
        observe(&trial, reopened);
    }
    int expectedNaive = scenario == Duplicate ? 2 : (scenario != PartialWrite && scenario != Pause);
    need(trial.naive == expectedNaive, "Ready-only attempts");
    need(trial.guarded == (scenario == Save || scenario == Duplicate) && !trial.armed,
         "only a current review can publish once");
    if (!emit) printf("attempts naive=%d guarded=%d  ", trial.naive, trial.guarded);
    fprintf(emit ? stderr : stdout,
           "%-18s color=%s worker_done=%d drained=%d ack/file=%llu/%llu reopened=%d records=page,mark%s%s\n",
           label, scenario == Busy ? "busy" : "queued", workerDone, status, durable, physical, reopened,
           hasColor ? ",color" : "", scenario == UndoRedo ? ",undo,redo" : withUndo ? ",undo" : "");
    [log trialClose];
    erase(path);
}

// A stale acknowledgement and the next command can coexist. Test the
// second command independently so that the first success cannot mask it.
static void rearmedReview(void) {
    NSString *path = name("rearmed");
    MoxiRecoveryLog *log = open_log(path, 4096, NO);
    submit(log, &page, sizeof page);
    submit(log, &triangle, sizeof triangle);
    drain(log);
    __block Comparison trial = {.live = {1, 1, 1, 1, YES}};
    __block int32_t last = MoxiRecoveryWaiting;
    dispatch_block_t refresh = [log observeDrain:^(int32_t status) {
        last = status;
        observe(&trial, status);
    }];
    need(queueReview(log, &trial, teal), "first color accepted");
    drain(log);
    need(last == MoxiRecoveryReady && trial.guarded == 1 && !trial.armed, "first decision consumed");

    [log trialFault:-1 error:EIO sync:YES];
    [log trialPause];
    ++trial.live.command;
    trial.naive = trial.guarded = 0;
    need(queueReview(log, &trial, gold), "second color accepted");
    Comparison cached = trial;
    observe(&cached, last);  // Forwarding the old Ready releases the wrong review.
    refresh();               // Redeliver the same wakeup, sampling the live log.
    need(cached.guarded == 1 && !cached.armed, "cached status released second command");
    need(last == MoxiRecoverySaving && trial.armed && !trial.guarded, "fresh status keeps waiting");
    [log trialResume];
    drain(log);
    need(last == MoxiRecoveryFailed && !trial.armed && !trial.guarded, "sync failure cancels review");
    printf("rearmed second command: cached=%d fresh=%d terminal=%d\n",
           cached.guarded, trial.guarded, last);
    [log trialClose];
    erase(path);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        emit = argc == 3 && !strcmp(argv[2], "--emit");
        need(argc == 2 || emit, "usage: save_gate.sh [--emit]");
        need(!emit || !isatty(STDOUT_FILENO), "redirect binary records to a file or pipe");
        scratch = [NSString stringWithUTF8String:argv[1]];
        NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:scratch error:NULL];
        need(files && !files.count, "require empty directory");
        alarm(20);
        if (emit) {
            runCase(UndoWhileSaving, "undo-before-ready");
            need(fflush(stdout) == 0, "flush replay");
            return 0;
        }
        runCase(Save, "save");
        runCase(UndoWhileSaving, "undo-before-ready");
        runCase(Busy, "busy");
        runCase(PartialWrite, "partial-enospc");
        runCase(FailedSync, "sync-eio");
        runCase(UndoRedo, "undo-redo");
        runCase(Pause, "pause");
        runCase(Reshare, "pause-share");
        runCase(Replacement, "new-command");
        runCase(Reopen, "new-opening");
        runCase(Duplicate, "duplicate");
        rearmedReview();
    }
    return 0;
}
