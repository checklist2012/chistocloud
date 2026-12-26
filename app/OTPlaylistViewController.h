#ifndef CHISTOCLOUD_PLAYLIST_VIEW_CONTROLLER_H
#define CHISTOCLOUD_PLAYLIST_VIEW_CONTROLLER_H

#import <UIKit/UIKit.h>
#import "OTModels.h"

@interface OTPlaylistViewController : UIViewController
- (id)initWithPlaylist:(OTPlaylist *)playlist;
@property (nonatomic, retain) OTPlaylist *playlist;
@end

#endif /* CHISTOCLOUD_PLAYLIST_VIEW_CONTROLLER_H */
