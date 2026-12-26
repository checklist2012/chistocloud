#include "ot_playlist.h"
#include <assert.h>

int main(void) {
    assert(ot_playlist_batch_size(0, 0) == 0);
    assert(ot_playlist_batch_size(4, 0) == 4);
    assert(ot_playlist_batch_size(31, 0) == 31);
    assert(ot_playlist_batch_size(51, 0) == 50);
    assert(ot_playlist_batch_size(51, 50) == 1);
    assert(ot_playlist_batch_size(31, 30) == 1);
    assert(ot_playlist_batch_size(31, 31) == 0);
    assert(ot_playlist_batch_size(31, 100) == 0);
    size_t offset = 0, batches = 0;
    while (offset < OT_PLAYLIST_MAX_ENTRIES) {
        size_t count = ot_playlist_batch_size(OT_PLAYLIST_MAX_ENTRIES, offset);
        assert(count > 0 && count <= 50);
        offset += count;
        ++batches;
    }
    assert(offset == 500 && batches == 10);
    assert(ot_playlist_progressive_batch_size(0, 0) == 0);
    assert(ot_playlist_progressive_batch_size(500, 0) == 20);
    assert(ot_playlist_progressive_batch_size(500, 20) == 50);
    assert(ot_playlist_progressive_batch_size(23, 20) == 3);
    size_t wave = 3;
    assert(!ot_playlist_wave_finish(&wave)); /* first callback failed */
    assert(!ot_playlist_wave_finish(&wave)); /* another completed */
    assert(ot_playlist_wave_finish(&wave));  /* final callback completes the wave */
    assert(!ot_playlist_wave_finish(&wave)); /* never completes twice */
    assert(ot_playlist_expected_total(4, 17) == 17);
    assert(ot_playlist_expected_total(17, 4) == 17);
    assert(ot_playlist_expected_total(4, -1) == 4);
    assert(ot_playlist_all_saved(17, 17, 0));
    assert(!ot_playlist_all_saved(4, 17, 0));
    assert(!ot_playlist_all_saved(17, 17, 1));
    assert(!ot_playlist_all_saved(0, 0, 0));
    return 0;
}
