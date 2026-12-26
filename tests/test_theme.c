#include "ot_theme.h"
#include <assert.h>
#include <limits.h>

int main(void) {
    assert(ot_theme_style(0, 1) == OTThemeStyleDark);
    assert(ot_theme_style(0, 0) == OTThemeStyleLight);
    assert(ot_theme_style(1, 0) == OTThemeStyleClassicLight);
    assert(ot_theme_style(1, 1) == OTThemeStyleClassicDark);
    for (long major = 5; major <= 16; ++major) {
        assert(ot_theme_classic_available(major) == (major <= 10));
        assert(ot_theme_resolve(major, 0, 0) == (major <= 6 ? OTThemeStyleClassicLight : OTThemeStyleDark));
        for (long style = 0; style < 4; ++style) {
            assert(ot_theme_resolve(major, 1, style) == (major <= 10 ? style : style % 2));
        }
    }
    assert(!ot_theme_classic_available(0));
    assert(ot_theme_resolve(5, 1, LONG_MIN) == OTThemeStyleDark);
    assert(ot_theme_resolve(10, 1, LONG_MAX) == OTThemeStyleDark);
    return 0;
}
