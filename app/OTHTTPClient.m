#import "OTHTTPClient.h"

#include "ot_http.h"
#include "ot_http_workers.h"

#include <dispatch/dispatch.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>

static int OTHTTPWriteFile(void *context, const uint8_t *bytes, size_t length) {
    return fwrite(bytes, 1, length, (FILE *)context) == length;
}

NSString * const OTHTTPErrorDomain = @"OTHTTPErrorDomain";

#define OTHTTPMaxPendingRequests 64u
#define OTHTTPWorkerIdleSeconds 3.0
#define OTHTTPDefaultTimeoutSeconds 60.0
#define OTHTTPMaximumTimeoutSeconds 600.0

typedef void (^OTHTTPCompletion)(NSData *data, NSHTTPURLResponse *response, NSError *error);

typedef struct {
    OTHTTPClient *client;
    int32_t generation;
} OTHTTPCancelContext;

@interface OTHTTPTask : NSObject {
@public
    NSURLRequest *_request;
    NSUInteger _maxResponseSize;
    int32_t _generation;
    OTHTTPCompletion _completion;
}
@end

@implementation OTHTTPTask

- (void)dealloc {
    [_request release];
    [_completion release];
    [super dealloc];
}

@end

@interface OTHTTPClient () {
    NSCondition *_condition;
    NSMutableArray *_queue;
    int32_t _generation;
    ot_http_workers _workers;
    ot_http_reuse *_httpReuse;
}
- (BOOL)isGenerationCurrent:(int32_t)generation;
- (void)failWithCode:(OTHTTPErrorCode)code
             message:(NSString *)message
          completion:(OTHTTPCompletion)completion;
- (void)workerMain:(id)unused;
- (void)executeTask:(OTHTTPTask *)task;
- (void)deliverError:(NSError *)error
          generation:(int32_t)generation
          completion:(OTHTTPCompletion)completion;
@end

static int OTHTTPTransportCancelled(void *context) {
    OTHTTPCancelContext *cancel = (OTHTTPCancelContext *)context;
    return [cancel->client isGenerationCurrent:cancel->generation] ? 0 : 1;
}

static NSString *OTHTTPStringFromBytes(const void *bytes, NSUInteger length) {
    NSString *string;

    if (length == 0) {
        return @"";
    }
    if (bytes == NULL) {
        return nil;
    }
    string = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    if (string == nil) {
        string = [[NSString alloc] initWithBytes:bytes length:length encoding:NSISOLatin1StringEncoding];
    }
    return [string autorelease];
}

static OTHTTPErrorCode OTHTTPCodeForTransportStatus(ot_http_status status) {
    switch (status) {
    case OT_HTTP_ERR_ARGUMENT:
        return OTHTTPErrorInvalidRequest;
    case OT_HTTP_ERR_URL:
        return OTHTTPErrorInvalidURL;
    case OT_HTTP_ERR_SCHEME:
        return OTHTTPErrorUnsupportedScheme;
    case OT_HTTP_ERR_DNS:
        return OTHTTPErrorDNSError;
    case OT_HTTP_ERR_CONNECT:
        return OTHTTPErrorConnectFailed;
    case OT_HTTP_ERR_CONNECT_TIMEOUT:
    case OT_HTTP_ERR_TLS_TIMEOUT:
    case OT_HTTP_ERR_IO_TIMEOUT:
    case OT_HTTP_ERR_TIMEOUT:
        return OTHTTPErrorTimeout;
    case OT_HTTP_ERR_TLS:
        return OTHTTPErrorTLSError;
    case OT_HTTP_ERR_CERTIFICATE:
        return OTHTTPErrorCertificate;
    case OT_HTTP_ERR_CA_FILE:
        return OTHTTPErrorTrustBundle;
    case OT_HTTP_ERR_IO:
        return OTHTTPErrorIO;
    case OT_HTTP_ERR_PROTOCOL:
    case OT_HTTP_ERR_HEADERS:
    case OT_HTTP_ERR_BODY:
        return OTHTTPErrorProtocol;
    case OT_HTTP_ERR_TOO_LARGE:
        return OTHTTPErrorResponseTooLarge;
    case OT_HTTP_ERR_REDIRECT:
    case OT_HTTP_ERR_REDIRECT_LIMIT:
    case OT_HTTP_ERR_REDIRECT_SCHEME:
        return OTHTTPErrorRedirect;
    case OT_HTTP_ERR_MEMORY:
        return OTHTTPErrorOutOfMemory;
    case OT_HTTP_ERR_UNSUPPORTED:
        return OTHTTPErrorUnsupported;
    case OT_HTTP_ERR_CANCELLED:
        return OTHTTPErrorCancelled;
    case OT_HTTP_OK:
    default:
        return OTHTTPErrorInternal;
    }
}

static NSError *OTHTTPMakeError(OTHTTPErrorCode code, NSString *message) {
    if (message == nil || [message length] == 0) {
        message = @"HTTP request failed";
    }
    return [NSError errorWithDomain:OTHTTPErrorDomain
                               code:(NSInteger)code
                           userInfo:[NSDictionary dictionaryWithObject:message
                                                                forKey:NSLocalizedDescriptionKey]];
}

@implementation OTHTTPClient

+ (OTHTTPClient *)sharedClient {
    static OTHTTPClient *shared = nil;

    @synchronized(self) {
        if (shared == nil) {
            shared = [[OTHTTPClient alloc] init];
        }
    }
    return shared;
}

- (id)init {
    self = [super init];
    if (self != nil) {
        _workers.limit = 1;
        _httpReuse = ot_http_reuse_create();
        _condition = [[NSCondition alloc] init];
        _queue = [[NSMutableArray alloc] initWithCapacity:OTHTTPMaxPendingRequests];
        if (_condition == nil || _queue == nil) {
            [self release];
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    ot_http_reuse_free(_httpReuse);
    [_condition release];
    [_queue release];
    [super dealloc];
}

- (BOOL)isGenerationCurrent:(int32_t)generation {
    BOOL current;

    [_condition lock];
    current = (_generation == generation);
    [_condition unlock];
    return current;
}

- (void)performRequest:(NSURLRequest *)request
            completion:(void (^)(NSData *data, NSHTTPURLResponse *response, NSError *error))completion {
    [self performRequest:request
         maxResponseSize:(NSUInteger)OTHTTPDefaultMaxResponseSize
              completion:completion];
}

- (void)performRequest:(NSURLRequest *)request
       maxResponseSize:(NSUInteger)maxResponseSize
            completion:(void (^)(NSData *data, NSHTTPURLResponse *response, NSError *error))completion {
    OTHTTPTask *task;
    BOOL startWorker = NO;

    if (completion == nil) {
        return;
    }
    if (request == nil) {
        [self failWithCode:OTHTTPErrorInvalidRequest
                   message:@"the HTTP request is missing"
                completion:completion];
        return;
    }
    if ([request HTTPBodyStream] != nil) {
        [self failWithCode:OTHTTPErrorUnsupported
                   message:@"HTTP body streams are not supported"
                completion:completion];
        return;
    }
    task = [[OTHTTPTask alloc] init];
    if (task == nil) {
        [self failWithCode:OTHTTPErrorOutOfMemory
                   message:@"the HTTP request could not be queued"
                completion:completion];
        return;
    }
    task->_request = [request copy];
    task->_maxResponseSize = maxResponseSize;
    task->_completion = [completion copy];
    if (task->_request == nil) {
        [task release];
        [self failWithCode:OTHTTPErrorInvalidRequest
                   message:@"the HTTP request could not be copied"
                completion:completion];
        return;
    }
    [_condition lock];
    if ([_queue count] >= OTHTTPMaxPendingRequests) {
        int32_t generation = _generation;
        [_condition unlock];
        [task release];
        [self deliverError:OTHTTPMakeError(OTHTTPErrorQueueFull,
                                           @"the HTTP request queue is full")
                generation:generation
                completion:completion];
        return;
    }
    task->_generation = _generation;
    [_queue addObject:task];
    startWorker = ot_http_reserve_worker(&_workers, [_queue count]);
    if (!startWorker) [_condition signal];
    [_condition unlock];
    [task release];
    if (startWorker) {
        [NSThread detachNewThreadSelector:@selector(workerMain:) toTarget:self withObject:nil];
    }
}

- (void)GETURL:(NSURL *)URL
    completion:(void (^)(NSData *data, NSHTTPURLResponse *response, NSError *error))completion {
    NSURLRequest *request;

    if (URL == nil) {
        [self failWithCode:OTHTTPErrorInvalidURL
                   message:@"the URL is missing"
                completion:completion];
        return;
    }
    request = [NSURLRequest requestWithURL:URL];
    [self performRequest:request completion:completion];
}

- (void)cancelAll {
    [_condition lock];
    _generation++;
    [_queue removeAllObjects];
    [_condition broadcast];
    [_condition unlock];
}

- (void)failWithCode:(OTHTTPErrorCode)code
             message:(NSString *)message
          completion:(OTHTTPCompletion)completion {
    NSError *error = OTHTTPMakeError(code, message);
    int32_t generation;

    if (completion == nil) {
        return;
    }
    [_condition lock];
    generation = _generation;
    [_condition unlock];
    [self deliverError:error generation:generation completion:completion];
}

- (void)deliverError:(NSError *)error
          generation:(int32_t)generation
          completion:(OTHTTPCompletion)completion {
    if (completion == nil) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([self isGenerationCurrent:generation]) {
            completion(nil, nil, error);
        }
    });
}

- (void)workerMain:(id)unused {
    NSAutoreleasePool *outer = [[NSAutoreleasePool alloc] init];

    for (;;) {
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        OTHTTPTask *task = nil;
        BOOL exit = NO;

        [_condition lock];
        while ([_queue count] == 0) {
            NSTimeInterval idle = ot_http_reuse_has_idle(_httpReuse) ?
                12.0 : OTHTTPWorkerIdleSeconds;
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:idle];

            if (![_condition waitUntilDate:deadline]) {
                if ([_queue count] == 0) {
                    ot_http_reuse_close_idle(_httpReuse);
                    _workers.live--;
                    exit = YES;
                }
                break;
            }
        }
        if (!exit && [_queue count] > 0) {
            task = [[_queue objectAtIndex:0] retain];
            [_queue removeObjectAtIndex:0];
            _workers.busy++;
        }
        [_condition unlock];
        if (exit) {
            [pool drain];
            break;
        }
        if (task != nil) {
            if ([self isGenerationCurrent:task->_generation]) {
                [self executeTask:task];
            }
            [task release];
            [_condition lock];
            _workers.busy--;
            [_condition unlock];
        }
        [pool drain];
    }
    [outer drain];
}

- (void)executeTask:(OTHTTPTask *)task {
    NSURLRequest *request = task->_request;
    NSURL *URL = [request URL];
    NSString *URLString;
    NSString *method;
    NSData *body = [request HTTPBody];
    NSDictionary *headerFields = [request allHTTPHeaderFields];
    NSMutableArray *headerLines = nil;
    const char *headerPointers[OT_HTTP_MAX_REQUEST_HEADERS + 1];
    NSUInteger headerCount = 0;
    NSString *caPath;
    NSString *userAgent;
    NSString *version;
    id versionValue;
    NSTimeInterval timeout;
    OTHTTPCancelContext cancelContext;
    ot_http_request transport;
    ot_http_response response;
    char errorText[256];
    ot_http_status status;
    OTHTTPCompletion completion = task->_completion;
    int32_t generation = task->_generation;

    if (URL == nil) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorInvalidURL, @"the request URL is missing")
                generation:generation
                completion:completion];
        return;
    }
    if ([[URL scheme] caseInsensitiveCompare:@"https"] != NSOrderedSame) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorUnsupportedScheme,
                                           @"only https URLs are allowed")
                generation:generation
                completion:completion];
        return;
    }
    URLString = [URL absoluteString];
    if (URLString == nil || [URLString length] == 0) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorInvalidURL, @"the request URL is invalid")
                generation:generation
                completion:completion];
        return;
    }
    method = [request HTTPMethod];
    if (method == nil || [method length] == 0) {
        method = @"GET";
    }
    if ([method caseInsensitiveCompare:@"GET"] != NSOrderedSame &&
        [method caseInsensitiveCompare:@"POST"] != NSOrderedSame &&
        [method caseInsensitiveCompare:@"PUT"] != NSOrderedSame &&
        [method caseInsensitiveCompare:@"DELETE"] != NSOrderedSame) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorInvalidRequest,
                                           @"the HTTP method is not supported")
                generation:generation
                completion:completion];
        return;
    }
    if ([request HTTPBodyStream] != nil) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorUnsupported,
                                           @"HTTP body streams are not supported")
                generation:generation
                completion:completion];
        return;
    }
    caPath = [[NSBundle mainBundle] pathForResource:@"cacert" ofType:@"pem"];
    if (caPath == nil || [caPath length] == 0) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorTrustBundle,
                                           @"the app bundle is missing cacert.pem; HTTPS cannot be verified")
                generation:generation
                completion:completion];
        return;
    }
    versionValue = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if ([versionValue isKindOfClass:[NSString class]] && [(NSString *)versionValue length] > 0) {
        version = (NSString *)versionValue;
    } else {
        version = @"1.0";
    }
    userAgent = [NSString stringWithFormat:@"Chistocloud/%@", version];
    if (headerFields != nil && [headerFields count] > (NSUInteger)OT_HTTP_MAX_REQUEST_HEADERS) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorInvalidRequest,
                                           @"the request has too many headers")
                generation:generation
                completion:completion];
        return;
    }
    if (headerFields != nil && [headerFields count] > 0) {
        headerLines = [NSMutableArray arrayWithCapacity:[headerFields count]];
        if (headerLines == nil) {
            [self deliverError:OTHTTPMakeError(OTHTTPErrorOutOfMemory,
                                               @"the request headers could not be queued")
                    generation:generation
                    completion:completion];
            return;
        }
        for (id key in headerFields) {
            id value = [headerFields objectForKey:key];
            NSString *line;
            const char *lineBytes;

            if (![key isKindOfClass:[NSString class]] ||
                ![value isKindOfClass:[NSString class]] ||
                headerCount >= (NSUInteger)OT_HTTP_MAX_REQUEST_HEADERS) {
                [self deliverError:OTHTTPMakeError(OTHTTPErrorInvalidRequest,
                                                   @"the request headers are invalid")
                        generation:generation
                        completion:completion];
                return;
            }
            line = [NSString stringWithFormat:@"%@: %@", (NSString *)key, (NSString *)value];
            lineBytes = [line UTF8String];
            if (lineBytes == NULL) {
                [self deliverError:OTHTTPMakeError(OTHTTPErrorInvalidRequest,
                                                   @"a request header cannot be encoded")
                        generation:generation
                        completion:completion];
                return;
            }
            [headerLines addObject:line];
            headerPointers[headerCount] = lineBytes;
            headerCount++;
        }
    }
    headerPointers[headerCount] = NULL;
    timeout = [request timeoutInterval];
    if (!(timeout > 0.0)) {
        timeout = OTHTTPDefaultTimeoutSeconds;
    } else if (timeout > OTHTTPMaximumTimeoutSeconds) {
        timeout = OTHTTPMaximumTimeoutSeconds;
    }
    ot_http_request_init(&transport);
    transport.method = [method UTF8String];
    transport.url = [URLString UTF8String];
    transport.headers = (const char *const *)headerPointers;
    transport.body = (const uint8_t *)[body bytes];
    transport.body_length = (size_t)[body length];
    transport.max_response = (size_t)task->_maxResponseSize;
    transport.overall_timeout_ms = (int)(timeout * 1000.0 + 0.5);
    if ([URL.path hasPrefix:@"/_/api/restream/"]) {
        transport.io_timeout_ms = 45000;
        transport.tls_timeout_ms = 15000;
    }
    transport.ca_file = [caPath fileSystemRepresentation];
    transport.user_agent = [userAgent UTF8String];
    transport.allow_plain_http = 0;
    /* a 307 or 308 would replay the pairing token in the request body */
    transport.reject_redirects = [URL.host.lowercaseString isEqualToString:@"api-reg.soundcloud.com"];
    transport.is_cancelled = OTHTTPTransportCancelled;
    cancelContext.client = self;
    cancelContext.generation = generation;
    transport.cancel_context = &cancelContext;
    if ([method isEqualToString:@"GET"] && [URL.path hasPrefix:@"/_/api/v2/"]) {
        transport.reuse = _httpReuse;
    }
    if (transport.method == NULL || transport.url == NULL ||
    transport.ca_file == NULL ||
        transport.user_agent == NULL) {
        [self deliverError:OTHTTPMakeError(OTHTTPErrorInvalidRequest,
                                           @"the request cannot be encoded")
                generation:generation
                completion:completion];
        return;
    }
    FILE *sink = NULL;
    char *sinkPath = NULL;
    if ([method isEqualToString:@"GET"] && [URL.path hasPrefix:@"/_/api/restream/"]) {
        sinkPath = strdup([[NSTemporaryDirectory() stringByAppendingPathComponent:@"chistocloud-http-XXXXXX"] fileSystemRepresentation]);
        int fd = sinkPath ? mkstemp(sinkPath) : -1;
        if (fd >= 0) { sink = fdopen(fd, "wb"); if (!sink) close(fd); }
        if (!sink) {
            if (fd >= 0) unlink(sinkPath);
            free(sinkPath);
            [self deliverError:OTHTTPMakeError(OTHTTPErrorIO, @"Cannot create audio temporary file") generation:generation completion:completion];
            return;
        }
        transport.write_body = OTHTTPWriteFile;
        transport.write_context = sink;
    }
    ot_http_response_init(&response);
    int totalTimeout = transport.overall_timeout_ms;
    NSTimeInterval firstStart = [[NSProcessInfo processInfo] systemUptime];
    for (NSUInteger attempt = 0; ; attempt++) {
        NSTimeInterval started = [[NSProcessInfo processInfo] systemUptime];
        int64_t elapsed = (int64_t)((started - firstStart) * 1000);
        transport.overall_timeout_ms = totalTimeout - (int)elapsed;
        if (transport.overall_timeout_ms <= 0) {
            status = OT_HTTP_ERR_TIMEOUT;
            snprintf(errorText, sizeof(errorText), "Request deadline elapsed");
            break;
        }
        status = ot_http_perform(&transport, &response, errorText, sizeof(errorText));
        NSLog(@"Chistocloud HTTP %@ status=%d elapsed=%.2fs", URL.host,
              (int)status, [[NSProcessInfo processInfo] systemUptime] - started);
        BOOL transient = ot_http_retryable_get(status, response.status);
        int delay = 500 * (int)(attempt + 1);
        elapsed = (int64_t)(([[NSProcessInfo processInfo] systemUptime] - firstStart) * 1000);
        if (!transient || attempt >= 2 || ![method isEqualToString:@"GET"] ||
            ![self isGenerationCurrent:generation] || !ot_http_retry_room(totalTimeout, elapsed, delay)) break;
        if (sink && (fflush(sink) != 0 || ftruncate(fileno(sink), 0) != 0 ||
                     fseek(sink, 0, SEEK_SET) != 0)) {
            status = OT_HTTP_ERR_IO;
            snprintf(errorText, sizeof(errorText), "Cannot reset audio temporary file");
            break;
        }
        if (sink) clearerr(sink);
        ot_http_response_free(&response);
        ot_http_response_init(&response);
        /* Cancellation wakes this worker rather than occupying its lane
           for the remainder of an obsolete retry delay. */
        NSDate *retryDeadline = [NSDate dateWithTimeIntervalSinceNow:delay / 1000.0];
        [_condition lock];
        while (_generation == generation && [retryDeadline timeIntervalSinceNow] > 0) {
            if (![_condition waitUntilDate:retryDeadline]) break;
        }
        BOOL retryCurrent = _generation == generation;
        [_condition unlock];
        if (!retryCurrent) {
            status = OT_HTTP_ERR_CANCELLED;
            break;
        }
    }
    NSData *mappedAudio = nil;
    if (sink) {
        int closeStatus = fclose(sink);
        if (status == OT_HTTP_OK && closeStatus == 0) {
            mappedAudio = [NSData dataWithContentsOfMappedFile:[NSString stringWithUTF8String:sinkPath]];
        }
        unlink(sinkPath);
        free(sinkPath);
        if (status == OT_HTTP_OK && (!mappedAudio || mappedAudio.length != response.body_length)) {
            status = OT_HTTP_ERR_IO;
            snprintf(errorText, sizeof(errorText), "Cannot read completed audio file");
        }
    }
    if (![self isGenerationCurrent:generation]) {
        ot_http_response_free(&response);
        return;
    }
    if (status != OT_HTTP_OK) {
        NSString *message = OTHTTPStringFromBytes(errorText, (NSUInteger)strlen(errorText));
        NSError *error = OTHTTPMakeError(OTHTTPCodeForTransportStatus(status), message);

        ot_http_response_free(&response);
        [self deliverError:error generation:generation completion:completion];
        return;
    }
    {
        NSData *data;
        NSMutableDictionary *responseHeaders;
        NSURL *finalURL;
        NSString *finalURLString;
        NSString *httpVersion;
        NSHTTPURLResponse *httpResponse = nil;
        size_t index;

        if (mappedAudio) {
            data = mappedAudio;
        } else if (response.body_length > 0) {
            data = [NSData dataWithBytes:response.body length:(NSUInteger)response.body_length];
        } else {
            data = [NSData data];
        }
        if (data == nil) {
            ot_http_response_free(&response);
            [self deliverError:OTHTTPMakeError(OTHTTPErrorOutOfMemory,
                                               @"the response body could not be copied")
                    generation:generation
                    completion:completion];
            return;
        }
        finalURLString = OTHTTPStringFromBytes(response.final_url,
                                               (NSUInteger)strlen(response.final_url));
        finalURL = finalURLString != nil ? [NSURL URLWithString:finalURLString] : nil;
        if (finalURL == nil) {
            ot_http_response_free(&response);
            [self deliverError:OTHTTPMakeError(OTHTTPErrorProtocol,
                                               @"the response URL is invalid")
                    generation:generation
                    completion:completion];
            return;
        }
        responseHeaders = [NSMutableDictionary dictionaryWithCapacity:(NSUInteger)response.header_count];
        if (responseHeaders == nil) {
            ot_http_response_free(&response);
            [self deliverError:OTHTTPMakeError(OTHTTPErrorOutOfMemory,
                                               @"the response headers could not be queued")
                    generation:generation
                    completion:completion];
            return;
        }
        for (index = 0; index < response.header_count; index++) {
            NSString *name = OTHTTPStringFromBytes(response.headers[index].name,
                                                   (NSUInteger)strlen(response.headers[index].name));
            NSString *value = OTHTTPStringFromBytes(response.headers[index].value,
                                                    (NSUInteger)strlen(response.headers[index].value));
            NSArray *existingKeys;
            NSString *existingKey = nil;
            NSString *existingValue;

            if (name == nil || value == nil) {
                ot_http_response_free(&response);
                [self deliverError:OTHTTPMakeError(OTHTTPErrorProtocol,
                                                   @"a response header cannot be decoded")
                        generation:generation
                        completion:completion];
                return;
            }
            existingKeys = [responseHeaders allKeys];
            for (NSString *key in existingKeys) {
                if ([key caseInsensitiveCompare:name] == NSOrderedSame) {
                    existingKey = key;
                    break;
                }
            }
            if (existingKey == nil) {
                [responseHeaders setObject:value forKey:name];
            } else {
                existingValue = [responseHeaders objectForKey:existingKey];
                [responseHeaders setObject:[NSString stringWithFormat:@"%@, %@", existingValue, value]
                                    forKey:existingKey];
            }
        }
        httpVersion = OTHTTPStringFromBytes(response.http_version,
                                            (NSUInteger)strlen(response.http_version));
        if (httpVersion == nil || [httpVersion length] == 0) {
            httpVersion = @"HTTP/1.1";
        }
        if (![NSHTTPURLResponse instancesRespondToSelector:
              @selector(initWithURL:statusCode:HTTPVersion:headerFields:)]) {
            ot_http_response_free(&response);
            [self deliverError:OTHTTPMakeError(OTHTTPErrorUnsupported,
                                               @"the runtime cannot create an HTTP response")
                    generation:generation
                    completion:completion];
            return;
        }
        httpResponse = [[NSHTTPURLResponse alloc] initWithURL:finalURL
                                                   statusCode:(NSInteger)response.status
                                                  HTTPVersion:httpVersion
                                                 headerFields:responseHeaders];
        ot_http_response_free(&response);
        if (httpResponse == nil) {
            [self deliverError:OTHTTPMakeError(OTHTTPErrorInternal,
                                               @"the HTTP response could not be created")
                    generation:generation
                    completion:completion];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self isGenerationCurrent:generation]) {
                completion(data, httpResponse, nil);
            }
        });
        [httpResponse release];
    }
}

@end
