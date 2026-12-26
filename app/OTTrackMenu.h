#import <UIKit/UIKit.h>

@class OTTrack;

@interface OTTrackMenu : NSObject
+ (void)showTrack:(OTTrack *)track from:(UIViewController *)owner anchor:(UIView *)anchor;
+ (void)downloadTrack:(OTTrack *)track from:(UIViewController *)owner;
@end
