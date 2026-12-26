#ifndef CHISTOCLOUD_AUDIO_ENGINE_H
#define CHISTOCLOUD_AUDIO_ENGINE_H

#import <Foundation/Foundation.h>

@class OTAudioEngine;

typedef enum {
    OTAudioEngineStateIdle = 0,
    OTAudioEngineStateLoading,
    OTAudioEngineStatePlaying,
    OTAudioEngineStatePaused,
    OTAudioEngineStateEnded,
    OTAudioEngineStateFailed
} OTAudioEngineState;

/* the engine is the only audio output; every callback runs on the main thread */
@protocol OTAudioEngineDelegate <NSObject>
- (void)audioEngine:(OTAudioEngine *)engine didChangeState:(OTAudioEngineState)state;
- (void)audioEngineDidUpdateInfo:(OTAudioEngine *)engine;
- (void)audioEngineDidFinishTrack:(OTAudioEngine *)engine;
@end

/* one aac hls stream decoded by AudioToolbox AudioQueue; position comes from AudioQueueGetCurrentTime */
@interface OTAudioEngine : NSObject
@property (nonatomic, assign) id<OTAudioEngineDelegate> delegate;
@property (nonatomic, readonly) OTAudioEngineState state;
@property (nonatomic, readonly, getter=isPlaying) BOOL playing;
@property (nonatomic, readonly) NSTimeInterval position;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly) float loadProgress;
@property (nonatomic, readonly) NSString *failureMessage;

/* autoplay no keeps loading the stream but leaves it paused at the start */
- (void)loadURLString:(NSString *)URLString duration:(NSTimeInterval)duration progressive:(BOOL)progressive autoplay:(BOOL)autoplay;
- (void)pause;
- (void)resume;
- (void)seekToTime:(NSTimeInterval)time;
- (void)stop;
- (void)stopForTransition;
@end

#endif /* CHISTOCLOUD_AUDIO_ENGINE_H */
