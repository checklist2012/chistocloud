#ifndef CHISTOCLOUD_USER_LIST_VIEW_CONTROLLER_H
#define CHISTOCLOUD_USER_LIST_VIEW_CONTROLLER_H

#import <UIKit/UIKit.h>

typedef void (^OTUserPageLoader)(NSString *nextHref,
                                 void (^completion)(NSArray *users, NSString *nextHref, NSError *error));

@interface OTUserListViewController : UIViewController
- (id)initWithTitle:(NSString *)title loader:(OTUserPageLoader)loader;
- (void)reload;
@end

#endif /* CHISTOCLOUD_USER_LIST_VIEW_CONTROLLER_H */
