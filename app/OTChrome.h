#ifndef CHISTOCLOUD_OT_CHROME_H
#define CHISTOCLOUD_OT_CHROME_H

#import <UIKit/UIKit.h>
#import "OTTheme.h"

extern const CGFloat OTChromeTabBarHeight;

/* the content and its safe area use the same logical coordinates */
UIEdgeInsets OTChromeLayoutScaledContent(UIView *content, UIView *host);
UIImage *OTChromeBarImage(CGFloat height);
void OTChromeStyleRoundButton(UIButton *button);
void OTChromeStyleButton(UIButton *button, UIColor *base, CGFloat radius);
UIImage *OTChromeGlossOverlay(void);
UIImage *OTChromePlateImage(void);
void OTChromeStylePanel(UIView *panel);
void OTChromeDrawScaleSlider(CGRect rail, CGFloat x, BOOL pressed);
UIColor *OTChromeGroupedBackground(void);
void OTChromeDrawPlayerBackground(CGRect bounds);
void OTChromeDrawTabBarBackground(CGRect bounds);
void OTChromeStyleTabBar(UITabBar *bar);

/* Flat table appearance with native separators. */
void OTChromeStyleGroupedTable(UITableView *table);
void OTChromeStyleGroupedCell(UITableViewCell *cell, BOOL first, BOOL last);

@interface OTSwitch : UISwitch
@end

#endif /* CHISTOCLOUD_OT_CHROME_H */
