#import "OTSettings.h"
#import "OTLocalization.h"
#include "ot_interface_scale.h"
#include <libkern/OSAtomic.h>

NSString * const OTInterfaceScaleDidChangeNotification = @"OTInterfaceScaleDidChangeNotification";
static NSString * const OTInterfaceScaleKey = @"OTInterfaceScalePercent";

static volatile int32_t OTInstanceGeneration;

static NSString * const OTDefaultInstance = @"https://sc2.maid.zone";

@implementation OTSettings

- (NSString *)soundcloakInstance {
    return [[NSUserDefaults standardUserDefaults] stringForKey:@"OTSoundcloakInstance"] ?: OTDefaultInstance;
}

- (int32_t)soundcloakGeneration {
    return OSAtomicAdd32Barrier(0, &OTInstanceGeneration);
}

- (BOOL)setSoundcloakInstance:(NSString *)value {
    value = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!value.length) value = OTDefaultInstance;
    NSURL *url = [NSURL URLWithString:value];
    if (![[url.scheme lowercaseString] isEqualToString:@"https"] || !url.host.length || url.user || url.password || url.query || url.fragment || (url.path.length && ![url.path isEqualToString:@"/"])) return NO;
    NSString *host = [url.host lowercaseString];
    if ([host rangeOfString:@":"].location != NSNotFound && ![host hasPrefix:@"["]) host = [NSString stringWithFormat:@"[%@]", host];
    NSString *base = url.port ? [NSString stringWithFormat:@"https://%@:%@", host, url.port] : [NSString stringWithFormat:@"https://%@", host];
    if ([base isEqualToString:self.soundcloakInstance]) return YES;
    [[NSUserDefaults standardUserDefaults] setObject:base forKey:@"OTSoundcloakInstance"];
    OSAtomicIncrement32Barrier(&OTInstanceGeneration);
    [[NSUserDefaults standardUserDefaults] synchronize];
    return YES;
}


+ (OTSettings *)sharedSettings {
    static OTSettings *settings;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        settings = [[OTSettings alloc] init];
    });
    return settings;
}

- (NSInteger)interfaceScalePercent {
    return ot_scale_percent([[NSUserDefaults standardUserDefaults] integerForKey:OTInterfaceScaleKey]);
}

- (void)setInterfaceScalePercent:(NSInteger)percent {
    if (ot_scale_percent(percent) != percent || percent == self.interfaceScalePercent) return;
    [[NSUserDefaults standardUserDefaults] setInteger:percent forKey:OTInterfaceScaleKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:OTInterfaceScaleDidChangeNotification object:self];
}

- (NSString *)language {
    return OTCurrentLanguage();
}

- (void)setLanguage:(NSString *)language {
    OTSetCurrentLanguage(language);
}

@end
