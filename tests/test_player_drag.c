#include "ot_player_drag.h"
#include <assert.h>

int main(void) {
    assert(ot_player_track_swipe(150, -300, 30) == 1);
    assert(ot_player_track_swipe(150, 300, 30) == -1);
    assert(!ot_player_track_swipe(32, 300, 30));
    assert(!ot_player_track_swipe(150, 200, -300));
    assert(!ot_player_track_swipe(150, -200, 200));

    assert(ot_player_drag_can_begin(0, 100, 0));
    assert(ot_player_drag_can_begin(-40, 100, -2));
    assert(!ot_player_drag_can_begin(0, 100, 1));
    assert(!ot_player_drag_can_begin(0, -100, 0));
    assert(!ot_player_drag_can_begin(-100, 60, 0));
    assert(!ot_player_drag_can_begin(100, 100, 0));

    assert(!ot_player_drag_should_close(19, 480, 900, 1));
    assert(ot_player_drag_should_close(20, 480, 700, 1));
    assert(!ot_player_drag_should_close(60, 480, 0, 1));
    assert(ot_player_drag_should_close(72, 320, 0, 1));
    assert(ot_player_drag_should_close(120, 1024, 0, 1));
    assert(!ot_player_drag_should_close(120, 480, -500, 1));
    assert(!ot_player_drag_should_close(150, 480, 900, 0));
    assert(!ot_player_drag_should_close(150, 0, 900, 1));
    assert(ot_mini_player_step(320, -96, 0) == 1);
    assert(ot_mini_player_step(320, 96, 0) == -1);
    assert(!ot_mini_player_step(320, -95, 0));
    assert(ot_mini_player_step(320, -14, -450) == 1);
    assert(ot_mini_player_step(320, 14, 450) == -1);
    assert(!ot_mini_player_step(320, -96, 451));
    assert(!ot_mini_player_step(320, -13, -900));
    assert(!ot_mini_player_step(0, -100, -900));
    return 0;
}
