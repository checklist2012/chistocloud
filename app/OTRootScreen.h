#ifndef CHISTOCLOUD_OT_ROOT_SCREEN_H
#define CHISTOCLOUD_OT_ROOT_SCREEN_H

#import <UIKit/UIKit.h>

@class OTUser;

/* the readable column used by the root screens; phones fill the width, tablets keep a 720 point column */
CGRect OTRootScreenReadableFrame(CGRect bounds);
UIBarButtonItem *OTRootScreenRefreshItem(id target, SEL action);

/* section titles and footers in the screen palette instead of the stock grey */
@interface OTRootScreenHeaderView : UIView {
    UILabel *_label;
}
- (id)initWithTitle:(NSString *)title;
+ (CGFloat)height;
@end

@interface OTRootScreenFooterView : UIView {
    UILabel *_label;
}
- (id)initWithText:(NSString *)text;
+ (CGFloat)heightForText:(NSString *)text width:(CGFloat)width;
@end

/* a row for a loading list, a failed request or an empty result, with an optional retry button */
@interface OTRootScreenStatusCell : UITableViewCell {
    UILabel *_messageLabel;
    UIButton *_actionButton;
    UIActivityIndicatorView *_spinner;
    id _actionTarget;
    SEL _action;
    BOOL _hasAction;
}
+ (CGFloat)heightWithAction:(BOOL)hasAction;
- (void)configureWithMessage:(NSString *)message
                showsSpinner:(BOOL)showsSpinner
                 actionTitle:(NSString *)actionTitle
                      target:(id)target
                      action:(SEL)action;
@end

/* the grouped profile row shared by the library and settings tabs */
@interface OTRootScreenProfileCell : UITableViewCell {
    UILabel *_nameLabel;
}
+ (CGFloat)height;
- (void)configureWithUser:(OTUser *)user;
@end

#endif /* CHISTOCLOUD_OT_ROOT_SCREEN_H */
