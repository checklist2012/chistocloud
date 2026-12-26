#include "ot_queue.h"

#include <string.h>

/* splitmix64 keeps shuffle deterministic from the per-queue seed */
static uint64_t queue_random(ot_queue_t *q) {
    uint64_t z;
    q->rng += 0x9e3779b97f4a7c15ULL;
    z = q->rng;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static ot_queue_status_t queue_insert_at(ot_queue_t *q, size_t position, ot_queue_id_t id) {
    size_t i;

    if (q->count >= q->capacity) return OT_QUEUE_ERR_CAPACITY;
    if (!q->shuffle) {
        for (i = q->count; i > position; --i) q->items[i] = q->items[i - 1];
        q->items[position] = id;
        for (i = 0; i <= q->count; ++i) q->order[i] = (uint16_t)i;
    } else {
        q->items[q->count] = id;
        for (i = q->count; i > position; --i) q->order[i] = q->order[i - 1];
        q->order[position] = (uint16_t)q->count;
    }
    if (q->count > 0 && position <= q->current) ++q->current;
    ++q->count;
    return OT_QUEUE_OK;
}

static ot_queue_status_t queue_step(ot_queue_t *q, int direction, int honor_one) {
    if (!q) return OT_QUEUE_ERR_ARG;
    if (q->count == 0) return OT_QUEUE_ERR_EMPTY;
    if (honor_one && q->repeat == OT_QUEUE_REPEAT_ONE) return OT_QUEUE_OK;
    if (direction > 0) {
        if (q->current + 1 < q->count) {
            ++q->current;
            return OT_QUEUE_OK;
        }
        if (q->repeat == OT_QUEUE_REPEAT_LIST) {
            q->current = 0;
            return OT_QUEUE_OK;
        }
        return OT_QUEUE_ERR_END;
    }
    if (q->current > 0) {
        --q->current;
        return OT_QUEUE_OK;
    }
    if (q->repeat == OT_QUEUE_REPEAT_LIST) {
        q->current = q->count - 1;
        return OT_QUEUE_OK;
    }
    return OT_QUEUE_ERR_START;
}

ot_queue_status_t ot_queue_init(ot_queue_t *q, size_t capacity) {
    if (!q) return OT_QUEUE_ERR_ARG;
    memset(q, 0, sizeof *q);
    if (capacity > OT_QUEUE_LIMIT) return OT_QUEUE_ERR_LIMIT;
    q->capacity = capacity;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_set_list(ot_queue_t *q, const ot_queue_id_t *ids, size_t count,
                                    size_t current) {
    size_t i;
    if (!q) return OT_QUEUE_ERR_ARG;
    if (count > 0 && !ids) return OT_QUEUE_ERR_ARG;
    if (count > q->capacity) return OT_QUEUE_ERR_CAPACITY;
    if (count == 0) {
        if (current != 0) return OT_QUEUE_ERR_INDEX;
    } else if (current >= count) {
        return OT_QUEUE_ERR_INDEX;
    }
    memset(q->items, 0, sizeof q->items);
    memset(q->order, 0, sizeof q->order);
    for (i = 0; i < count; ++i) {
        q->items[i] = ids[i];
        q->order[i] = (uint16_t)i;
    }
    q->count = count;
    q->current = current;
    q->shuffle = 0;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_current(const ot_queue_t *q, ot_queue_id_t *id, size_t *index) {
    if (id) *id = 0;
    if (index) *index = 0;
    if (!q) return OT_QUEUE_ERR_ARG;
    if (q->count == 0) return OT_QUEUE_ERR_EMPTY;
    if (id) *id = q->items[q->order[q->current]];
    if (index) *index = q->current;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_at(const ot_queue_t *q, size_t position, ot_queue_id_t *id) {
    if (id) *id = 0;
    if (!q || !id) return OT_QUEUE_ERR_ARG;
    if (q->count == 0) return OT_QUEUE_ERR_EMPTY;
    if (position >= q->count) return OT_QUEUE_ERR_INDEX;
    *id = q->items[q->order[position]];
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_set_current(ot_queue_t *q, size_t index) {
    if (!q) return OT_QUEUE_ERR_ARG;
    if (q->count == 0) return OT_QUEUE_ERR_EMPTY;
    if (index >= q->count) return OT_QUEUE_ERR_INDEX;
    q->current = index;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_set_repeat(ot_queue_t *q, ot_queue_repeat_t mode) {
    if (!q) return OT_QUEUE_ERR_ARG;
    if (mode != OT_QUEUE_REPEAT_OFF && mode != OT_QUEUE_REPEAT_LIST &&
        mode != OT_QUEUE_REPEAT_ONE)
        return OT_QUEUE_ERR_MODE;
    q->repeat = mode;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_set_shuffle(ot_queue_t *q, int on) {
    int want;
    if (!q) return OT_QUEUE_ERR_ARG;
    want = on != 0;
    if (want == (q->shuffle != 0)) return OT_QUEUE_OK;
    if (!want) {
        if (q->count > 0) {
            size_t current_item = q->order[q->current];
            size_t i;
            for (i = 0; i < q->count; ++i) q->order[i] = (uint16_t)i;
            q->current = current_item;
        } else {
            q->current = 0;
        }
        q->shuffle = 0;
        return OT_QUEUE_OK;
    }
    if (q->count > 1) {
        size_t start = q->current + 1;
        size_t i;
        for (i = q->count; i > start + 1; --i) {
            size_t j = start + (size_t)(queue_random(q) % (uint64_t)(i - start));
            uint16_t tmp = q->order[i - 1];
            q->order[i - 1] = q->order[j];
            q->order[j] = tmp;
        }
    }
    q->shuffle = 1;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_set_seed(ot_queue_t *q, uint64_t seed) {
    if (!q) return OT_QUEUE_ERR_ARG;
    q->rng = seed;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_next(ot_queue_t *q) {
    return queue_step(q, 1, 1);
}

ot_queue_status_t ot_queue_previous(ot_queue_t *q) {
    return queue_step(q, -1, 1);
}

int ot_queue_needs_page(const ot_queue_t *q) {
    return q && q->count && q->count < q->capacity && q->count - q->current <= 3;
}

int ot_queue_has_next_track(const ot_queue_t *q) {
    return q && q->count > 1 && (q->current + 1 < q->count || q->repeat == OT_QUEUE_REPEAT_LIST);
}

ot_queue_status_t ot_queue_skip_next(ot_queue_t *q) {
    return queue_step(q, 1, 0);
}

ot_queue_status_t ot_queue_skip_previous(ot_queue_t *q) {
    return queue_step(q, -1, 0);
}

ot_queue_status_t ot_queue_append(ot_queue_t *q, ot_queue_id_t id) {
    if (!q) return OT_QUEUE_ERR_ARG;
    return queue_insert_at(q, q->count, id);
}

ot_queue_status_t ot_queue_insert(ot_queue_t *q, size_t position, ot_queue_id_t id) {
    if (!q) return OT_QUEUE_ERR_ARG;
    if (position > q->count) return OT_QUEUE_ERR_INDEX;
    return queue_insert_at(q, position, id);
}

ot_queue_status_t ot_queue_remove(ot_queue_t *q, size_t position) {
    size_t removed_item;
    size_t new_count;
    size_t i;

    if (!q) return OT_QUEUE_ERR_ARG;
    if (q->count == 0) return OT_QUEUE_ERR_EMPTY;
    if (position >= q->count) return OT_QUEUE_ERR_INDEX;
    removed_item = q->order[position];
    new_count = q->count - 1;
    for (i = removed_item; i + 1 < q->count; ++i) q->items[i] = q->items[i + 1];
    for (i = position; i + 1 < q->count; ++i) q->order[i] = q->order[i + 1];
    for (i = 0; i < new_count; ++i) {
        if (q->order[i] > removed_item) --q->order[i];
    }
    if (new_count == 0) {
        q->current = 0;
    } else if (position < q->current) {
        --q->current;
    } else if (position == q->current && q->current >= new_count) {
        q->current = new_count - 1;
    }
    q->count = new_count;
    q->items[new_count] = 0;
    q->order[new_count] = 0;
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_move(ot_queue_t *q, size_t from, size_t to) {
    size_t i;
    if (!q) return OT_QUEUE_ERR_ARG;
    if (q->count == 0) return OT_QUEUE_ERR_EMPTY;
    if (from >= q->count || to >= q->count) return OT_QUEUE_ERR_INDEX;
    if (from == to) return OT_QUEUE_OK;

    if (q->shuffle) {
        size_t current_item = q->order[q->current];
        uint16_t moved = q->order[from];
        if (from < to) {
            for (i = from; i < to; ++i) q->order[i] = q->order[i + 1];
        } else {
            for (i = from; i > to; --i) q->order[i] = q->order[i - 1];
        }
        q->order[to] = moved;
        for (i = 0; i < q->count; ++i) {
            if (q->order[i] == current_item) {
                q->current = i;
                break;
            }
        }
    } else {
        ot_queue_id_t moved = q->items[from];
        size_t old_current = q->current;
        if (from < to) {
            for (i = from; i < to; ++i) q->items[i] = q->items[i + 1];
        } else {
            for (i = from; i > to; --i) q->items[i] = q->items[i - 1];
        }
        q->items[to] = moved;
        if (old_current == from) {
            q->current = to;
        } else if (from < to && old_current > from && old_current <= to) {
            --q->current;
        } else if (from > to && old_current >= to && old_current < from) {
            ++q->current;
        }
    }
    return OT_QUEUE_OK;
}

ot_queue_status_t ot_queue_clear(ot_queue_t *q) {
    if (!q) return OT_QUEUE_ERR_ARG;
    memset(q->items, 0, sizeof q->items);
    memset(q->order, 0, sizeof q->order);
    q->count = 0;
    q->current = 0;
    q->shuffle = 0;
    return OT_QUEUE_OK;
}
