#ifndef OT_DOWNLOAD_H
#define OT_DOWNLOAD_H

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <math.h>

/* Download permission checks were removed intentionally. The server-side
   download resolver and the public audio interface enforce access; this core
   only validates the resulting file (duration, container, size). */

/* Reject snippets/truncated files rather than labeling them as complete. */
static inline int ot_download_duration_ok(double expected, double actual) {
    if (!isfinite(actual) || actual <= 0) return 0;
    if (!isfinite(expected) || expected <= 0) return 1;
    double tolerance = expected * 0.05;
    if (tolerance < 2.0) tolerance = 2.0;
    if (tolerance > 10.0) tolerance = 10.0;
    return actual + tolerance >= expected;
}

/* the original upload can arrive as application/octet-stream without a filename */
static inline const char *ot_download_extension(const uint8_t *bytes, size_t length) {
    if (!bytes || length < 12) return NULL;
    if (!memcmp(bytes, "RIFF", 4) && !memcmp(bytes + 8, "WAVE", 4)) return "wav";
    if (!memcmp(bytes, "FORM", 4) && !memcmp(bytes + 8, "AIFF", 4)) return "aiff";
    if (!memcmp(bytes, "fLaC", 4)) return "flac";
    if (!memcmp(bytes + 4, "ftyp", 4)) return "m4a";
    if (!memcmp(bytes, "ID3", 3)) return "mp3";
    if (bytes[0] == 0xff && (bytes[1] & 0xf6) == 0xf0) return "aac";
    if (bytes[0] == 0xff && (bytes[1] & 0xe6) == 0xe2) return "mp3";
    return NULL;
}

#endif
