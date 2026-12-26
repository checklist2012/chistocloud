#ifndef OT_SEARCH_FIELD_H
#define OT_SEARCH_FIELD_H

#include <math.h>
#include <stddef.h>

static inline double ot_search_text_width(double width, double icon, int editing) {
    return fmax(0, width - icon - (editing ? 30 : 8));
}

static inline int ot_search_hint_visible(size_t hint_length, size_t text_length) {
    return hint_length && !text_length;
}

static inline double ot_search_scope_padding(double width, double titles) {
    /* reserve two 16pt margins and two 8pt gaps before sharing space across three buttons */
    return fmin(16, fmax(0, floor((width - titles - 48) / 6)));
}

#endif
