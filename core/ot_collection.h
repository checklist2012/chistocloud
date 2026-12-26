#ifndef OT_COLLECTION_H
#define OT_COLLECTION_H

#include <stddef.h>

/* api-v2 sometimes returns an empty 403 object before serving the same collection */
static inline int ot_collection_should_retry(int first_attempt, long status, const unsigned char *body, size_t length) {
    return first_attempt && status == 403 && length == 2 && body && body[0] == '{' && body[1] == '}';
}

/* the web collection can be empty even when the account has recent plays */
static inline int ot_history_use_public_route(long status, int empty_response) {
    return (status == 200 && empty_response) || status == 403 || status == 404 || status == 410;
}

typedef enum {
    OT_LIBRARY_PLAYLISTS,
    OT_LIBRARY_ALBUMS,
    OT_LIBRARY_STATIONS
} ot_library_section;

static inline int ot_library_matches(ot_library_section section, int system_playlist, int album) {
    if (system_playlist) return section == OT_LIBRARY_STATIONS;
    return section == (album ? OT_LIBRARY_ALBUMS : OT_LIBRARY_PLAYLISTS);
}

/* a page of the mixed library can contain only entries from another section */
static inline int ot_library_skip_page(size_t matches, int has_next, unsigned skipped) {
    return !matches && has_next && skipped < 20;
}

#endif
