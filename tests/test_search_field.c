#include "ot_search_field.h"
#include <assert.h>

int main(void) {
    assert(ot_search_text_width(254, 36, 0) == 210);
    assert(ot_search_text_width(254, 36, 1) == 188);
    assert(ot_search_text_width(0, 36, 1) == 0);
    assert(!ot_search_hint_visible(0, 0));
    assert(ot_search_hint_visible(17, 0));
    assert(!ot_search_hint_visible(17, 1));
    assert(!ot_search_hint_visible(25, 12));
    assert(ot_search_hint_visible(25, 0));
    assert(ot_search_scope_padding(320, 176) == 16);
    assert(ot_search_scope_padding(320, 209) == 10);
    assert(ot_search_scope_padding(768, 209) == 16);
    assert(ot_search_scope_padding(0, 209) == 0);
    return 0;
}
