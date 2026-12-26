#import "OTPlayer.h"
#import "OTDownloads.h"
#import "OTSession.h"
#import "OTLocalization.h"
#import "OTAPIClient.h"
#import "OTHTTPClient.h"
#import <UIKit/UIKit.h>
#import "OTAudioEngine.h"
#import "OTModels.h"
#import "ot_queue.h"

#import <MediaPlayer/MediaPlayer.h>
#import <dispatch/dispatch.h>
#import <math.h>
#include <stdlib.h>

NSString * const OTPlayerDidChangeNotification = @"OTPlayerDidChangeNotification";
NSString * const OTPlayerDidTickNotification = @"OTPlayerDidTickNotification";

static const NSTimeInterval OTPlayerTickInterval = 0.25;

@interface OTPlayer () <OTAudioEngineDelegate> {
    ot_queue_t _queue;
    NSMutableArray *_recentTracks;
    long long _historyUserID;
    NSMutableDictionary *_tracksByToken;
    int64_t _nextToken;
    NSArray *_queueSnapshot;
    NSUInteger _queueIndex;
    NSUInteger _queueGeneration;
    OTTrack *_track;
    BOOL _preview;
    OTAudioEngine *_engine;
    OTPlayerState _state;
    NSTimeInterval _pendingSeekTime;
    BOOL _hasPendingSeek;
    BOOL _seeking;
    NSUInteger _streamResolutionGeneration;
    BOOL _resolvingStream;
    BOOL _wantsPlayback;
    NSString *_failureMessage;
    NSTimer *_tickTimer;
    BOOL _remoteCommandsInstalled;
    UIBackgroundTaskIdentifier _transitionTask;
    NSUInteger _transitionTaskGeneration;
    UIBackgroundTaskIdentifier _prefetchTask;
    BOOL _prefetchTaskActive;
    OTHTTPClient *_prefetchClient;
    NSString *_prefetchURL;
    NSString *_prefetchPath;
    NSUInteger _prefetchGeneration;
    long long _prefetchTrackID;


}

- (OTTrack *)trackForToken:(ot_queue_id_t)token;
- (NSArray *)queueWindowForTracks:(NSArray *)tracks
                       startingAt:(NSUInteger)index
                    selectedIndex:(NSUInteger *)selectedIndex;
- (void)syncQueue;
- (void)postChange;
- (void)postTick;
- (void)updateNowPlaying;
- (void)updateTickTimer;
- (void)startTickTimer;
- (void)stopTickTimer;
- (void)tickTimerFired:(NSTimer *)timer;
- (void)startCurrentTrackPlay:(BOOL)play resetSeek:(BOOL)resetSeek;
- (OTPlayerState)playerStateForEngineState:(OTAudioEngineState)state;
- (NSString *)failureMessageForResolveError:(NSError *)error;
- (void)installRemoteCommands;
- (void)beginTransitionTask;
- (void)endTransitionTask;
- (void)prefetchNext;
- (void)clearPrefetch;
- (void)loadResolvedStream:(OTStream *)stream generation:(NSUInteger)generation;

- (void)removeRemoteCommands;
- (NSInteger)remotePlay:(id)event;
- (NSInteger)remotePause:(id)event;
- (NSInteger)remoteTogglePlayPause:(id)event;
- (NSInteger)remoteNext:(id)event;
- (NSInteger)remotePrevious:(id)event;
- (NSInteger)remoteChangePosition:(id)event;
@end

@implementation OTPlayer

+ (OTPlayer *)sharedPlayer {
    static OTPlayer *player;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        player = [[OTPlayer alloc] init];
    });
    return player;
}

- (id)init {
    self = [super init];
    if (!self) return nil;
    if (ot_queue_init(&_queue, OT_QUEUE_LIMIT) != OT_QUEUE_OK) {
        [self release];
        return nil;
    }
    ot_queue_set_seed(&_queue, ((uint64_t)arc4random() << 32) | (uint64_t)arc4random());
    _recentTracks = [[NSMutableArray alloc] init];
    _tracksByToken = [[NSMutableDictionary alloc] init];
    _queueSnapshot = [[NSArray alloc] init];
    _nextToken = 1;
    _transitionTask = UIBackgroundTaskInvalid;
    _prefetchTask = 0;
    _prefetchTaskActive = NO;
    _prefetchClient = [[OTHTTPClient alloc] init];
    _engine = [[OTAudioEngine alloc] init];
    _engine.delegate = self;
    _state = OTPlayerStateIdle;
    _tickTimer = nil;
    [self installRemoteCommands];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enteredBackground:)
        name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(enteredForeground:)
        name:UIApplicationDidBecomeActiveNotification object:nil];
    return self;
}

- (void)dealloc {
    [self endTransitionTask];
    [self clearPrefetch];
    [_prefetchClient release];
    [self stopTickTimer];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self removeRemoteCommands];
    _engine.delegate = nil;
    [_engine stop];
    [_engine release];
    [_recentTracks release];
    [_tracksByToken release];
    [_queueSnapshot release];
    [_track release];
    [_failureMessage release];
    [super dealloc];
}

- (OTTrack *)track { return _track; }
- (NSArray *)queue { return _queueSnapshot; }
- (NSUInteger)queueIndex { return _queueIndex; }
- (BOOL)hasNextTrack { return ot_queue_has_next_track(&_queue); }
- (OTPlayerState)state { return _state; }
- (BOOL)showsLoadingIndicator { return _state == OTPlayerStateLoading && !_seeking; }
- (BOOL)isPlaying { return _state == OTPlayerStatePlaying; }
- (NSArray *)recentTracks {
    long long userID = [OTSession sharedSession].user.userID;
    if (!userID || userID != _historyUserID) return [NSArray array];
    return [NSArray arrayWithArray:_recentTracks];
}

- (void)recordTrack {
    long long userID = [OTSession sharedSession].user.userID;
    if (userID != _historyUserID) {
        [_recentTracks removeAllObjects];
        _historyUserID = userID;
    }
    if (!userID || !_track.trackID) return;
    for (NSUInteger i = 0; i < _recentTracks.count; i++) {
        OTTrack *previous = [_recentTracks objectAtIndex:i];
        if (previous.trackID == _track.trackID) {
            [_recentTracks removeObjectAtIndex:i];
            break;
        }
    }
    [_recentTracks insertObject:_track atIndex:0];
    if (_recentTracks.count > 25) [_recentTracks removeLastObject];
}

- (BOOL)preview { return _preview; }
- (float)loadProgress { return _engine.loadProgress; }
- (NSString *)failureMessage { return _failureMessage; }
- (BOOL)isShuffling { return _queue.shuffle != 0; }

- (OTPlayerRepeatMode)repeatMode {
    switch (_queue.repeat) {
        case OT_QUEUE_REPEAT_LIST: return OTPlayerRepeatAll;
        case OT_QUEUE_REPEAT_ONE: return OTPlayerRepeatOne;
        default: return OTPlayerRepeatOff;
    }
}

- (NSTimeInterval)duration {
    NSTimeInterval duration = _engine.duration;
    if (_preview) return MAX(0.0, duration);
    if (duration <= 0.0) duration = _track.duration;
    if (duration <= 0.0) duration = _track.fullDuration;
    if (duration < 0.0) duration = 0.0;
    return duration;
}

- (NSTimeInterval)position {
    NSTimeInterval value;
    NSTimeInterval duration = [self duration];
    if (_resolvingStream || _state == OTPlayerStateIdle) {
        value = _hasPendingSeek ? _pendingSeekTime : 0.0;
    } else {
        value = _engine.position;
    }
    if (duration > 0.0 && value > duration) value = duration;
    if (value < 0.0) value = 0.0;
    return value;
}

- (BOOL)isCurrentTrack:(OTTrack *)track {
    if (track == nil) return NO;
    if (_track == track) return YES;
    return _track != nil && track.trackID > 0 && track.trackID == _track.trackID;
}

- (OTTrack *)trackForToken:(ot_queue_id_t)token {
    return [_tracksByToken objectForKey:[NSNumber numberWithLongLong:(long long)token]];
}

- (NSArray *)queueWindowForTracks:(NSArray *)tracks
                       startingAt:(NSUInteger)index
                    selectedIndex:(NSUInteger *)selectedIndex {
    /* the queue core holds 512 items; a window from a later selection keeps the requested track current */
    NSUInteger limit = OT_QUEUE_LIMIT;
    NSUInteger windowStart = index >= limit ? index : 0;
    NSUInteger validCount = 0;
    NSMutableArray *window;

    if (![tracks isKindOfClass:[NSArray class]] || tracks.count == 0) return nil;
    window = [NSMutableArray arrayWithCapacity:MIN(limit, tracks.count)];
    for (id item in tracks) {
        if (![item isKindOfClass:[OTTrack class]]) continue;
        if (validCount >= windowStart && window.count < limit) {
            [window addObject:item];
        }
        validCount++;
        if (window.count >= limit) break;
    }
    if (index >= validCount) return nil;
    if (selectedIndex != NULL) *selectedIndex = index - windowStart;
    return window;
}

- (void)syncQueue {
    NSUInteger count = _queue.count;
    NSMutableArray *snapshot = [NSMutableArray arrayWithCapacity:count];
    NSUInteger position;
    ot_queue_id_t currentToken = 0;
    size_t currentPosition = 0;
    OTTrack *newTrack = nil;
    NSUInteger newIndex = 0;

    for (position = 0; position < count; position++) {
        ot_queue_id_t token = 0;
        OTTrack *track;
        if (ot_queue_at(&_queue, position, &token) != OT_QUEUE_OK) continue;
        track = [self trackForToken:token];
        if (track != nil) [snapshot addObject:track];
    }
    if (ot_queue_current(&_queue, &currentToken, &currentPosition) == OT_QUEUE_OK) {
        newTrack = [self trackForToken:currentToken];
        newIndex = (NSUInteger)currentPosition;
    }
    [_queueSnapshot release];
    if (!count) _queueGeneration++;
    _queueSnapshot = [[NSArray alloc] initWithArray:snapshot];
    _queueIndex = newIndex;
    if (newTrack != _track) {
        [newTrack retain];
        [_track release];
        _track = newTrack;
    }
}

- (void)postChange {
    [self updateNowPlaying];
    [self updateTickTimer];
    [[NSNotificationCenter defaultCenter] postNotificationName:OTPlayerDidChangeNotification
                                                        object:self];
}

- (void)postTick {
    [[NSNotificationCenter defaultCenter] postNotificationName:OTPlayerDidTickNotification
                                                        object:self];
}

- (void)updateTickTimer {
    if ((_state == OTPlayerStatePlaying || _state == OTPlayerStateLoading) &&
        [UIApplication sharedApplication].applicationState != UIApplicationStateBackground) {
        [self startTickTimer];
    } else {
        [self stopTickTimer];
    }
}

- (void)startTickTimer {
    if (_tickTimer != nil) return;
    _tickTimer = [[NSTimer timerWithTimeInterval:OTPlayerTickInterval
                                          target:self
                                        selector:@selector(tickTimerFired:)
                                        userInfo:nil
                                         repeats:YES] retain];
    [[NSRunLoop mainRunLoop] addTimer:_tickTimer forMode:NSRunLoopCommonModes];
}

- (void)stopTickTimer {
    if (_tickTimer == nil) return;
    [_tickTimer invalidate];
    [_tickTimer release];
    _tickTimer = nil;
}

- (void)tickTimerFired:(NSTimer *)timer {
    if (_state == OTPlayerStatePlaying || _state == OTPlayerStateLoading) {
        [self postTick];
    } else {
        [self stopTickTimer];
    }
}

- (OTPlayerState)playerStateForEngineState:(OTAudioEngineState)state {
    switch (state) {
        case OTAudioEngineStateLoading: return OTPlayerStateLoading;
        case OTAudioEngineStatePlaying: return OTPlayerStatePlaying;
        case OTAudioEngineStatePaused: return OTPlayerStatePaused;
        case OTAudioEngineStateEnded: return OTPlayerStateEnded;
        case OTAudioEngineStateFailed: return OTPlayerStateFailed;
        default: return OTPlayerStateIdle;
    }
}

- (NSString *)failureMessageForResolveError:(NSError *)error {
    if (error == nil) return OTL(@"SoundCloud returned no playable stream");
    if ([error.domain isEqualToString:OTAPIErrorDomain]) {
        switch (error.code) {
            case OTAPIErrorStreamUnavailable: return OTL(error.localizedDescription);
            case OTAPIErrorSnippetOnly: return OTL(@"Only a preview is available");
            case OTAPIErrorNotAuthorized: return OTL(@"Sign in to play this track");
            case OTAPIErrorUnauthorized: return OTL(@"SoundCloud authorization failed");
            case OTAPIErrorHTTPStatus:
                return [NSString stringWithFormat:@"%@ (HTTP %@)", error.localizedDescription,
                        [error.userInfo objectForKey:OTAPIHTTPStatusKey]];
            case OTAPIErrorMalformedResponse: return @"soundcloud returned an invalid stream";
            case OTAPIErrorInvalidArgument: return @"could not play this track";
            default: break;
        }
    }
    return error.localizedDescription;
}

- (void)startCurrentTrackPlay:(BOOL)play resetSeek:(BOOL)resetSeek {
    NSUInteger generation;
    OTTrack *track;

    /* a new track request supersedes the api stream result still in flight */
    _streamResolutionGeneration++;
    generation = _streamResolutionGeneration;
    _resolvingStream = YES;
    _seeking = !resetSeek && _hasPendingSeek;
    [_failureMessage release];
    _failureMessage = nil;
    if (resetSeek) {
        _hasPendingSeek = NO;
        _pendingSeekTime = 0.0;
    }
    track = _track;
    _preview = NO;
    if (play) [self beginTransitionTask];
    [_engine stopForTransition];
    /* Set the playback intent AFTER stopping the old engine: a late state
       callback from the previous track must never clear autoplay on skip. */
    _wantsPlayback = play;
    _state = play ? OTPlayerStateLoading : OTPlayerStatePaused;
    [self postChange];
    if (track == nil) {
        _resolvingStream = NO;
        _wantsPlayback = NO;
        _state = OTPlayerStateIdle;
        [self endTransitionTask];
        [self postChange];
        return;
    }
    void (^resolved)(OTStream *, NSError *) = ^(OTStream *stream, NSError *error) {
        if (generation != _streamResolutionGeneration || !_resolvingStream) return;
        _resolvingStream = NO;
        if (error != nil || stream == nil || stream.URLString.length == 0) {
            _wantsPlayback = NO;
            _hasPendingSeek = NO;
            _pendingSeekTime = 0.0;
            [_failureMessage release];
            _failureMessage = [[self failureMessageForResolveError:error] copy];
            _state = OTPlayerStateFailed;
            [self endTransitionTask];
            [_engine stop];
            [self postChange];
            return;
        }
        _preview = stream.preview;
        [self loadResolvedStream:stream generation:generation];
    };
    NSURL *file = [OTDownloads fileForTrackID:track.trackID];
    if (file) {
        OTStream *local = [[[OTStream alloc] init] autorelease];
        local.URLString = file.absoluteString;
        local.duration = track.fullDuration ?: track.duration;
        local.progressive = YES;
        resolved(local, nil);
        return;
    }
    [[OTAPIClient sharedClient] fetchStreamForTrack:track completion:resolved];
}

- (void)beginTransitionTask {
    if (_transitionTask != UIBackgroundTaskInvalid) return;
    NSUInteger taskGeneration = ++_transitionTaskGeneration;
    _transitionTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (taskGeneration != _transitionTaskGeneration ||
                _transitionTask == UIBackgroundTaskInvalid) return;
            [self endTransitionTask];
            if (_state == OTPlayerStateLoading) {
                [self clearPrefetch];
                _streamResolutionGeneration++;
                _resolvingStream = NO;
                [_engine stop];
                _state = OTPlayerStateFailed;
                [_failureMessage release];
                _failureMessage = [@"Background transition expired; press Play to retry." copy];
                [self postChange];
            }
        });
    }];
}

- (void)endPrefetchTask {
    if (!_prefetchTaskActive) return;
    UIBackgroundTaskIdentifier task = _prefetchTask;
    _prefetchTaskActive = NO;
    _prefetchTask = 0;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}

- (void)beginPrefetchTask {
    if (_prefetchTaskActive) return;
    NSUInteger taskGeneration = _prefetchGeneration;
    UIBackgroundTaskIdentifier task = [[UIApplication sharedApplication]
        beginBackgroundTaskWithExpirationHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (taskGeneration != _prefetchGeneration || !_prefetchTaskActive) return;
            [self clearPrefetch];
        });
    }];
    if (task != UIBackgroundTaskInvalid) {
        _prefetchTask = task;
        _prefetchTaskActive = YES;
    }
}

- (void)endTransitionTask {
    if (_transitionTask == UIBackgroundTaskInvalid) return;
    UIBackgroundTaskIdentifier task = _transitionTask;
    _transitionTask = UIBackgroundTaskInvalid;
    _transitionTaskGeneration++;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}

- (void)clearPrefetch {
    [self endPrefetchTask];
    _prefetchGeneration++;
    _prefetchTrackID = 0;
    [_prefetchClient cancelAll];
    if (_prefetchPath) [[NSFileManager defaultManager] removeItemAtPath:_prefetchPath error:NULL];
    [_prefetchPath release]; _prefetchPath = nil;
    [_prefetchURL release]; _prefetchURL = nil;
}

- (void)loadResolvedStream:(OTStream *)stream generation:(NSUInteger)generation {
    void (^start)(NSString *) = ^(NSString *path) {
        if (generation != _streamResolutionGeneration) return;
        NSString *url = stream.URLString;
        if (path) {
            // Give the active player its own hard link; the prefetch slot can be reused.
            NSString *active = [NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"chistocloud-active-%@.m4a", [[NSProcessInfo processInfo] globallyUniqueString]]];
            if ([[NSFileManager defaultManager] linkItemAtPath:path toPath:active error:NULL])
                url = [[NSURL fileURLWithPath:active] absoluteString];
        }
        [self clearPrefetch];
        [_engine loadURLString:url duration:stream.duration progressive:stream.progressive autoplay:_wantsPlayback];
        if (_wantsPlayback && _engine.state == OTAudioEngineStatePaused) [_engine resume];
        if (_hasPendingSeek) {
            NSTimeInterval target = _pendingSeekTime;
            _hasPendingSeek = NO;
            [_engine seekToTime:target];
        }
    };
    if (_prefetchPath && [_prefetchURL isEqualToString:stream.URLString]) {
        start(_prefetchPath);
    } else {
        start(nil);
    }
}

- (void)prefetchNext {
    if (_state != OTPlayerStatePlaying) return;
    ot_queue_t next = _queue;
    ot_queue_id_t token;
    if ([self repeatMode] == OTPlayerRepeatOne ||
        ot_queue_next(&next) != OT_QUEUE_OK ||
        ot_queue_current(&next, &token, NULL) != OT_QUEUE_OK) {
        [self clearPrefetch];
        return;
    }
    OTTrack *track = [self trackForToken:token];
    if (!track || track == _track || track.trackID <= 0 ||
        [OTDownloads fileForTrackID:track.trackID]) {
        [self clearPrefetch];
        return;
    }
    if (_prefetchTrackID == track.trackID) return;

    /* Cancel an old target before starting the new background task. Keeping
       that task alive through resolution, HTTP and file I/O is essential. */
    [self clearPrefetch];
    _prefetchTrackID = track.trackID;
    NSUInteger generation = _prefetchGeneration;
    NSUInteger resolution = _streamResolutionGeneration;
    [self beginPrefetchTask];

    [[OTAPIClient sharedClient] fetchStreamForTrack:track completion:^(OTStream *stream, NSError *error) {
        if (generation != _prefetchGeneration) return;
        if (resolution != _streamResolutionGeneration ||
            _state != OTPlayerStatePlaying || error || !stream.URLString.length) {
            [self clearPrefetch];
            return;
        }
        _prefetchURL = [stream.URLString copy];
        NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:_prefetchURL]
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:120];
        [_prefetchClient performRequest:request maxResponseSize:32u*1024u*1024u
            completion:^(NSData *data, NSHTTPURLResponse *response, NSError *failure) {
                if (generation != _prefetchGeneration) return;
                NSString *mime = [response.MIMEType lowercaseString];
                BOOL valid = !failure && response.statusCode == 200 && data.length &&
                    ![mime hasPrefix:@"text/"] && ![mime isEqualToString:@"application/json"];
                if (!valid) { [self clearPrefetch]; return; }
                NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"chistocloud-prefetch-%@.m4a",
                        [[NSProcessInfo processInfo] globallyUniqueString]]];
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    @autoreleasepool {
                        BOOL written = [data writeToFile:path atomically:YES];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (generation != _prefetchGeneration) {
                                if (written) [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
                                return;
                            }
                            if (!written) { [self clearPrefetch]; return; }
                            _prefetchPath = [path copy];
                            [self endPrefetchTask];
                        });
                    }
                });
            }];
    }];
}

- (BOOL)replaceQueue:(NSArray *)tracks startingAt:(NSUInteger)index keepPlaying:(BOOL)keepPlaying {
    NSUInteger selected = 0;
    NSArray *window = [self queueWindowForTracks:tracks startingAt:index selectedIndex:&selected];
    NSMutableDictionary *newTracks;
    ot_queue_id_t ids[OT_QUEUE_LIMIT];
    BOOL wasShuffling;
    NSUInteger i;
    int64_t token;
    ot_queue_status_t status;

    if (window == nil || window.count == 0) return NO;
    wasShuffling = _queue.shuffle != 0;
    newTracks = [[NSMutableDictionary alloc] init];
    token = 1;
    for (i = 0; i < window.count; i++) {
        ids[i] = (ot_queue_id_t)token;
        [newTracks setObject:[window objectAtIndex:i]
                      forKey:[NSNumber numberWithLongLong:(long long)token]];
        token++;
    }
    status = ot_queue_set_list(&_queue, ids, window.count, selected);
    if (status != OT_QUEUE_OK) {
        [newTracks release];
        return NO;
    }
    [_tracksByToken release];
    _tracksByToken = newTracks;
    _queueGeneration++;
    _nextToken = token;
    if (wasShuffling && !keepPlaying) {
        ot_queue_set_shuffle(&_queue, 1);
    }
    [self syncQueue];
    return YES;
}

- (void)playList:(NSArray *)tracks shuffled:(BOOL)shuffled {
    if (!tracks.count || tracks.count > UINT32_MAX) return;
    if (shuffled) {
        /* the queue shuffles only the items after the current track */
        NSMutableArray *ordered = [NSMutableArray arrayWithArray:tracks];
        [ordered exchangeObjectAtIndex:0 withObjectAtIndex:arc4random_uniform((uint32_t)ordered.count)];
        tracks = ordered;
    }
    [self setShuffling:shuffled];
    [self playTracks:tracks startingAt:0];
}

- (void)playTracks:(NSArray *)tracks startingAt:(NSUInteger)index {
    if ([self replaceQueue:tracks startingAt:index keepPlaying:NO]) [self startCurrentTrackPlay:YES resetSeek:YES];
}

- (BOOL)startStationWithTracks:(NSArray *)tracks forTrack:(OTTrack *)seed {
    if (!tracks.count || ![self isCurrentTrack:seed]) return NO;
    NSMutableArray *station = [NSMutableArray arrayWithObject:_track];
    [station addObjectsFromArray:tracks];
    /* keep the current stream and its playback position while replacing the upcoming tracks */
    if (![self replaceQueue:station startingAt:0 keepPlaying:YES]) return NO;
    if (self.repeatMode == OTPlayerRepeatOne) [self setRepeatMode:OTPlayerRepeatOff];
    else [self postChange];
    if (!self.playing && _state != OTPlayerStateLoading) [self resume];
    return YES;
}

- (void)playTrack:(OTTrack *)track {
    if (track == nil) return;
    [self playTracks:[NSArray arrayWithObject:track] startingAt:0];
}

- (NSUInteger)queueGeneration { return _queueGeneration; }

- (BOOL)needsPageForQueue:(NSUInteger)generation {
    return generation && generation == _queueGeneration && ot_queue_needs_page(&_queue);
}

- (void)appendPage:(NSArray *)tracks toQueue:(NSUInteger)generation {
    if (!generation || generation != _queueGeneration || !_queue.count) return;
    [self enqueueTracks:tracks afterCurrent:NO];
}

- (void)enqueueTracks:(NSArray *)tracks afterCurrent:(BOOL)afterCurrent {
    NSUInteger position = 0;
    size_t currentIndex = 0;
    NSUInteger added = 0;
    BOOL wasEmpty;

    if (![tracks isKindOfClass:[NSArray class]] || tracks.count == 0) return;
    wasEmpty = _queue.count == 0;
    if (!wasEmpty &&
        ot_queue_current(&_queue, NULL, &currentIndex) == OT_QUEUE_OK) {
        position = afterCurrent ? currentIndex + 1 : _queue.count;
    } else {
        position = 0;
    }
    for (id item in tracks) {
        OTTrack *track;
        ot_queue_id_t token;
        ot_queue_status_t status;

        if (![item isKindOfClass:[OTTrack class]]) continue;
        if (_queue.count >= OT_QUEUE_LIMIT) break;
        track = (OTTrack *)item;
        token = (ot_queue_id_t)_nextToken;
        status = ot_queue_insert(&_queue, position, token);
        if (status != OT_QUEUE_OK) break;
        _nextToken++;
        [_tracksByToken setObject:track
                           forKey:[NSNumber numberWithLongLong:(long long)token]];
        position++;
        added++;
    }
    if (added == 0) return;
    if (wasEmpty) {
        _hasPendingSeek = NO;
        _pendingSeekTime = 0.0;
        if (_queue.shuffle != 0) {
            ot_queue_set_shuffle(&_queue, 0);
            ot_queue_set_shuffle(&_queue, 1);
        }
    }
    [self syncQueue];
    if (_state == OTPlayerStatePlaying) [self prefetchNext];
    [self postChange];
}

- (void)removeQueueTrackAtIndex:(NSUInteger)index {
    ot_queue_id_t currentToken = 0;
    ot_queue_id_t removedToken = 0;
    size_t currentPosition = 0;
    BOOL wasCurrent;
    OTPlayerState oldState;

    if (index >= _queue.count) return;
    wasCurrent = ot_queue_current(&_queue, &currentToken, &currentPosition) == OT_QUEUE_OK &&
                 (NSUInteger)currentPosition == index;
    if (ot_queue_at(&_queue, index, &removedToken) != OT_QUEUE_OK) return;
    oldState = _state;
    if (ot_queue_remove(&_queue, index) != OT_QUEUE_OK) return;
    [_tracksByToken removeObjectForKey:[NSNumber numberWithLongLong:(long long)removedToken]];
    [self syncQueue];
    if (_queue.count == 0) {
        [self clearPrefetch];
        [self endTransitionTask];
        _streamResolutionGeneration++;
        _resolvingStream = NO;
        _wantsPlayback = NO;
        _hasPendingSeek = NO;
        _pendingSeekTime = 0.0;
        [_failureMessage release];
        _failureMessage = nil;
        _state = OTPlayerStateIdle;
        ot_queue_set_shuffle(&_queue, 0);
        [_engine stop];
        [self postChange];
        return;
    }
    if (wasCurrent) {
        if (oldState == OTPlayerStateIdle) {
            _hasPendingSeek = NO;
            _pendingSeekTime = 0.0;
            [self postChange];
        } else {
            BOOL play = (oldState == OTPlayerStatePlaying || oldState == OTPlayerStateLoading) &&
                        _wantsPlayback;
            [self startCurrentTrackPlay:play resetSeek:YES];
        }
        return;
    }
    if (_state == OTPlayerStatePlaying) [self prefetchNext];
    [self postChange];
}

- (void)playQueueIndex:(NSUInteger)index {
    if (index >= _queue.count) return;
    if (ot_queue_set_current(&_queue, index) != OT_QUEUE_OK) return;
    [self syncQueue];
    [self startCurrentTrackPlay:YES resetSeek:YES];
}

- (void)togglePlayPause {
    OTPlayerState state = _state;
    if (state == OTPlayerStatePlaying || state == OTPlayerStateLoading) {
        [self pause];
        return;
    }
    if (state == OTPlayerStatePaused) {
        [self resume];
        return;
    }
    if (_track == nil) return;
    [self startCurrentTrackPlay:YES resetSeek:!(state == OTPlayerStateIdle && _hasPendingSeek)];
}

- (void)pause {
    /* a second pause during an interruption cancels automatic resume */
    if (_state == OTPlayerStatePaused && !_resolvingStream) {
        [_engine pause];
        return;
    }
    if (_state == OTPlayerStatePlaying || _state == OTPlayerStateLoading) {
        _wantsPlayback = NO;
        if (_resolvingStream) {
            _state = OTPlayerStatePaused;
            [self postChange];
        } else {
            [_engine pause];
        }
    }
}

- (void)resume {
    if (_state == OTPlayerStatePaused) {
        _wantsPlayback = YES;
        if (_resolvingStream) {
            _state = OTPlayerStateLoading;
            [self postChange];
            return;
        }
        if (_engine.state == OTAudioEngineStatePaused) {
            [_engine resume];
        } else if (_engine.state == OTAudioEngineStateIdle ||
                   _engine.state == OTAudioEngineStateEnded ||
                   _engine.state == OTAudioEngineStateFailed) {
            [self startCurrentTrackPlay:YES resetSeek:YES];
        } else {
            [_engine resume];
        }
        return;
    }
    if (_state == OTPlayerStateLoading || _state == OTPlayerStatePlaying) {
        _wantsPlayback = YES;
        if (!_resolvingStream && _engine.state == OTAudioEngineStatePaused) {
            [_engine resume];
        }
        return;
    }
    if (_state == OTPlayerStateEnded || _state == OTPlayerStateFailed ||
        _state == OTPlayerStateIdle) {
        if (_track == nil) return;
        [self startCurrentTrackPlay:YES
                            resetSeek:!(_state == OTPlayerStateIdle && _hasPendingSeek)];
    }
}

- (void)next {
    OTPlayerState oldState;
    if (_track == nil || _queue.count == 0) return;
    oldState = _state;
    if (ot_queue_skip_next(&_queue) != OT_QUEUE_OK) return;
    [self syncQueue];
    if (oldState == OTPlayerStateIdle) {
        _hasPendingSeek = NO;
        _pendingSeekTime = 0.0;
        [self postChange];
        return;
    }
    [self startCurrentTrackPlay:oldState != OTPlayerStatePaused resetSeek:YES];
}

- (void)previous {
    OTPlayerState oldState = _state;
    if (_track == nil || _queue.count == 0) return;
    if (ot_queue_skip_previous(&_queue) == OT_QUEUE_OK) {
        [self syncQueue];
        if (oldState == OTPlayerStateIdle) {
            _hasPendingSeek = NO;
            _pendingSeekTime = 0.0;
            [self postChange];
            return;
        }
        [self startCurrentTrackPlay:oldState != OTPlayerStatePaused resetSeek:YES];
        return;
    }
    if (oldState == OTPlayerStateFailed) {
        [self startCurrentTrackPlay:YES resetSeek:YES];
    } else if (oldState != OTPlayerStateIdle) {
        [self seekToTime:0.0];
    }
}

- (void)seekToTime:(NSTimeInterval)time {
    NSTimeInterval target = time;
    NSTimeInterval duration;

    if (_track == nil) return;
    if (!isfinite(target) || target < 0.0) target = 0.0;
    duration = [self duration];
    if (duration > 0.0 && target > duration) target = duration;
    if (_state == OTPlayerStateIdle) {
        _hasPendingSeek = YES;
        _pendingSeekTime = target;
        [self updateNowPlaying];
        [self postTick];
        return;
    }
    if (_state == OTPlayerStateFailed) return;
    if (_state == OTPlayerStateEnded) {
        _hasPendingSeek = YES;
        _pendingSeekTime = target;
        [self startCurrentTrackPlay:YES resetSeek:NO];
        return;
    }
    // a second seek during buffering does not change the engine state
    BOOL hideIndicator = self.showsLoadingIndicator;
    _seeking = YES;
    if (hideIndicator) [self postChange];
    if (_resolvingStream) {
        _hasPendingSeek = YES;
        _pendingSeekTime = target;
        [self updateNowPlaying];
        [self postTick];
        return;
    }
    _hasPendingSeek = NO;
    _pendingSeekTime = 0.0;
    [_engine seekToTime:target];
    if (_engine.state != OTAudioEngineStateLoading) _seeking = NO;
    [self updateNowPlaying];
    [self postTick];
}

- (void)setShuffling:(BOOL)shuffling {
    int want = shuffling ? 1 : 0;
    if ((_queue.shuffle != 0) == shuffling) return;
    if (ot_queue_set_shuffle(&_queue, want) != OT_QUEUE_OK) return;
    [self syncQueue];
    if (_state == OTPlayerStatePlaying) [self prefetchNext];
    [self postChange];
}

- (void)setRepeatMode:(OTPlayerRepeatMode)mode {
    ot_queue_repeat_t repeat;
    if (mode != OTPlayerRepeatOff && mode != OTPlayerRepeatAll && mode != OTPlayerRepeatOne) return;
    repeat = mode == OTPlayerRepeatAll ? OT_QUEUE_REPEAT_LIST :
             (mode == OTPlayerRepeatOne ? OT_QUEUE_REPEAT_ONE : OT_QUEUE_REPEAT_OFF);
    if (ot_queue_set_repeat(&_queue, repeat) != OT_QUEUE_OK) return;
    [self clearPrefetch];
    if (_state == OTPlayerStatePlaying && mode != OTPlayerRepeatOne) [self prefetchNext];
    [self postChange];
}

- (void)stop {
    [self clearPrefetch];
    [self endTransitionTask];
    _streamResolutionGeneration++;
    _resolvingStream = NO;
    _wantsPlayback = NO;
    _hasPendingSeek = NO;
    _pendingSeekTime = 0.0;
    ot_queue_clear(&_queue);
    [_tracksByToken removeAllObjects];
    [_failureMessage release];
    _failureMessage = nil;
    [self syncQueue];
    _state = OTPlayerStateIdle;
    [_engine stop];
    [self postChange];
}

- (void)enteredBackground:(NSNotification *)note {
    [self stopTickTimer];
    if (_track) [self updateNowPlaying];
}

- (void)enteredForeground:(NSNotification *)note {
    [self updateTickTimer];
    [self postChange];
}

- (void)updateNowPlaying {
    Class centerClass = NSClassFromString(@"MPNowPlayingInfoCenter");
    id center;
    NSMutableDictionary *info;
    NSString *artist;
    NSTimeInterval duration;

    if (centerClass == nil) return;
    if (![centerClass respondsToSelector:NSSelectorFromString(@"defaultCenter")]) return;
    center = [centerClass performSelector:NSSelectorFromString(@"defaultCenter")];
    if (center == nil) return;
    if (_track == nil) {
        [center setValue:nil forKey:@"nowPlayingInfo"];
        return;
    }
    info = [NSMutableDictionary dictionary];
    if (_track.title.length > 0) {
        [info setObject:_track.title forKey:MPMediaItemPropertyTitle];
    }
    artist = _track.user.fullName.length > 0 ? _track.user.fullName : _track.user.username;
    if (artist.length > 0) {
        [info setObject:artist forKey:MPMediaItemPropertyArtist];
    }
    duration = [self duration];
    if (duration > 0.0) {
        [info setObject:[NSNumber numberWithDouble:duration]
                 forKey:MPMediaItemPropertyPlaybackDuration];
    }
    [info setObject:[NSNumber numberWithDouble:[self position]]
             forKey:MPNowPlayingInfoPropertyElapsedPlaybackTime];
    [info setObject:[NSNumber numberWithDouble:(_state == OTPlayerStatePlaying ? 1.0 : 0.0)]
             forKey:MPNowPlayingInfoPropertyPlaybackRate];
    if (_queueSnapshot.count > 0) {
        [info setObject:[NSNumber numberWithUnsignedInteger:_queueIndex]
                 forKey:MPNowPlayingInfoPropertyPlaybackQueueIndex];
        [info setObject:[NSNumber numberWithUnsignedInteger:_queueSnapshot.count]
                 forKey:MPNowPlayingInfoPropertyPlaybackQueueCount];
    }
    [center setValue:info forKey:@"nowPlayingInfo"];
}


- (void)installRemoteCommands {
    Class centerClass = NSClassFromString(@"MPRemoteCommandCenter");
    SEL shared = NSSelectorFromString(@"sharedCommandCenter");
    id center;
    NSArray *commands;
    NSArray *handlers;
    NSUInteger index;

    /* ios 7.1 routes remote commands through this class, the 6.1 sdk of the armv7 slice does not declare it */
    if (centerClass == nil || ![centerClass respondsToSelector:shared]) return;
    center = [centerClass performSelector:shared];
    if (center == nil) return;
    commands = [NSArray arrayWithObjects:@"playCommand", @"pauseCommand",
                @"togglePlayPauseCommand", @"nextTrackCommand", @"previousTrackCommand",
                @"changePlaybackPositionCommand", nil];
    handlers = [NSArray arrayWithObjects:@"remotePlay:", @"remotePause:",
                @"remoteTogglePlayPause:", @"remoteNext:", @"remotePrevious:",
                @"remoteChangePosition:", nil];
    for (index = 0; index < commands.count; index++) {
        SEL getter = NSSelectorFromString([commands objectAtIndex:index]);
        SEL setEnabled = NSSelectorFromString(@"setEnabled:");
        SEL add = NSSelectorFromString(@"addTarget:action:");
        id command;
        NSMethodSignature *signature;
        NSInvocation *invocation;
        id targetArgument;
        SEL actionArgument;

        if (![center respondsToSelector:getter]) continue;
        command = [center performSelector:getter];
        if (command == nil) continue;
        if ([command respondsToSelector:setEnabled]) {
            [command setValue:[NSNumber numberWithBool:YES] forKey:@"enabled"];
        }
        if ([command respondsToSelector:add]) {
            signature = [command methodSignatureForSelector:add];
            if (signature == nil) continue;
            invocation = [NSInvocation invocationWithMethodSignature:signature];
            [invocation setSelector:add];
            [invocation setTarget:command];
            targetArgument = self;
            actionArgument = NSSelectorFromString([handlers objectAtIndex:index]);
            [invocation setArgument:&targetArgument atIndex:2];
            [invocation setArgument:&actionArgument atIndex:3];
            [invocation invoke];
        }
    }
    _remoteCommandsInstalled = YES;
}

- (void)removeRemoteCommands {
    Class centerClass;
    SEL shared;
    id center;
    NSArray *commands;
    NSUInteger index;

    if (!_remoteCommandsInstalled) return;
    centerClass = NSClassFromString(@"MPRemoteCommandCenter");
    shared = NSSelectorFromString(@"sharedCommandCenter");
    if (centerClass != nil && [centerClass respondsToSelector:shared]) {
        center = [centerClass performSelector:shared];
        commands = [NSArray arrayWithObjects:@"playCommand", @"pauseCommand",
                    @"togglePlayPauseCommand", @"nextTrackCommand", @"previousTrackCommand",
                    @"changePlaybackPositionCommand", nil];
        for (index = 0; index < commands.count; index++) {
            SEL getter = NSSelectorFromString([commands objectAtIndex:index]);
            SEL remove = NSSelectorFromString(@"removeTarget:");
            id command;
            NSMethodSignature *signature;
            NSInvocation *invocation;
            id targetArgument;
            if (![center respondsToSelector:getter]) continue;
            command = [center performSelector:getter];
            if (command == nil || ![command respondsToSelector:remove]) continue;
            signature = [command methodSignatureForSelector:remove];
            if (signature == nil) continue;
            invocation = [NSInvocation invocationWithMethodSignature:signature];
            [invocation setSelector:remove];
            [invocation setTarget:command];
            targetArgument = self;
            [invocation setArgument:&targetArgument atIndex:2];
            [invocation invoke];
        }
    }
    _remoteCommandsInstalled = NO;
}

- (NSInteger)remotePlay:(id)event {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self resume]; });
        return 0;
    }
    [self resume];
    return 0;
}

- (NSInteger)remotePause:(id)event {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self pause]; });
        return 0;
    }
    [self pause];
    return 0;
}

- (NSInteger)remoteTogglePlayPause:(id)event {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self togglePlayPause]; });
        return 0;
    }
    [self togglePlayPause];
    return 0;
}

- (NSInteger)remoteNext:(id)event {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self next]; });
        return 0;
    }
    [self next];
    return 0;
}

- (NSInteger)remotePrevious:(id)event {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self previous]; });
        return 0;
    }
    [self previous];
    return 0;
}

- (NSInteger)remoteChangePosition:(id)event {
    SEL positionSelector = NSSelectorFromString(@"positionTime");
    NSMethodSignature *signature;
    NSInvocation *invocation;
    double seconds = 0.0;

    if (event == nil || ![event respondsToSelector:positionSelector]) return 1;
    signature = [event methodSignatureForSelector:positionSelector];
    if (signature == nil || [signature methodReturnLength] != sizeof(double)) return 1;
    invocation = [NSInvocation invocationWithMethodSignature:signature];
    [invocation setSelector:positionSelector];
    [invocation setTarget:event];
    [invocation invoke];
    [invocation getReturnValue:&seconds];
    if (!isfinite(seconds)) return 1;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self seekToTime:seconds]; });
        return 0;
    }
    [self seekToTime:seconds];
    return 0;
}

- (void)audioEngine:(OTAudioEngine *)engine didChangeState:(OTAudioEngineState)state {
    OTPlayerState newState;
    if (engine != _engine) return;
    if (_resolvingStream && (state == OTAudioEngineStateIdle || state == OTAudioEngineStatePaused)) return;
    newState = [self playerStateForEngineState:state];
    if (_state == newState) return;
    _state = newState;
    if (newState == OTPlayerStatePlaying) {
        [self endTransitionTask];
        [self recordTrack];
        [self prefetchNext];
    }
    if (newState == OTPlayerStateFailed || newState == OTPlayerStatePaused) [self endTransitionTask];
    if (newState != OTPlayerStateLoading && newState != OTPlayerStatePaused) _seeking = NO;
    if (newState == OTPlayerStatePlaying || newState == OTPlayerStateLoading) {
        _wantsPlayback = YES;
        [_failureMessage release];
        _failureMessage = nil;
    } else if (newState == OTPlayerStatePaused || newState == OTPlayerStateEnded ||
               newState == OTPlayerStateFailed || newState == OTPlayerStateIdle) {
        _wantsPlayback = NO;
    }
    if (newState == OTPlayerStateFailed) {
        [_failureMessage release];
        _failureMessage = [_engine.failureMessage copy];
    }
    [self postChange];
}

- (void)audioEngineDidUpdateInfo:(OTAudioEngine *)engine {
    if (engine != _engine) return;
    [self updateNowPlaying];
}

- (void)audioEngineDidFinishTrack:(OTAudioEngine *)engine {
    if (engine != _engine || _resolvingStream) return;
    if ([self repeatMode] == OTPlayerRepeatOne) {
        [self startCurrentTrackPlay:YES resetSeek:YES];
        return;
    }
    if (ot_queue_next(&_queue) == OT_QUEUE_OK) {
        [self syncQueue];
        [self startCurrentTrackPlay:YES resetSeek:YES];
    } else {
        [self clearPrefetch];
        [self endTransitionTask];
    }
}

@end
