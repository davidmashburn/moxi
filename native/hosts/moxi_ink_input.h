#ifndef MOXI_INK_INPUT_H
#define MOXI_INK_INPUT_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    MOXI_INK_BEGIN = 1,
    MOXI_INK_UPDATE = 2,
    MOXI_INK_END = 3,
    MOXI_INK_CANCEL = 4,
    MOXI_INK_PREDICTIONS_CLEAR = 5,
    MOXI_INK_ESTIMATE_UPDATE = 6
} MoxiInkPhase;

typedef enum {
    MOXI_INK_PENCIL = 1u << 0,
    MOXI_INK_PRESSURE = 1u << 1,
    MOXI_INK_TILT = 1u << 2,
    MOXI_INK_PREDICTED = 1u << 3,
    MOXI_INK_ESTIMATED = 1u << 4,
    MOXI_INK_INVERTED = 1u << 5
} MoxiInkFlags;

/* Plain C, synchronous main-thread delivery; sample memory lives for the call.
 * Coordinates are view points, timestamp is seconds since system startup,
 * pressure is normalized [0,1] (1 without pressure), angles are radians.
 * (pointer_id, sample_id) identifies an actual sample; estimate updates reuse it.
 * PREDICTIONS_CLEAR invalidates ALL predictions for this pointer, even with no
 * replacement points. Predicted IDs are transient and must never be committed.
 * END may repeat the last actual ID to close a stroke without adding a point.
 * Estimate corrections are bounded to the latest 128 pending active samples.
 */
typedef struct {
    uint64_t sample_id;
    double timestamp;
    uint32_t pointer_id;
    uint32_t phase;
    float x;
    float y;
    float pressure;
    float altitude;
    float azimuth;
    uint32_t flags;
} MoxiInkSample;

typedef void (*MoxiInkSampleFn)(void *context, const MoxiInkSample *sample);

/* Shared by UIKit delivery and deterministic replay: overlapping coalesced
 * batches must not append an already delivered actual point. The terminal
 * phase still closes a stroke when UIKit repeats its final timestamp. */
typedef struct {
    double last_timestamp;
    uint64_t last_sample_id;
} MoxiInkSequence;

static inline int moxi_ink_requested_fps(int enabled, int active_contacts, int maximum) {
    return enabled && active_contacts > 0 && maximum > 60 ? maximum : 60;
}

static inline int moxi_ink_sequence_accept(MoxiInkSequence *sequence,
    double timestamp, uint32_t phase, uint64_t *sample_id) {
    if (!(timestamp >= 0)) return 0;
    if (sequence->last_sample_id && timestamp <= sequence->last_timestamp) {
        if (phase != MOXI_INK_END && phase != MOXI_INK_CANCEL) return 0;
    } else {
        sequence->last_timestamp = timestamp;
        ++sequence->last_sample_id;
    }
    *sample_id = sequence->last_sample_id;
    return 1;
}

#ifdef __cplusplus
}
#endif
#endif
