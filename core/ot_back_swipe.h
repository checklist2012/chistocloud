#ifndef OT_BACK_SWIPE_H
#define OT_BACK_SWIPE_H

#include <math.h>

typedef struct {
    double progress;
    double duration;
    int pop;
} ot_back_swipe;

static inline ot_back_swipe ot_back_swipe_plan(double width, double x, double velocity, int ended) {
    ot_back_swipe plan = {0, 0, 0};
    if (!isfinite(width) || width <= 0 || !isfinite(x)) return plan;
    if (!isfinite(velocity)) velocity = 0;
    plan.progress = fmax(0, fmin(1, x / width));
    plan.pop = ended && velocity > -600 && (plan.progress > 0.33 || velocity > 600);
    double distance = plan.pop ? 1 - plan.progress : plan.progress;
    double speed = fmax(width / 0.25, plan.pop ? velocity : -velocity);
    if (distance > 0) plan.duration = fmax(0.08, fmin(0.25, distance * width / speed));
    return plan;
}

#endif
