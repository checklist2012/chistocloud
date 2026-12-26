#ifndef OT_READ_AHEAD_H
#define OT_READ_AHEAD_H

#include <stddef.h>

/* segments arrive in order, and a seek discards both the current and next segment */
typedef struct {
    size_t current;
    size_t next;
} ot_read_ahead;

static inline void ot_read_ahead_reset(ot_read_ahead *buffer) {
    buffer->current = 0;
    buffer->next = 0;
}

static inline int ot_read_ahead_append(ot_read_ahead *buffer, size_t packets) {
    if (!packets || buffer->next) return 0;
    if (buffer->current) buffer->next = packets;
    else buffer->current = packets;
    return 1;
}

/* a completed segment opens one slot for the next fetch */
static inline int ot_read_ahead_consume(ot_read_ahead *buffer) {
    if (!buffer->current || --buffer->current) return 0;
    buffer->current = buffer->next;
    buffer->next = 0;
    return 1;
}

#endif
