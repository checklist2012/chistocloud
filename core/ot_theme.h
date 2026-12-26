#ifndef OT_THEME_H
#define OT_THEME_H

typedef enum {
    OTThemeStyleDark = 0,
    OTThemeStyleLight = 1,
    OTThemeStyleClassicDark = 2,
    OTThemeStyleClassicLight = 3,
    OTThemeStyleCount
} OTThemeStyle;

static inline OTThemeStyle ot_theme_style(int classic, int dark) {
    if (classic) return dark ? OTThemeStyleClassicDark : OTThemeStyleClassicLight;
    return dark ? OTThemeStyleDark : OTThemeStyleLight;
}

static inline int ot_theme_classic_available(long major) {
    return major >= 5 && major <= 10;
}

static inline OTThemeStyle ot_theme_resolve(long major, int has_choice, long stored) {
    if (!has_choice) return major == 5 || major == 6 ? OTThemeStyleClassicLight : OTThemeStyleDark;
    if (stored < 0 || stored >= OTThemeStyleCount) return OTThemeStyleDark;
    if (!ot_theme_classic_available(major) && stored >= OTThemeStyleClassicDark)
        return stored == OTThemeStyleClassicLight ? OTThemeStyleLight : OTThemeStyleDark;
    return (OTThemeStyle)stored;
}

#endif
