#ifndef OT_METADATA_H
#define OT_METADATA_H

#include <limits.h>
#include <stddef.h>
#include <math.h>

/* JSON IDs may be numbers or decimal strings. No signs, whitespace,
   fractions, overflow or partially parsed strings. */
static inline int ot_metadata_id(const char *text, size_t length, long long *out) {
    if (!text || !length || length > 19) return 0;
    long long value = 0;
    for (size_t i = 0; i < length; ++i) {
        if (text[i] < '0' || text[i] > '9') return 0;
        int digit = text[i] - '0';
        if (value > (LLONG_MAX - digit) / 10) return 0;
        value = value * 10 + digit;
    }
    if (!value) return 0;
    if (out) *out = value;
    return 1;
}

/* Upstream uses full_duration; some responses omit duration entirely.
   Do not replace a real (possibly shorter preview) duration. */
static inline double ot_metadata_display_duration(double duration, double full) {
    if (isfinite(duration) && duration > 0) return duration;
    return isfinite(full) && full > 0 ? full : 0;
}


#endif
