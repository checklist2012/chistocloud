#ifndef CHISTOCLOUD_SHARE_H
#define CHISTOCLOUD_SHARE_H

#import <UIKit/UIKit.h>

@class OTTrack;

/* uses the system share sheet when it exists, and copies the link on ios 5 */
@interface OTShare : NSObject
+ (NSString *)linkForTrack:(OTTrack *)track;
+ (void)shareText:(NSString *)text URLString:(NSString *)URLString
             from:(UIViewController *)controller sourceView:(UIView *)sourceView;
+ (void)copyText:(NSString *)text;
+ (void)openURLString:(NSString *)URLString;
@end

#endif /* CHISTOCLOUD_SHARE_H */
