#import "MoxiRecoveryLog.h"
#import "MoxiInkLibrary.h"
#import "../hosts/moxi_ink_journal.h"

static const uint32_t maxRecord = 16 * 1024 * 1024;
static const NSUInteger maxBatch = 512 * 1024;
enum { maxBatchRecords = 8192 };
static const NSUInteger maxPending = 24 * 1024 * 1024;
enum { maxPendingRecords = 8192 };

@implementation MoxiRecoveryLog {
    dispatch_queue_t _queue;
    void (^_refresh)(void);
    // One heap allocation contains descriptors followed by packed payloads.
    // Only _queue mutates it; publication transfers immutable access to main.
    NSData *_batch;
    NSUInteger _index, _count, _payloadOffset, _pending;
    MoxiRecoveryStatus _state;
    MoxiInkQuota _quota; // main only; native journal remains worker only
    MoxiInkAdmission _lastAdmission;
    uint64_t _fileLimit;
    // The worker queue exclusively owns these until the final block releases self.
    MoxiInkJournal *_journal;
    MoxiInkJournalResult _writeError;
}

- (instancetype)initWithSession:(MoxiInkLibrarySession *)session limit:(uint64_t)limit refresh:(void (^)(void))refresh {
    if (!(self = [super init])) return nil;
    _queue = dispatch_queue_create("org.moxi.document.recovery", DISPATCH_QUEUE_SERIAL);
    _refresh = [refresh copy];
    _state = MoxiRecoveryWaiting;
    _fileLimit = limit;
    dispatch_async(_queue, ^{
        self->_journal = [session takeJournal];
        if (!self->_journal) {
            [self publish:nil count:0 payloadOffset:0 status:MoxiRecoveryFailed];
            return;
        }
        [self readBatch];
    });
    return self;
}

- (void)publish:(NSData *)batch count:(NSUInteger)count
    payloadOffset:(NSUInteger)payloadOffset status:(MoxiRecoveryStatus)status {
    // This value is captured on worker; main never touches the native handle.
    MoxiInkJournalInfo info = moxi_ink_journal_info(_journal);
    // Do not mutate batch after enqueueing: the block retains this same storage.
    dispatch_async(dispatch_get_main_queue(), ^{
        // Only replay publishes batches; writing starts after the final batch.
        moxi_ink_quota_init(&self->_quota, info, self->_fileLimit, maxPending,
                            maxPendingRecords, maxRecord);
        self->_state = status;
        self->_batch = batch;
        self->_index = 0;
        self->_count = count;
        self->_payloadOffset = payloadOffset;
        self->_refresh();
    });
}

- (void)readBatch {
    @autoreleasepool {
        // Descriptors are on the heap, never an 8192-element worker stack array.
        const NSUInteger payloadOffset = maxBatchRecords * sizeof(MoxiInkJournalRecord);
        NSMutableData *batch = [NSMutableData dataWithLength:payloadOffset + maxBatch];
        unsigned char *storage = batch.mutableBytes;
        MoxiInkJournalRecord *descriptors = (MoxiInkJournalRecord *)storage;
        uint32_t count = 0, total = 0;
        MoxiInkJournalResult result = moxi_ink_journal_read_batch(_journal,
            storage + payloadOffset, (uint32_t)maxBatch, descriptors, maxBatchRecords, &count, &total);
        if (result == MOXI_INK_JOURNAL_BUFFER_SMALL && !count) {
            // One giant record is the sole exception to the publication byte cap.
            if (!total || total > maxRecord) {
                [self publish:nil count:0 payloadOffset:0 status:MoxiRecoveryReadOnly];
                return;
            }
            const NSUInteger giantOffset = sizeof(MoxiInkJournalRecord);
            NSMutableData *giant = [NSMutableData dataWithLength:giantOffset + total];
            unsigned char *giantStorage = giant.mutableBytes;
            uint32_t size = total;
            uint64_t sequence = 0;
            if (moxi_ink_journal_read(_journal, giantStorage + giantOffset, size, &size, &sequence)
                != MOXI_INK_JOURNAL_OK) {
                [self publish:nil count:0 payloadOffset:0 status:MoxiRecoveryReadOnly];
                return;
            }
            *(MoxiInkJournalRecord *)giantStorage = (MoxiInkJournalRecord){0, size, sequence};
            [self publish:giant count:1 payloadOffset:giantOffset status:MoxiRecoveryWaiting];
            return;
        }
        MoxiRecoveryStatus status = MoxiRecoveryWaiting;
        if (result == MOXI_INK_JOURNAL_EOF) {
            status = moxi_ink_journal_info(_journal).tail == MOXI_INK_JOURNAL_CLEAN ?
                MoxiRecoveryReady : MoxiRecoveryReadOnly;
        } else if (result != MOXI_INK_JOURNAL_OK) {
            status = MoxiRecoveryReadOnly;
        }
        for (uint32_t i = 0; i < count; ++i) {
            // Empty app commands are invalid. Preserve the preceding prefix just
            // as the object-per-record implementation does; expose none after it.
            if (!descriptors[i].bytes || descriptors[i].offset > total ||
                descriptors[i].bytes > total - descriptors[i].offset) {
                count = i;
                status = MoxiRecoveryReadOnly;
                break;
            }
        }
        // EOF and an invalid first command have no retained payload.
        if (!count) [self publish:nil count:0 payloadOffset:0 status:status];
        else [self publish:batch count:count payloadOffset:payloadOffset status:status];
    }
}

- (BOOL)canLeave {
    // Semantic recovery may stop before consuming the whole native batch.
    return !_pending && !_quota.failed && _state != MoxiRecoveryFailed && _state != MoxiRecoveryNoSpace;
}

- (int32_t)nextSize {
    if (_index < _count) {
        const MoxiInkJournalRecord *records = _batch.bytes;
        return (int32_t)records[_index].bytes;
    }
    if (_state == MoxiRecoveryReady && _pending) return MoxiRecoverySaving;
    return _state;
}

- (BOOL)consume:(void *)destination length:(int32_t)size {
    if (_index >= _count || !destination || size <= 0) return NO;
    const MoxiInkJournalRecord *records = _batch.bytes;
    MoxiInkJournalRecord record = records[_index];
    if (record.bytes != (uint32_t)size) return NO;
    memcpy(destination, (const unsigned char *)_batch.bytes + _payloadOffset + record.offset, record.bytes);
    ++_index;
    if (_index == _count) {
        _batch = nil;
        _index = _count = _payloadOffset = 0;
        if (_state == MoxiRecoveryWaiting) dispatch_async(_queue, ^{ [self readBatch]; });
    }
    return YES;
}

- (MoxiInkQuota)quota { return _quota; }
- (uint64_t)remainingBytes { return moxi_ink_quota_remaining(&_quota); }
- (MoxiInkCapacity)capacity { return moxi_ink_quota_capacity(&_quota, 8 * 1024 * 1024); }
- (MoxiInkAdmission)lastAdmission { return _lastAdmission; }
- (MoxiInkAdmission)checkPayloadBytes:(uint64_t)bytes records:(uint32_t)records {
    NSAssert(NSThread.isMainThread, @"Recovery admission runs on main");
    if (_quota.failed) return MIQ_FAILED;
    if (_state != MoxiRecoveryReady || _count) return MIQ_READ_ONLY;
    return moxi_ink_quota_check(&_quota, bytes, records);
}

- (MoxiInkAdmission)admissionForLength:(int32_t)size headerBytes:(int32_t)header {
    if (size <= 0 || (uint32_t)size > maxRecord || header < 0 || (uint32_t)header > maxRecord) return MIQ_INVALID;
    return [self checkPayloadBytes:(uint64_t)size + (uint64_t)header records:header ? 2 : 1];
}

- (BOOL)append:(const void *)bytes length:(int32_t)size {
    NSAssert(NSThread.isMainThread, @"Recovery admission runs on main");
    if (!bytes || size <= 0 || (uint32_t)size > maxRecord) {
        _lastAdmission = MIQ_INVALID;
        return NO;
    }
    _lastAdmission = [self checkPayloadBytes:(uint32_t)size records:1];
    if (_lastAdmission != MIQ_ACCEPTED) return NO;
    NSData *copy = [NSData dataWithBytes:bytes length:(NSUInteger)size];
    if (!copy) { _lastAdmission = MIQ_BUSY; return NO; }
    // Same synchronous main action: nothing can spend the checked reservation.
    _lastAdmission = moxi_ink_quota_reserve(&_quota, (uint32_t)size);
    if (_lastAdmission != MIQ_ACCEPTED) return NO;
    _pending += copy.length;
    dispatch_async(_queue, ^{
        if (self->_writeError == MOXI_INK_JOURNAL_OK)
            self->_writeError = moxi_ink_journal_append_limited(self->_journal,
                copy.bytes, (uint32_t)copy.length, self->_fileLimit);
        MoxiInkJournalResult outcome = self->_writeError;
        MoxiInkJournalInfo info = moxi_ink_journal_info(self->_journal);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_pending -= copy.length;
            int completed = moxi_ink_quota_complete(&self->_quota, (uint32_t)copy.length, outcome, info);
            NSAssert(completed, @"FIFO reservation completion mismatch");
            if (!completed) { self->_quota.failed = 1; self->_state = MoxiRecoveryFailed; }
            if (outcome != MOXI_INK_JOURNAL_OK) self->_state =
                outcome == MOXI_INK_JOURNAL_NO_SPACE ? MoxiRecoveryNoSpace : MoxiRecoveryFailed;
            if (!self->_pending || outcome != MOXI_INK_JOURNAL_OK) self->_refresh();
        });
    });
    return YES;
}

- (void)dealloc {
    if (_journal) moxi_ink_journal_close(_journal);
}
@end
