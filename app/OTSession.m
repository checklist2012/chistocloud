#import "OTSession.h"

NSString * const OTSessionDidChangeNotification =
    @"OTSessionDidChangeNotification";

@implementation OTSession

+ (OTSession *)sharedSession {
    static OTSession *session = nil;
    @synchronized(self) {
        if (!session) session = [[OTSession alloc] init];
    }
    return session;
}

- (BOOL)isSignedIn { return NO; }
- (OTUser *)user { return nil; }
- (NSUInteger)accountGeneration { return 0; }

@end
