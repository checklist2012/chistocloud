#include "ot_read_ahead.h"
#include <assert.h>

int main(void) {
    ot_read_ahead buffer = {0};
    assert(!ot_read_ahead_consume(&buffer));
    assert(!ot_read_ahead_append(&buffer, 0));
    for (size_t i = 0; i < 100; i++) {
        assert(ot_read_ahead_append(&buffer, 431));
        assert(ot_read_ahead_append(&buffer, 430));
        assert(!ot_read_ahead_append(&buffer, 1));
        assert(!ot_read_ahead_consume(&buffer));
        ot_read_ahead_reset(&buffer);
        assert(!buffer.current && !buffer.next);
        assert(ot_read_ahead_append(&buffer, 1));
        assert(ot_read_ahead_append(&buffer, 2));
        assert(ot_read_ahead_consume(&buffer));
        assert(buffer.current == 2 && !buffer.next);
        assert(!ot_read_ahead_consume(&buffer));
        assert(ot_read_ahead_consume(&buffer));
        assert(!buffer.current);
    }
    return 0;
}
