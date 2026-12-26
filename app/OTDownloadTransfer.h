#import <Foundation/Foundation.h>
#include <stdint.h>

/* Called on a worker only, after the API has resolved the URL. */
NSURL *OTDownloadResolveURL(NSString *link, NSURL *base);
BOOL OTDownloadURLAllowed(NSURL *url, NSURL *instance);
NSError *OTDownloadTransfer(NSURL *url, NSURL *instance, NSDictionary *info, int32_t generation);
