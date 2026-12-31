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
static const uint8_t teal[] = {13, 0, 0x7f, 0x81, 0x7f, 0x08, 0, 0, 0, 0};
static const uint8_t undo[] = {1};

typedef NS_ENUM(int, Scenario) { Save, UndoWhileSaving, PartialWrite, FailedSync, Busy };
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

    // In Busy the earlier mark alone fills the queue. All other cases
    // start from the same already committed page and mark.
    if (scenario == Busy) {
        [log trialPayloadLimit:1024 records:1];
        [log trialPause];
        submit(log, &triangle, sizeof triangle);
        need([log admissionForLength:sizeof teal headerBytes:0] == MIQ_BUSY, "retry later");
        need(log.nextSize == MoxiRecoverySaving, "only earlier mark is pending");
    } else {
        submit(log, &triangle, sizeof triangle);
        drain(log);
        need(log.nextSize == MoxiRecoveryReady, "mark committed");
        if (scenario == PartialWrite) [log trialFault:21 error:ENOSPC sync:NO];
        if (scenario == FailedSync) [log trialFault:-1 error:EIO sync:YES];
        [log trialPause];
        submit(log, teal, sizeof teal);
        if (scenario == UndoWhileSaving) submit(log, undo, sizeof undo);
    }
    [log trialResume];
    [log trialWaitWorker];  // No main-queue completion has run yet.
    int32_t workerDone = log.nextSize;
    need(workerDone == MoxiRecoverySaving && !log.canLeave, "delayed acknowledgement");
    drain(log);
    int32_t status = log.nextSize;
    int32_t expected = scenario == PartialWrite ? MoxiRecoveryNoSpace :
                       scenario == FailedSync ? MoxiRecoveryFailed : MoxiRecoveryReady;
    need(status == expected && log.canLeave == (status == MoxiRecoveryReady), "drain status");
    uint64_t durable = log.quota.durable_bytes;
    uint64_t physical = log.quota.file_bytes;
    need(durable == 16 + (24 + sizeof page) + (24 + sizeof triangle)
            + (scenario == Save || scenario == UndoWhileSaving ? 24 + sizeof teal : 0)
            + (scenario == UndoWhileSaving ? 24 + sizeof undo : 0), "acknowledged bytes");
    need(physical == file_size(path.fileSystemRepresentation), "on-disk byte count");
    [log trialClose];

    log = [[MoxiRecoveryLog alloc] initTrial:path cap:4096];
    expectRecord(log, &page, sizeof page);
    expectRecord(log, &triangle, sizeof triangle);
    BOOL hasColor = scenario != PartialWrite && scenario != Busy;
    if (hasColor) expectRecord(log, teal, sizeof teal);
    if (scenario == UndoWhileSaving) expectRecord(log, undo, sizeof undo);
    int32_t reopened = nextAfterReplayWait(log);
    need(reopened == (scenario == PartialWrite ? MoxiRecoveryReadOnly : MoxiRecoveryReady),
         "exact replay end");
    fprintf(emit ? stderr : stdout,
           "%-18s color=%s worker_done=%d drained=%d ack/file=%llu/%llu reopened=%d records=page,mark%s%s\n",
           label, scenario == Busy ? "busy" : "queued", workerDone, status, durable, physical, reopened,
           hasColor ? ",color" : "", scenario == UndoWhileSaving ? ",undo" : "");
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
    }
    return 0;
}
