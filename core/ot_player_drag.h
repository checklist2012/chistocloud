#ifndef OT_PLAYER_DRAG_H
#define OT_PLAYER_DRAG_H

#include <math.h>

static inline int ot_player_track_swipe(double start_x, double vx, double vy) {
    if (fabs(vx) <= fabs(vy)) return 0;
    if (vx < 0) return 1;
    return start_x > 32 ? -1 : 0;
}

static inline int ot_player_drag_can_begin(double vx, double vy, double scroll_offset) {
    return scroll_offset <= 0 && vy > fabs(vx);
}

static inline int ot_player_drag_should_close(double distance, double height, double velocity, int ended) {
    if (!ended || height <= 0 || distance <= 0 || velocity < -300) return 0;
    double threshold = height * 0.22;
    if (threshold > 120) threshold = 120;
    return distance >= threshold || (distance >= 20 && velocity >= 700);
}

/* Positive steps advance through the playback order. */
static inline int ot_mini_player_step(double width, double drag, double speed) {
    if (!(width > 0) || !(drag < 0 || drag > 0)) return 0;
    int step = drag < 0 ? 1 : -1;
    double distance = -step * drag;
    double threshold = width < 300 ? width * 0.32 : 96;
    if (step * speed > 450) return 0;
    return distance >= threshold || (distance >= 14 && -step * speed >= 450) ? step : 0;
}

#endif
