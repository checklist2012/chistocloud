#ifndef CHISTOCLOUD_PLAYER_H
#define CHISTOCLOUD_PLAYER_H

#import <Foundation/Foundation.h>
#import "OTModels.h"

extern NSString * const OTPlayerDidChangeNotification;
extern NSString * const OTPlayerDidTickNotification;

typedef enum {
    OTPlayerStateIdle = 0,
    OTPlayerStateLoading,
    OTPlayerStatePlaying,
    OTPlayerStatePaused,
    OTPlayerStateEnded,
    OTPlayerStateFailed
} OTPlayerState;

typedef enum {
    OTPlayerRepeatOff = 0,
    OTPlayerRepeatAll,
    OTPlayerRepeatOne
} OTPlayerRepeatMode;

/* the one audio output of the app; all changes are posted on the main thread */
@interface OTPlayer : NSObject
+ (OTPlayer *)sharedPlayer;

@property (nonatomic, readonly) OTTrack *track;
@property (nonatomic, readonly) NSArray *queue;
@property (nonatomic, readonly) NSArray *recentTracks;
@property (nonatomic, readonly) NSUInteger queueIndex;
@property (nonatomic, readonly) NSUInteger queueGeneration;
- (BOOL)needsPageForQueue:(NSUInteger)generation;
- (void)appendPage:(NSArray *)tracks toQueue:(NSUInteger)generation;
@property (nonatomic, readonly) BOOL hasNextTrack;
@property (nonatomic, readonly) OTPlayerState state;
@property (nonatomic, readonly) BOOL showsLoadingIndicator;
@property (nonatomic, readonly, getter=isPlaying) BOOL playing;
@property (nonatomic, readonly) NSTimeInterval position;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly) BOOL preview;
@property (nonatomic, readonly) float loadProgress;
@property (nonatomic, readonly) NSString *failureMessage;
@property (nonatomic, readonly, getter=isShuffling) BOOL shuffling;
@property (nonatomic, readonly) OTPlayerRepeatMode repeatMode;

- (void)playList:(NSArray *)tracks shuffled:(BOOL)shuffled;
- (void)playTracks:(NSArray *)tracks startingAt:(NSUInteger)index;
- (BOOL)startStationWithTracks:(NSArray *)tracks forTrack:(OTTrack *)seed;
- (void)playTrack:(OTTrack *)track;
- (void)enqueueTracks:(NSArray *)tracks afterCurrent:(BOOL)afterCurrent;
- (void)removeQueueTrackAtIndex:(NSUInteger)index;
- (void)playQueueIndex:(NSUInteger)index;
- (void)togglePlayPause;
- (void)pause;
- (void)resume;
- (void)next;
- (void)previous;
- (void)seekToTime:(NSTimeInterval)time;
- (void)setShuffling:(BOOL)shuffling;
- (void)setRepeatMode:(OTPlayerRepeatMode)mode;
- (void)stop;
- (BOOL)isCurrentTrack:(OTTrack *)track;
@end

#endif /* CHISTOCLOUD_PLAYER_H */
