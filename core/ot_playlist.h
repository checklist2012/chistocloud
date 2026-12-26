#ifndef OT_PLAYLIST_H
#define OT_PLAYLIST_H

#include <stddef.h>
#include <stdint.h>

#define OT_PLAYLIST_BATCH_SIZE 50u
#define OT_PLAYLIST_MAX_ENTRIES 500u

/* Keep the metadata request bounded even if a playlist has hundreds of IDs. */
static inline size_t ot_playlist_batch_size(size_t count, size_t offset) {
    if (offset >= count) return 0;
    size_t remaining = count - offset;
    return remaining < OT_PLAYLIST_BATCH_SIZE ? remaining : OT_PLAYLIST_BATCH_SIZE;
}

/* The initial missing prefix is small so useful rows arrive earlier. */
static inline size_t ot_playlist_progressive_batch_size(size_t count, size_t offset) {
    size_t size = ot_playlist_batch_size(count, offset);
    return offset == 0 && size > 20u ? 20u : size;
}

/* Return true just once, when the final callback in a wave has arrived.
   Every callback, including errors, must be counted. */
static inline int ot_playlist_wave_finish(size_t *remaining) {
    if (remaining == NULL || *remaining == 0) return 0;
    --*remaining;
    return *remaining == 0;
}

/* The declared count can exceed the number of resolvable public entries. */
static inline size_t ot_playlist_expected_total(size_t loaded, long long declared) {
    if (declared <= 0) return loaded;
#if SIZE_MAX < UINT64_MAX
    if ((unsigned long long)declared > (unsigned long long)SIZE_MAX) return SIZE_MAX;
#endif
    size_t total = (size_t)declared;
    return total > loaded ? total : loaded;
}

static inline int ot_playlist_all_saved(size_t saved, size_t total, int error) {
    return !error && total != 0 && saved == total;
}
#endif
