#import "OTChrome.h"
#import <QuartzCore/QuartzCore.h>
#import "OTSettings.h"
#include "ot_interface_scale.h"
#import "OTLocalization.h"
#import "OTCompat.h"

#include <dispatch/dispatch.h>
#include <math.h>

const CGFloat OTChromeTabBarHeight = 44.0f;

UIEdgeInsets OTChromeLayoutScaledContent(UIView *content, UIView *host) {
    NSInteger percent = [OTSettings sharedSettings].interfaceScalePercent;
    CGFloat scale = percent / 100.0f;
    CGRect bounds = host.bounds;
    /* UIKit owns the host frame during rotation and modal transitions */
    content.bounds = CGRectMake(0, 0, ot_scale_length(bounds.size.width, percent),
                               ot_scale_length(bounds.size.height, percent));
    content.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    content.transform = CGAffineTransformMakeScale(scale, scale);
    UIEdgeInsets safe = OTSafeAreaInsetsForView(host);
    return UIEdgeInsetsMake(safe.top / scale, safe.left / scale, safe.bottom / scale, safe.right / scale);
}

void OTChromeStyleButton(UIButton *button, UIColor *base, CGFloat radius) {
    if (!button) return;
    [button setBackgroundImage:nil forState:UIControlStateNormal];
    button.backgroundColor = base;
    button.layer.cornerRadius = radius;
    button.clipsToBounds = YES;
    button.layer.borderWidth = 0;

    CGFloat white = 0;
    CGFloat alpha = 0;
    CGFloat r = 0, g = 0, b = 0;

    if (![base getWhite:&white alpha:&alpha] &&
        [base getRed:&r green:&g blue:&b alpha:&alpha]) {
        white = r * 0.299f + g * 0.587f + b * 0.114f;
    }

    UIColor *ink = white > 0.55f
        ? [UIColor blackColor] : [UIColor whiteColor];

    [button setTitleColor:ink forState:UIControlStateNormal];
    [button setTitleColor:ink forState:UIControlStateHighlighted];
    [button setTitleShadowColor:nil forState:UIControlStateNormal];
    button.titleLabel.shadowOffset = CGSizeZero;
    button.titleLabel.textAlignment = OTTextAlignmentCenter;
    button.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    button.contentEdgeInsets = UIEdgeInsetsZero;
    button.titleEdgeInsets = UIEdgeInsetsZero;
}

void OTChromeStyleRoundButton(UIButton *button) {
    OTChromeStyleButton(button, OTColorSurface(), 22);
    button.layer.borderWidth = 1.0f / OTScreenScale();
    button.layer.borderColor = OTColorDivider().CGColor;
    button.imageView.layer.shadowOpacity = 0;
}

UIImage *OTChromeGlossOverlay(void) {
    return nil;
}

UIImage *OTChromePlateImage(void) {
    return OTSolidImage(OTColorSurface());
}

UIImage *OTChromeBarImage(CGFloat height) {
    return height > 0 ? OTSolidImage(OTColorBackground()) : nil;
}

void OTChromeStylePanel(UIView *panel) {
    panel.backgroundColor = OTColorSurface();
    panel.layer.borderWidth = 0;
}

void OTChromeDrawScaleSlider(CGRect rail, CGFloat x, BOOL pressed) {
    if (CGRectIsEmpty(rail)) return;

    [OTColorDivider() setFill];
    UIRectFill(rail);

    CGRect fill = rail;
    fill.size.width = MAX(0, MIN(rail.size.width, x - rail.origin.x));

    [OTColorAccent() setFill];
    UIRectFill(fill);

    [[UIColor colorWithWhite:pressed ? 0.75f : 1.0f alpha:1] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:
        CGRectMake(x - 10, CGRectGetMidY(rail) - 10, 20, 20)] fill];
}

void OTChromeDrawTabBarBackground(CGRect bounds) {
    [[UIColor blackColor] setFill];
    UIRectFill(bounds);
}

void OTChromeDrawPlayerBackground(CGRect bounds) {
    [[UIColor blackColor] setFill];
    UIRectFill(bounds);
}

UIColor *OTChromeGroupedBackground(void) {
    return OTColorCanvas();
}

void OTChromeStyleTabBar(UITabBar *bar) {
    if (!bar) return;
    SEL barStyle = NSSelectorFromString(@"setBarStyle:");
    if ([bar respondsToSelector:barStyle]) {
        [bar setValue:[NSNumber numberWithInteger:(NSInteger)(OTThemeIsDark() ? UIBarStyleBlack : UIBarStyleDefault)] forKey:@"barStyle"];
    }
    SEL translucent = NSSelectorFromString(@"setTranslucent:");
    if ([bar respondsToSelector:translucent]) [bar setValue:[NSNumber numberWithBool:NO] forKey:@"translucent"];
    SEL barTint = NSSelectorFromString(@"setBarTintColor:");
    SEL selected = NSSelectorFromString(@"setSelectedImageTintColor:");
    if ([bar respondsToSelector:barTint]) {
        /* ios 7 gave tintColor to the selected item and barTintColor to the bar itself */
        [bar performSelector:barTint withObject:OTColorBackground()];
        bar.tintColor = OTColorAccent();
    } else {
        /* on ios 5 and 6 tintColor paints the bar background and the selected glyph has its own color */
        bar.tintColor = OTColorBackground();
        if ([bar respondsToSelector:selected]) [bar performSelector:selected withObject:OTColorAccent()];
    }
    bar.backgroundImage = OTChromeBarImage(OTChromeTabBarHeight);
    SEL unselected = NSSelectorFromString(@"setUnselectedItemTintColor:");
    if ([bar respondsToSelector:unselected]) [bar performSelector:unselected withObject:OTColorTextSecondary()];
}

void OTChromeStyleGroupedTable(UITableView *table) {
    if (!table) return;

    OTStyleTable(table);
    table.backgroundView = nil;
    table.backgroundColor = OTColorCanvas();
    table.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    table.separatorColor = OTColorDivider();
}

void OTChromeStyleGroupedCell(UITableViewCell *cell, BOOL first, BOOL last) {
    (void)first;
    (void)last;
    if (!cell) return;

    OTStyleCell(cell);
    cell.backgroundView = nil;
    cell.backgroundColor = OTColorCanvas();
    cell.contentView.backgroundColor = [UIColor clearColor];
    cell.textLabel.font = OTFont(17.0f, NO);

    UIView *selected = [[[UIView alloc]
        initWithFrame:CGRectZero] autorelease];
    selected.backgroundColor = [UIColor colorWithWhite:0.14f alpha:1];
    cell.selectedBackgroundView = selected;
}

@implementation OTSwitch

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.onTintColor = [UIColor colorWithWhite:0.38f alpha:1];
    }
    return self;
}

- (id)initWithCoder:(NSCoder *)decoder {
    self = [super initWithCoder:decoder];
    if (self) {
        self.onTintColor = [UIColor colorWithWhite:0.38f alpha:1];
    }
    return self;
}

@end

void OTThemeDidChange(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            OTThemeDidChange();
        });
        return;
    }
    UIApplication *application = [UIApplication sharedApplication];
    SEL statusSelector = NSSelectorFromString(@"setStatusBarStyle:animated:");
    if ([application respondsToSelector:statusSelector]) {
        NSMethodSignature *signature = [application methodSignatureForSelector:statusSelector];
        if (signature) {
            NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
            [invocation setTarget:application];
            [invocation setSelector:statusSelector];
            UIStatusBarStyle style = OTThemeStatusBarStyle();
            BOOL animated = NO;
            [invocation setArgument:&style atIndex:2];
            [invocation setArgument:&animated atIndex:3];
            [invocation invoke];
        }
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:OTThemeDidChangeNotification object:nil];
}
