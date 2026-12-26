#ifndef OT_INTERFACE_SCALE_H
#define OT_INTERFACE_SCALE_H

enum {
    OT_SCALE_DEFAULT = 100,
    OT_SCALE_MIN = 90,
    OT_SCALE_STEP = 5,
    OT_SCALE_COUNT = 5,
    OT_SCALE_MAX = OT_SCALE_MIN + OT_SCALE_STEP * (OT_SCALE_COUNT - 1)
};

static inline int ot_scale_percent(long stored) {
    if (stored < OT_SCALE_MIN || stored > OT_SCALE_MAX || stored % OT_SCALE_STEP) return OT_SCALE_DEFAULT;
    return (int)stored;
}

static inline double ot_scale_drag_fraction(double x, double left, double right) {
    if (x <= left) return 0;
    if (x >= right) return 1;
    return (x - left) / (right - left);
}

static inline int ot_scale_at_fraction(double fraction) {
    if (fraction != fraction) return OT_SCALE_DEFAULT;
    if (fraction <= 0) return OT_SCALE_MIN;
    if (fraction >= 1) return OT_SCALE_MAX;
    return OT_SCALE_MIN + (int)(fraction * (OT_SCALE_COUNT - 1) + 0.5) * OT_SCALE_STEP;
}

static inline double ot_scale_length(double points, long percent) {
    return points * 100.0 / ot_scale_percent(percent);
}

#endif
