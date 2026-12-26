#import "OTAudioEngine.h"
#import "OTAudioStream.h"
#import "OTHTTPClient.h"

#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

static char OTItemStatusContext;
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <math.h>
#import <string.h>

enum { OTAudioEngineBufferCount = 6 };
static const UInt32 OTAudioEngineBufferBytes = 8192;
static const UInt32 OTAudioEngineBufferPackets = 256;
static const NSUInteger OTInterruptionResumeFlag = 1;
/* these av audio session enum values are framework constants, not linkable symbols */
static const NSUInteger OTAudioSessionNotifyOthersOption = 1;
static const NSUInteger OTAudioSessionRouteOldDeviceUnavailable = 2;
static const NSUInteger OTAudioSessionRouteNoSuitableRoute = 7;
static const NSUInteger OTAudioSessionRouteCategoryChange = 3;
static const NSUInteger OTAudioSessionCategoryOptionAllowBluetooth = 2;
static const NSUInteger OTAudioSessionPortOverrideNone = 0;

/* older systems export session symbols from AVFoundation and have no AVFAudio */
static void *OTAudioSessionFrameworkHandle = NULL;

static void OTAudioSessionEnsureFramework(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *avfoundation = dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation",
                                    RTLD_LAZY | RTLD_GLOBAL);
        void *avfaudio = dlopen("/System/Library/Frameworks/AVFAudio.framework/AVFAudio",
                                RTLD_LAZY | RTLD_GLOBAL);
        OTAudioSessionFrameworkHandle = avfaudio != NULL ? avfaudio : avfoundation;
    });
}

static NSString *OTAudioSessionValue(const char *symbolName) {
    void *symbol;
    OTAudioSessionEnsureFramework();
    symbol = dlsym(OTAudioSessionFrameworkHandle != NULL ? OTAudioSessionFrameworkHandle : RTLD_DEFAULT,
                   symbolName);
    if (symbol == NULL) return nil;
    return *(NSString * const *)symbol;
}

static id OTAudioSessionSharedInstance(void) {
    Class sessionClass;
    SEL selector;

    OTAudioSessionEnsureFramework();
    sessionClass = NSClassFromString(@"AVAudioSession");
    if (sessionClass == nil) return nil;
    selector = NSSelectorFromString(@"sharedInstance");
    if (![sessionClass respondsToSelector:selector]) return nil;
    return [sessionClass performSelector:selector];
}

static BOOL OTAudioSessionSetCategory(id session, id category, NSError **outError) {
    SEL selector = NSSelectorFromString(@"setCategory:error:");
    NSMethodSignature *signature;
    NSInvocation *invocation;
    id categoryArgument;
    BOOL result = NO;

    if (session == nil || category == nil || outError == NULL) return NO;
    if (![session respondsToSelector:selector]) return NO;
    signature = [session methodSignatureForSelector:selector];
    if (signature == nil || [signature numberOfArguments] != 4) return NO;
    invocation = [NSInvocation invocationWithMethodSignature:signature];
    [invocation setTarget:session];
    [invocation setSelector:selector];
    categoryArgument = category;
    [invocation setArgument:&categoryArgument atIndex:2];
    [invocation setArgument:&outError atIndex:3];
    [invocation invoke];
    [invocation getReturnValue:&result];
    return result;
}

static BOOL OTAudioSessionSetActive(id session, BOOL active, NSError **outError) {
    SEL selector = NSSelectorFromString(@"setActive:error:");
    NSMethodSignature *signature;
    NSInvocation *invocation;
    BOOL result = NO;

    if (session == nil || outError == NULL) return NO;
    if (![session respondsToSelector:selector]) return NO;
    signature = [session methodSignatureForSelector:selector];
    if (signature == nil || [signature numberOfArguments] != 4) return NO;
    invocation = [NSInvocation invocationWithMethodSignature:signature];
    [invocation setTarget:session];
    [invocation setSelector:selector];
    [invocation setArgument:&active atIndex:2];
    [invocation setArgument:&outError atIndex:3];
    [invocation invoke];
    [invocation getReturnValue:&result];
    return result;
}

static BOOL OTAudioSessionSetActiveWithOptions(id session, BOOL active, NSUInteger options,
                                               NSError **outError) {
    SEL selector = NSSelectorFromString(@"setActive:withOptions:error:");
    NSMethodSignature *signature;
    NSInvocation *invocation;
    NSUInteger optionsArgument = options;
    BOOL result = NO;

    if (session == nil || outError == NULL) return NO;
    if (![session respondsToSelector:selector]) return NO;
    signature = [session methodSignatureForSelector:selector];
    if (signature == nil || [signature numberOfArguments] != 5) return NO;
    invocation = [NSInvocation invocationWithMethodSignature:signature];
    [invocation setTarget:session];
    [invocation setSelector:selector];
    [invocation setArgument:&active atIndex:2];
    [invocation setArgument:&optionsArgument atIndex:3];
    [invocation setArgument:&outError atIndex:4];
    [invocation invoke];
    [invocation getReturnValue:&result];
    return result;
}

/* the media server can leave these calls waiting over xpc for a long time on old phones */
static BOOL OTAudioEngineActivateSession(NSString **message) {
    id session = OTAudioSessionSharedInstance();
    id category = OTAudioSessionValue("AVAudioSessionCategoryPlayback");
    NSError *error = nil;

    if (session == nil || category == nil) {
        if (message != NULL) *message = @"audio session is not available";
        return NO;
    }
    if (!OTAudioSessionSetCategory(session, category, &error)) {
        if (message != NULL) *message = @"could not set the playback audio category";
        return NO;
    }
    error = nil;
    if (!OTAudioSessionSetActive(session, YES, &error)) {
        if (message != NULL) *message = @"could not activate the audio session";
        return NO;
    }
    return YES;
}

/* A screenshot (or another system sound) temporarily switches the audio
   category away from Playback and can pull output off Bluetooth to the phone
   speaker. Keep the last Bluetooth port and re-assert Playback + AllowBluetooth
   so music continues on the Bluetooth device without stopping. */
static BOOL OTAudioSessionHasBluetoothOutput(id session) {
    id route;
    NSArray *outputs;
    NSDictionary *output;
    NSString *type;
    NSString *a2dp;
    NSString *hfp;
    NSString *le;
    NSString *edr;

    if (session == nil || ![session respondsToSelector:NSSelectorFromString(@"currentRoute")]) return NO;
    route = [session performSelector:NSSelectorFromString(@"currentRoute")];
    outputs = [route objectForKey:@"outputs"];
    if (![outputs isKindOfClass:[NSArray class]]) return NO;
    a2dp = OTAudioSessionValue("AVAudioSessionPortBluetoothA2DP");
    hfp = OTAudioSessionValue("AVAudioSessionPortBluetoothHFP");
    le = OTAudioSessionValue("AVAudioSessionPortBluetoothLE");
    edr = OTAudioSessionValue("AVAudioSessionPortBluetoothEDR");
    for (output in outputs) {
        type = [output objectForKey:@"portType"];
        if ([type isKindOfClass:[NSString class]] &&
            ((a2dp && [type isEqualToString:a2dp]) ||
             (hfp && [type isEqualToString:hfp]) ||
             (le && [type isEqualToString:le]) ||
             (edr && [type isEqualToString:edr]))) return YES;
    }
    return NO;
}

static void OTAudioSessionRestorePlaybackRoute(void) {
    id session = OTAudioSessionSharedInstance();
    NSError *error = nil;
    NSUInteger options = OTAudioSessionCategoryOptionAllowBluetooth;

    if (session == nil) return;
    if ([session respondsToSelector:NSSelectorFromString(@"setCategory:withOptions:error:")]) {
        NSMethodSignature *signature = [session methodSignatureForSelector:
            NSSelectorFromString(@"setCategory:withOptions:error:")];
        if (signature != nil && [signature numberOfArguments] == 5) {
            NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
            id category = OTAudioSessionValue("AVAudioSessionCategoryPlayback");
            [invocation setTarget:session];
            [invocation setSelector:NSSelectorFromString(@"setCategory:withOptions:error:")];
            [invocation setArgument:&category atIndex:2];
            [invocation setArgument:&options atIndex:3];
            [invocation setArgument:&error atIndex:4];
            [invocation invoke];
        }
    } else {
        OTAudioEngineActivateSession(NULL);
    }
    if ([session respondsToSelector:NSSelectorFromString(@"overrideOutputAudioPort:error:")]) {
        NSMethodSignature *signature = [session methodSignatureForSelector:
            NSSelectorFromString(@"overrideOutputAudioPort:error:")];
        if (signature != nil && [signature numberOfArguments] == 4) {
            NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
            NSUInteger override = OTAudioSessionPortOverrideNone;
            [invocation setTarget:session];
            [invocation setSelector:NSSelectorFromString(@"overrideOutputAudioPort:error:")];
            [invocation setArgument:&override atIndex:2];
            [invocation setArgument:&error atIndex:3];
            [invocation invoke];
        }
    }
    OTAudioEngineActivateSession(NULL);
}

static void OTAudioEngineDeactivateSession(void) {
    id session = OTAudioSessionSharedInstance();
    NSError *error = nil;
    BOOL result;

    if (session == nil) return;
    if ([session respondsToSelector:NSSelectorFromString(@"setActive:withOptions:error:")]) {
        result = OTAudioSessionSetActiveWithOptions(session, NO, OTAudioSessionNotifyOthersOption, &error);
    } else {
        result = OTAudioSessionSetActive(session, NO, &error);
    }
    if (!result) {
        NSLog(@"chistocloud: audio session deactivation failed: %@", error);
    }
}

@interface OTAudioEngine () <OTAudioStreamDelegate> {
    id<OTAudioEngineDelegate> _delegate;
    OTAudioStream *_stream;
    AVPlayer *_systemPlayer;
    OTHTTPClient *_audioHTTPClient;
    NSString *_temporaryAudioPath;
    NSUInteger _downloadGeneration;
    BOOL _downloadingAudio;
    NSString *_urlString;
    OTAudioEngineState _state;
    NSTimeInterval _duration;
    NSTimeInterval _seekBase;
    NSTimeInterval _heldPosition;
    float _loadProgress;
    NSString *_failureMessage;
    BOOL _playRequested;
    BOOL _hasStarted;
    BOOL _starved;
    BOOL _resumeAfterInterruption;
    BOOL _bluetoothOutputActive;
    BOOL _audioSessionActive;
    dispatch_queue_t _sessionQueue;
    NSUInteger _sessionGeneration;
    BOOL _sessionNotificationsInstalled;
    BOOL _legacySessionDelegateInstalled;
    AudioQueueRef _queue;
    AudioQueueBufferRef _buffers[OTAudioEngineBufferCount];
    BOOL _bufferBusy[OTAudioEngineBufferCount];
    NSUInteger _enqueuedBufferCount;
    double _sampleRate;
}

- (void)installAudioSessionObservers;
- (void)removeAudioSessionObservers;
- (void)requestAudioSessionActive;
- (void)requestAudioSessionInactive;
- (void)audioSessionBecameActive;
- (void)audioSessionInterruption:(NSNotification *)notification;
- (void)audioSessionRouteChange:(NSNotification *)notification;
- (void)handleInterruptionBegan;
- (void)handleInterruptionEndedWithShouldResume:(BOOL)shouldResume;
- (void)setState:(OTAudioEngineState)state;
- (void)notifyInfo;
- (void)clearFailure;
- (void)disposeQueue;
- (void)startSystemPlayerWithURL:(NSURL *)URL;
- (BOOL)createQueue;
- (BOOL)fillBuffers;
- (BOOL)readyToStart;
- (BOOL)startQueue;
- (void)pauseInternal;
- (void)starve;
- (void)finishPlayback;
- (void)failWithMessage:(NSString *)message;
- (NSTimeInterval)currentQueuePosition;
- (void)bufferCompleted:(AudioQueueBufferRef)buffer forQueue:(AudioQueueRef)queue;
@end

static void OTAudioEngineOutputCallback(void *inUserData, AudioQueueRef inAQ,
                                        AudioQueueBufferRef inBuffer) {
    OTAudioEngine *engine = (OTAudioEngine *)inUserData;
    dispatch_async(dispatch_get_main_queue(), ^{
        [engine bufferCompleted:inBuffer forQueue:inAQ];
    });
}

@implementation OTAudioEngine

@synthesize delegate = _delegate;

- (id)init {
    self = [super init];
    if (!self) return nil;
    _stream = [[OTAudioStream alloc] init];
    _audioHTTPClient = [[OTHTTPClient alloc] init];
    _stream.delegate = self;
    _state = OTAudioEngineStateIdle;
    _sessionQueue = dispatch_queue_create("com.sqmrak.overtone.audiosession", DISPATCH_QUEUE_SERIAL);
    memset(_buffers, 0, sizeof(_buffers));
    memset(_bufferBusy, 0, sizeof(_bufferBusy));
    [self installAudioSessionObservers];
    return self;
}

- (void)dealloc {
    [self removeAudioSessionObservers];
    [self disposeQueue];
    _stream.delegate = nil;
    [_stream stop];
    [_stream release];
    [_audioHTTPClient release];
    [_urlString release];
    [_failureMessage release];
    if (_sessionQueue != NULL) {
        if (_audioSessionActive) {
            dispatch_sync(_sessionQueue, ^{
                @autoreleasepool {
                    OTAudioEngineDeactivateSession();
                }
            });
        }
        dispatch_release(_sessionQueue);
        _sessionQueue = NULL;
    } else if (_audioSessionActive) {
        OTAudioEngineDeactivateSession();
    }
    [super dealloc];
}

- (OTAudioEngineState)state { return _state; }
- (BOOL)isPlaying { return _state == OTAudioEngineStatePlaying; }
- (NSTimeInterval)duration { return _duration; }
- (float)loadProgress { return _loadProgress; }
- (NSString *)failureMessage { return _failureMessage; }

- (NSTimeInterval)position {
    NSTimeInterval value = _heldPosition;
    if (_state == OTAudioEngineStatePlaying) {
        value = [self currentQueuePosition];
    }
    if (_duration > 0.0 && value > _duration) value = _duration;
    if (value < 0.0) value = 0.0;
    return value;
}

- (void)installAudioSessionObservers {
    id session = OTAudioSessionSharedInstance();
    NSString *interruptionName;
    NSString *routeName;

    if (session == nil) return;
    interruptionName = OTAudioSessionValue("AVAudioSessionInterruptionNotification");
    routeName = OTAudioSessionValue("AVAudioSessionRouteChangeNotification");

    if (interruptionName != nil) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(audioSessionInterruption:)
                                                     name:interruptionName
                                                   object:session];
        _sessionNotificationsInstalled = YES;
    }
    if (routeName != nil) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(audioSessionRouteChange:)
                                                     name:routeName
                                                   object:session];
        _sessionNotificationsInstalled = YES;
    }
    /* ios 5 exports no interruption notification name, so it needs the delegate path */
    if (interruptionName == nil) {
        SEL setDelegate = NSSelectorFromString(@"setDelegate:");
        if ([session respondsToSelector:setDelegate]) {
            [session performSelector:setDelegate withObject:self];
            _legacySessionDelegateInstalled = YES;
        }
    }
}

- (void)removeAudioSessionObservers {
    if (_sessionNotificationsInstalled) {
        [[NSNotificationCenter defaultCenter] removeObserver:self];
        _sessionNotificationsInstalled = NO;
    }
    if (_legacySessionDelegateInstalled) {
        id session = OTAudioSessionSharedInstance();
        SEL setDelegate = NSSelectorFromString(@"setDelegate:");
        if ([session respondsToSelector:setDelegate]) {
            [session performSelector:setDelegate withObject:nil];
        }
        _legacySessionDelegateInstalled = NO;
    }
}

- (void)requestAudioSessionActive {
    NSUInteger generation;
    dispatch_queue_t queue;

    _sessionGeneration++;
    generation = _sessionGeneration;
    queue = _sessionQueue != NULL ? _sessionQueue : dispatch_get_main_queue();
    dispatch_async(queue, ^{
        @autoreleasepool {
            NSString *message = nil;
            BOOL success = OTAudioEngineActivateSession(&message);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != _sessionGeneration) return;
                if (success) {
                    _audioSessionActive = YES;
                    [self audioSessionBecameActive];
                } else {
                    [self failWithMessage:message];
                }
            });
        }
    });
}

- (void)requestAudioSessionInactive {
    NSUInteger generation;
    dispatch_queue_t queue;

    _sessionGeneration++;
    generation = _sessionGeneration;
    _audioSessionActive = NO;
    queue = _sessionQueue != NULL ? _sessionQueue : dispatch_get_main_queue();
    dispatch_async(queue, ^{
        @autoreleasepool {
            OTAudioEngineDeactivateSession();
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != _sessionGeneration) return;
                _audioSessionActive = NO;
            });
        }
    });
}

- (void)updateSystemPlayer {
    AVPlayerItem *item = _systemPlayer.currentItem;
    if (!item) return;
    if (item.status == AVPlayerItemStatusFailed) {
        NSLog(@"Chistocloud AVPlayer error: domain=%@ code=%ld info=%@",
              item.error.domain,
              (long)item.error.code,
              item.error.userInfo);
        NSLog(@"Chistocloud AVPlayer error log: %@",
              [[item errorLog] events]);
        [self failWithMessage:item.error.localizedDescription ?: @"audio playback failed"];
        return;
    }
    if (item.status != AVPlayerItemStatusReadyToPlay) return;
    double duration = CMTimeGetSeconds(item.duration);
    if (isfinite(duration) && duration > 0 && duration != _duration) {
        _duration = duration;
        [self notifyInfo];
    }
    if (_playRequested && _audioSessionActive && _state == OTAudioEngineStateLoading) {
        [_systemPlayer play];
        [self setState:OTAudioEngineStatePlaying];
    }
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != &OTItemStatusContext) {
        [super observeValueForKeyPath:path ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (_systemPlayer.currentItem == object) [self updateSystemPlayer];
    });
}

- (void)systemPlaybackEnded:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (_systemPlayer.currentItem != note.object) return;
        if ([note.name isEqualToString:AVPlayerItemDidPlayToEndTimeNotification]) {
            [self finishPlayback];
        } else {
            NSError *error = [note.userInfo objectForKey:AVPlayerItemFailedToPlayToEndTimeErrorKey];
            [self failWithMessage:error.localizedDescription ?: @"audio playback failed"];
        }
    });
}

- (void)audioStreamRequiresSystemPlayback:(OTAudioStream *)stream {
    if (stream != _stream || _systemPlayer) return;
    [_stream stop];

    NSURL *URL = [NSURL URLWithString:_urlString];

    if ([URL isFileURL]) {
        if ([URL.path.lastPathComponent hasPrefix:@"chistocloud-active-"] && [URL.path hasPrefix:NSTemporaryDirectory()])
            _temporaryAudioPath = [URL.path copy];
        [self startSystemPlayerWithURL:URL];
        return;
    }

    if (_downloadingAudio) return;

    _downloadingAudio = YES;
    NSUInteger generation = ++_downloadGeneration;

    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:URL
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
            timeoutInterval:120.0];

    [request setHTTPMethod:@"GET"];
    [request setValue:@"Chistocloud/1.1"
        forHTTPHeaderField:@"User-Agent"];

    [_audioHTTPClient
        performRequest:request
        maxResponseSize:32u * 1024u * 1024u
        completion:^(NSData *data,
                     NSHTTPURLResponse *response,
                     NSError *error) {

        if (generation != _downloadGeneration) return;
        _downloadingAudio = NO;

        if (error || response.statusCode != 200 ||
            data.length == 0) {

            NSString *message = error ?
                [NSString stringWithFormat:@"%@ (%@ %ld)",
                    error.localizedDescription,
                    error.domain, (long)error.code] :
                [NSString stringWithFormat:
                    @"Soundcloak HTTP %ld",
                    (long)response.statusCode];

            NSLog(@"Chistocloud download: %@", message);
            [self failWithMessage:message];
            return;
        }

        NSString *mime = [response.MIMEType lowercaseString];

        if ([mime hasPrefix:@"text/"] ||
            [mime isEqualToString:@"application/json"]) {
            [self failWithMessage:@"Soundcloak returned non-audio data"];
            return;
        }

        NSString *name = [NSString stringWithFormat:
            @"chistocloud-%@.m4a",
            [[NSProcessInfo processInfo] globallyUniqueString]];

        NSString *path = [NSTemporaryDirectory()
            stringByAppendingPathComponent:name];

        _downloadingAudio = YES;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            @autoreleasepool {
                NSError *writeError = nil;
                BOOL written = [data writeToFile:path options:NSDataWritingAtomic error:&writeError];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (generation != _downloadGeneration) {
                        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
                        return;
                    }
                    _downloadingAudio = NO;
                    if (!written) {
                        [self failWithMessage:writeError.localizedDescription];
                        return;
                    }
                    _temporaryAudioPath = [path copy];
                    _loadProgress = 1.0f;
                    [self startSystemPlayerWithURL:[NSURL fileURLWithPath:path]];
                    [self notifyInfo];
                });
            }
        });
    }];
}

- (void)startSystemPlayerWithURL:(NSURL *)URL {
    _systemPlayer = [[AVPlayer alloc] initWithURL:URL];
    AVPlayerItem *item = _systemPlayer.currentItem;
    if (!item) {
        [self failWithMessage:@"audio playback failed"];
        return;
    }
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(systemPlaybackEnded:) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    [center addObserver:self selector:@selector(systemPlaybackEnded:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:item];
    [item addObserver:self forKeyPath:@"status" options:NSKeyValueObservingOptionInitial context:&OTItemStatusContext];
    [item addObserver:self forKeyPath:@"duration" options:0 context:&OTItemStatusContext];
    if (_heldPosition > 0) [_systemPlayer seekToTime:CMTimeMakeWithSeconds(_heldPosition, 600)];
}

- (void)audioSessionBecameActive {
    if (_downloadingAudio) return;
    if (_systemPlayer) {
        [self updateSystemPlayer];
        return;
    }
    if (_stream != nil) {
        [self audioStreamDidChange:_stream];
    }
}

- (void)audioSessionInterruption:(NSNotification *)notification {
    NSString *typeKey;
    id typeValue;
    NSUInteger type;

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self audioSessionInterruption:notification];
        });
        return;
    }
    typeKey = OTAudioSessionValue("AVAudioSessionInterruptionTypeKey");
    typeValue = typeKey != nil ? [[notification userInfo] objectForKey:typeKey] : nil;

    if (![typeValue isKindOfClass:[NSNumber class]]) return;
    type = [(NSNumber *)typeValue unsignedIntegerValue];
    if (type == 1) {
        [self handleInterruptionBegan];
        return;
    }
    if (type == 0) {
        NSString *optionKey = OTAudioSessionValue("AVAudioSessionInterruptionOptionKey");
        id optionValue = optionKey != nil ? [[notification userInfo] objectForKey:optionKey] : nil;
        NSUInteger options = 0;
        if ([optionValue isKindOfClass:[NSNumber class]]) {
            options = [(NSNumber *)optionValue unsignedIntegerValue];
        }
        [self handleInterruptionEndedWithShouldResume:(options & OTInterruptionResumeFlag) != 0];
    }
}

- (void)audioSessionRouteChange:(NSNotification *)notification {
    NSString *reasonKey;
    id reasonValue;
    NSUInteger reason;

    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self audioSessionRouteChange:notification];
        });
        return;
    }
    reasonKey = OTAudioSessionValue("AVAudioSessionRouteChangeReasonKey");
    reasonValue = reasonKey != nil ? [[notification userInfo] objectForKey:reasonKey] : nil;
    if (![reasonValue isKindOfClass:[NSNumber class]]) return;
    reason = [(NSNumber *)reasonValue unsignedIntegerValue];
    {
        id session = OTAudioSessionSharedInstance();
        BOOL bluetooth = OTAudioSessionHasBluetoothOutput(session);
        if (bluetooth) _bluetoothOutputActive = YES;
        /* A screenshot/shutter sound changes the session category and routes
           audio to the phone. Restore Playback on Bluetooth and keep playing. */
        if ((reason == OTAudioSessionRouteCategoryChange || _bluetoothOutputActive) &&
            (_playRequested || _state == OTAudioEngineStatePlaying)) {
            OTAudioSessionRestorePlaybackRoute();
            if (_state == OTAudioEngineStatePaused && _playRequested) {
                [self performSelector:@selector(resume) withObject:nil afterDelay:0.15];
            }
            if (!bluetooth && _bluetoothOutputActive) return;
            if (reason == OTAudioSessionRouteCategoryChange) return;
        }
    }
    if (reason == OTAudioSessionRouteOldDeviceUnavailable ||
        reason == OTAudioSessionRouteNoSuitableRoute) {
        [self pause];
    }
}

- (void)beginInterruption {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleInterruptionBegan];
        });
        return;
    }
    [self handleInterruptionBegan];
}

- (void)endInterruption {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleInterruptionEndedWithShouldResume:YES];
        });
        return;
    }
    [self handleInterruptionEndedWithShouldResume:YES];
}

- (void)endInterruptionWithFlags:(NSUInteger)flags {
    BOOL shouldResume = (flags & OTInterruptionResumeFlag) != 0;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleInterruptionEndedWithShouldResume:shouldResume];
        });
        return;
    }
    [self handleInterruptionEndedWithShouldResume:shouldResume];
}

- (void)handleInterruptionBegan {
    BOOL shouldResume = (_state == OTAudioEngineStatePlaying ||
                         _state == OTAudioEngineStateLoading) && _playRequested;
    _sessionGeneration++;
    _audioSessionActive = NO;
    [self pauseInternal];
    _resumeAfterInterruption = shouldResume;
}

- (void)handleInterruptionEndedWithShouldResume:(BOOL)shouldResume {
    if (_resumeAfterInterruption && shouldResume) {
        _resumeAfterInterruption = NO;
        [self resume];
    } else {
        _resumeAfterInterruption = NO;
    }
}

- (void)setState:(OTAudioEngineState)state {
    id<OTAudioEngineDelegate> delegate;
    if (_state == state) return;
    _state = state;
    delegate = _delegate;
    if ([delegate respondsToSelector:@selector(audioEngine:didChangeState:)]) {
        [delegate audioEngine:self didChangeState:state];
    }
}

- (void)notifyInfo {
    id<OTAudioEngineDelegate> delegate = _delegate;
    if ([delegate respondsToSelector:@selector(audioEngineDidUpdateInfo:)]) {
        [delegate audioEngineDidUpdateInfo:self];
    }
}

- (void)clearFailure {
    [_failureMessage release];
    _failureMessage = nil;
}

- (void)disposeQueue {
    _downloadGeneration++;
    if (_downloadingAudio) [_audioHTTPClient cancelAll];
    _downloadingAudio = NO;
    if (_systemPlayer) {
        AVPlayerItem *item = _systemPlayer.currentItem;
        if (item) {
            [[NSNotificationCenter defaultCenter] removeObserver:self name:nil object:item];
            [item removeObserver:self forKeyPath:@"status"];
            [item removeObserver:self forKeyPath:@"duration"];
        }
        [_systemPlayer pause];
        [_systemPlayer release];
        _systemPlayer = nil;
    }
    if (_temporaryAudioPath) {
        [[NSFileManager defaultManager]
            removeItemAtPath:_temporaryAudioPath error:nil];
        [_temporaryAudioPath release];
        _temporaryAudioPath = nil;
    }
    AudioQueueRef queue = _queue;
    OSStatus status;

    _queue = NULL;
    _enqueuedBufferCount = 0;
    _hasStarted = NO;
    memset(_buffers, 0, sizeof(_buffers));
    memset(_bufferBusy, 0, sizeof(_bufferBusy));
    if (queue == NULL) return;
    status = AudioQueueDispose(queue, true);
    if (status != noErr) {
        NSLog(@"chistocloud: AudioQueueDispose failed: %ld", (long)status);
    }
}

- (NSTimeInterval)currentQueuePosition {
    if (_systemPlayer) {
        double seconds = CMTimeGetSeconds(_systemPlayer.currentTime);
        return isfinite(seconds) && seconds >= 0 ? seconds : _heldPosition;
    }
    AudioTimeStamp timestamp;
    Boolean discontinuity = false;
    OSStatus status;
    double position;

    if (_queue == NULL || _sampleRate <= 0.0) return _heldPosition;
    memset(&timestamp, 0, sizeof(timestamp));
    status = AudioQueueGetCurrentTime(_queue, NULL, &timestamp, &discontinuity);
    if (status != noErr || (timestamp.mFlags & kAudioTimeStampSampleTimeValid) == 0) {
        return _heldPosition;
    }
    position = _seekBase + timestamp.mSampleTime / _sampleRate;
    if (_duration > 0.0 && position > _duration) position = _duration;
    if (position < 0.0) position = 0.0;
    return position;
}

- (BOOL)createQueue {
    AudioStreamBasicDescription format;
    AudioQueueRef queue = NULL;
    OSStatus status;
    NSData *cookie;
    NSUInteger index;

    if (!_stream.hasFormat || _stream.magicCookie.length == 0) return NO;
    if (_stream.objectType != 2) {
        [self failWithMessage:@"HLS audio is not AAC-LC"];
        return NO;
    }
    if (_stream.framesPerPacket != 1024) {
        [self failWithMessage:@"AAC frame size is not supported"];
        return NO;
    }
    memset(&format, 0, sizeof(format));
    format.mSampleRate = (Float64)_stream.sampleRate;
    format.mFormatID = kAudioFormatMPEG4AAC;
    format.mFormatFlags = kMPEG4Object_AAC_LC;
    format.mBytesPerPacket = 0;
    format.mFramesPerPacket = _stream.framesPerPacket;
    format.mBytesPerFrame = 0;
    format.mChannelsPerFrame = _stream.channelCount;
    format.mBitsPerChannel = 0;
    status = AudioQueueNewOutput(&format, OTAudioEngineOutputCallback, self, NULL, NULL, 0, &queue);
    if (status != noErr) {
        [self failWithMessage:[NSString stringWithFormat:@"could not create the AAC audio queue (OSStatus %ld)",
                               (long)status]];
        return NO;
    }
    cookie = _stream.magicCookie;
    status = AudioQueueSetProperty(queue, kAudioQueueProperty_MagicCookie,
                                   cookie.bytes, (UInt32)cookie.length);
    if (status != noErr) {
        AudioQueueDispose(queue, true);
        [self failWithMessage:[NSString stringWithFormat:@"AudioQueue rejected the AAC decoder configuration (OSStatus %ld)",
                               (long)status]];
        return NO;
    }
    for (index = 0; index < OTAudioEngineBufferCount; index++) {
        AudioQueueBufferRef buffer = NULL;
        status = AudioQueueAllocateBufferWithPacketDescriptions(queue, OTAudioEngineBufferBytes,
                                                                OTAudioEngineBufferPackets, &buffer);
        if (status != noErr) {
            AudioQueueDispose(queue, true);
            [self failWithMessage:[NSString stringWithFormat:@"could not allocate the AAC audio buffer (OSStatus %ld)",
                                   (long)status]];
            return NO;
        }
        _buffers[index] = buffer;
    }
    _queue = queue;
    _sampleRate = format.mSampleRate;
    _enqueuedBufferCount = 0;
    _hasStarted = NO;
    _starved = NO;
    memset(_bufferBusy, 0, sizeof(_bufferBusy));
    return YES;
}

- (BOOL)fillBuffers {
    NSUInteger index;

    if (_queue == NULL) return YES;
    for (index = 0; index < OTAudioEngineBufferCount; index++) {
        AudioQueueBufferRef buffer;
        UInt32 bytes = 0;
        UInt32 packets = 0;

        if (_bufferBusy[index]) continue;
        buffer = _buffers[index];
        if (buffer == NULL) continue;
        while (packets < OTAudioEngineBufferPackets) {
            OTAudioStreamPacket *packet = [_stream peekPacket];
            AudioStreamPacketDescription *description;
            NSUInteger length;

            if (packet == nil) break;
            length = packet.data.length;
            if (length == 0) {
                [self failWithMessage:@"audio stream contains an empty AAC packet"];
                return NO;
            }
            if (length > OTAudioEngineBufferBytes) {
                [self failWithMessage:@"AAC packet is too large for the audio buffer"];
                return NO;
            }
            if (length > (NSUInteger)(OTAudioEngineBufferBytes - bytes)) break;
            memcpy((uint8_t *)buffer->mAudioData + bytes, packet.data.bytes, length);
            description = &buffer->mPacketDescriptions[packets];
            description->mStartOffset = (SInt64)bytes;
            description->mVariableFramesInPacket = 0;
            description->mDataByteSize = (UInt32)length;
            bytes += (UInt32)length;
            packets++;
            [_stream dequeuePacket];
        }
        if (packets == 0) break;
        buffer->mAudioDataByteSize = bytes;
        buffer->mPacketDescriptionCount = packets;
        {
            OSStatus status = AudioQueueEnqueueBuffer(_queue, buffer, 0, NULL);
            if (status != noErr) {
                [self failWithMessage:[NSString stringWithFormat:@"audio queue rejected AAC packets (OSStatus %ld)",
                                       (long)status]];
                return NO;
            }
        }
        _bufferBusy[index] = YES;
        _enqueuedBufferCount++;
    }
    return YES;
}

- (BOOL)readyToStart {
    if (_enqueuedBufferCount == 0) return NO;
    if (_stream.finished) return YES;
    return _enqueuedBufferCount >= 2;
}

- (BOOL)startQueue {
    OSStatus status;
    if (_queue == NULL || _enqueuedBufferCount == 0) return NO;
    status = AudioQueueStart(_queue, NULL);
    if (status != noErr) {
        [self failWithMessage:[NSString stringWithFormat:@"could not start AAC audio playback (OSStatus %ld)",
                               (long)status]];
        return NO;
    }
    _hasStarted = YES;
    _starved = NO;
    _playRequested = YES;
    [self setState:OTAudioEngineStatePlaying];
    return YES;
}

- (void)pauseInternal {
    [_systemPlayer pause];
    if (_state == OTAudioEngineStatePlaying) {
        if (_queue != NULL) {
            OSStatus status = AudioQueuePause(_queue);
            if (status != noErr) {
                [self failWithMessage:[NSString stringWithFormat:@"could not pause audio playback (OSStatus %ld)",
                                       (long)status]];
                return;
            }
            _heldPosition = [self currentQueuePosition];
        } else {
            _heldPosition = [self position];
        }
        _playRequested = NO;
        [self setState:OTAudioEngineStatePaused];
    } else if (_state == OTAudioEngineStateLoading) {
        _heldPosition = [self position];
        _playRequested = NO;
        [self setState:OTAudioEngineStatePaused];
    }
}

- (void)starve {
    OSStatus status;
    if (_queue == NULL || _state != OTAudioEngineStatePlaying) return;
    status = AudioQueuePause(_queue);
    if (status != noErr) {
        [self failWithMessage:[NSString stringWithFormat:@"could not pause buffering audio (OSStatus %ld)",
                               (long)status]];
        return;
    }
    _heldPosition = [self currentQueuePosition];
    _starved = YES;
    _playRequested = YES;
    [self setState:OTAudioEngineStateLoading];
}

- (void)finishPlayback {
    NSTimeInterval end;
    id<OTAudioEngineDelegate> delegate;

    if (_state == OTAudioEngineStateIdle || _state == OTAudioEngineStateEnded ||
        _state == OTAudioEngineStateFailed) {
        return;
    }
    end = _duration > 0.0 ? _duration : [self currentQueuePosition];
    [self disposeQueue];
    _heldPosition = end;
    _seekBase = end;
    _playRequested = NO;
    _starved = NO;
    [self setState:OTAudioEngineStateEnded];
    delegate = _delegate;
    if ([delegate respondsToSelector:@selector(audioEngineDidFinishTrack:)]) {
        [delegate audioEngineDidFinishTrack:self];
    }
    if (_state == OTAudioEngineStateEnded) [self requestAudioSessionInactive];
}

- (void)failWithMessage:(NSString *)message {
    NSTimeInterval current;
    if (message.length == 0) message = @"audio playback failed";

    current = _state == OTAudioEngineStatePlaying ? [self currentQueuePosition] : _heldPosition;
    [self disposeQueue];
    [_stream stop];
    _heldPosition = current;
    _playRequested = NO;
    _starved = NO;
    _resumeAfterInterruption = NO;
    [_failureMessage release];
    _failureMessage = [message copy];
    [self requestAudioSessionInactive];
    [self setState:OTAudioEngineStateFailed];
}

- (void)loadURLString:(NSString *)URLString duration:(NSTimeInterval)duration progressive:(BOOL)progressive autoplay:(BOOL)autoplay {
    if (URLString.length == 0) {
        [self failWithMessage:@"audio stream URL is missing"];
        return;
    }
    [self disposeQueue];
    [self clearFailure];
    [_urlString release];
    _urlString = [URLString copy];
    if (duration > 0.0 && isfinite(duration)) {
        _duration = duration;
    } else {
        _duration = 0.0;
    }
    _seekBase = 0.0;
    _heldPosition = 0.0;
    _loadProgress = 0.0f;
    _playRequested = autoplay;
    _starved = NO;
    _resumeAfterInterruption = NO;
    _hasStarted = NO;
    [self setState:autoplay ? OTAudioEngineStateLoading : OTAudioEngineStatePaused];
    if (autoplay) {
        [self requestAudioSessionActive];
    } else {
        [self requestAudioSessionInactive];
    }
    if (progressive) [self audioStreamRequiresSystemPlayback:_stream];
    else [_stream loadURLString:URLString startTime:0.0];
}

- (void)pause {
    _resumeAfterInterruption = NO;
    [self pauseInternal];
}

- (void)resume {
    _resumeAfterInterruption = NO;
    if (_state == OTAudioEngineStateLoading) {
        _playRequested = YES;
        return;
    }
    if (_state != OTAudioEngineStatePaused) return;
    _playRequested = YES;
    /* suspension can invalidate the session while a paused app is in the background */
    if (!_audioSessionActive || [UIApplication sharedApplication].applicationState == UIApplicationStateBackground) {
        _audioSessionActive = NO;
        [self setState:OTAudioEngineStateLoading];
        [self requestAudioSessionActive];
        return;
    }
    if (_systemPlayer) {
        [self setState:OTAudioEngineStateLoading];
        [self updateSystemPlayer];
        return;
    }
    if (_queue == NULL) {
        [self setState:OTAudioEngineStateLoading];
        return;
    }
    if (![self fillBuffers]) return;
    if (_starved || !_hasStarted) {
        if ([self readyToStart]) {
            [self startQueue];
        } else {
            [self setState:OTAudioEngineStateLoading];
        }
    } else if (_enqueuedBufferCount > 0) {
        [self startQueue];
    } else {
        [self setState:OTAudioEngineStateLoading];
    }
}

- (void)seekToTime:(NSTimeInterval)time {
    NSTimeInterval target;
    BOOL shouldPlay;

    if (_state == OTAudioEngineStateIdle || _state == OTAudioEngineStateFailed) return;
    if (_urlString.length == 0) return;
    target = time;
    if (!isfinite(target) || target < 0.0) target = 0.0;
    if (_duration > 0.0 && target > _duration) target = _duration;
    if (_downloadingAudio) {
        _heldPosition = target;
        return;
    }
    if (_systemPlayer) {
        _heldPosition = target;
        [_systemPlayer seekToTime:CMTimeMakeWithSeconds(target, 600)];
        return;
    }
    shouldPlay = (_state == OTAudioEngineStatePlaying || _state == OTAudioEngineStateLoading) ?
                 _playRequested : (_state == OTAudioEngineStateEnded);
    [self disposeQueue];
    [self clearFailure];
    _seekBase = target;
    _heldPosition = target;
    _loadProgress = 0.0f;
    _playRequested = shouldPlay;
    _starved = NO;
    _hasStarted = NO;
    _resumeAfterInterruption = NO;
    if (shouldPlay) {
        [self setState:OTAudioEngineStateLoading];
        if (!_audioSessionActive) {
            [self requestAudioSessionActive];
        }
    } else if (_state != OTAudioEngineStatePaused) {
        [self setState:OTAudioEngineStatePaused];
    }
    [self notifyInfo];
    if (target >= _duration && _duration > 0.0) {
        target = _duration > 0.05 ? _duration - 0.05 : 0.0;
        _seekBase = target;
        _heldPosition = target;
    }
    [_stream seekToTime:target];
}

- (void)stop {
    [self stopForTransition];
    [self requestAudioSessionInactive];
}

- (void)stopForTransition {
    [self disposeQueue];
    [_stream stop];
    [_urlString release];
    _urlString = nil;
    [self clearFailure];
    _duration = 0.0;
    _seekBase = 0.0;
    _heldPosition = 0.0;
    _loadProgress = 0.0f;
    _playRequested = NO;
    _starved = NO;
    _hasStarted = NO;
    _resumeAfterInterruption = NO;
    [self setState:OTAudioEngineStateIdle];
}

- (void)audioStreamDidChange:(OTAudioStream *)stream {
    if (_downloadingAudio || _systemPlayer) return;
    if (stream != _stream) return;
    if (_state == OTAudioEngineStateIdle || _state == OTAudioEngineStateEnded ||
        _state == OTAudioEngineStateFailed) {
        return;
    }
    if (stream.duration > 0.0 && stream.duration != _duration) {
        _duration = stream.duration;
    }
    if (stream.loadProgress != _loadProgress) {
        _loadProgress = stream.loadProgress;
    }
    [self notifyInfo];
    if (!stream.hasFormat) return;
    if (_queue == NULL) {
        if (![self createQueue]) return;
    }
    if (![self fillBuffers]) return;
    if (stream.finished && _enqueuedBufferCount == 0) {
        if (!_hasStarted) {
            [self failWithMessage:@"audio stream has no playable packets"];
        } else {
            [self finishPlayback];
        }
        return;
    }
    if (!_playRequested) return;
    if (_state == OTAudioEngineStateLoading && _audioSessionActive && [self readyToStart]) {
        [self startQueue];
    }
}

- (void)audioStream:(OTAudioStream *)stream didFailWithMessage:(NSString *)message {
    if (stream != _stream) return;
    [self failWithMessage:message];
}

- (void)bufferCompleted:(AudioQueueBufferRef)buffer forQueue:(AudioQueueRef)queue {
    NSUInteger index = NSNotFound;
    NSUInteger i;

    if (buffer == NULL || queue != _queue) return;
    for (i = 0; i < OTAudioEngineBufferCount; i++) {
        if (_buffers[i] == buffer) {
            index = i;
            break;
        }
    }
    if (index == NSNotFound || !_bufferBusy[index]) return;
    _bufferBusy[index] = NO;
    if (_enqueuedBufferCount > 0) _enqueuedBufferCount--;
    if (_state == OTAudioEngineStateIdle || _state == OTAudioEngineStateEnded ||
        _state == OTAudioEngineStateFailed) {
        return;
    }
    if (![self fillBuffers]) return;
    if (_enqueuedBufferCount == 0 && _stream.finished) {
        [self finishPlayback];
        return;
    }
    if (_state == OTAudioEngineStatePlaying) {
        /* pause before the last queued buffer drains so a slow segment never becomes silence */
        if (!_stream.finished && _enqueuedBufferCount <= 1) {
            [self starve];
        }
    } else if (_state == OTAudioEngineStateLoading && _playRequested && _audioSessionActive) {
        if ([self readyToStart]) [self startQueue];
    }
}

@end
