#ifndef CHISTOCLOUD_SESSION_H
#define CHISTOCLOUD_SESSION_H

#import <Foundation/Foundation.h>
#import "OTModels.h"

extern NSString * const OTSessionDidChangeNotification;
/* Guest-only session shim retained for account-aware screens. */
@interface OTSession : NSObject

+ (OTSession *)sharedSession;

@property (nonatomic, readonly, getter=isSignedIn) BOOL signedIn;
@property (nonatomic, readonly, retain) OTUser *user;
@property (nonatomic, readonly) NSUInteger accountGeneration;

@end

#endif /* CHISTOCLOUD_SESSION_H */
