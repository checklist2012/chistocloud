#import "OTSettings.h"
#import "OTAppDelegate.h"
#import "OTRootViewController.h"
#import "OTPlayer.h"
#import "OTLocalization.h"
#import "OTTheme.h"


#include "ot_wireless.h"

NSString *const OTWirelessDataAvailableNotification = @"OTWirelessDataAvailableNotification";

@protocol OTWirelessDataConfiguration <NSObject>
- (void)setTimeoutIntervalForResource:(NSTimeInterval)interval;
- (void)setWaitsForConnectivity:(BOOL)wait;
@end

@protocol OTWirelessDataSession <NSObject>
- (id)dataTaskWithRequest:(NSURLRequest *)request
       completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completion;
- (void)finishTasksAndInvalidate;
- (void)invalidateAndCancel;
@end

@protocol OTWirelessDataTask <NSObject>
- (void)resume;
@end

/* before ios 7.1 the window stays in the responder chain across full screen presentations */
@interface OTPlaybackWindow : UIWindow
@end

@implementation OTPlaybackWindow

- (void)claimRemoteEvents:(NSNotification *)note {
    if (self.isKeyWindow && !self.isFirstResponder && ![self becomeFirstResponder])
        NSLog(@"chistocloud: cannot receive remote control events");
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    if (event.type != UIEventTypeRemoteControl) return;
    OTPlayer *player = [OTPlayer sharedPlayer];
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlPlay:
            [player resume];
            break;
        case UIEventSubtypeRemoteControlPause:
        case UIEventSubtypeRemoteControlStop:
            [player pause];
            break;
        case UIEventSubtypeRemoteControlTogglePlayPause:
            [player togglePlayPause];
            break;
        case UIEventSubtypeRemoteControlNextTrack:
            [player next];
            break;
        case UIEventSubtypeRemoteControlPreviousTrack:
            [player previous];
            break;
        default:
            break;
    }
}

@end

@implementation OTAppDelegate {
    id<OTWirelessDataSession> _wirelessDataSession;
    unsigned _wirelessDataAttempts;
    BOOL _wirelessDataReachedNetwork;
    BOOL _reactivatedDuringProbe;
}

@synthesize window = _window;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    if (![[NSUserDefaults standardUserDefaults] objectForKey:@"OTLanguage"]) {
        NSString *preferred = [[NSLocale preferredLanguages] count] ? [[NSLocale preferredLanguages] objectAtIndex:0] : @"en";
        OTSetCurrentLanguage([preferred hasPrefix:@"ru"] ? @"ru" : @"en");
    }
    Class windowClass = [NSClassFromString(@"MPRemoteCommandCenter") respondsToSelector:NSSelectorFromString(@"sharedCommandCenter")]
        ? [UIWindow class] : [OTPlaybackWindow class];
    _window = [[windowClass alloc] initWithFrame:[UIScreen mainScreen].bounds];
    [self applyWindowTheme:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applyWindowTheme:)
        name:OTThemeDidChangeNotification object:nil];
    _window.rootViewController = [[[OTRootViewController alloc] init] autorelease];
    [_window makeKeyAndVisible];

    [[UIApplication sharedApplication] setStatusBarStyle:OTThemeStatusBarStyle() animated:NO];
    if ([_window isKindOfClass:[OTPlaybackWindow class]]) {
        [application beginReceivingRemoteControlEvents];
        [(OTPlaybackWindow *)_window claimRemoteEvents:nil];
        [[NSNotificationCenter defaultCenter] addObserver:_window selector:@selector(claimRemoteEvents:)
            name:UIKeyboardDidHideNotification object:nil];
    }
    return YES;
}

- (void)applyWindowTheme:(NSNotification *)note {
    _window.backgroundColor = OTColorBackground();
    // window tint reaches text selection handles starting with iOS 7
    if ([_window respondsToSelector:NSSelectorFromString(@"setTintColor:")])
        [_window setValue:OTThemeIsClassic() ? OTColorAccent() : nil forKey:@"tintColor"];
    // iOS draws the dark launch screen before Overtone can read the saved theme
    if ([_window respondsToSelector:NSSelectorFromString(@"setOverrideUserInterfaceStyle:")]) {
        [_window setValue:[NSNumber numberWithInteger:OTThemeIsDark() ? 2 : 1] forKey:@"overrideUserInterfaceStyle"];
    }
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    // ios can dismiss the wireless data alert before the first task reports its failure
    _reactivatedDuringProbe = _wirelessDataSession != nil;
    [self updateWirelessData:nil];
}

/* on ios 10 raw sockets can fail before the system asks for wireless data access */
- (void)updateWirelessData:(NSNotification *)note {
    ot_wireless_action action = ot_wireless_probe(YES,
        [UIApplication sharedApplication].applicationState == UIApplicationStateActive,
        [[[UIDevice currentDevice] systemVersion] integerValue], _wirelessDataSession != nil,
        _wirelessDataReachedNetwork, _wirelessDataAttempts);
    if (action == OT_WIRELESS_CANCEL) [self cancelWirelessDataProbe];
    if (action != OT_WIRELESS_START) return;

    Class configurationClass = NSClassFromString(@"NSURLSessionConfiguration");
    Class sessionClass = NSClassFromString(@"NSURLSession");
    SEL createConfiguration = NSSelectorFromString(@"ephemeralSessionConfiguration");
    SEL createSession = NSSelectorFromString(@"sessionWithConfiguration:");
    if (![configurationClass respondsToSelector:createConfiguration] || ![sessionClass respondsToSelector:createSession]) return;

    id<OTWirelessDataConfiguration> configuration = [configurationClass performSelector:createConfiguration];
    [configuration setTimeoutIntervalForResource:15];
    if ([configuration respondsToSelector:@selector(setWaitsForConnectivity:)])
        [configuration setWaitsForConnectivity:YES];
    id<OTWirelessDataSession> session = [sessionClass performSelector:createSession withObject:configuration];
    if (!session) return;
    NSURL *url = [NSURL URLWithString:[[OTSettings sharedSettings] soundcloakInstance]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    [request setHTTPMethod:@"HEAD"];
    [request setHTTPShouldHandleCookies:NO];

    _reactivatedDuringProbe = NO;
    ++_wirelessDataAttempts;
    id<OTWirelessDataTask> task = [session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)data;
        dispatch_async(dispatch_get_main_queue(), ^{
            OTAppDelegate *delegate = (OTAppDelegate *)[UIApplication sharedApplication].delegate;
            if (!delegate || delegate->_wirelessDataSession != session) return;
            [delegate->_wirelessDataSession release];
            delegate->_wirelessDataSession = nil;
            delegate->_wirelessDataReachedNetwork = [response isKindOfClass:[NSHTTPURLResponse class]];
            if (delegate->_wirelessDataReachedNetwork) {
                [[NSNotificationCenter defaultCenter] postNotificationName:OTWirelessDataAvailableNotification object:delegate];
            } else {
                if (error) NSLog(@"chistocloud: wireless data probe failed (%@ %ld)", error.domain, (long)error.code);
                if (delegate->_reactivatedDuringProbe) [delegate updateWirelessData:nil];
            }
        });
    }];
    if (!task) {
        [session invalidateAndCancel];
        NSLog(@"chistocloud: cannot create the wireless data probe");
        return;
    }
    _wirelessDataSession = [session retain];
    [task resume];
    [session finishTasksAndInvalidate];
}

- (void)cancelWirelessDataProbe {
    [_wirelessDataSession invalidateAndCancel];
    [_wirelessDataSession release];
    _wirelessDataSession = nil;
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application {
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [[OTPlayer sharedPlayer] stop];
}

- (OTOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) return UIInterfaceOrientationMaskAll;
    return UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscapeLeft | UIInterfaceOrientationMaskLandscapeRight;
}


- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self cancelWirelessDataProbe];
    if ([_window isKindOfClass:[OTPlaybackWindow class]]) {
        [[NSNotificationCenter defaultCenter] removeObserver:_window name:UIKeyboardDidHideNotification object:nil];
        [[UIApplication sharedApplication] endReceivingRemoteControlEvents];
    }
    [_window release];
    [super dealloc];
}

@end
