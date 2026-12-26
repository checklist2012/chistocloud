#include "ot_back_swipe.h"
#include <assert.h>

int main(void) {
    assert(!ot_back_swipe_plan(0, 200, 800, 1).pop);
    assert(!ot_back_swipe_plan(320, NAN, 800, 1).pop);
    assert(!ot_back_swipe_plan(320, 100, 0, 1).pop);
    assert(ot_back_swipe_plan(320, 110, 0, 1).pop);
    assert(ot_back_swipe_plan(768, 30, 601, 1).pop);
    assert(!ot_back_swipe_plan(768, 30, 600, 1).pop);
    assert(!ot_back_swipe_plan(320, 280, -600, 1).pop);
    assert(!ot_back_swipe_plan(320, 280, 900, 0).pop);
    assert(ot_back_swipe_plan(320, -10, 0, 1).progress == 0);
    assert(ot_back_swipe_plan(320, 400, 0, 1).progress == 1);
    assert(ot_back_swipe_plan(320, 400, 0, 1).duration == 0);
    assert(ot_back_swipe_plan(320, 319, 800, 1).duration == 0.08);
    return 0;
}
