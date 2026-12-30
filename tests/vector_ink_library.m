/* macOS Foundation test, no UIKit, simulator, app data or external service.
 * From repository root:
 * clang -std=c11 -O2 -Wall -Wextra -Werror -DMOXI_INK_JOURNAL_TESTING -c native/hosts/moxi_ink_journal.c -o /tmp/moxi-ink-library-journal.o
 * clang -O2 -fobjc-arc -fblocks -Wall -Wextra -Werror -DMOXI_INK_LIBRARY_TESTING -DMOXI_INK_JOURNAL_TESTING \
 *   native/ios/MoxiInkLibrary.m tests/vector_ink_library.m /tmp/moxi-ink-library-journal.o \
 *   -framework Foundation -lz -o /tmp/moxi-ink-library-test
 * /tmp/moxi-ink-library-test [--bench]
 * 120s alarm; optional benchmark grows one fixture 10k -> 100k paths (<30MiB).
 * The harness removes its own temporary directory, including interrupted stages.
 */
#import "../native/ios/MoxiInkLibrary.h"
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

static NSString *ownedDirectory;
static dispatch_queue_t callbacks;
static void need(BOOL okay, const char *message) {
    if (!okay) { fprintf(stderr, "FAIL %s errno=%d\n", message, errno); exit(1); }
}
static void cleanup(void) {
    @autoreleasepool {
        if (!ownedDirectory) return;
        need([ownedDirectory.lastPathComponent hasPrefix:@"moxi-ink-library-"] &&
            [ownedDirectory hasPrefix:NSTemporaryDirectory()], "owned scratch cleanup");
        NSError *error = nil;
        need([NSFileManager.defaultManager removeItemAtPath:ownedDirectory error:&error], "remove owned scratch");
    }
}
static void waitFor(dispatch_semaphore_t semaphore) {
    need(dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0, "bounded completion");
    dispatch_sync(callbacks, ^{});
}
static MoxiInkLibrary *library(NSURL *root, NSURL *legacy) {
    return [[MoxiInkLibrary alloc] initWithRootURL:root legacyJournalURL:legacy completionQueue:callbacks];
}
static MoxiInkLibrarySnapshot *snapshot(MoxiInkLibrary *library, NSError **error) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block MoxiInkLibrarySnapshot *result;
    __block NSError *failure;
    [library refreshWithCompletion:^(MoxiInkLibrarySnapshot *value, NSError *e) {
        need(!NSThread.isMainThread, "injected callback queue");
        result = value; failure = e; dispatch_semaphore_signal(done);
    }];
    waitFor(done); if (error) *error = failure; return result;
}
static MoxiInkLibraryEntry *blank(MoxiInkLibrary *library, NSString *name, NSError **error) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block MoxiInkLibraryEntry *result;
    __block NSError *failure;
    [library createBlankNamed:name completion:^(MoxiInkLibraryEntry *value, NSError *e) {
        result = value; failure = e; dispatch_semaphore_signal(done);
    }];
    waitFor(done); if (error) *error = failure; return result;
}
static MoxiInkLibraryEntry *importDrawing(MoxiInkLibrary *library,
    BOOL (^writer)(MoxiInkJournal *, NSError **), NSError **error) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block MoxiInkLibraryEntry *result;
    __block NSError *failure;
    [library createDrawingNamed:@"Imported" writer:writer completion:^(MoxiInkLibraryEntry *value, NSError *e) {
        result = value; failure = e; dispatch_semaphore_signal(done);
    }];
    waitFor(done); if (error) *error = failure; return result;
}
static MoxiInkLibrarySession *activate(MoxiInkLibrary *library, NSString *identifier, BOOL readOnly, NSError **error) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block MoxiInkLibrarySession *result;
    __block NSError *failure;
    [library activateIdentifier:identifier allowReadOnly:readOnly completion:^(MoxiInkLibrarySession *value, NSError *e) {
        result = value; failure = e; dispatch_semaphore_signal(done);
    }];
    waitFor(done); if (error) *error = failure; return result;
}
static void closeSession(MoxiInkLibrarySession *session) {
    MoxiInkJournal *journal = [session takeJournal];
    need(journal != NULL && [session takeJournal] == NULL, "single journal ownership transfer");
    moxi_ink_journal_close(journal);
}
static void sameSelection(MoxiInkLibrary *library, NSString *identifier) {
    NSError *error = nil;
    MoxiInkLibrarySnapshot *s = snapshot(library, &error);
    need(s && !error && [s.selectedIdentifier isEqualToString:identifier], "selection preserved/reopened");
}
static NSData *bytes(NSURL *url) {
    NSData *result = [NSData dataWithContentsOfURL:url]; need(result != nil, "read small exact fixture"); return result;
}
static void writeBytes(NSURL *url, NSData *data) {
    need([data writeToURL:url options:0 error:nil], "write isolated fixture");
}
static void put32(unsigned char *p, uint32_t n) { for (unsigned i = 0; i < 4; ++i) p[i] = (unsigned char)(n >> (8 * i)); }
static void put64(unsigned char *p, uint64_t n) { put32(p, (uint32_t)n); put32(p + 4, (uint32_t)(n >> 32)); }
static void putDouble(unsigned char *p, double value) { uint64_t n; memcpy(&n, &value, sizeof n); put64(p, n); }
// Independent writer uses the journal wire format and stock zlib CRC32, not the
// implementation's CRC code. Paths have 3..17 distinct double-precision vertices.
static uint64_t fixture(NSURL *url, uint32_t count) {
    FILE *file = fopen(url.fileSystemRepresentation, "wb"); need(file != NULL, "fixture open");
    const unsigned char header[16] = {'M','O','X','I','I','N','K','1',1,0,0,0,16,0,0,0};
    need(fwrite(header, 1, sizeof header, file) == sizeof header, "fixture header");
    unsigned char payload[16 + 24 * 17], record[20], footer[4];
    uint64_t total = 16;
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t vertices = 3 + (i * 7u) % 15, length = 16 + 24 * vertices;
        memset(payload, 0, 16); put32(payload, length); payload[4] = 1;
        put32(payload + 8, 0xff284c80u + i % 64); put32(payload + 12, vertices);
        for (uint32_t v = 0; v < vertices; ++v) {
            putDouble(payload + 16 + v * 24, i * .21398761 + v);
            putDouble(payload + 24 + v * 24, i * .01297653 - v);
            putDouble(payload + 32 + v * 24, 1.25 + (v % 3) * .375);
        }
        put32(record, 0x314b4e49); put32(record + 4, length); put64(record + 8, (uint64_t)i + 1);
        uint32_t crc = (uint32_t)crc32(0, record, 16); crc = (uint32_t)crc32(crc, payload, length);
        put32(record + 16, crc); put32(footer, 0x31444e45);
        need(fwrite(record, 1, 20, file) == 20 && fwrite(payload, 1, length, file) == length &&
            fwrite(footer, 1, 4, file) == 4, "fixture record");
        total += length + 24;
    }
    need(!fflush(file) && !fsync(fileno(file)) && !fclose(file), "fixture sync");
    return total;
}
static void checkRecords(MoxiInkJournal *journal, uint32_t count) {
    for (uint32_t i = 0; i < count; ++i) {
        unsigned char payload[512]; uint32_t size = 0; uint64_t sequence = 0;
        need(moxi_ink_journal_read(journal, payload, sizeof payload, &size, &sequence) == MOXI_INK_JOURNAL_OK &&
            sequence == (uint64_t)i + 1 && size == 16 + 24 * (3 + i * 7u % 15), "journal record count/order");
        double x, y; memcpy(&x, payload + 16, 8); memcpy(&y, payload + 24, 8);
        need(x == i * .21398761 && y == i * .01297653, "independent exact geometry");
    }
    unsigned char p[512]; uint32_t n; uint64_t seq;
    need(moxi_ink_journal_read(journal, p, sizeof p, &n, &seq) == MOXI_INK_JOURNAL_EOF, "exact EOF");
}
static void child(NSURL *root, NSURL *legacy, NSString *operation, NSInteger checkpoint, NSString *argument) {
    MoxiInkLibrary *lib = library(root, legacy);
    [lib testSetCheckpoint:^(MoxiInkLibraryTestCheckpoint value) { if (value == checkpoint) _exit(71); }];
    NSError *error = nil;
    if ([operation isEqualToString:@"import"]) {
        (void)importDrawing(lib, ^BOOL(MoxiInkJournal *journal, NSError **failure) {
            (void)failure;
            const unsigned char value[] = {1,2,3,4};
            need(moxi_ink_journal_append(journal, value, sizeof value) == MOXI_INK_JOURNAL_OK, "child partial import append");
            _exit(71);
        }, &error);
    } else if ([operation isEqualToString:@"create"]) (void)blank(lib, argument, &error);
    else (void)activate(lib, argument, NO, &error);
    _exit(72);
}
static void interrupt(NSURL *root, NSURL *legacy, NSString *operation, MoxiInkLibraryTestCheckpoint checkpoint, NSString *argument) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments[0]];
    task.arguments = @[@"--crash", root.path, legacy.path, operation, [@(checkpoint) stringValue], argument];
    NSError *error = nil;
    need([task launchAndReturnError:&error], "launch fresh interruption helper");
    [task waitUntilExit]; need(task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 71,
        "interrupted exactly at requested boundary");
}
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000.0 + t.tv_nsec / 1e6; }
static uint64_t resident(void) {
    mach_task_basic_info_data_t info; mach_msg_type_number_t n = MACH_TASK_BASIC_INFO_COUNT;
    need(task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &n) == KERN_SUCCESS, "resident measurement");
    return info.resident_size;
}
static uint64_t peakResident(void) { struct rusage usage; need(!getrusage(RUSAGE_SELF, &usage), "peak resident measurement"); return (uint64_t)usage.ru_maxrss; }
static uint64_t scratchAllocated(NSURL *base) {
    uint64_t total = 0;
    NSDirectoryEnumerator<NSURL *> *iterator = [NSFileManager.defaultManager enumeratorAtURL:base includingPropertiesForKeys:nil options:0 errorHandler:nil];
    for (NSURL *url in iterator) { struct stat st; need(!lstat(url.fileSystemRepresentation, &st), "scratch inventory"); total += (uint64_t)st.st_blocks * 512; }
    return total;
}
static void benchmark(MoxiInkLibrary *lib, NSURL *root, NSURL *legacy) {
    NSError *error = nil;
    MoxiInkLibraryEntry *entry = blank(lib, @"Bounded benchmark", &error); need(entry && !error, "benchmark blank");
    for (unsigned trial = 0; trial < 2; ++trial) { @autoreleasepool {
        uint32_t count = trial ? 100000 : 10000;
        uint64_t size = fixture(entry.journalURL, count);
        uint64_t rss0 = resident();
        double t = now();
        MoxiInkLibrarySnapshot *s = snapshot(lib, &error);
        double firstList = now() - t; need(s && !error, "benchmark list");
        t = now(); MoxiInkLibrarySession *session = activate(lib, entry.identifier, NO, &error);
        double first = now() - t; need(session && !error && session.info.record_count == count, "benchmark activation scan");
        uint64_t rssOpen = resident(); closeSession(session); session = nil;
        double listSum = 0, activateSum = 0, nativeSum = 0;
        for (unsigned repeat = 0; repeat < 5; ++repeat) { @autoreleasepool {
            t = now(); (void)snapshot(lib, &error); listSum += now() - t; need(!error, "warm list");
            t = now(); session = activate(lib, entry.identifier, NO, &error); activateSum += now() - t;
            need(session && !error, "warm activation"); closeSession(session); session = nil;
            MoxiInkJournal *journal = NULL;
            t = now(); need(moxi_ink_journal_open(entry.journalURL.fileSystemRepresentation, 16 * 1024 * 1024, &journal) == MOXI_INK_JOURNAL_OK, "native baseline open");
            nativeSum += now() - t; moxi_ink_journal_close(journal);
        }}
        t = now(); MoxiInkLibrary *reopened = library(root, legacy); (void)snapshot(reopened, &error);
        double reopen = now() - t; need(!error, "reopen metadata");
        printf("BENCH paths=%u bytes=%llu list_first_ms=%.3f list_warm_ms=%.3f metadata_reopen_ms=%.3f activate_first_ms=%.3f activate_warm_ms=%.3f native_open_warm_ms=%.3f rss_before=%llu rss_open=%llu rss_after=%llu peak_rss=%llu scratch_allocated=%llu\n",
            count, size, firstList, listSum / 5, reopen, first, activateSum / 5, nativeSum / 5, rss0, rssOpen, resident(), peakResident(), scratchAllocated(root.URLByDeletingLastPathComponent));
    }}
}
int main(int argc, const char **argv) { @autoreleasepool {
    alarm(120); setvbuf(stdout, NULL, _IONBF, 0);
    callbacks = dispatch_queue_create("org.moxi.library.test.callbacks",
        dispatch_queue_attr_make_with_autorelease_frequency(DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM));
    if (argc == 7 && !strcmp(argv[1], "--crash")) {
        child([NSURL fileURLWithPath:@(argv[2])], [NSURL fileURLWithPath:@(argv[3])], @(argv[4]), atol(argv[5]), @(argv[6]));
    }
    need(argc == 1 || (argc == 2 && !strcmp(argv[1], "--bench")), "usage [--bench]");
    NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"moxi-ink-library-XXXXXX"];
    char *buffer = strdup(pattern.fileSystemRepresentation); need(buffer && mkdtemp(buffer), "isolated scratch");
    ownedDirectory = [[NSString alloc] initWithUTF8String:buffer]; free(buffer); atexit(cleanup);
    struct statvfs fs; need(!statvfs(ownedDirectory.fileSystemRepresentation, &fs) &&
        (uint64_t)fs.f_bavail * fs.f_frsize > UINT64_C(6) * 1024 * 1024 * 1024 + 40 * 1024 * 1024, "scratch/free-space bound");
    NSURL *base = [NSURL fileURLWithPath:ownedDirectory isDirectory:YES];
    NSURL *root = [base URLByAppendingPathComponent:@"Ink Library" isDirectory:YES];
    NSURL *legacy = [base URLByAppendingPathComponent:@"Working Drawing.journal"];
    fixture(legacy, 23); NSData *legacyBytes = bytes(legacy);
    struct stat legacyStat; need(!stat(legacy.fileSystemRepresentation, &legacyStat), "legacy inode");
    MoxiInkLibrary *lib = library(root, legacy); NSError *error = nil;
    NSURL *emptyRoot = [base URLByAppendingPathComponent:@"Empty Library" isDirectory:YES];
    NSURL *absentLegacy = [base URLByAppendingPathComponent:@"Absent Legacy.journal"];
    MoxiInkLibrary *empty = library(emptyRoot, absentLegacy);
    MoxiInkLibrarySnapshot *emptySnapshot = snapshot(empty, &error);
    need(emptySnapshot && !error && !emptySnapshot.entries.count && !emptySnapshot.selectedIdentifier &&
        ![NSFileManager.defaultManager fileExistsAtPath:absentLegacy.path], "first launch with no legacy creates no phantom drawing");
    MoxiInkLibraryEntry *first = blank(empty, @"First drawing", &error); need(first && !error, "first launch blank");
    need(!snapshot(empty, &error).selectedIdentifier && !error, "new blank waits for activation");
    MoxiInkLibrarySession *firstSession = activate(empty, first.identifier, NO, &error);
    need(firstSession && !error, "first launch activation"); closeSession(firstSession); firstSession = nil;
    sameSelection(library(emptyRoot, absentLegacy), first.identifier);
    MoxiInkLibrarySnapshot *s = snapshot(lib, &error);
    need(s && !error && s.entries.count == 1 && s.entries[0].legacy &&
        [s.entries[0].journalURL isEqual:legacy], "legacy discovered in place");
    need(s.entries[0].journalBytes == legacyBytes.length &&
        fabs(s.entries[0].modified.timeIntervalSince1970 - (legacyStat.st_mtimespec.tv_sec + legacyStat.st_mtimespec.tv_nsec / 1e9)) < .001,
        "picker bytes/date from existing journal stat");
    sameSelection(lib, MoxiInkLibraryLegacyIdentifier);
    need(![NSFileManager.defaultManager fileExistsAtPath:[root URLByAppendingPathComponent:@"Selection.plist"].path], "migration only observes legacy");
    MoxiInkJournal *held = NULL;
    need(moxi_ink_journal_open(legacy.fileSystemRepresentation, 16 * 1024 * 1024, &held) == MOXI_INK_JOURNAL_OK, "hold active legacy");
    need(snapshot(lib, &error).entries.count == 1 && !error, "list does not open active journal");
    need(!activate(lib, MoxiInkLibraryLegacyIdentifier, NO, &error) && error.code == MoxiInkLibraryLocked, "locked activation keeps selection");
    moxi_ink_journal_close(held); held = NULL;
    MoxiInkLibraryEntry *a = blank(lib, @"One", &error); need(a && !error, "create blank One");
    MoxiInkLibraryEntry *b = blank(lib, @"Two", &error); need(b && !error && ![a.identifier isEqual:b.identifier], "unique independent journals");
    need(bytes(a.journalURL).length == 16 && bytes(b.journalURL).length == 16, "blank native journal header");
    need(a.journalBytes == 16 && b.journalBytes == 16 && a.modified && b.modified, "created blank returns picker metadata");
    sameSelection(lib, MoxiInkLibraryLegacyIdentifier);
    @autoreleasepool {
        MoxiInkLibrarySession *discarded = activate(lib, b.identifier, NO, &error);
        need(discarded && !error, "discardable activation");
    }
    held = NULL;
    need(moxi_ink_journal_open(b.journalURL.fileSystemRepresentation, 16 * 1024 * 1024, &held) == MOXI_INK_JOURNAL_OK, "discarded session releases its native lock");
    moxi_ink_journal_close(held); held = NULL;
    MoxiInkLibrarySession *restore = activate(lib, MoxiInkLibraryLegacyIdentifier, NO, &error);
    need(restore && !error, "restore after discarded session"); closeSession(restore); restore = nil;
    MoxiInkLibrarySession *session = activate(lib, a.identifier, NO, &error);
    need(session && !error && !session.readOnly && session.info.record_count == 0, "activate verified blank");
    need(moxi_ink_journal_open(a.journalURL.fileSystemRepresentation, 16 * 1024 * 1024, &held) == MOXI_INK_JOURNAL_LOCKED && !held, "session holds reservation through callback");
    MoxiInkJournal *activeA = [session takeJournal]; need(activeA && ![session takeJournal], "host adopts once"); session = nil;
    static const char edit[] = "independent opaque edit";
    need(moxi_ink_journal_append(activeA, edit, sizeof edit) == MOXI_INK_JOURNAL_OK, "edit active doc");
    NSData *aBytes = bytes(a.journalURL);
    s = snapshot(lib, &error);
    BOOL refreshedBytes = NO;
    for (MoxiInkLibraryEntry *entry in s.entries) if ([entry.identifier isEqual:a.identifier]) refreshedBytes = entry.journalBytes == aBytes.length;
    need(!error && refreshedBytes, "picker stat refresh observes active journal growth without opening it");
    session = activate(lib, b.identifier, NO, &error); need(session && !error, "candidate opens while old independent journal stays alive");
    sameSelection(library(root, legacy), b.identifier); closeSession(session); session = nil;
    need([aBytes isEqual:bytes(a.journalURL)] && bytes(b.journalURL).length == 16, "switch preserves both documents");
    moxi_ink_journal_close(activeA); activeA = NULL;
    session = activate(lib, MoxiInkLibraryLegacyIdentifier, NO, &error); need(session && !error, "legacy reopen");
    held = [session takeJournal]; checkRecords(held, 23); moxi_ink_journal_close(held); held = NULL; session = nil;
    NSUInteger importCount = snapshot(lib, &error).entries.count;
    NSError *rejection = [NSError errorWithDomain:@"editor.validation" code:42 userInfo:nil];
    need(!importDrawing(lib, ^BOOL(MoxiInkJournal *journal, NSError **failure) {
        need(!NSThread.isMainThread, "import writer off main");
        need(moxi_ink_journal_append(journal, edit, sizeof edit) == MOXI_INK_JOURNAL_OK, "private partial import append");
        *failure = rejection; return NO;
    }, &error) && error == rejection, "rejected/cancelled import preserves editor error");
    need(snapshot(lib, &error).entries.count == importCount && !error, "partial import never published");
    sameSelection(lib, MoxiInkLibraryLegacyIdentifier);
#ifdef MOXI_INK_JOURNAL_TESTING
    need(!importDrawing(lib, ^BOOL(MoxiInkJournal *journal, NSError **failure) {
        (void)failure;
        moxi_ink_journal_test_fault(journal, 7, ENOSPC, 0);
        need(moxi_ink_journal_append(journal, edit, sizeof edit) == MOXI_INK_JOURNAL_NO_SPACE, "real native partial append ENOSPC");
        return YES; // A mistaken writer must not publish a poisoned native tail.
    }, &error) && error.code == MoxiInkLibraryRecoveryRequired, "uncertain native tail never publishes even if writer says complete");
    need(!importDrawing(lib, ^BOOL(MoxiInkJournal *journal, NSError **failure) {
        (void)failure;
        need(!moxi_ink_journal_stage_append(journal, edit, sizeof edit, UINT64_MAX), "accept unsynced record");
        moxi_ink_journal_test_fault(journal, -1, ENOSPC, 1);
        return YES;
    }, &error) && error.code == MoxiInkLibraryNoSpace, "failed final sync prevents publication");
    need(!importDrawing(lib, ^BOOL(MoxiInkJournal *journal, NSError **failure) {
        (void)failure;
        need(!moxi_ink_journal_stage_append(journal, edit, sizeof edit, UINT64_MAX), "accept initial record");
        need(moxi_ink_journal_stage_append(journal, edit, sizeof edit, 16) == MOXI_INK_JOURNAL_FILE_LIMIT,
             "reject second record");
        return YES;
    }, &error) && error, "ignored quota rejection cannot publish a partial stage");
    sameSelection(lib, MoxiInkLibraryLegacyIdentifier);
    need(snapshot(lib, &error).entries.count == importCount && !error, "native ENOSPC stage removed");
#endif
    MoxiInkLibraryEntry *imported = importDrawing(lib, ^BOOL(MoxiInkJournal *journal, NSError **failure) {
        (void)failure;
        need(!NSThread.isMainThread, "successful import writer off main");
        return moxi_ink_journal_stage_append(journal, edit, sizeof edit, UINT64_MAX) == MOXI_INK_JOURNAL_OK &&
            moxi_ink_journal_stage_append(journal, legacyBytes.bytes, (uint32_t)legacyBytes.length, UINT64_MAX) ==
                MOXI_INK_JOURNAL_OK && moxi_ink_journal_info(journal).sync_count == 1;
    }, &error);
    need(imported && !error && snapshot(lib, &error).entries.count == importCount + 1 && !error, "complete import publishes independent drawing");
    need(imported.journalBytes == bytes(imported.journalURL).length && imported.modified, "import returns complete picker metadata");
    sameSelection(lib, MoxiInkLibraryLegacyIdentifier);
    session = activate(lib, imported.identifier, NO, &error); need(session && !error && session.info.record_count == 2, "completed import activation");
    held = [session takeJournal];
    unsigned char importedBuffer[8192]; uint32_t importedSize = 0; uint64_t importedSequence = 0;
    need(moxi_ink_journal_read(held, importedBuffer, sizeof importedBuffer, &importedSize, &importedSequence) == MOXI_INK_JOURNAL_OK &&
        importedSequence == 1 && importedSize == sizeof edit && !memcmp(importedBuffer, edit, importedSize), "import exact first payload/order");
    need(moxi_ink_journal_read(held, importedBuffer, sizeof importedBuffer, &importedSize, &importedSequence) == MOXI_INK_JOURNAL_OK &&
        importedSequence == 2 && importedSize == legacyBytes.length && !memcmp(importedBuffer, legacyBytes.bytes, importedSize), "import exact second payload/order");
    moxi_ink_journal_close(held); held = NULL; session = nil;
    session = activate(lib, MoxiInkLibraryLegacyIdentifier, NO, &error); need(session && !error, "restore legacy selection after import test"); closeSession(session); session = nil;
    // Plain rename could replace an existing empty destination directory.
    __block NSURL *collision = nil;
    __block ino_t collisionInode = 0;
    need(!importDrawing(lib, ^BOOL(MoxiInkJournal *journal, NSError **failure) {
        (void)journal; (void)failure;
        NSURL *drawings = [root URLByAppendingPathComponent:@"Drawings"];
        for (NSURL *candidate in [NSFileManager.defaultManager contentsOfDirectoryAtURL:drawings includingPropertiesForKeys:nil options:0 error:nil]) {
            NSString *leaf = candidate.lastPathComponent;
            if ([leaf hasPrefix:@".pending-"] && [[NSUUID alloc] initWithUUIDString:[leaf substringFromIndex:9]]) {
                need(collision == nil, "only this import stage exists");
                collision = [drawings URLByAppendingPathComponent:[leaf substringFromIndex:9] isDirectory:YES];
            }
        }
        need(collision && !mkdir(collision.fileSystemRepresentation, 0700), "inject existing publication destination");
        struct stat st; need(!stat(collision.fileSystemRepresentation, &st), "collision inode"); collisionInode = st.st_ino;
        return YES;
    }, &error) && error.code == MoxiInkLibraryIO, "publication never replaces existing destination");
    struct stat collisionAfter; need(!stat(collision.fileSystemRepresentation, &collisionAfter) && collisionAfter.st_ino == collisionInode, "existing destination inode preserved");
    need(!rmdir(collision.fileSystemRepresentation), "remove only injected empty collision directory");
    need(!blank(lib, @"\n", &error) && error.code == MoxiInkLibraryInvalid &&
        !activate(lib, @"../outside", NO, &error) && error.code == MoxiInkLibraryInvalid, "reject invalid name/identifier");
    for (NSNumber *fault in @[@(MoxiInkLibraryTestJournalNoSpace), @(MoxiInkLibraryTestMetadataNoSpace)]) {
        NSUInteger count = snapshot(lib, &error).entries.count;
        [lib testSetFault:fault.integerValue];
        need(!blank(lib, @"No space", &error) && error.code == MoxiInkLibraryNoSpace, "create ENOSPC reports failure");
        need(snapshot(lib, &error).entries.count == count && !error, "failed creation is unpublished");
    }
    NSData *priorSelection = bytes([root URLByAppendingPathComponent:@"Selection.plist"]);
    for (NSNumber *fault in @[@(MoxiInkLibraryTestSelectionNoSpace), @(MoxiInkLibraryTestSelectionRenameFailure)]) {
        [lib testSetFault:fault.integerValue];
        need(!activate(lib, b.identifier, NO, &error) && error, "selection failure rejects candidate");
        need([priorSelection isEqual:bytes([root URLByAppendingPathComponent:@"Selection.plist"])], "failed selection keeps exact old manifest");
        held = NULL; need(moxi_ink_journal_open(b.journalURL.fileSystemRepresentation, 16 * 1024 * 1024, &held) == MOXI_INK_JOURNAL_OK, "failed selection releases candidate lock"); moxi_ink_journal_close(held);
    }
    [lib testSetFault:MoxiInkLibraryTestSelectionSyncFailure];
    session = activate(lib, b.identifier, NO, &error);
    need(session && error.code == MoxiInkLibraryDurabilityUncertain && session.selectionState == MoxiInkLibrarySelectionDurabilityUncertain,
        "post-rename uncertainty returns owning session");
    closeSession(session); session = nil; sameSelection(library(root, legacy), b.identifier);
    [lib testSetFault:MoxiInkLibraryTestPublishSyncFailure];
    MoxiInkLibraryEntry *uncertain = blank(lib, @"Published with uncertain sync", &error);
    need(uncertain && error.code == MoxiInkLibraryDurabilityUncertain, "uncertain publication returns visible identity");
    sameSelection(lib, b.identifier);
    // Missing/empty/symlink/bad-header candidates must never be silently created
    // or repaired by the journal open API, which permits O_CREAT for new files.
    MoxiInkLibraryEntry *bad = blank(lib, @"Damaged", &error); need(bad && !error, "damage fixture");
    need(!unlink(bad.journalURL.fileSystemRepresentation), "remove isolated journal");
    need(!activate(lib, bad.identifier, NO, &error) && error.code == MoxiInkLibraryMissing &&
        ![NSFileManager.defaultManager fileExistsAtPath:bad.journalURL.path], "missing journal not recreated");
    writeBytes(bad.journalURL, [NSData data]);
    need(!activate(lib, bad.identifier, NO, &error) && error.code == MoxiInkLibraryCorrupt && bytes(bad.journalURL).length == 0, "empty existing file not initialized");
    need(!unlink(bad.journalURL.fileSystemRepresentation) && !symlink(legacy.fileSystemRepresentation, bad.journalURL.fileSystemRepresentation), "symlink fixture");
    need(!activate(lib, bad.identifier, NO, &error) && error.code == MoxiInkLibraryCorrupt, "journal symlink rejected");
    need(!unlink(bad.journalURL.fileSystemRepresentation), "remove owned symlink");
    NSMutableData *wrong = [legacyBytes mutableCopy]; ((unsigned char *)wrong.mutableBytes)[0] ^= 1; writeBytes(bad.journalURL, wrong);
    need(!activate(lib, bad.identifier, NO, &error) && error.code == MoxiInkLibraryCorrupt && [wrong isEqual:bytes(bad.journalURL)], "bad header stays untouched");
    writeBytes(bad.journalURL, [legacyBytes subdataWithRange:NSMakeRange(0, legacyBytes.length - 1)]);
    NSData *torn = bytes(bad.journalURL);
    need(!activate(lib, bad.identifier, NO, &error) && error.code == MoxiInkLibraryRecoveryRequired, "torn tail needs explicit recovery");
    sameSelection(lib, b.identifier);
    session = activate(lib, bad.identifier, YES, &error);
    need(session && !error && session.readOnly && session.info.record_count == 22, "read-only damaged-prefix activation");
    held = [session takeJournal];
    need(moxi_ink_journal_append(held, edit, sizeof edit) == MOXI_INK_JOURNAL_RECOVERY_REQUIRED, "damaged session stays read-only");
    checkRecords(held, 22); moxi_ink_journal_close(held); held = NULL; session = nil;
    need([torn isEqual:bytes(bad.journalURL)], "recovery never truncates tail");
    NSMutableData *crcBad = [legacyBytes mutableCopy]; ((unsigned char *)crcBad.mutableBytes)[36] ^= 0x80;
    writeBytes(bad.journalURL, crcBad);
    need(!activate(lib, bad.identifier, NO, &error) && error.code == MoxiInkLibraryRecoveryRequired, "bad CRC needs explicit recovery");
    session = activate(lib, bad.identifier, YES, &error);
    need(session && !error && session.readOnly && session.info.record_count == 0 && session.info.tail == MOXI_INK_JOURNAL_CORRUPT, "CRC damage exposes verified prefix only");
    closeSession(session); session = nil;
    need([crcBad isEqual:bytes(bad.journalURL)], "CRC damage remains preserved");
    NSURL *badMetadata = [bad.journalURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Document.plist"];
    NSData *savedMetadata = bytes(badMetadata); writeBytes(badMetadata, [NSMutableData dataWithLength:8192]);
    s = snapshot(lib, &error); need(s && error.code == MoxiInkLibraryCorrupt && s.entries.count > 1, "bad per-document metadata keeps other drawings browsable");
    writeBytes(badMetadata, savedMetadata);
    // Fully populated private imports and abandoned interrupted work are hidden.
    NSURL *stage = [[root URLByAppendingPathComponent:@"Drawings"] URLByAppendingPathComponent:@".pending-import"];
    need([NSFileManager.defaultManager createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:nil], "private import directory");
    NSURL *stagedJournal = [stage URLByAppendingPathComponent:@"Drawing.journal"]; fixture(stagedJournal, 10);
    s = snapshot(lib, &error); need(s && !error, "staged import does not break list");
    for (MoxiInkLibraryEntry *entry in s.entries) need(![entry.journalURL isEqual:stagedJournal], "staged import never listed");
    need(!activate(lib, stage.lastPathComponent, NO, &error) && error.code == MoxiInkLibraryInvalid, "staged import cannot activate");
    NSURL *manifest = [root URLByAppendingPathComponent:@"Selection.plist"];
    NSUInteger completeCount = snapshot(lib, &error).entries.count;
    writeBytes(manifest, [@"invalid" dataUsingEncoding:NSUTF8StringEncoding]);
    s = snapshot(library(root, legacy), &error);
    need(s && s.entries.count == completeCount && !s.selectedIdentifier && error.code == MoxiInkLibraryCorrupt, "corrupt selection preserves browsable documents");
    writeBytes(manifest, [NSMutableData dataWithLength:8192]);
    s = snapshot(lib, &error); need(s && !s.selectedIdentifier && error.code == MoxiInkLibraryCorrupt, "oversized metadata rejected before allocation");
    NSData *missingSelection = [NSPropertyListSerialization dataWithPropertyList:
        @{@"version":@1, @"selected":NSUUID.UUID.UUIDString.lowercaseString} format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    writeBytes(manifest, missingSelection);
    s = snapshot(lib, &error); need(s && s.entries.count == completeCount && !s.selectedIdentifier && error.code == MoxiInkLibraryMissing, "missing selected drawing preserves browsable library");
    session = activate(lib, a.identifier, NO, &error); need(session && !error, "explicit choice repairs metadata only"); closeSession(session); session = nil;
    NSUInteger before = snapshot(lib, &error).entries.count;
    interrupt(root, legacy, @"create", MoxiInkLibraryTestBeforePublish, @"Interrupted private creation");
    need(snapshot(library(root, legacy), &error).entries.count == before && !error, "interruption before publish hides partial doc");
    sameSelection(lib, a.identifier);
    before = snapshot(lib, &error).entries.count;
    interrupt(root, legacy, @"import", MoxiInkLibraryTestBeforePublish, @"Interrupted writer");
    need(snapshot(library(root, legacy), &error).entries.count == before && !error, "interrupted partial import is hidden");
    sameSelection(lib, a.identifier);
    interrupt(root, legacy, @"create", MoxiInkLibraryTestAfterPublish, @"Interrupted published creation");
    need(snapshot(library(root, legacy), &error).entries.count == before + 1 && !error, "interruption after publish discovers complete doc");
    sameSelection(lib, a.identifier);
    priorSelection = bytes(manifest);
    interrupt(root, legacy, @"select", MoxiInkLibraryTestBeforeSelection, b.identifier);
    need([priorSelection isEqual:bytes(manifest)], "interruption before selection preserves exact old value"); sameSelection(lib, a.identifier);
    interrupt(root, legacy, @"select", MoxiInkLibraryTestAfterSelection, b.identifier);
    sameSelection(library(root, legacy), b.identifier);
    held = NULL; need(moxi_ink_journal_open(b.journalURL.fileSystemRepresentation, 16 * 1024 * 1024, &held) == MOXI_INK_JOURNAL_OK, "process death releases reservation"); moxi_ink_journal_close(held);
    int lock = open([[root URLByAppendingPathComponent:@".library.lock"] fileSystemRepresentation], O_RDWR);
    need(lock >= 0 && !flock(lock, LOCK_EX | LOCK_NB), "external operation lock");
    need(!snapshot(lib, &error) && error.code == MoxiInkLibraryLocked, "concurrent library operation is refused"); close(lock);
    need([legacyBytes isEqual:bytes(legacy)] && [aBytes isEqual:bytes(a.journalURL)], "all earlier drawing bytes preserved");
    struct stat after; need(!stat(legacy.fileSystemRepresentation, &after) && after.st_ino == legacyStat.st_ino, "legacy never moved or replaced");
    printf("PASS first-launch/migration/create/switch/ownership/reopen/locks/ENOSPC/corruption/import/publication-collision/oversized-metadata/five-interruption-boundaries; legacy and prior documents byte-exact\n");
    if (argc == 2) benchmark(lib, root, legacy);
    printf("PASS cleanup owns one temporary tree; no app data, preferences or UIKit used\n");
    return 0;
}}
