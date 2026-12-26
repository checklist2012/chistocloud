#ifndef CHISTOCLOUD_USER_CELL_H
#define CHISTOCLOUD_USER_CELL_H

#import <UIKit/UIKit.h>
#import "OTModels.h"

@interface OTUserCell : UITableViewCell
@property (nonatomic, retain) OTUser *user;
+ (CGFloat)height;
- (void)configureWithUser:(OTUser *)user;
@end

#endif /* CHISTOCLOUD_USER_CELL_H */
