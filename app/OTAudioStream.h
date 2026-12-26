#ifndef CHISTOCLOUD_AUDIO_STREAM_H
#define CHISTOCLOUD_AUDIO_STREAM_H

#import <Foundation/Foundation.h>

@class OTAudioStream;
@class OTAudioStreamPacket;

/* a packet is one aac access unit decoded from a fragmented mp4 segment */
@interface OTAudioStreamPacket : NSObject
@property (nonatomic, readonly, retain) NSData *data;
@property (nonatomic, readonly) NSTimeInterval duration;
- (id)initWithData:(NSData *)data duration:(NSTimeInterval)duration;
@end

@protocol OTAudioStreamDelegate <NSObject>
- (void)audioStreamRequiresSystemPlayback:(OTAudioStream *)stream;
- (void)audioStreamDidChange:(OTAudioStream *)stream;
- (void)audioStream:(OTAudioStream *)stream didFailWithMessage:(NSString *)message;
@end

/* one reusable hls loader; everything runs on the main thread and it deletes stale http results by generation */
@interface OTAudioStream : NSObject
@property (nonatomic, assign) id<OTAudioStreamDelegate> delegate;
@property (nonatomic, readonly) BOOL hasFormat;
@property (nonatomic, readonly) uint32_t sampleRate;
@property (nonatomic, readonly) uint16_t channelCount;
@property (nonatomic, readonly) uint32_t framesPerPacket;
@property (nonatomic, readonly) uint8_t objectType;
@property (nonatomic, readonly) NSData *magicCookie;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly) float loadProgress;
@property (nonatomic, readonly) BOOL finished;
@property (nonatomic, readonly) BOOL failed;
@property (nonatomic, readonly) NSString *failureMessage;
@property (nonatomic, readonly) NSUInteger bufferedPacketCount;

/* new source or seek; startTime is clamped to the playlist after it arrives */
- (void)loadURLString:(NSString *)URLString startTime:(NSTimeInterval)startTime;
- (void)seekToTime:(NSTimeInterval)time;
- (OTAudioStreamPacket *)peekPacket;
- (OTAudioStreamPacket *)dequeuePacket;
/* forget the source and ignore every response still in flight */
- (void)stop;
@end

#endif /* CHISTOCLOUD_AUDIO_STREAM_H */
