#include <dlfcn.h>
#import "OTTheme.h"
#import <QuartzCore/QuartzCore.h>
#import "OTChrome.h"
#import "OTLocalization.h"
#import "OTCompat.h"
#include "ot_search_field.h"

#import <dispatch/dispatch.h>
#include <math.h>

NSString * const OTThemeDidChangeNotification = @"OTThemeDidChangeNotification";


static UIColor *OTRGB(unsigned rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0f
                           green:((rgb >> 8) & 0xFF) / 255.0f
                            blue:(rgb & 0xFF) / 255.0f
                           alpha:alpha];
}


BOOL OTThemeClassicAvailable(void) {
    return NO;
}

BOOL OTThemeIsClassic(void) {
    return NO;
}


OTThemeStyle OTThemeCurrentStyle(void) {
    return OTThemeStyleDark;
}

BOOL OTThemeIsDark(void) {
    return YES;
}

void OTThemeSetStyle(OTThemeStyle style) {
    (void)style;
}

UIStatusBarStyle OTThemeStatusBarStyle(void) {
    if (OTThemeIsDark() || OTThemeIsClassic()) return (UIStatusBarStyle)1;
    return OTDarkStatusBarStyle();
}

UIStatusBarStyle OTDarkStatusBarStyle(void) {
    /* ios 13 keeps default tied to the system look, so the light palette asks for dark content explicitly */
    if (NSClassFromString(@"UIWindowScene")) return (UIStatusBarStyle)3;
    return UIStatusBarStyleDefault;
}


UIColor *OTColorBackground(void) { return [UIColor blackColor]; }
UIColor *OTColorCanvas(void) { return [UIColor blackColor]; }
UIColor *OTColorSurface(void) { return [UIColor blackColor]; }
UIColor *OTColorSurfaceHigh(void) { return [UIColor blackColor]; }
UIColor *OTColorDivider(void) { return OTRGB(0x303030, 1); }
UIColor *OTColorText(void) { return OTRGB(0xffffff, 1); }
UIColor *OTColorTextSecondary(void) { return OTRGB(0xbbbbbb, 1); }
UIColor *OTModernTextTertiary(void) { return OTRGB(0x888888, 1); }
UIColor *OTColorTextTertiary(void) { return OTRGB(0x888888, 1); }
UIColor *OTModernAccent(void) { return OTRGB(0xffffff, 1); }
UIColor *OTColorAccent(void) { return OTRGB(0xffffff, 1); }
UIColor *OTColorAccentDim(void) { return OTRGB(0xaaaaaa, 1); }
UIColor *OTColorChrome(void) { return [UIColor blackColor]; }

UIFont *OTFont(CGFloat size, BOOL bold) {
    return bold ? [UIFont boldSystemFontOfSize:size]
                : [UIFont systemFontOfSize:size];
}

UIFont *OTModernFont(CGFloat size, BOOL bold) {
    return bold ? [UIFont boldSystemFontOfSize:size]
                : [UIFont systemFontOfSize:size];
}

CGFloat OTScreenScale(void) {
    UIScreen *screen = [UIScreen mainScreen];
    CGFloat scale = [screen respondsToSelector:@selector(scale)] ? screen.scale : 1.0f;
    return scale > 0.0f ? scale : 1.0f;
}

BOOL OTIsPad(void) {
    return UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
}

CGFloat OTPad(CGFloat points) {
    if (OTIsPad()) points *= 1.2f;
    CGFloat scale = OTScreenScale();
    return scale > 0.0f ? roundf(points * scale) / scale : points;
}

UIEdgeInsets OTSafeAreaInsetsForView(UIView *view) {
    UIEdgeInsets zero = UIEdgeInsetsZero;
    if (!view) return zero;
    SEL selector = NSSelectorFromString(@"safeAreaInsets");
    if (![view respondsToSelector:selector]) return zero;
    id value = [view valueForKey:@"safeAreaInsets"];
    if (![value isKindOfClass:[NSValue class]]) return zero;
    UIEdgeInsets insets = [value UIEdgeInsetsValue];
    /* an unlaid view has answered with negative values on some betas */
    if (insets.top < 0.0f || insets.left < 0.0f || insets.bottom < 0.0f || insets.right < 0.0f) return zero;
    if (!isfinite(insets.top) || !isfinite(insets.left) || !isfinite(insets.bottom) || !isfinite(insets.right)) return zero;
    return insets;
}

static UIWindow *OTKeyWindow(void) {
    UIApplication *application = [UIApplication sharedApplication];
    SEL selector = NSSelectorFromString(@"keyWindow");
    if (![application respondsToSelector:selector]) return nil;
    id value = [application valueForKey:@"keyWindow"];
    return [value isKindOfClass:[UIWindow class]] ? (UIWindow *)value : nil;
}

static CGRect OTStatusBarFrame(void) {
    UIApplication *application = [UIApplication sharedApplication];
    SEL selector = NSSelectorFromString(@"statusBarFrame");
    if (![application respondsToSelector:selector]) return CGRectZero;
    id value = [application valueForKey:@"statusBarFrame"];
    return [value isKindOfClass:[NSValue class]] ? [value CGRectValue] : CGRectZero;
}

static BOOL OTStatusBarHidden(void) {
    UIApplication *application = [UIApplication sharedApplication];
    SEL selector = NSSelectorFromString(@"isStatusBarHidden");
    if (![application respondsToSelector:selector]) return NO;
    id value = [application valueForKey:@"statusBarHidden"];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : NO;
}

CGFloat OTStatusBarInset(void) {
    UIEdgeInsets safe = OTSafeAreaInsetsForView(OTKeyWindow());
    if (safe.top > 0.0f) return safe.top;
    if (OTStatusBarHidden()) return 0.0f;
    CGRect frame = OTStatusBarFrame();
    CGFloat thickness = MIN(frame.size.width, frame.size.height);
    if (thickness > 0.0f && thickness < 200.0f) return thickness;
    return 20.0f;
}

static NSCache *OTIconCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        [cache setCountLimit:160];
    });
    return cache;
}

static NSCache *OTDrawingCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        [cache setCountLimit:64];
    });
    return cache;
}

static void OTColorComponents(UIColor *color, CGFloat *red, CGFloat *green, CGFloat *blue, CGFloat *alpha) {
    *red = 1.0f;
    *green = 1.0f;
    *blue = 1.0f;
    *alpha = 1.0f;
    if (!color) return;
    CGFloat r = 1.0f, g = 1.0f, b = 1.0f, a = 1.0f;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        *red = r;
        *green = g;
        *blue = b;
        *alpha = a;
        return;
    }
    CGFloat white = 1.0f;
    if ([color getWhite:&white alpha:&a]) {
        *red = white;
        *green = white;
        *blue = white;
        *alpha = a;
    }
}

static NSString *OTColorSignature(UIColor *color) {
    CGFloat r, g, b, a;
    OTColorComponents(color, &r, &g, &b, &a);
    return [NSString stringWithFormat:@"%.3f,%.3f,%.3f,%.3f", (double)r, (double)g, (double)b, (double)a];
}

static UIImage *OTLoadIconMask(NSString *name) {
    NSBundle *bundle = [NSBundle mainBundle];
    CGFloat scale = OTScreenScale();
    NSArray *suffixes;
    if (scale >= 2.5f) {
        suffixes = [NSArray arrayWithObjects:@"@3x", @"@2x", @"", nil];
    } else if (scale >= 1.5f) {
        suffixes = [NSArray arrayWithObjects:@"@2x", @"", @"@3x", nil];
    } else {
        suffixes = [NSArray arrayWithObjects:@"", @"@2x", @"@3x", nil];
    }
    for (NSString *suffix in suffixes) {
        NSString *resource = [name stringByAppendingString:suffix];
        NSString *path = [bundle pathForResource:resource ofType:@"png"];
        if (!path) continue;
        UIImage *raw = [UIImage imageWithContentsOfFile:path];
        if (!raw || !raw.CGImage) continue;
        CGFloat fileScale = 1.0f;
        if ([suffix isEqualToString:@"@3x"]) fileScale = 3.0f;
        else if ([suffix isEqualToString:@"@2x"]) fileScale = 2.0f;
        if (fabsf((float)(raw.scale - fileScale)) < 0.01f) return raw;
        UIImage *scaled = [UIImage imageWithCGImage:raw.CGImage scale:fileScale orientation:raw.imageOrientation];
        return scaled ? scaled : raw;
    }
    return nil;
}

UIImage *OTIcon(NSString *name, CGFloat points, UIColor *color) {
    if (![name isKindOfClass:[NSString class]] || !name.length || points <= 0.0f) return nil;
    if ([name rangeOfString:@"/"].location != NSNotFound || [name rangeOfString:@".."].location != NSNotFound) return nil;
    NSString *key = [NSString stringWithFormat:@"icon|%@|%.2f|%.2f|%@",
                     name, (double)points, (double)OTScreenScale(), OTColorSignature(color)];
    NSCache *cache = OTIconCache();
    id hit = [cache objectForKey:key];
    if (hit) {
        if (hit == (id)[NSNull null]) return nil;
        return [[hit retain] autorelease];
    }
    UIImage *mask = OTLoadIconMask(name);
    if (!mask) {
        [cache setObject:[NSNull null] forKey:key];
        return nil;
    }
    CGSize canvas = CGSizeMake(points, points);
    CGFloat fit = MIN(points / mask.size.width, points / mask.size.height);
    CGRect drawRect = CGRectMake((points - mask.size.width * fit) * 0.5f,
                                 (points - mask.size.height * fit) * 0.5f,
                                 mask.size.width * fit, mask.size.height * fit);
    UIGraphicsBeginImageContextWithOptions(canvas, NO, 0.0f);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) {
        UIGraphicsEndImageContext();
        return nil;
    }
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    [mask drawInRect:drawRect];
    CGContextSetBlendMode(context, kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(context, (color ?: [UIColor whiteColor]).CGColor);
    CGContextFillRect(context, CGRectMake(0.0f, 0.0f, points, points));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) [cache setObject:image forKey:key];
    return image;
}

UIImage *OTSolidImage(UIColor *color) {
    if (!color) return nil;
    NSString *key = [NSString stringWithFormat:@"solid|%@|%.2f", OTColorSignature(color), (double)OTScreenScale()];
    NSCache *cache = OTDrawingCache();
    id hit = [cache objectForKey:key];
    if (hit) return [[hit retain] autorelease];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1.0f, 1.0f), NO, 0.0f);
    [color setFill];
    UIRectFill(CGRectMake(0.0f, 0.0f, 1.0f, 1.0f));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (!image) return nil;
    image = [image resizableImageWithCapInsets:UIEdgeInsetsZero];
    if (image) [cache setObject:image forKey:key];
    return image;
}

@interface OTCellSelectionView : UIView
@end

@implementation OTCellSelectionView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.opaque = NO;
    self.contentMode = UIViewContentModeRedraw;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}

- (void)themeChanged:(NSNotification *)note {
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    if (OTThemeIsClassic()) {
        [OTChromeBarImage(44) drawInRect:self.bounds];
    } else {
        [OTColorSurfaceHigh() setFill];
        UIRectFill(self.bounds);
    }
}

@end

static void OTSetInsets(id view, NSString *key, UIEdgeInsets insets) {
    SEL selector = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:",
                                         [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]]);
    if (![view respondsToSelector:selector]) return;
    [view setValue:[NSValue valueWithUIEdgeInsets:insets] forKey:key];
}

static void OTSetFlag(id view, NSString *key, BOOL value) {
    SEL selector = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:",
                                         [[key substringToIndex:1] uppercaseString], [key substringFromIndex:1]]);
    if (![view respondsToSelector:selector]) return;
    [view setValue:[NSNumber numberWithBool:value] forKey:key];
}

static UIImage *OTDisclosureImage(void) {
    NSString *key = [NSString stringWithFormat:@"disclosure|%d|%.2f", (int)OTThemeCurrentStyle(), (double)OTScreenScale()];
    NSCache *cache = OTDrawingCache();
    id hit = [cache objectForKey:key];
    if (hit) return [[hit retain] autorelease];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(11.0f, 15.0f), NO, 0.0f);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(2.0f, 2.0f)];
    [path addLineToPoint:CGPointMake(8.0f, 7.5f)];
    [path addLineToPoint:CGPointMake(2.0f, 13.0f)];
    path.lineWidth = 2.5f;
    path.lineCapStyle = kCGLineCapSquare;
    path.lineJoinStyle = kCGLineJoinMiter;
    [OTColorTextTertiary() setStroke];
    [path stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) [cache setObject:image forKey:key];
    return image;
}

static UIImage *OTCheckmarkImage(void) {
    NSString *key = [NSString stringWithFormat:@"check|%d|%.2f", (int)OTThemeCurrentStyle(), (double)OTScreenScale()];
    NSCache *cache = OTDrawingCache();
    id hit = [cache objectForKey:key];
    if (hit) return [[hit retain] autorelease];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(16.0f, 15.0f), NO, 0.0f);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(2.0f, 7.5f)];
    [path addLineToPoint:CGPointMake(6.0f, 11.5f)];
    [path addLineToPoint:CGPointMake(14.0f, 2.5f)];
    path.lineWidth = 2.5f;
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;
    [OTColorAccent() setStroke];
    [path stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) [cache setObject:image forKey:key];
    return image;
}

UIView *OTDisclosureView(void) {
    return [[[UIImageView alloc] initWithImage:OTDisclosureImage()] autorelease];
}

UIView *OTCheckmarkView(void) {
    return [[[UIImageView alloc] initWithImage:OTCheckmarkImage()] autorelease];
}

/* arm64 starts at ios 7 and can use attributed keys; the armv7 slice also runs on ios 5 and keeps the legacy keys from its 6.1 sdk */
static UIColor *OTBarText(void) {
    return OTThemeIsClassic() ? [UIColor whiteColor] : OTColorText();
}

static NSDictionary *OTNavigationTitleAttributes(void) {
#if defined(__LP64__)
    return [NSDictionary dictionaryWithObjectsAndKeys:
            OTBarText(), NSForegroundColorAttributeName,
            OTFont(20.0f, YES), NSFontAttributeName, nil];
#else
    return [NSDictionary dictionaryWithObjectsAndKeys:
            OTBarText(), UITextAttributeTextColor,
            OTThemeIsClassic() ? [UIColor colorWithWhite:0 alpha:0.6f] : [UIColor clearColor], UITextAttributeTextShadowColor,
            [NSValue valueWithUIOffset:UIOffsetMake(0.0f, -1.0f)], UITextAttributeTextShadowOffset,
            OTFont(20.0f, YES), UITextAttributeFont, nil];
#endif
}

/* ios 13 moved bar colors and shadows to appearance objects; the 64-bit slice has the sdk for them, armv7 keeps the legacy pictures */
#if defined(__LP64__) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 130000
static void OTApplyBarAppearance(UIView *bar, BOOL navigation, UIImage *portrait, NSDictionary *title) {
    Class appearanceClass = NSClassFromString(navigation ? @"UINavigationBarAppearance" : @"UIToolbarAppearance");
    SEL configure = NSSelectorFromString(@"configureWithOpaqueBackground");
    if (!appearanceClass || ![appearanceClass instancesRespondToSelector:configure]) return;
    id appearance = [[[appearanceClass alloc] init] autorelease];
    if ([appearance respondsToSelector:configure]) [appearance performSelector:configure];
    SEL setColor = NSSelectorFromString(@"setBackgroundColor:");
    if ([appearance respondsToSelector:setColor]) [appearance performSelector:setColor withObject:OTColorBackground()];
    SEL setImage = NSSelectorFromString(@"setBackgroundImage:");
    if ([appearance respondsToSelector:setImage]) [appearance performSelector:setImage withObject:portrait];
    SEL setShadow = NSSelectorFromString(@"setShadowColor:");
    if ([appearance respondsToSelector:setShadow]) [appearance performSelector:setShadow withObject:[UIColor clearColor]];
    if (navigation && title) {
        SEL setTitle = NSSelectorFromString(@"setTitleTextAttributes:");
        if ([appearance respondsToSelector:setTitle]) [appearance performSelector:setTitle withObject:title];
    }
    NSArray *setters = [NSArray arrayWithObjects:@"setStandardAppearance:", @"setCompactAppearance:",
                        @"setScrollEdgeAppearance:", @"setCompactScrollEdgeAppearance:", nil];
    for (NSString *setterName in setters) {
        SEL setter = NSSelectorFromString(setterName);
        if ([bar respondsToSelector:setter]) [bar performSelector:setter withObject:appearance];
    }
}
#endif

void OTStylePrimaryButton(UIButton *button) {
    button.backgroundColor = OTColorText();
    button.titleLabel.font = OTFont(14.0f, YES);
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    [button setTitleColor:OTColorBackground() forState:UIControlStateNormal];
    [button setTitleColor:OTColorTextTertiary() forState:UIControlStateHighlighted];
    if (OTThemeIsClassic()) {
        [button setBackgroundImage:OTChromeBarImage(44) forState:UIControlStateNormal];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        button.layer.borderWidth = 1;
        button.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.45f].CGColor;
        button.layer.cornerRadius = 8;
    } else {
        [button setBackgroundImage:nil forState:UIControlStateNormal];
        button.layer.borderWidth = 0;
        button.layer.cornerRadius = 18;
    }
    button.layer.masksToBounds = YES;
}

void OTStyleNavigationBar(UINavigationBar *bar) {
    if (!bar) return;
    UIImage *portrait = OTChromeBarImage(44.0f);
    UIImage *landscape = OTChromeBarImage(32.0f);
    NSDictionary *title = OTNavigationTitleAttributes();
    /* ios 5 rebuilds the title on every assignment, so a bar already carrying these exact pictures is left alone */
    if ([bar backgroundImageForBarMetrics:UIBarMetricsDefault] == portrait && [bar.titleTextAttributes isEqual:title]) return;
    bar.barStyle = UIBarStyleBlack;
    bar.translucent = NO;
    /* iOS 5 and 6 tint the back button background and keep its title white */
    BOOL separateBarTint = [bar respondsToSelector:NSSelectorFromString(@"setBarTintColor:")];
    if (OTThemeIsClassic() && !separateBarTint) bar.tintColor = OTColorChrome();
    else bar.tintColor = !separateBarTint && OTThemeIsDark() ? OTColorSurfaceHigh() : OTBarText();
    [bar setBackgroundImage:portrait forBarMetrics:UIBarMetricsDefault];
    [bar setBackgroundImage:landscape forBarMetrics:UIBarMetricsLandscapePhone];
    bar.titleTextAttributes = title;
    SEL shadowSelector = NSSelectorFromString(@"setShadowImage:");
    if ([bar respondsToSelector:shadowSelector]) [bar performSelector:shadowSelector withObject:[[[UIImage alloc] init] autorelease]];
#if defined(__LP64__) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 130000
    OTApplyBarAppearance(bar, YES, portrait, title);
#endif
}

void OTStyleToolbar(UIToolbar *bar) {
    if (!bar) return;
    UIImage *portrait = OTChromeBarImage(44.0f);
    UIImage *landscape = OTChromeBarImage(32.0f);
    bar.barStyle = UIBarStyleBlack;
    bar.translucent = NO;
    bar.tintColor = OTBarText();
    [bar setBackgroundImage:portrait forToolbarPosition:UIToolbarPositionAny barMetrics:UIBarMetricsDefault];
    [bar setBackgroundImage:landscape forToolbarPosition:UIToolbarPositionAny barMetrics:UIBarMetricsLandscapePhone];
    SEL shadowSelector = NSSelectorFromString(@"setShadowImage:forToolbarPosition:");
    if ([bar respondsToSelector:shadowSelector]) {
        NSMethodSignature *signature = [bar methodSignatureForSelector:shadowSelector];
        if (signature) {
            NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
            [invocation setTarget:bar];
            [invocation setSelector:shadowSelector];
            UIImage *clear = [[[UIImage alloc] init] autorelease];
            NSInteger position = (NSInteger)UIToolbarPositionAny;
            [invocation setArgument:&clear atIndex:2];
            [invocation setArgument:&position atIndex:3];
            [invocation invoke];
        }
    }
#if defined(__LP64__) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 130000
    OTApplyBarAppearance(bar, NO, portrait, nil);
#endif
}

static CGFloat OTTextWidth(NSString *text, UIFont *font, CGFloat limit) {
    if (!text.length || limit <= 0.0f) return 0.0f;
    UILabel *gauge = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    gauge.font = font;
    gauge.text = text;
    CGSize size = [gauge sizeThatFits:CGSizeMake(limit, 1000.0f)];
    return MIN(ceilf(size.width), limit);
}

static UIBarButtonItem *OTBarItem(NSString *title, UIImage *glyph, BOOL glyphOnly, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    UIFont *font = OTFont(15.0f, YES);
    CGFloat leftPad = 10.0f;
    CGFloat rightPad = 10.0f;
    CGFloat width;
    if (glyphOnly) {
        if (glyph) [button setImage:glyph forState:UIControlStateNormal];
        width = MAX(40.0f, (glyph ? glyph.size.width : 0.0f) + leftPad + rightPad);
    } else {
        NSString *text = title ?: @"";
        button.titleLabel.font = font;
        button.titleLabel.lineBreakMode = OTLineBreakTailTruncation;
        [button setTitle:text forState:UIControlStateNormal];
        [button setTitleColor:OTBarText() forState:UIControlStateNormal];
        CGFloat textWidth = OTTextWidth(text, font, 140.0f - leftPad - rightPad);
        width = MIN(140.0f, MAX(44.0f, textWidth + leftPad + rightPad));
    }
    button.contentEdgeInsets = UIEdgeInsetsMake(0.0f, leftPad, 0.0f, rightPad);
    button.adjustsImageWhenHighlighted = YES;
    button.frame = CGRectMake(0.0f, 0.0f, width, 30.0f);
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return [[[UIBarButtonItem alloc] initWithCustomView:button] autorelease];
}

UIBarButtonItem *OTBarButtonItem(NSString *title, id target, SEL action) {
    return OTBarItem(title, nil, NO, target, action);
}

@interface OTBackButton : UIButton
@end

@implementation OTBackButton

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.accessibilityLabel = OTL(@"Back");
    self.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateTheme:)
        name:OTThemeDidChangeNotification object:nil];
    [self updateTheme:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}

- (void)updateTheme:(NSNotification *)note {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(32, 32), NO, OTScreenScale());
    [(OTThemeIsClassic() ? [UIColor colorWithWhite:0 alpha:0.22f] : OTColorSurfaceHigh()) setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, 32, 32));
    [OTIcon(@"back", 24, OTBarText()) drawAtPoint:CGPointMake(4, 4)];
    [self setImage:UIGraphicsGetImageFromCurrentImageContext() forState:UIControlStateNormal];
    UIGraphicsEndImageContext();
}

@end

UIBarButtonItem *OTBackBarItem(id target, SEL action) {
    OTBackButton *button = [[[OTBackButton alloc] initWithFrame:CGRectMake(0, 0, 44, 44)] autorelease];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return [[[UIBarButtonItem alloc] initWithCustomView:button] autorelease];
}

UIBarButtonItem *OTIconBarItem(NSString *icon, id target, SEL action) {

    UIBarButtonSystemItem systemItem = UIBarButtonSystemItemDone;
    BOOL useSystemItem = YES;

    if ([icon isEqualToString:@"search"])
        systemItem = UIBarButtonSystemItemSearch;
    else if ([icon isEqualToString:@"refresh"] ||
             [icon isEqualToString:@"reload"])
        systemItem = UIBarButtonSystemItemRefresh;
    else if ([icon isEqualToString:@"add"] ||
             [icon isEqualToString:@"plus"])
        systemItem = UIBarButtonSystemItemAdd;
    else if ([icon isEqualToString:@"share"])
        systemItem = UIBarButtonSystemItemAction;
    else if ([icon isEqualToString:@"trash"] ||
             [icon isEqualToString:@"delete"])
        systemItem = UIBarButtonSystemItemTrash;
    else if ([icon isEqualToString:@"play"])
        systemItem = UIBarButtonSystemItemPlay;
    else if ([icon isEqualToString:@"pause"])
        systemItem = UIBarButtonSystemItemPause;
    else if ([icon isEqualToString:@"bookmarks"])
        systemItem = UIBarButtonSystemItemBookmarks;
    else if ([icon isEqualToString:@"stop"])
        systemItem = UIBarButtonSystemItemStop;
    else
        useSystemItem = NO;

    if (useSystemItem) {
        return [[[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:systemItem
                                 target:target
                                 action:action] autorelease];
    }

    UIImage *glyph = icon.length ? OTIcon(icon, 20.0f, OTBarText()) : nil;
    return OTBarItem(nil, glyph, YES, target, action);
}

void OTStyleTable(UITableView *table) {
    if (!table) return;
    table.backgroundColor = OTChromeGroupedBackground();
    /* a grouped table on old systems keeps a patterned background view that would show under dark cells */
    table.backgroundView = nil;
    table.separatorColor = OTColorDivider();
    table.indicatorStyle = OTThemeIsDark() ? UIScrollViewIndicatorStyleWhite : UIScrollViewIndicatorStyleBlack;
    OTSetInsets(table, @"separatorInset", UIEdgeInsetsZero);
    OTSetInsets(table, @"layoutMargins", UIEdgeInsetsZero);
    OTSetFlag(table, @"cellLayoutMarginsFollowReadableWidth", NO);
}

UITableViewCellSelectionStyle OTCellSelectionStyle(void) {
    return UITableViewCellSelectionStyleGray;
}

void OTStyleCell(UITableViewCell *cell) {
    if (!cell) return;
    cell.backgroundColor = OTColorSurface();
    cell.contentView.backgroundColor = [UIColor clearColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.textLabel.textColor = OTColorText();
    cell.textLabel.highlightedTextColor = [UIColor whiteColor];
    cell.textLabel.font = OTFont(17.0f, NO);
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.textColor = OTColorTextSecondary();
    cell.detailTextLabel.highlightedTextColor = [UIColor whiteColor];
    cell.detailTextLabel.font = OTFont(15.0f, NO);
    cell.selectionStyle = OTCellSelectionStyle();
    UIView *existing = cell.selectedBackgroundView;
    if (!existing) {
        OTCellSelectionView *view = [[OTCellSelectionView alloc] initWithFrame:cell.bounds];
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        cell.selectedBackgroundView = view;
        [view release];
    }
    OTSetInsets(cell, @"separatorInset", UIEdgeInsetsZero);
    OTSetInsets(cell, @"layoutMargins", UIEdgeInsetsZero);
    OTSetFlag(cell, @"preservesSuperviewLayoutMargins", NO);
}

@implementation OTSearchField {
    UILabel *_hintLabel;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.returnKeyType = UIReturnKeySearch;
    self.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.autocorrectionType = UITextAutocorrectionTypeNo;
    self.font = OTFont(15, NO);
    self.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    self.layer.cornerRadius = 18;
    self.clipsToBounds = YES;
    UIImageView *icon = [[[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 36, 36)] autorelease];
    icon.contentMode = UIViewContentModeCenter;
    self.leftView = icon;
    self.leftViewMode = UITextFieldViewModeAlways;
    _hintLabel = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    _hintLabel.backgroundColor = [UIColor clearColor];
    _hintLabel.font = self.font;
    _hintLabel.lineBreakMode = OTLineBreakTailTruncation;
    _hintLabel.isAccessibilityElement = NO;
    _hintLabel.userInteractionEnabled = NO;
    [self addSubview:_hintLabel];
    [self addTarget:self action:@selector(updateHint) forControlEvents:UIControlEventEditingChanged];
    [self applyTheme];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}

- (void)themeChanged:(NSNotification *)note {
    [self applyTheme];
}

- (void)applyTheme {
    self.backgroundColor = OTThemeIsClassic() ? OTColorSurface() : OTColorSurfaceHigh();
    self.background = OTThemeIsClassic() ? OTChromeGlossOverlay() : nil;
    self.layer.borderWidth = OTThemeIsClassic() ? 1 : 0;
    self.layer.borderColor = OTColorDivider().CGColor;
    self.textColor = OTColorText();
    self.keyboardAppearance = (UIKeyboardAppearance)(OTThemeIsDark() ? 1 : 0);
    _hintLabel.textColor = OTColorTextSecondary();
    ((UIImageView *)self.leftView).image = OTIcon(@"search", 16, OTColorTextSecondary());
    [self setNeedsDisplay];
}

- (CGRect)textRectForBounds:(CGRect)bounds {
    CGFloat icon = self.leftView.bounds.size.width;
    return CGRectMake(bounds.origin.x + icon, bounds.origin.y,
                      ot_search_text_width(bounds.size.width, icon, self.isEditing), bounds.size.height);
}

- (CGRect)editingRectForBounds:(CGRect)bounds {
    return [self textRectForBounds:bounds];
}

- (void)setSearchHint:(NSString *)hint {
    _hintLabel.text = hint;
    self.accessibilityLabel = hint;
    [self updateHint];
}

- (void)setText:(NSString *)text {
    [super setText:text];
    [self updateHint];
}

- (void)updateHint {
    _hintLabel.hidden = !ot_search_hint_visible(_hintLabel.text.length, self.text.length);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _hintLabel.frame = [self textRectForBounds:self.bounds];
    [self updateHint];
    [self bringSubviewToFront:_hintLabel];
}

@end

BOOL OTReduceMotion(void) {
    // ios 5 and 6 have no reduce motion function
    BOOL (*reduced)(void) = dlsym(RTLD_DEFAULT, "UIAccessibilityIsReduceMotionEnabled");
    return reduced && reduced();
}
