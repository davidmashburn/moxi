#include "moxi_ink_quota.h"
#include <string.h>

void moxi_ink_quota_init(MoxiInkQuota *q, MoxiInkJournalInfo i, uint64_t file_limit,
                         uint64_t payload_limit, uint32_t record_limit, uint32_t max_record) {
    memset(q, 0, sizeof(*q));
    q->durable_bytes = i.valid_bytes;
    q->file_bytes = i.file_bytes;
    q->file_limit = file_limit;
    q->payload_limit = payload_limit;
    q->record_limit = record_limit;
    q->max_record = max_record;
    q->tail = i.tail;
}
uint64_t moxi_ink_quota_remaining(const MoxiInkQuota *q) {
    if (!q || q->failed || q->tail != MOXI_INK_JOURNAL_CLEAN || q->durable_bytes > q->file_limit || q->pending_wire > q->file_limit - q->durable_bytes)
        return 0;
    return q->file_limit - q->durable_bytes - q->pending_wire;
}
MoxiInkAdmission moxi_ink_quota_check(const MoxiInkQuota *q, uint64_t payload, uint32_t records) {
    if (!q || !records || payload < records || payload > UINT64_MAX - (uint64_t)records * moxi_ink_journal_record_bytes(0))
        return MIQ_INVALID; /* application commands cannot be empty */
    if (q->failed) return MIQ_FAILED;
    if (q->tail != MOXI_INK_JOURNAL_CLEAN) return MIQ_READ_ONLY;
    if (payload + (uint64_t)records * moxi_ink_journal_record_bytes(0) > moxi_ink_quota_remaining(q)) return MIQ_LIMIT;
    if (q->pending_payload > q->payload_limit || payload > q->payload_limit - q->pending_payload ||
        q->pending_records > q->record_limit || records > q->record_limit - q->pending_records)
        return MIQ_BUSY;
    return MIQ_ACCEPTED;
}
MoxiInkAdmission moxi_ink_quota_reserve(MoxiInkQuota *q, uint32_t payload) {
    if (!q || !payload || payload > q->max_record) return MIQ_INVALID;
    MoxiInkAdmission r = moxi_ink_quota_check(q, payload, 1);
    if (r == MIQ_ACCEPTED) {
        q->pending_payload += payload;
        q->pending_wire += moxi_ink_journal_record_bytes(payload);
        ++q->pending_records;
    }
    return r;
}
int moxi_ink_quota_complete(MoxiInkQuota *q, uint32_t payload, MoxiInkJournalResult result,
                           MoxiInkJournalInfo i) {
    uint64_t wire = moxi_ink_journal_record_bytes(payload);
    if (!q || !q->pending_records || q->pending_payload < payload || q->pending_wire < wire)
        return 0;
    q->pending_payload -= payload;
    q->pending_wire -= wire;
    --q->pending_records;
    q->durable_bytes = i.valid_bytes;
    q->file_bytes = i.file_bytes;
    q->tail = i.tail;
    q->write_result = result;
    if (result != MOXI_INK_JOURNAL_OK) q->failed = 1;
    return 1;
}
MoxiInkCapacity moxi_ink_quota_capacity(const MoxiInkQuota *q, uint64_t warning_bytes) {
    if (!q || q->failed) return MIQ_UNSAVED;
    if (q->tail != MOXI_INK_JOURNAL_CLEAN) return MIQ_DAMAGED;
    uint64_t remaining = moxi_ink_quota_remaining(q);
    if (remaining < moxi_ink_journal_record_bytes(1)) return MIQ_FULL;
    return remaining <= warning_bytes ? MIQ_LOW : MIQ_NORMAL;
}
