#ifndef CHISTOCLOUD_TRACK_CELL_H
#define CHISTOCLOUD_TRACK_CELL_H

#import <UIKit/UIKit.h>
#import "OTModels.h"

/* a text-only track row: title, performer line and duration/play count */
@interface OTTrackCell : UITableViewCell
@property (nonatomic, retain) OTTrack *track;
@property (nonatomic, assign) BOOL hidePlayCount;
+ (CGFloat)height;
- (void)configureWithTrack:(OTTrack *)track;
@end

#endif /* CHISTOCLOUD_TRACK_CELL_H */
