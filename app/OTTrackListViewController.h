#ifndef CHISTOCLOUD_TRACK_LIST_VIEW_CONTROLLER_H
#define CHISTOCLOUD_TRACK_LIST_VIEW_CONTROLLER_H

#import <UIKit/UIKit.h>

typedef void (^OTTrackPageLoader)(NSString *nextHref,
                                  void (^completion)(NSArray *tracks, NSString *nextHref, NSError *error));

/* a reusable paged track list; selection plays the list and opens the track page */
@interface OTTrackListViewController : UIViewController
- (id)initWithTitle:(NSString *)title loader:(OTTrackPageLoader)loader;
- (id)initWithTitle:(NSString *)title tracks:(NSArray *)tracks;
+ (instancetype)downloads;
+ (instancetype)likesForUserID:(long long)userID;
- (void)reload;
@end

#endif /* CHISTOCLOUD_TRACK_LIST_VIEW_CONTROLLER_H */
