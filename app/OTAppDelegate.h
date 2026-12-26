#ifndef CHISTOCLOUD_APP_DELEGATE_H
#define CHISTOCLOUD_APP_DELEGATE_H

#import <UIKit/UIKit.h>

extern NSString *const OTWirelessDataAvailableNotification;

@interface OTAppDelegate : NSObject <UIApplicationDelegate> {
    UIWindow *_window;
}
@property (nonatomic, retain) UIWindow *window;
@end

#endif /* CHISTOCLOUD_APP_DELEGATE_H */
