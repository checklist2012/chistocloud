#include "ot_collection.h"

#include <assert.h>

int main(void) {
    const unsigned char empty[] = "{}";
    const unsigned char denied[] = "{\"error\":\"denied\"}";
    assert(ot_collection_should_retry(1, 403, empty, 2));
    assert(!ot_collection_should_retry(0, 403, empty, 2));
    assert(!ot_collection_should_retry(1, 403, denied, sizeof(denied) - 1));
    assert(!ot_collection_should_retry(1, 403, empty, 1));
    assert(!ot_collection_should_retry(1, 403, NULL, 0));
    assert(!ot_collection_should_retry(1, 401, empty, 2));
    assert(!ot_collection_should_retry(1, 429, empty, 2));
    assert(!ot_collection_should_retry(1, 200, empty, 2));
    assert(ot_history_use_public_route(403, 0));
    assert(ot_history_use_public_route(404, 0));
    assert(ot_history_use_public_route(410, 0));
    assert(!ot_history_use_public_route(0, 0));
    assert(!ot_history_use_public_route(200, 0));
    assert(!ot_history_use_public_route(401, 0));
    assert(!ot_history_use_public_route(429, 0));
    assert(!ot_history_use_public_route(503, 0));
    assert(ot_history_use_public_route(200, 1));
    assert(!ot_history_use_public_route(401, 1));
    assert(!ot_history_use_public_route(429, 1));
    assert(ot_library_matches(OT_LIBRARY_PLAYLISTS, 0, 0));
    assert(!ot_library_matches(OT_LIBRARY_PLAYLISTS, 0, 1));
    assert(ot_library_matches(OT_LIBRARY_ALBUMS, 0, 1));
    assert(!ot_library_matches(OT_LIBRARY_ALBUMS, 1, 0));
    assert(!ot_library_matches(OT_LIBRARY_PLAYLISTS, 1, 0));
    assert(ot_library_matches(OT_LIBRARY_STATIONS, 1, 0));
    assert(!ot_library_matches(OT_LIBRARY_STATIONS, 0, 0));
    assert(ot_library_skip_page(0, 1, 0));
    assert(!ot_library_skip_page(1, 1, 0));
    assert(!ot_library_skip_page(0, 0, 0));
    assert(!ot_library_skip_page(0, 1, 20));
    return 0;
}
