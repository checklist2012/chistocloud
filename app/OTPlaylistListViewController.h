#ifndef CHISTOCLOUD_PLAYLIST_LIST_VIEW_CONTROLLER_H
#define CHISTOCLOUD_PLAYLIST_LIST_VIEW_CONTROLLER_H

#import <UIKit/UIKit.h>

typedef void (^OTPlaylistPageLoader)(NSString *nextHref,
                                     void (^completion)(NSArray *playlists, NSString *nextHref, NSError *error));

@interface OTPlaylistListViewController : UIViewController
- (id)initWithTitle:(NSString *)title loader:(OTPlaylistPageLoader)loader;
+ (instancetype)downloads;
- (void)reload;
@end

#endif /* CHISTOCLOUD_PLAYLIST_LIST_VIEW_CONTROLLER_H */
