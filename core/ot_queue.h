#ifndef OT_QUEUE_H
#define OT_QUEUE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define OT_QUEUE_LIMIT 512u

typedef int64_t ot_queue_id_t;

typedef enum {
    OT_QUEUE_OK = 0,
    OT_QUEUE_ERR_ARG,
    OT_QUEUE_ERR_LIMIT,
    OT_QUEUE_ERR_CAPACITY,
    OT_QUEUE_ERR_INDEX,
    OT_QUEUE_ERR_EMPTY,
    OT_QUEUE_ERR_END,
    OT_QUEUE_ERR_START,
    OT_QUEUE_ERR_MODE
} ot_queue_status_t;

typedef enum {
    OT_QUEUE_REPEAT_OFF = 0,
    OT_QUEUE_REPEAT_LIST,
    OT_QUEUE_REPEAT_ONE
} ot_queue_repeat_t;

/* items and order are readable, but only the functions below keep the permutation and current index valid. order maps playback positions to items and is the identity while shuffle is off */
typedef struct {
    ot_queue_id_t items[OT_QUEUE_LIMIT];
    uint16_t order[OT_QUEUE_LIMIT];
    size_t count;
    size_t capacity;
    size_t current;
    uint64_t rng;
    ot_queue_repeat_t repeat;
    int shuffle;
} ot_queue_t;

/* capacity may be 0 and may not exceed OT_QUEUE_LIMIT; the queue is unusable until this returns OK */
ot_queue_status_t ot_queue_init(ot_queue_t *q, size_t capacity);

/* replace the original list and restore identity playback order. shuffle is turned off, repeat, capacity and the rng sequence stay. current indexes the new list */
ot_queue_status_t ot_queue_set_list(ot_queue_t *q, const ot_queue_id_t *ids, size_t count,
                                    size_t current);

/* id and index are optional outputs. index is the current position in playback order, not in the original list */
ot_queue_status_t ot_queue_current(const ot_queue_t *q, ot_queue_id_t *id, size_t *index);

/* id at a playback position */
ot_queue_status_t ot_queue_at(const ot_queue_t *q, size_t position, ot_queue_id_t *id);

/* current is a playback position */
ot_queue_status_t ot_queue_set_current(ot_queue_t *q, size_t index);

ot_queue_status_t ot_queue_set_repeat(ot_queue_t *q, ot_queue_repeat_t mode);

/* enabling shuffles only the positions after current and keeps the current track at its index. disabling restores the original order and keeps the current track selected, so its index can move */
ot_queue_status_t ot_queue_set_shuffle(ot_queue_t *q, int on);

/* seed the shuffle sequence. state is per queue, so queues with the same seed and the same calls shuffle alike */
ot_queue_status_t ot_queue_set_seed(ot_queue_t *q, uint64_t seed);

/* next and previous follow playback order and honor the repeat mode. repeat one leaves the current track selected and returns OK, so a finished track restarts. repeat list wraps, repeat off returns END or START */
ot_queue_status_t ot_queue_next(ot_queue_t *q);
ot_queue_status_t ot_queue_previous(ot_queue_t *q);

int ot_queue_needs_page(const ot_queue_t *q);

/* repeating a single entry does not offer a different track */
int ot_queue_has_next_track(const ot_queue_t *q);

/* manual skips follow playback order like next and previous, but ignore repeat one; repeat list still wraps and repeat off still stops at the ends */
ot_queue_status_t ot_queue_skip_next(ot_queue_t *q);
ot_queue_status_t ot_queue_skip_previous(ot_queue_t *q);

/* append and insert use playback positions. a new id is placed at that playback position and at the end of the original list; with shuffle off those are the same place. the selected track stays selected */
ot_queue_status_t ot_queue_append(ot_queue_t *q, ot_queue_id_t id);
ot_queue_status_t ot_queue_insert(ot_queue_t *q, size_t position, ot_queue_id_t id);

/* remove takes a playback position. removing the current track selects the next track in playback order, or the previous one when the last track was current */
ot_queue_status_t ot_queue_remove(ot_queue_t *q, size_t position);

/* move takes playback positions. with shuffle off it also moves the original list, with shuffle on it only reorders playback and the original list stays for when shuffle is turned off. the selected track stays selected */
ot_queue_status_t ot_queue_move(ot_queue_t *q, size_t from, size_t to);

/* remove every id, keep capacity and repeat, turn shuffle off */
ot_queue_status_t ot_queue_clear(ot_queue_t *q);

#ifdef __cplusplus
}
#endif

#endif
