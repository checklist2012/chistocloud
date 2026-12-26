#include "ot_interface_scale.h"
#include <assert.h>
#include <limits.h>
#include <math.h>

int main(void) {
    const long invalid[] = { LONG_MIN, -5, 0, 89, 92, 111, LONG_MAX };
    for (unsigned i = 0; i < sizeof(invalid) / sizeof(invalid[0]); i++) {
        assert(ot_scale_percent(invalid[i]) == 100);
    }
    assert(ot_scale_at_fraction(-1) == OT_SCALE_MIN);
    assert(ot_scale_at_fraction(2) == OT_SCALE_MAX);
    assert(ot_scale_at_fraction(NAN) == OT_SCALE_DEFAULT);
    assert(ot_scale_at_fraction(0.1249) == 90);
    assert(ot_scale_at_fraction(0.125) == 95);
    assert(ot_scale_at_fraction(0.5) == OT_SCALE_DEFAULT);
    assert(ot_scale_at_fraction(0.875) == 110);
    assert(ot_scale_drag_fraction(0, 20, 300) == 0);
    assert(ot_scale_drag_fraction(320, 20, 300) == 1);
    assert(ot_scale_drag_fraction(160, 20, 300) == 0.5);
    for (int step = 0; step < OT_SCALE_COUNT; step++) {
        double fraction = ot_scale_drag_fraction(20 + 70 * step, 20, 300);
        assert(ot_scale_at_fraction(fraction) == OT_SCALE_MIN + step * OT_SCALE_STEP);
    }
    const double sizes[] = { 320, 480, 568, 768, 1024 };
    for (int i = 0; i < OT_SCALE_COUNT; i++) {
        int percent = OT_SCALE_MIN + i * OT_SCALE_STEP;
        assert(ot_scale_percent(percent) == percent);
        assert(ot_scale_at_fraction((double)i / (OT_SCALE_COUNT - 1)) == percent);
        for (unsigned j = 0; j < sizeof(sizes) / sizeof(sizes[0]); j++) {
            double length = ot_scale_length(sizes[j], percent);
            assert(length >= 288);
            assert(fabs(length * percent / 100.0 - sizes[j]) < 0.0001);
        }
    }
    assert(ot_scale_length(0, 110) == 0);
    return 0;
}
