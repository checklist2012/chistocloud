#ifndef CHISTOCLOUD_OT_THEME_H
#define CHISTOCLOUD_OT_THEME_H

#import <UIKit/UIKit.h>

#include "ot_theme.h"

BOOL OTThemeClassicAvailable(void);
BOOL OTThemeIsClassic(void);

/* posted after the palette changes, so screens redraw or rebuild their views */
extern NSString * const OTThemeDidChangeNotification;

OTThemeStyle OTThemeCurrentStyle(void);
/* stores the choice and posts the change; call it on the main thread */
void OTThemeSetStyle(OTThemeStyle style);
BOOL OTThemeIsDark(void);
BOOL OTReduceMotion(void);
/* the style with white text on dark chrome and black text on light chrome, picked for the running ios */
UIStatusBarStyle OTThemeStatusBarStyle(void);
UIStatusBarStyle OTDarkStatusBarStyle(void);
/* posts OTThemeDidChangeNotification and applies the status bar style on the main thread */
void OTThemeDidChange(void);

UIColor *OTColorBackground(void);
UIColor *OTColorCanvas(void);
UIColor *OTColorSurface(void);
UIColor *OTColorSurfaceHigh(void);
UIColor *OTColorDivider(void);
UIColor *OTColorText(void);
UIColor *OTColorTextSecondary(void);
UIColor *OTColorTextTertiary(void);
UIColor *OTColorAccent(void);
UIColor *OTColorAccentDim(void);
/* the middle orange of the bar, for a tint or a flat fill */
UIColor *OTColorChrome(void);

/* helvetica, the face of ios 5, falling back to the system face only when helvetica is missing */
UIFont *OTFont(CGFloat size, BOOL bold);
UIFont *OTModernFont(CGFloat size, BOOL bold);
UIColor *OTModernAccent(void);
UIColor *OTModernTextTertiary(void);
/* pixels per point of the main screen, so hairlines and masks stay crisp on every model */
CGFloat OTScreenScale(void);
/* a length that follows the tablet size and snaps to the pixel grid */
CGFloat OTPad(CGFloat points);
BOOL OTIsPad(void);
/* the status bar height under a themed bar, 0 while hidden, and the safe area top on ios 11 and later */
CGFloat OTStatusBarInset(void);
UIEdgeInsets OTSafeAreaInsetsForView(UIView *view);

/* a transparent mask from the bundle as <name>.png (and @2x or @3x when present), tinted at runtime; nil when the mask is absent */
UIImage *OTIcon(NSString *name, CGFloat points, UIColor *color);
UIImage *OTSolidImage(UIColor *color);

void OTStylePrimaryButton(UIButton *button);
void OTStyleNavigationBar(UINavigationBar *bar);
void OTStyleToolbar(UIToolbar *bar);
UIBarButtonItem *OTBarButtonItem(NSString *title, id target, SEL action);
UIBarButtonItem *OTBackBarItem(id target, SEL action);
UIBarButtonItem *OTIconBarItem(NSString *icon, id target, SEL action);
UIView *OTDisclosureView(void);
UIView *OTCheckmarkView(void);
void OTStyleTable(UITableView *table);
UITableViewCellSelectionStyle OTCellSelectionStyle(void);
void OTStyleCell(UITableViewCell *cell);
@interface OTSearchField : UITextField
- (void)setSearchHint:(NSString *)hint;
- (void)applyTheme;
@end

#endif /* CHISTOCLOUD_OT_THEME_H */
