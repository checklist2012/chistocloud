#import <UIKit/UIKit.h>

@protocol OTBackSwipeModal <NSObject>
- (void)cancelFromBackSwipe;
@end

@interface OTBackSwipe : NSObject
- (id)initWithNavigationController:(UINavigationController *)navigation;
- (void)invalidate;
@end
