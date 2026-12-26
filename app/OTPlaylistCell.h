#ifndef CHISTOCLOUD_PLAYLIST_CELL_H
#define CHISTOCLOUD_PLAYLIST_CELL_H

#import <UIKit/UIKit.h>
#import "OTModels.h"

@interface OTPlaylistCell : UITableViewCell
@property (nonatomic, retain) OTPlaylist *playlist;
+ (CGFloat)height;
- (void)configureWithPlaylist:(OTPlaylist *)playlist;
@end

#endif /* CHISTOCLOUD_PLAYLIST_CELL_H */
