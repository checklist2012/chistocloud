#ifndef CHISTOCLOUD_OT_DETAIL_H
#define CHISTOCLOUD_OT_DETAIL_H

#import <UIKit/UIKit.h>

/* the page loader shape shared by the paged lists and the user tabs */
typedef void (^OTDetailPageLoader)(NSString *nextHref,
                                   void (^completion)(NSArray *items, NSString *nextHref, NSError *error));

/* the narrower content column used on the tablet so rows and headers stay readable */
CGFloat OTDetailReadableWidth(CGFloat availableWidth);
CGFloat OTDetailMargin(void);
CGFloat OTDetailFooterHeight(void);
/* the singular or plural localized format with %@ replaced by the formatted count */
NSString *OTDetailFormatCount(NSInteger count, NSString *singularFormat, NSString *pluralFormat);
/* drops a page link that repeats the request or follows a page with no usable items */
NSString *OTDetailSanitizedNextHref(NSString *nextHref, NSString *requestHref, NSUInteger addedCount);
UILabel *OTDetailLabel(UIFont *font, UIColor *color);

NSError *OTDetailMalformedError(NSString *message);
/* callbacks from http or an external loader may arrive off the main thread */
void OTDetailPerformOnMain(void (^block)(void));
void OTDetailShowMessage(UIViewController *controller, NSString *title, NSString *message);
void OTDetailShowError(UIViewController *controller, NSString *title, NSError *error);
/* rounded primary button with the glyph left of the caption */
@interface OTDetailPrimaryButton : UIButton
+ (id)buttonWithCaption:(NSString *)caption icon:(NSString *)iconName target:(id)target action:(SEL)action;
- (void)setCaption:(NSString *)caption icon:(NSString *)iconName;
- (void)setActive:(BOOL)active;
@end

/* a compact count over its caption; the control is inert when no target is given */
@interface OTDetailStatButton : UIControl
- (id)initWithCaption:(NSString *)caption target:(id)target action:(SEL)action;
- (void)setValue:(NSString *)value caption:(NSString *)caption;
@end

/* loading, empty and retry footer of the paged lists */
@interface OTDetailFooterView : UIView
+ (CGFloat)preferredHeight;
- (void)showLoading:(NSString *)text;
- (void)showMessage:(NSString *)text retryTitle:(NSString *)title target:(id)target action:(SEL)action;
/* stops the spinner for callers that remove the footer from the table */
- (void)stopLoading;
@end

#endif /* CHISTOCLOUD_OT_DETAIL_H */
