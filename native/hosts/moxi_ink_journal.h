#ifndef MOXI_INK_JOURNAL_H
#define MOXI_INK_JOURNAL_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MoxiInkJournal MoxiInkJournal;

typedef enum {
    MOXI_INK_JOURNAL_OK = 0,
    MOXI_INK_JOURNAL_EOF = 1,
    MOXI_INK_JOURNAL_INVALID = -1,
    MOXI_INK_JOURNAL_IO = -2,
    MOXI_INK_JOURNAL_LOCKED = -3,
    MOXI_INK_JOURNAL_NO_SPACE = -4,
    MOXI_INK_JOURNAL_BAD_HEADER = -5,
    MOXI_INK_JOURNAL_TOO_LARGE = -6,
    MOXI_INK_JOURNAL_BUFFER_SMALL = -7,
    MOXI_INK_JOURNAL_RECOVERY_REQUIRED = -8,
    MOXI_INK_JOURNAL_NO_MEMORY = -9,
    MOXI_INK_JOURNAL_FILE_LIMIT = -10
} MoxiInkJournalResult;

typedef enum {
    MOXI_INK_JOURNAL_CLEAN = 0,
    MOXI_INK_JOURNAL_TRUNCATED = 1,
    MOXI_INK_JOURNAL_CORRUPT = 2,
    MOXI_INK_JOURNAL_UNCERTAIN = 3
} MoxiInkJournalTail;

typedef struct {
    uint64_t record_count;
    uint64_t valid_bytes;
    uint64_t file_bytes;
    uint64_t bytes_written;
    uint64_t sync_count;
    uint32_t tail;
    int32_t system_error;
} MoxiInkJournalInfo;

/* Local regular file only, no symlink following. Advisory exclusive writer lock
 * lasts until close, including replay. Serialize a handle on the caller's queue.
 * max_record_bytes must be 1..16MiB. Header is initialized+fsynced when empty.
 * Existing data is scanned with fixed64KiB read-ahead, 8KiB CRC32
 * tables per handle and 4KiB scan scratch. A damaged record tail returns
 * OK with info.tail set and exposes only the verified prefix; append is blocked.
 * Wrong/truncated file headers return BAD_HEADER without rewriting the file.
 * No repair/truncate operation is provided. Replay into a NEW path to recover.
 * First opaque payload may contain the app's document header/version.
 */
MoxiInkJournalResult moxi_ink_journal_open(const char *path, uint32_t max_record_bytes,
    MoxiInkJournal **out);
MoxiInkJournalInfo moxi_ink_journal_info(const MoxiInkJournal *journal);
/* Appends one opaque record and fsyncs. Empty payloads are permitted. Success
 * means fsync completed, not a guarantee against every power/storage failure.
 * Partial writes and sync failures preserve bytes and block subsequent appends.
 * A failed sync may leave a complete record visible on reopening; put stable
 * mark IDs in opaque payloads so the app can deduplicate a retry. File creation
 * does not sync its parent directory; namespace/power-loss durability is a
 * separate caller policy. CRC32 detects accidental damage, not malicious edits.
 * ENOSPC/EDQUOT are NO_SPACE; system_error preserves errno. No callbacks/threads.
 */
MoxiInkJournalResult moxi_ink_journal_append(MoxiInkJournal *journal,
    const void *payload, uint32_t bytes);
/* Exact framing cost; no allocation or I/O. File header is already in info. */
uint64_t moxi_ink_journal_record_bytes(uint32_t payload_bytes);
/* Same append/fsync semantics. Policy rejection performs no write, preserves a
 * clean writable handle and returns FILE_LIMIT, separate from ENOSPC/EDQUOT. */
MoxiInkJournalResult moxi_ink_journal_append_limited(MoxiInkJournal *journal,
    const void *payload, uint32_t bytes, uint64_t max_file_bytes);
/* Only for a private, unpublished file that was empty at open. Use staged
 * appends exclusively on this handle. Each success accepts a bounded frame
 * without fsync. The caller must discard the stage on ANY error or cancellation.
 * Never use this for edits to a visible drawing. */
MoxiInkJournalResult moxi_ink_journal_stage_append(MoxiInkJournal *journal,
    const void *payload, uint32_t bytes, uint64_t max_file_bytes);
/* Call exactly once before publishing a fresh file. Syncs all staged records
 * and seals the writer. Also accepts a new blank file or one written entirely
 * with immediate appends, which are already synced. A staged error is sticky.
 * Close alone never completes a stage. Rename and directory sync belong to
 * the caller. Reopen the published file before editing it. */
MoxiInkJournalResult moxi_ink_journal_prepare_publication(MoxiInkJournal *journal);
void moxi_ink_journal_rewind(MoxiInkJournal *journal);
/* BUFFER_SMALL sets required bytes without advancing. EOF follows valid prefix,
 * including when a damaged tail remains. Sequence IDs are 1-based. */
MoxiInkJournalResult moxi_ink_journal_read(MoxiInkJournal *journal, void *buffer,
    uint32_t capacity, uint32_t *bytes, uint64_t *sequence);
typedef struct {
    uint32_t offset;
    uint32_t bytes;
    uint64_t sequence;
} MoxiInkJournalRecord;
/* Validates a sequential batch into caller-owned storage without per-record
 * allocation. Payload capacity is strict; an oversized first record returns
 * BUFFER_SMALL with required bytes and count=0, without advancing. Retry it
 * through read() or a larger batch buffer. An empty record consumes one slot.
 * OK may precede EOF when a payload/record limit is reached. On a damaged record,
 * count/bytes retain only the verified preceding records; inspect the result and
 * info.tail. File changes during a call discard that entire batch and set
 * UNCERTAIN; read-ahead is discarded before every batch and size/mtime/ctime
 * are checked before and after it. Cooperating writers remain excluded by the lifetime flock. Metadata
 * stamps and CRCs do not defend against malicious concurrent storage changes.
 * No callbacks, threads, dynamic allocations or document-size metadata.
 */
MoxiInkJournalResult moxi_ink_journal_read_batch(MoxiInkJournal *journal, void *buffer,
    uint32_t capacity, MoxiInkJournalRecord *records, uint32_t record_capacity,
    uint32_t *count, uint32_t *bytes);
void moxi_ink_journal_close(MoxiInkJournal *journal);

#ifdef MOXI_INK_JOURNAL_TESTING
/* Deterministic faults, compiled only into isolated test builds. Negative write
 * budget disables injection; otherwise fail after that many written bytes. */
/* Runs once immediately before final batch metadata validation. */
void moxi_ink_journal_test_after_read(MoxiInkJournal *journal, void (*hook)(void *), void *context);
void moxi_ink_journal_test_fault(MoxiInkJournal *journal, int64_t write_budget,
    int error_number, int fail_sync);
#endif

#ifdef __cplusplus
}
#endif
#endif
