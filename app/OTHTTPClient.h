#ifndef CHISTOCLOUD_HTTP_CLIENT_H
#define CHISTOCLOUD_HTTP_CLIENT_H

#import <Foundation/Foundation.h>

extern NSString * const OTHTTPErrorDomain;

#define OTHTTPDefaultMaxResponseSize (8u * 1024u * 1024u)

typedef enum {
    OTHTTPErrorInvalidRequest = 1,
    OTHTTPErrorInvalidURL,
    OTHTTPErrorUnsupportedScheme,
    OTHTTPErrorDNSError,
    OTHTTPErrorConnectFailed,
    OTHTTPErrorTLSError,
    OTHTTPErrorCertificate,
    OTHTTPErrorTrustBundle,
    OTHTTPErrorTimeout,
    OTHTTPErrorIO,
    OTHTTPErrorProtocol,
    OTHTTPErrorResponseTooLarge,
    OTHTTPErrorRedirect,
    OTHTTPErrorCancelled,
    OTHTTPErrorQueueFull,
    OTHTTPErrorUnsupported,
    OTHTTPErrorOutOfMemory,
    OTHTTPErrorInternal
} OTHTTPErrorCode;

/* the app talks to soundcloud over its own verified openssl connection; completion always runs on the main thread */
@interface OTHTTPClient : NSObject
+ (OTHTTPClient *)sharedClient;
/* maxResponseSize bounds the response body; performRequest:completion: allows 8 MiB */
- (void)performRequest:(NSURLRequest *)request
           completion:(void (^)(NSData *data, NSHTTPURLResponse *response, NSError *error))completion;
- (void)performRequest:(NSURLRequest *)request
       maxResponseSize:(NSUInteger)maxResponseSize
            completion:(void (^)(NSData *data, NSHTTPURLResponse *response, NSError *error))completion;
- (void)GETURL:(NSURL *)URL
    completion:(void (^)(NSData *data, NSHTTPURLResponse *response, NSError *error))completion;
- (void)cancelAll;
@end

#endif /* CHISTOCLOUD_HTTP_CLIENT_H */
