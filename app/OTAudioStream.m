#import "OTAudioStream.h"
#import "OTHTTPClient.h"
#import "ot_hls.h"
#import "ot_mp4.h"
#include "ot_read_ahead.h"

#import <dispatch/dispatch.h>
#include <stdlib.h>
#include <string.h>

static const NSUInteger OTStreamMaxPlaylistDepth = 2;
static const NSUInteger OTStreamMaxPlaylistBytes = OT_HLS_DEFAULT_MAX_PLAYLIST_BYTES;
static const NSUInteger OTStreamMaxInitBytes = 1024u * 1024u;
static const NSUInteger OTStreamMaxSegmentBytes = 4u * 1024u * 1024u;
static const NSUInteger OTStreamMaxRangedResponseBytes = 8u * 1024u * 1024u;
/* one failing request is tried twice more before playback reports failure */
static const NSUInteger OTStreamMaxRetries = 2;
static const NSTimeInterval OTStreamPlaylistTimeout = 20.0;
static const NSTimeInterval OTStreamDataTimeout = 30.0;

typedef enum {
    OTStreamRequestPlaylist = 1,
    OTStreamRequestMap,
    OTStreamRequestSegment
} OTStreamRequestKind;

@implementation OTAudioStreamPacket

@synthesize data = _data;
@synthesize duration = _duration;

- (id)initWithData:(NSData *)data duration:(NSTimeInterval)duration {
    self = [super init];
    if (!self) return nil;
    _data = [data retain];
    _duration = duration;
    return self;
}

- (void)dealloc {
    [_data release];
    [super dealloc];
}

@end

@interface OTStreamRequest : NSObject
@property (nonatomic, assign) OTStreamRequestKind kind;
@property (nonatomic, assign) uint64_t generation;
@property (nonatomic, assign) BOOL hasByteRange;
@property (nonatomic, assign) uint64_t rangeOffset;
@property (nonatomic, assign) uint64_t rangeLength;
@property (nonatomic, assign) NSUInteger segmentIndex;
@property (nonatomic, assign) int mapIndex;
@end

@implementation OTStreamRequest
@synthesize kind = _kind;
@synthesize generation = _generation;
@synthesize hasByteRange = _hasByteRange;
@synthesize rangeOffset = _rangeOffset;
@synthesize rangeLength = _rangeLength;
@synthesize segmentIndex = _segmentIndex;
@synthesize mapIndex = _mapIndex;
@end

static NSString *OTStreamHLSFailure(ot_hls_status status) {
    switch (status) {
        case OT_HLS_ERR_TOO_LARGE: return @"audio playlist is too large";
        case OT_HLS_ERR_LINE_TOO_LONG: return @"audio playlist line is too long";
        case OT_HLS_ERR_URL_TOO_LONG: return @"audio playlist URL is too long";
        case OT_HLS_ERR_NUL_BYTE: return @"audio playlist contains a null byte";
        case OT_HLS_ERR_NOT_PLAYLIST: return @"audio playlist is not an m3u8 playlist";
        case OT_HLS_ERR_EMPTY_PLAYLIST: return @"audio playlist is empty";
        case OT_HLS_ERR_MIXED_PLAYLIST: return @"audio playlist mixes master and media tags";
        case OT_HLS_ERR_UNSUPPORTED: return @"audio playlist uses an unsupported feature";
        case OT_HLS_ERR_INVALID_URL: return @"audio playlist contains an invalid URL";
        case OT_HLS_ERR_NO_SEGMENTS: return @"audio playlist has no segments";
        case OT_HLS_ERR_NO_VARIANT: return @"audio master playlist has no playable variant";
        case OT_HLS_ERR_NO_MEMORY: return @"audio playlist is too large to load";
        default: return @"audio playlist is malformed";
    }
}

static NSString *OTStreamMP4Failure(ot_mp4_status status) {
    switch (status) {
        case OT_MP4_ERR_TRUNCATED: return @"audio segment is truncated";
        case OT_MP4_ERR_UNSUPPORTED: return @"audio segment uses an unsupported mp4 feature";
        case OT_MP4_ERR_NO_TRACK: return @"audio segment has no audio track";
        case OT_MP4_ERR_NO_ASC: return @"audio init segment has no aac decoder config";
        case OT_MP4_ERR_ASC: return @"audio init segment has an invalid aac decoder config";
        case OT_MP4_ERR_NO_SAMPLES: return @"audio segment has no samples";
        case OT_MP4_ERR_LIMIT: return @"audio segment has too many samples";
        case OT_MP4_ERR_NO_MEMORY: return @"audio segment is too large to parse";
        case OT_MP4_ERR_BOX_COUNT: return @"audio segment has too many boxes";
        default: return @"audio segment is malformed";
    }
}

static BOOL OTStreamInitEqual(const ot_mp4_init *first, const ot_mp4_init *second) {
    if (first->track_id != second->track_id || first->timescale != second->timescale ||
        first->sample_rate != second->sample_rate ||
        first->channel_count != second->channel_count ||
        first->frames_per_packet != second->frames_per_packet ||
        first->object_type != second->object_type ||
        first->sample_rate_index != second->sample_rate_index ||
        first->asc_size != second->asc_size) {
        return NO;
    }
    return memcmp(first->asc, second->asc, first->asc_size) == 0;
}

static BOOL OTStreamURLIsHTTP(NSString *URLString) {
    if (URLString.length == 0) return NO;
    NSURL *URL = [NSURL URLWithString:URLString];
    NSString *scheme = [[URL scheme] lowercaseString];
    return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
}

static NSString *OTStreamRequestLabel(OTStreamRequestKind kind) {
    switch (kind) {
        case OTStreamRequestPlaylist: return @"audio playlist";
        case OTStreamRequestMap: return @"audio init segment";
        case OTStreamRequestSegment: return @"audio segment";
    }
    return @"audio resource";
}

@interface OTAudioStream () {
    id<OTAudioStreamDelegate> _delegate;
    NSString *_sourceURLString;
    NSString *_playlistURLString;
    ot_hls_playlist _playlist;
    BOOL _hasMediaPlaylist;
    NSUInteger _playlistDepth;
    ot_mp4_init _initInfo;
    BOOL _hasInitInfo;
    int _loadedMapIndex;
    NSData *_magicCookie;
    NSMutableArray *_packets;
    ot_read_ahead _readAhead;
    NSUInteger _nextSegmentIndex;
    NSTimeInterval _desiredStartTime;
    NSTimeInterval _trimStartTime;
    BOOL _trimPending;
    double _loadedDuration;
    NSTimeInterval _duration;
    float _loadProgress;
    uint64_t _operationGeneration;
    BOOL _requestInFlight;
    OTHTTPClient *_streamHTTPClient;
    NSUInteger _failures;
    BOOL _retryScheduled;
    BOOL _finished;
    BOOL _failed;
    NSString *_failureMessage;
    BOOL _stopped;
}

- (void)resetSourceState;
- (void)clearSegmentQueues;
- (void)notifyChange;
- (void)failWithMessage:(NSString *)message;
- (void)retryOrFailWithMessage:(NSString *)message;
- (void)scheduleFetch;
- (void)maybeFinish;
- (void)prepareMediaPlaylistStart;
- (void)updateLoadProgress;
- (void)beginPlaylistRequest;
- (void)beginMapRequestAtIndex:(NSUInteger)mapIndex;
- (void)beginSegmentRequestAtIndex:(NSUInteger)segmentIndex;
- (void)beginRequest:(OTStreamRequest *)request;
- (void)handleResponse:(OTStreamRequest *)request data:(NSData *)data
              response:(NSHTTPURLResponse *)response error:(NSError *)error;
- (void)handlePlaylistData:(NSData *)data;
- (void)handleMapData:(NSData *)data mapIndex:(int)mapIndex;
- (void)handleSegmentData:(NSData *)data segmentIndex:(NSUInteger)segmentIndex;
@end

@implementation OTAudioStream

@synthesize delegate = _delegate;

- (id)init {
    self = [super init];
    if (!self) return nil;
    _packets = [[NSMutableArray alloc] init];
    _streamHTTPClient = [[OTHTTPClient alloc] init];
    _loadedMapIndex = -1;
    memset(&_playlist, 0, sizeof(_playlist));
    memset(&_initInfo, 0, sizeof(_initInfo));
    return self;
}

- (void)dealloc {
    [self resetSourceState];
    [_streamHTTPClient cancelAll];
    [_streamHTTPClient release];
    [_packets release];
    [_sourceURLString release];
    [_playlistURLString release];
    [_failureMessage release];
    [super dealloc];
}

- (BOOL)hasFormat { return _hasInitInfo; }
- (uint32_t)sampleRate { return _initInfo.sample_rate; }
- (uint16_t)channelCount { return _initInfo.channel_count; }
- (uint32_t)framesPerPacket { return _initInfo.frames_per_packet; }
- (uint8_t)objectType { return _initInfo.object_type; }
- (NSData *)magicCookie { return _magicCookie; }
- (NSTimeInterval)duration { return _duration; }
- (float)loadProgress { return _loadProgress; }
- (BOOL)finished { return _finished; }
- (BOOL)failed { return _failed; }
- (NSString *)failureMessage { return _failureMessage; }
- (NSUInteger)bufferedPacketCount { return _packets.count; }

- (void)resetSourceState {
    [self clearSegmentQueues];
    ot_hls_playlist_free(&_playlist);
    memset(&_playlist, 0, sizeof(_playlist));
    _hasMediaPlaylist = NO;
    memset(&_initInfo, 0, sizeof(_initInfo));
    _hasInitInfo = NO;
    _loadedMapIndex = -1;
    [_magicCookie release];
    _magicCookie = nil;
}

- (void)clearSegmentQueues {
    [_packets removeAllObjects];
    ot_read_ahead_reset(&_readAhead);
}

- (void)notifyChange {
    id<OTAudioStreamDelegate> delegate = _delegate;
    if ([delegate respondsToSelector:@selector(audioStreamDidChange:)]) {
        [delegate audioStreamDidChange:self];
    }
}

- (void)failWithMessage:(NSString *)message {
    if (_failed) return;
    [_failureMessage release];
    _failureMessage = [message copy];
    _failed = YES;
    _finished = YES;
    _retryScheduled = NO;
    id<OTAudioStreamDelegate> delegate = _delegate;
    if ([delegate respondsToSelector:@selector(audioStream:didFailWithMessage:)]) {
        [delegate audioStream:self didFailWithMessage:_failureMessage];
    }
}

- (void)retryOrFailWithMessage:(NSString *)message {
    if (_failures < OTStreamMaxRetries) {
        uint64_t generation = _operationGeneration;
        NSUInteger attempt = _failures + 1;
        NSTimeInterval delay = 0.5 * (NSTimeInterval)attempt;
        _failures = attempt;
        _retryScheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * (NSTimeInterval)NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (generation != _operationGeneration) return;
            _retryScheduled = NO;
            [self scheduleFetch];
        });
        return;
    }
    [self failWithMessage:message];
}

- (void)loadURLString:(NSString *)URLString startTime:(NSTimeInterval)startTime {
    _operationGeneration++;
    [_streamHTTPClient cancelAll];
    _requestInFlight = NO;
    _stopped = NO;
    _failed = NO;
    _finished = NO;
    _retryScheduled = NO;
    _failures = 0;
    [_failureMessage release];
    _failureMessage = nil;
    _desiredStartTime = startTime > 0.0 ? startTime : 0.0;
    _trimStartTime = _desiredStartTime;
    _trimPending = _desiredStartTime > 0.0;
    _playlistDepth = 0;
    _duration = 0.0;
    _loadedDuration = 0.0;
    _loadProgress = 0.0f;
    _nextSegmentIndex = 0;
    [self resetSourceState];
    [_sourceURLString release];
    _sourceURLString = [URLString copy];
    [_playlistURLString release];
    _playlistURLString = [URLString copy];
    /* ot_url and ot_hls accept only http and https bases; a local source needs its own loader */
    if (!OTStreamURLIsHTTP(_sourceURLString)) {
        [self failWithMessage:@"audio source must be an http or https URL"];
        return;
    }
    [self scheduleFetch];
}

- (void)seekToTime:(NSTimeInterval)time {
    if (_sourceURLString.length == 0 || _stopped) return;
    _operationGeneration++;
    [_streamHTTPClient cancelAll];
    _requestInFlight = NO;
    _failed = NO;
    _finished = NO;
    _retryScheduled = NO;
    _failures = 0;
    [_failureMessage release];
    _failureMessage = nil;
    _desiredStartTime = time > 0.0 ? time : 0.0;
    _trimStartTime = _desiredStartTime;
    _trimPending = _desiredStartTime > 0.0;
    _loadedDuration = 0.0;
    _loadProgress = 0.0f;
    [self clearSegmentQueues];
    _nextSegmentIndex = 0;
    if (_hasMediaPlaylist) {
        [self prepareMediaPlaylistStart];
    }
    [self scheduleFetch];
}

- (void)stop {
    _operationGeneration++;
    [_streamHTTPClient cancelAll];
    _requestInFlight = NO;
    _stopped = YES;
    _failed = NO;
    _finished = YES;
    _retryScheduled = NO;
    _failures = 0;
    _duration = 0.0;
    _loadedDuration = 0.0;
    _loadProgress = 0.0f;
    _desiredStartTime = 0.0;
    _trimStartTime = 0.0;
    _trimPending = NO;
    _playlistDepth = 0;
    _nextSegmentIndex = 0;
    [self resetSourceState];
    [_sourceURLString release];
    _sourceURLString = nil;
    [_playlistURLString release];
    _playlistURLString = nil;
    [_failureMessage release];
    _failureMessage = nil;
}

- (OTAudioStreamPacket *)peekPacket {
    if (_packets.count == 0) return nil;
    return [_packets objectAtIndex:0];
}

- (OTAudioStreamPacket *)dequeuePacket {
    if (_packets.count == 0) return nil;
    OTAudioStreamPacket *packet = [[_packets objectAtIndex:0] retain];
    [_packets removeObjectAtIndex:0];
    if (ot_read_ahead_consume(&_readAhead)) {
        if (_nextSegmentIndex < _playlist.segment_count) {
            [self scheduleFetch];
        } else if (!_requestInFlight && !_retryScheduled && !_readAhead.current) {
            _finished = YES;
        }
    }
    return [packet autorelease];
}

- (void)prepareMediaPlaylistStart {
    double target = _desiredStartTime;
    size_t index = 0;

    if (!(target >= 0.0)) target = 0.0;
    if (_duration > 0.0 && target >= _duration) {
        target = _duration > 0.05 ? _duration - 0.05 : 0.0;
    }
    if (_playlist.segment_count == 0) {
        _nextSegmentIndex = 0;
        return;
    }
    if (target > 0.0 &&
        ot_hls_segment_at_time(&_playlist, target, &index) != OT_HLS_OK) {
        index = 0;
    }
    if (index >= _playlist.segment_count) index = _playlist.segment_count - 1;
    _nextSegmentIndex = index;
    _trimStartTime = target;
    _trimPending = target > 0.0;
    _desiredStartTime = target;
}

- (void)updateLoadProgress {
    double progress;
    if (_duration <= 0.0) {
        _loadProgress = 0.0f;
        return;
    }
    progress = _loadedDuration / _duration;
    if (progress < 0.0) progress = 0.0;
    if (progress > 1.0) progress = 1.0;
    _loadProgress = (float)progress;
}

- (void)maybeFinish {
    if (_stopped || _failed || _finished || _requestInFlight || _retryScheduled) return;
    if (!_hasMediaPlaylist || _readAhead.current ||
        _nextSegmentIndex < _playlist.segment_count) {
        return;
    }
    _finished = YES;
    [self notifyChange];
}

- (void)scheduleFetch {
    ot_hls_segment *segment;
    int mapIndex;

    if (_stopped || _failed || _finished || _requestInFlight || _retryScheduled) return;
    if (_sourceURLString.length == 0) return;
    if (!_hasMediaPlaylist) {
        [self beginPlaylistRequest];
        return;
    }
    if (_playlist.segment_count == 0) {
        [self failWithMessage:@"audio playlist has no segments"];
        return;
    }
    if (_nextSegmentIndex >= _playlist.segment_count) {
        [self maybeFinish];
        return;
    }
    segment = &_playlist.segments[_nextSegmentIndex];
    mapIndex = segment->map_index;
    if (mapIndex < 0 || (size_t)mapIndex >= _playlist.map_count) {
        [self failWithMessage:@"audio segment has no init map"];
        return;
    }
    if (!_hasInitInfo || _loadedMapIndex != mapIndex) {
        [self beginMapRequestAtIndex:(NSUInteger)mapIndex];
        return;
    }
    if (_readAhead.next) return;
    [self beginSegmentRequestAtIndex:_nextSegmentIndex];
}

- (void)beginPlaylistRequest {
    OTStreamRequest *request = [[OTStreamRequest alloc] init];
    request.kind = OTStreamRequestPlaylist;
    [self beginRequest:request];
    [request release];
}

- (void)beginMapRequestAtIndex:(NSUInteger)mapIndex {
    OTStreamRequest *request;
    ot_hls_map *map;

    if (mapIndex >= _playlist.map_count) {
        [self failWithMessage:@"audio playlist refers to a missing init map"];
        return;
    }
    map = &_playlist.maps[mapIndex];
    request = [[OTStreamRequest alloc] init];
    request.kind = OTStreamRequestMap;
    request.mapIndex = (int)mapIndex;
    request.hasByteRange = map->has_byte_range != 0;
    request.rangeOffset = map->byte_range_offset;
    request.rangeLength = map->byte_range_length;
    [self beginRequest:request];
    [request release];
}

- (void)beginSegmentRequestAtIndex:(NSUInteger)segmentIndex {
    OTStreamRequest *request;
    ot_hls_segment *segment;

    if (segmentIndex >= _playlist.segment_count) return;
    segment = &_playlist.segments[segmentIndex];
    request = [[OTStreamRequest alloc] init];
    request.kind = OTStreamRequestSegment;
    request.segmentIndex = segmentIndex;
    request.hasByteRange = segment->has_byte_range != 0;
    request.rangeOffset = segment->byte_range_offset;
    request.rangeLength = segment->byte_range_length;
    [self beginRequest:request];
    [request release];
}

- (void)beginRequest:(OTStreamRequest *)request {
    NSString *URLString;
    NSURL *URL;
    NSMutableURLRequest *URLRequest;
    NSTimeInterval timeout;
    NSUInteger maxResponse;

    if (request.kind == OTStreamRequestPlaylist) {
        URLString = _playlistURLString;
        timeout = OTStreamPlaylistTimeout;
        maxResponse = OTStreamMaxPlaylistBytes;
    } else if (request.kind == OTStreamRequestMap) {
        if (request.mapIndex < 0 || (size_t)request.mapIndex >= _playlist.map_count) {
            [self failWithMessage:@"audio playlist refers to a missing init map"];
            return;
        }
        URLString = [NSString stringWithUTF8String:_playlist.maps[request.mapIndex].uri];
        timeout = OTStreamDataTimeout;
        maxResponse = request.hasByteRange ? OTStreamMaxRangedResponseBytes : OTStreamMaxInitBytes;
    } else {
        if (request.segmentIndex >= _playlist.segment_count) return;
        URLString = [NSString stringWithUTF8String:_playlist.segments[request.segmentIndex].uri];
        timeout = OTStreamDataTimeout;
        maxResponse = request.hasByteRange ? OTStreamMaxRangedResponseBytes : OTStreamMaxSegmentBytes;
    }
    if (!OTStreamURLIsHTTP(URLString)) {
        [self failWithMessage:@"audio resource URL is not http or https"];
        return;
    }
    URL = [NSURL URLWithString:URLString];
    if (!URL) {
        [self failWithMessage:@"audio resource URL is invalid"];
        return;
    }
    URLRequest = [NSMutableURLRequest requestWithURL:URL
                                         cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                     timeoutInterval:timeout];
    [URLRequest setHTTPMethod:@"GET"];
    if (request.hasByteRange) {
        unsigned long long end;
        if (request.rangeLength == 0 ||
            request.rangeOffset > UINT64_MAX - request.rangeLength) {
            [self failWithMessage:@"audio byte range is invalid"];
            return;
        }
        end = request.rangeOffset + request.rangeLength - 1;
        [URLRequest setValue:[NSString stringWithFormat:@"bytes=%llu-%llu",
                             (unsigned long long)request.rangeOffset,
                             (unsigned long long)end]
          forHTTPHeaderField:@"Range"];
    }
    request.generation = _operationGeneration;
    _requestInFlight = YES;
    [_streamHTTPClient performRequest:URLRequest
                                maxResponseSize:maxResponse
                                     completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        [self handleResponse:request data:data response:response error:error];
    }];
}

- (void)handleResponse:(OTStreamRequest *)request data:(NSData *)data
              response:(NSHTTPURLResponse *)response error:(NSError *)error {
    NSInteger status;
    NSData *body = data;
    NSString *label = OTStreamRequestLabel(request.kind);

    if (request.generation != _operationGeneration) {
        return;
    }
    _requestInFlight = NO;
    if (_stopped || _failed) return;
    if (error != nil) {
        if ([error.domain isEqualToString:OTHTTPErrorDomain]) {
            switch (error.code) {
                case OTHTTPErrorResponseTooLarge:
                    [self failWithMessage:[NSString stringWithFormat:@"%@ is too large", label]];
                    return;
                case OTHTTPErrorCertificate:
                case OTHTTPErrorTrustBundle:
                case OTHTTPErrorTLSError:
                case OTHTTPErrorUnsupportedScheme:
                case OTHTTPErrorInvalidRequest:
                case OTHTTPErrorInvalidURL:
                case OTHTTPErrorUnsupported:
                    [self failWithMessage:[NSString stringWithFormat:@"%@ request failed", label]];
                    return;
                default:
                    break;
            }
        }
        [self retryOrFailWithMessage:[NSString stringWithFormat:@"%@ request failed", label]];
        return;
    }
    if (![response isKindOfClass:[NSHTTPURLResponse class]]) {
        [self failWithMessage:[NSString stringWithFormat:@"%@ response is invalid", label]];
        return;
    }
    status = [response statusCode];
    if (status == 408 || status == 429 || (status >= 500 && status <= 599)) {
        [self retryOrFailWithMessage:[NSString stringWithFormat:@"%@ request failed (HTTP %ld)",
                                      label, (long)status]];
        return;
    }
    if (status != 200 && status != 206) {
        [self failWithMessage:[NSString stringWithFormat:@"%@ request failed (HTTP %ld)",
                               label, (long)status]];
        return;
    }
    if (!request.hasByteRange && status != 200) {
        [self failWithMessage:[NSString stringWithFormat:@"%@ response is partial", label]];
        return;
    }
    if (data.length == 0) {
        [self retryOrFailWithMessage:[NSString stringWithFormat:@"%@ response is empty", label]];
        return;
    }
    if (request.hasByteRange) {
        if (status == 200) {
            if (data.length > OTStreamMaxRangedResponseBytes) {
                [self failWithMessage:[NSString stringWithFormat:@"%@ response is too large", label]];
                return;
            }
            if (request.rangeOffset > data.length ||
                request.rangeLength > (uint64_t)data.length - request.rangeOffset) {
                [self failWithMessage:[NSString stringWithFormat:@"%@ range response is short", label]];
                return;
            }
            body = [data subdataWithRange:NSMakeRange((NSUInteger)request.rangeOffset,
                                                      (NSUInteger)request.rangeLength)];
        } else if (data.length != request.rangeLength) {
            [self failWithMessage:[NSString stringWithFormat:@"%@ range response is short", label]];
            return;
        }
    }
    _failures = 0;
    if (request.kind == OTStreamRequestPlaylist) {
        if (body.length > OTStreamMaxPlaylistBytes) {
            [self failWithMessage:@"audio playlist is too large"];
            return;
        }
        // relative segments belong to the final playlist URL after CDN redirects
        NSString *base = response.URL.absoluteString;
        if (base.length && ![base isEqualToString:_playlistURLString]) {
            [_playlistURLString release];
            _playlistURLString = [base copy];
        }
        [self handlePlaylistData:body];
    } else if (request.kind == OTStreamRequestMap) {
        if (body.length > OTStreamMaxInitBytes) {
            [self failWithMessage:@"audio init segment is too large"];
            return;
        }
        [self handleMapData:body mapIndex:request.mapIndex];
    } else {
        if (body.length > OTStreamMaxSegmentBytes) {
            [self failWithMessage:@"audio segment is too large"];
            return;
        }
        [self handleSegmentData:body segmentIndex:request.segmentIndex];
    }
}

- (void)handlePlaylistData:(NSData *)data {
    ot_hls_playlist parsed;
    ot_hls_status status;
    size_t index;

    memset(&parsed, 0, sizeof(parsed));
    status = ot_hls_parse((const char *)data.bytes, data.length,
                          [_playlistURLString UTF8String], NULL, &parsed);
    if (status != OT_HLS_OK) {
        [self failWithMessage:OTStreamHLSFailure(status)];
        return;
    }
    if (parsed.kind == OT_HLS_KIND_MASTER) {
        const char *mediaURL = NULL;
        NSString *nextURL;
        ot_hls_status selectStatus;

        if (_playlistDepth >= OTStreamMaxPlaylistDepth) {
            ot_hls_playlist_free(&parsed);
            [self failWithMessage:@"audio master playlist nesting is too deep"];
            return;
        }
        selectStatus = ot_hls_master_media_url(&parsed, NULL, &mediaURL);
        if (selectStatus != OT_HLS_OK || mediaURL == NULL) {
            ot_hls_playlist_free(&parsed);
            [self failWithMessage:@"audio master playlist has no playable variant"];
            return;
        }
        nextURL = [NSString stringWithUTF8String:mediaURL];
        if (!OTStreamURLIsHTTP(nextURL)) {
            ot_hls_playlist_free(&parsed);
            [self failWithMessage:@"audio playlist URL is not http or https"];
            return;
        }
        ot_hls_playlist_free(&parsed);
        _playlistDepth++;
        [_playlistURLString release];
        _playlistURLString = [nextURL copy];
        [self scheduleFetch];
        return;
    }
    if (parsed.kind != OT_HLS_KIND_MEDIA) {
        ot_hls_playlist_free(&parsed);
        [self failWithMessage:@"audio playlist has an unexpected kind"];
        return;
    }
    if (!parsed.has_endlist) {
        ot_hls_playlist_free(&parsed);
        [self failWithMessage:@"audio playlist has no end marker"];
        return;
    }
    if (parsed.segment_count == 0) {
        ot_hls_playlist_free(&parsed);
        [self failWithMessage:@"audio playlist has no segments"];
        return;
    }
    if (parsed.key_count > 0) {
        ot_hls_playlist_free(&parsed);
        [_delegate audioStreamRequiresSystemPlayback:self];
        return;
    }
    for (index = 0; index < parsed.segment_count; index++) {
        if (parsed.segments[index].map_index < 0 ||
            (size_t)parsed.segments[index].map_index >= parsed.map_count) {
            ot_hls_playlist_free(&parsed);
            [self failWithMessage:@"audio segment has no init map"];
            return;
        }
    }
    if (!(parsed.duration > 0.0)) {
        ot_hls_playlist_free(&parsed);
        [self failWithMessage:@"audio playlist duration is invalid"];
        return;
    }
    ot_hls_playlist_free(&_playlist);
    memset(&_playlist, 0, sizeof(_playlist));
    _playlist = parsed;
    _hasMediaPlaylist = YES;
    _duration = parsed.duration;
    _loadedDuration = 0.0;
    _loadProgress = 0.0f;
    [self prepareMediaPlaylistStart];
    _failures = 0;
    [self notifyChange];
    [self scheduleFetch];
}

- (void)handleMapData:(NSData *)data mapIndex:(int)mapIndex {
    ot_mp4_init info;
    ot_mp4_status status;

    memset(&info, 0, sizeof(info));
    status = ot_mp4_parse_init(data.bytes, data.length, &info);
    if (status != OT_MP4_OK) {
        [self failWithMessage:OTStreamMP4Failure(status)];
        return;
    }
    /* audio queue decodes only aac-lc, the object type soundcloud announces as mp4a.40.2 */
    if (info.object_type != 2) {
        [self failWithMessage:@"HLS audio is not AAC-LC"];
        return;
    }
    if (info.frames_per_packet != 1024) {
        [self failWithMessage:@"AAC frame size is not supported"];
        return;
    }
    if (info.sample_rate == 0 || info.channel_count == 0 || info.channel_count > 2 ||
        info.asc_size == 0 || info.asc_size > sizeof(info.asc) ||
        info.timescale == 0 || info.track_id == 0) {
        [self failWithMessage:@"AAC audio configuration is not supported"];
        return;
    }
    if (_hasInitInfo) {
        if (!OTStreamInitEqual(&_initInfo, &info)) {
            [self failWithMessage:@"HLS audio format changed between segments"];
            return;
        }
    } else {
        _initInfo = info;
        _hasInitInfo = YES;
        [_magicCookie release];
        // AudioQueue rejects a bare AudioSpecificConfig with !dat
        const uint8_t *bytes = data.bytes;
        _magicCookie = [[NSData alloc] initWithBytes:bytes + info.es_descriptor_offset
                                             length:info.es_descriptor_size];
        if (_magicCookie == nil) {
            _hasInitInfo = NO;
            [self failWithMessage:@"AAC audio configuration is too large"];
            return;
        }
    }
    _loadedMapIndex = mapIndex;
    _failures = 0;
    [self notifyChange];
    [self scheduleFetch];
}

- (void)handleSegmentData:(NSData *)data segmentIndex:(NSUInteger)segmentIndex {
    ot_mp4_segment segment;
    ot_mp4_status status;
    double offset = 0.0;
    double elapsed = 0.0;
    size_t first = 0;
    NSUInteger kept = 0;
    NSMutableArray *newPackets;
    size_t index;
    BOOL failed = NO;

    memset(&segment, 0, sizeof(segment));
    status = ot_mp4_parse_segment(data.bytes, data.length, _initInfo.track_id,
                                  _initInfo.timescale, NULL, &segment);
    if (status != OT_MP4_OK) {
        [self failWithMessage:OTStreamMP4Failure(status)];
        return;
    }
    if (segment.packet_count == 0 || _initInfo.timescale == 0) {
        ot_mp4_segment_free(&segment);
        [self failWithMessage:@"audio segment has no samples"];
        return;
    }
    if (_trimPending) {
        if (segmentIndex < _playlist.segment_count) {
            offset = _trimStartTime - _playlist.segments[segmentIndex].start_time;
        }
        if (offset < 0.0) offset = 0.0;
    }
    if (offset > 0.0) {
        for (index = 0; index < segment.packet_count; index++) {
            double duration = (double)segment.packets[index].duration /
                              (double)_initInfo.timescale;
            if (elapsed + duration > offset) break;
            elapsed += duration;
            first = index + 1;
        }
    }
    newPackets = [[NSMutableArray alloc] initWithCapacity:segment.packet_count - first];
    for (index = first; index < segment.packet_count; index++) {
        uint32_t byteOffset = segment.packets[index].offset;
        uint32_t byteSize = segment.packets[index].size;
        NSData *packetData;
        OTAudioStreamPacket *packet;
        NSTimeInterval packetDuration;

        if (byteSize == 0 || (size_t)byteOffset > data.length ||
            (size_t)byteSize > data.length - (size_t)byteOffset) {
            failed = YES;
            break;
        }
        packetData = [[NSData alloc] initWithBytes:(const uint8_t *)data.bytes + byteOffset
                                            length:byteSize];
        if (packetData == nil) {
            failed = YES;
            break;
        }
        packetDuration = (NSTimeInterval)segment.packets[index].duration /
                         (NSTimeInterval)_initInfo.timescale;
        packet = [[OTAudioStreamPacket alloc] initWithData:packetData duration:packetDuration];
        [packetData release];
        [newPackets addObject:packet];
        [packet release];
        kept++;
    }
    if (failed) {
        [newPackets release];
        ot_mp4_segment_free(&segment);
        [self failWithMessage:@"audio segment sample is outside the segment"];
        return;
    }
    if (kept > 0) {
        if (!ot_read_ahead_append(&_readAhead, kept)) {
            [newPackets release];
            ot_mp4_segment_free(&segment);
            [self failWithMessage:@"audio read-ahead limit was exceeded"];
            return;
        }
        [_packets addObjectsFromArray:newPackets];
    }
    [newPackets release];
    ot_mp4_segment_free(&segment);
    _trimPending = NO;
    if (segmentIndex < _playlist.segment_count) {
        _loadedDuration += _playlist.segments[segmentIndex].duration;
    }
    [self updateLoadProgress];
    _nextSegmentIndex = segmentIndex + 1;
    _failures = 0;
    [self notifyChange];
    [self scheduleFetch];
}

@end
