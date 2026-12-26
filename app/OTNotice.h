#import <UIKit/UIKit.h>

@class OTNotice;
@protocol OTNoticeDelegate <NSObject>
- (void)notice:(OTNotice *)notice didDismissWithButtonIndex:(NSInteger)index;
@end

/* Compatibility wrapper around native UIKit dialogs. */
@interface OTNotice : NSObject
@property(nonatomic, assign) id<OTNoticeDelegate> delegate;
@property(nonatomic, assign) NSInteger tag;
- (id)initWithTitle:(NSString *)title message:(NSString *)message delegate:(id<OTNoticeDelegate>)delegate
  cancelButtonTitle:(NSString *)cancel otherButtonTitles:(NSString *)first, ... NS_REQUIRES_NIL_TERMINATION;
- (void)addButtonWithTitle:(NSString *)title;
- (void)show;
- (void)showFromView:(UIView *)anchor;
- (void)invalidate;
@end

void OTOpenExternalURL(NSString *address);
