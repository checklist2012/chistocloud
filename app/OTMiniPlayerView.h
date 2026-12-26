#ifndef CHISTOCLOUD_MINI_PLAYER_VIEW_H
#define CHISTOCLOUD_MINI_PLAYER_VIEW_H

#import <UIKit/UIKit.h>

@class OTMiniPlayerView;

@protocol OTMiniPlayerViewDelegate <NSObject>
@optional
- (void)miniPlayerViewDidTap:(OTMiniPlayerView *)view;
@end

/* the strip above the tab bar; play, pause, follow and like are handled here, a tap asks its owner to show the player */
@interface OTMiniPlayerView : UIView
@property (nonatomic, assign) id<OTMiniPlayerViewDelegate> delegate;
+ (CGFloat)preferredHeight;
- (void)refresh;
@end

#endif /* CHISTOCLOUD_MINI_PLAYER_VIEW_H */
