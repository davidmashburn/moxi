#ifndef MOXI_INK_QUOTA_H
#define MOXI_INK_QUOTA_H
#include "moxi_ink_journal.h"
#ifdef __cplusplus
extern "C" {
#endif
/* Main/UI-queue accounting only: no threads, payloads, filesystem calls or
 * inferred durability. Native writer stays exclusively on its serial queue. */
typedef enum {
    MIQ_NOT_CHECKED = 0,
    MIQ_ACCEPTED = 1,
    MIQ_INVALID = -1,
    MIQ_LIMIT = -2,
    MIQ_BUSY = -3,
    MIQ_READ_ONLY = -4,
    MIQ_FAILED = -5
} MoxiInkAdmission;
typedef enum { MIQ_NORMAL, MIQ_LOW, MIQ_FULL, MIQ_DAMAGED, MIQ_UNSAVED } MoxiInkCapacity;
typedef struct {
    uint64_t durable_bytes, file_bytes, pending_wire, pending_payload;
    uint64_t file_limit, payload_limit;
    uint32_t pending_records, record_limit, max_record, tail, failed;
    int32_t write_result;
} MoxiInkQuota;
void moxi_ink_quota_init(MoxiInkQuota *, MoxiInkJournalInfo, uint64_t file_limit,
                         uint64_t payload_limit, uint32_t record_limit, uint32_t max_record);
/* A non-reserving preflight for a single synchronous main-queue action. Caller
 * must know EXACT total payload and frame count, then enqueue without yielding.
 * This does not validate command semantics or make multiple appends atomic. */
MoxiInkAdmission moxi_ink_quota_check(const MoxiInkQuota *, uint64_t payload, uint32_t records);
MoxiInkAdmission moxi_ink_quota_reserve(MoxiInkQuota *, uint32_t payload);
/* Apply FIFO completion on main after fsync outcome, with info captured by the
 * worker immediately after that operation (not a later mutable shared snapshot).
 * Failed/uncertain admitted writes are sticky; freeing their memory is not save. */
int moxi_ink_quota_complete(MoxiInkQuota *, uint32_t payload, MoxiInkJournalResult,
                           MoxiInkJournalInfo);
/* Zero while damaged/failed: no usable append capacity until a new clean copy. */
uint64_t moxi_ink_quota_remaining(const MoxiInkQuota *);
MoxiInkCapacity moxi_ink_quota_capacity(const MoxiInkQuota *, uint64_t warning_bytes);
#ifdef __cplusplus
}
#endif
#endif
