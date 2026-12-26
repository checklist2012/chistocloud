#ifndef CHISTOCLOUD_USER_VIEW_CONTROLLER_H
#define CHISTOCLOUD_USER_VIEW_CONTROLLER_H

#import <UIKit/UIKit.h>
#import "OTModels.h"

@interface OTUserViewController : UIViewController
- (id)initWithUser:(OTUser *)user;
@property (nonatomic, retain) OTUser *user;
@end

#endif /* CHISTOCLOUD_USER_VIEW_CONTROLLER_H */
