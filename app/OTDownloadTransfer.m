#import "OTDownloadTransfer.h"
#import "OTDownloadStore.h"
#import "OTSettings.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#include "ot_download.h"
#include "ot_http.h"
#include <stdio.h>
#include <unistd.h>
#include <sys/stat.h>
#include <errno.h>

/* Resolve advertised links (absolute, root-relative or relative) before the
   caller applies its destination allowlist. No credentials or fragments. */
NSURL *OTDownloadResolveURL(NSString *link, NSURL *base) {
    if (![link isKindOfClass:[NSString class]]) return nil;
    link = [link stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!link.length || link.length > OT_HTTP_MAX_URL_LENGTH) return nil;
    NSURL *url = [[NSURL URLWithString:link relativeToURL:base] absoluteURL];
    if (![[url.scheme lowercaseString] isEqualToString:@"https"] ||
        !url.host.length || url.user || url.password || url.fragment) return nil;
    return url;
}

/* Explicit links and redirect destinations use the same allowlist.
   No credentials are sent by this transport. */
BOOL OTDownloadURLAllowed(NSURL *url, NSURL *instance) {
    if (![[url.scheme lowercaseString] isEqualToString:@"https"] ||
        !url.host.length || url.user || url.password || url.fragment) return NO;
    NSString *host = url.host.lowercaseString;
    NSString *path = url.path.lowercaseString;
    if ([path rangeOfString:@"/hls/"].location != NSNotFound ||
        [path rangeOfString:@"/stream/"].location != NSNotFound) return NO;
    if ((!url.port || url.port.intValue == 443) && [host hasSuffix:@".sndcdn.com"]) return YES;
    if ((!url.port || url.port.intValue == 443) && [host isEqualToString:@"api.soundcloud.com"] &&
        [path rangeOfString:@"^/tracks/[0-9]+/download$" options:NSRegularExpressionSearch].location != NSNotFound) return YES;
    NSInteger port = url.port ? url.port.intValue : 443;
    NSInteger instancePort = instance.port ? instance.port.intValue : 443;
    if (!instance.host.length || ![host isEqualToString:instance.host.lowercaseString] || port != instancePort)
        return NO;
    return [path hasPrefix:@"/_/api/restream/"] ||
        [path rangeOfString:@"(^|/)downloads?(/|$)" options:NSRegularExpressionSearch].location != NSNotFound;
}

static int OTAllowDownloadRedirect(void *context, const char *target) {
    NSString *link = target ? [NSString stringWithUTF8String:target] : nil;
    NSURL *url = link.length ? [NSURL URLWithString:link] : nil;
    return OTDownloadURLAllowed(url, (NSURL *)context);
}

/* A cheap generation check avoids allocating URLs or reading defaults
   on every socket poll. The settings manager increments it on changes. */
static int OTDownloadInstanceChanged(void *context) {
    return *(const int32_t *)context != [[OTSettings sharedSettings] soundcloakGeneration];
}

typedef struct {
    FILE *file;
    int failed;
} OTFileSink;

static int save_audio(void *context, const uint8_t *bytes, size_t length) {
    OTFileSink *sink = context;
    if (fwrite(bytes, 1, length, sink->file) == length) return 1;
    sink->failed = errno ? errno : EIO;
    return 0;
}

static NSError *OTTransferFailure(ot_http_status status, int code) {
    NSString *diagnostic = [NSString stringWithFormat:@"transport %d; HTTP %d", (int)status, code];
    if (status == OT_HTTP_ERR_CANCELLED)
        return OTDownloadDiagnosticError(@"Soundcloak instance changed.", OTDownloadErrorTransport, diagnostic);
    if (status == OT_HTTP_ERR_TOO_LARGE)
        return OTDownloadDiagnosticError(@"The file exceeds 256 MB.", OTDownloadErrorUnavailable, diagnostic);
    if (status == OT_HTTP_ERR_CERTIFICATE || status == OT_HTTP_ERR_CA_FILE)
        return OTDownloadDiagnosticError(@"TLS certificate verification failed.", OTDownloadErrorTransport, diagnostic);
    if (status == OT_HTTP_ERR_REDIRECT || status == OT_HTTP_ERR_REDIRECT_LIMIT ||
        status == OT_HTTP_ERR_REDIRECT_SCHEME)
        return OTDownloadDiagnosticError(@"The download redirect was rejected.", OTDownloadErrorUnavailable, diagnostic);
    if (status != OT_HTTP_OK)
        return OTDownloadDiagnosticError(@"Network transfer failed.", OTDownloadErrorTransport, diagnostic);
    if (code == 401 || code == 403)
        return OTDownloadDiagnosticError(@"The download server denied access.", OTDownloadErrorUnavailable, diagnostic);
    if (code == 404 || code == 410)
        return OTDownloadDiagnosticError(@"The download file is unavailable.", OTDownloadErrorUnavailable, diagnostic);
    return OTDownloadDiagnosticError(@"The download server returned an error.",
        (code == 429 || code >= 500) ? OTDownloadErrorTransport : OTDownloadErrorUnavailable, diagnostic);
}

static NSError *OTWriteDownload(NSURL *url, NSURL *instance, NSString *directory, NSDictionary *info, int32_t generation, BOOL allowResolver, BOOL officialOnly) {
    NSString *path = [directory stringByAppendingPathComponent:@"audio"];
    NSString *roots = [[NSBundle mainBundle] pathForResource:@"cacert" ofType:@"pem"];
    FILE *file = fopen(path.fileSystemRepresentation, "w+b");
    if (!file) return OTDownloadDiagnosticError(@"Could not save download.", OTDownloadErrorStorage,
        [NSString stringWithFormat:@"open errno %d", errno]);
    OTFileSink sink = { file, 0 };
    ot_http_request request;
    ot_http_response response;
    char reason[160];
    ot_http_request_init(&request);
    ot_http_response_init(&response);
    request.url = url.absoluteString.UTF8String;
    request.ca_file = roots.fileSystemRepresentation;
    request.max_response = 256u * 1024u * 1024u;
    request.overall_timeout_ms = 180000;
    request.user_agent = "Chistocloud/1.1";
    request.tls_timeout_ms = 15000;
    request.io_timeout_ms = 45000;
    request.allow_redirect = OTAllowDownloadRedirect;
    NSString *originHost = url.host.lowercaseString;
    BOOL officialOrigin = [originHost isEqualToString:@"api.soundcloud.com"] ||
        [originHost isEqualToString:@"api-v2.soundcloud.com"];
    officialOnly = officialOnly || officialOrigin;
    NSURL *redirectInstance = officialOnly ? nil : instance;
    request.redirect_context = redirectInstance;
    request.is_cancelled = OTDownloadInstanceChanged;
    request.cancel_context = &generation;
    request.write_body = save_audio;
    request.write_context = &sink;
    ot_http_status status;
    int totalTimeout = request.overall_timeout_ms;
    NSTimeInterval firstStart = [[NSProcessInfo processInfo] systemUptime];
    for (unsigned attempt = 0; ; attempt++) {
        int64_t elapsed = (int64_t)(([[NSProcessInfo processInfo] systemUptime] - firstStart) * 1000);
        request.overall_timeout_ms = totalTimeout - (int)elapsed;
        if (request.overall_timeout_ms <= 0) { status = OT_HTTP_ERR_TIMEOUT; break; }
        status = ot_http_perform(&request, &response, reason, sizeof(reason));
        int delay = 500 * (int)(attempt + 1);
        elapsed = (int64_t)(([[NSProcessInfo processInfo] systemUptime] - firstStart) * 1000);
        if (sink.failed || !ot_http_retryable_get(status, response.status) || attempt >= 2 ||
            OTDownloadInstanceChanged(&generation) || !ot_http_retry_room(totalTimeout, elapsed, delay)) break;
        if (fflush(file) || ftruncate(fileno(file), 0) || fseek(file, 0, SEEK_SET)) {
            sink.failed = errno ? errno : EIO;
            status = OT_HTTP_ERR_IO;
            break;
        }
        clearerr(file);
        ot_http_response_free(&response);
        ot_http_response_init(&response);
        [NSThread sleepForTimeInterval:delay / 1000.0];
        if (OTDownloadInstanceChanged(&generation)) { status = OT_HTTP_ERR_CANCELLED; break; }
    }
    int code = response.status;
    size_t size = response.body_length;
    NSString *responseLink = response.final_url[0] ? [NSString stringWithUTF8String:response.final_url] : nil;
    NSURL *responseURL = responseLink.length ? [NSURL URLWithString:responseLink] : url;
    ot_http_response_free(&response);
    struct stat saved;
    BOOL fileOK = !fflush(file) && !fstat(fileno(file), &saved);
    uint8_t header[12];
    BOOL readHeader = fileOK && !fseek(file, 0, SEEK_SET) &&
        fread(header, 1, sizeof(header), file) == sizeof(header);
    if (fclose(file)) fileOK = NO;
    if (sink.failed || !fileOK)
        return OTDownloadDiagnosticError(@"Could not save download.", OTDownloadErrorStorage,
            [NSString stringWithFormat:@"disk errno %d", sink.failed]);
    if (OTDownloadInstanceChanged(&generation)) return OTTransferFailure(OT_HTTP_ERR_CANCELLED, code);
    if (status != OT_HTTP_OK || code != 200) return OTTransferFailure(status, code);
    if (saved.st_size < 0 || (uint64_t)saved.st_size != (uint64_t)size)
        return OTDownloadDiagnosticError(@"Incomplete audio file or preview.", OTDownloadErrorTransport, @"disk size mismatch");
    const char *extension = readHeader ? ot_download_extension(header, sizeof(header)) : NULL;
    if (!extension && allowResolver && size > 0 && size <= 64u * 1024u) {
        /* Official download resolvers may return JSON rather than a redirect.
           Resolve at most once, and never trust arbitrary URLs from the body. */
        NSData *data = [NSData dataWithContentsOfFile:path];
        id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        id location = [value isKindOfClass:[NSDictionary class]] ? [value objectForKey:@"redirectUri"] : nil;
        if ([location isKindOfClass:[NSString class]] && [location length] > 0) {
            NSURL *next = OTDownloadResolveURL(location, responseURL);
            if (OTDownloadURLAllowed(next, redirectInstance) && ![next isEqual:url])
                return OTWriteDownload(next, instance, directory, info, generation, NO, officialOnly);
        }
    }
    if (!size || !extension)
        return OTDownloadDiagnosticError(@"Unsupported audio file.", OTDownloadErrorUnavailable, @"format F1");
    NSString *name = [@"audio" stringByAppendingPathExtension:[NSString stringWithUTF8String:extension]];
    NSString *audio = [directory stringByAppendingPathComponent:name];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] moveItemAtPath:path toPath:audio error:&error])
        return error ?: OTDownloadErrorWithCode(@"Could not save download.", OTDownloadErrorStorage);
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:audio] options:nil];
    if (!asset.playable || ![asset tracksWithMediaType:AVMediaTypeAudio].count ||
        [asset tracksWithMediaType:AVMediaTypeVideo].count) return OTDownloadDiagnosticError(@"Unsupported audio file.", OTDownloadErrorUnavailable, @"format F2");
    NSTimeInterval actualDuration = CMTimeGetSeconds(asset.duration);
    NSTimeInterval expectedDuration = [[info objectForKey:@"duration"] doubleValue];
    if (!ot_download_duration_ok(expectedDuration, actualDuration))
        return OTDownloadDiagnosticError(@"Incomplete audio file or preview.", OTDownloadErrorUnavailable, @"format F3");
    NSMutableDictionary *record = [NSMutableDictionary dictionaryWithDictionary:info];
    [record setObject:[NSNumber numberWithDouble:actualDuration] forKey:@"duration"];
    [record setObject:name forKey:@"file"];
    [record setObject:[NSNumber numberWithUnsignedLong:size] forKey:@"size"];
    [record setObject:[NSDate date] forKey:@"saved"];
    return OTStoreRecord(record, [directory stringByAppendingPathComponent:@"track.plist"]);
}

NSError *OTDownloadTransfer(NSURL *url, NSURL *instance, NSDictionary *info, int32_t generation) {
    NSFileManager *manager = [[[NSFileManager alloc] init] autorelease];
    long long trackID = [[info objectForKey:@"id"] longLongValue];
    if (trackID <= 0 || !url || !instance) return OTDownloadError(@"Download unavailable.");
    if (OTDownloadInstanceChanged(&generation)) return OTTransferFailure(OT_HTTP_ERR_CANCELLED, 0);
    if (OTStoredAudioFile(trackID)) return nil;
    NSString *destination = OTDownloadDirectory(trackID);
    NSString *stage = [OTDownloadRoot() stringByAppendingPathComponent:@".partial"];
    NSError *error = nil;
    if ([manager fileExistsAtPath:stage] && ![manager removeItemAtPath:stage error:&error])
        return error ?: OTDownloadErrorWithCode(@"Could not save download.", OTDownloadErrorStorage);
    if (![manager createDirectoryAtPath:stage withIntermediateDirectories:YES attributes:nil error:&error])
        return error ?: OTDownloadErrorWithCode(@"Could not save download.", OTDownloadErrorStorage);
    error = OTWriteDownload(url, instance, stage, info, generation, YES, NO);
    if (!error && OTDownloadInstanceChanged(&generation)) error = OTTransferFailure(OT_HTTP_ERR_CANCELLED, 0);
    if (!error) {
        /* A stale invalid directory must not make every retry fail. Never
           overwrite a complete existing download. */
        if (OTStoredAudioFile(trackID)) {
            [manager removeItemAtPath:stage error:NULL];
            return nil;
        }
        if ([manager fileExistsAtPath:destination] &&
            ![manager removeItemAtPath:destination error:&error])
            error = error ?: OTDownloadErrorWithCode(@"Could not save download.", OTDownloadErrorStorage);
        if (!error && ![manager moveItemAtPath:stage toPath:destination error:&error])
            error = error ?: OTDownloadErrorWithCode(@"Could not save download.", OTDownloadErrorStorage);
    }
    if (error) [manager removeItemAtPath:stage error:NULL];
    return error;
}
