#include "ot_playlist.h"
#include "ot_metadata.h"
#include "ot_download.h"
#import "OTDownloadTransfer.h"
#import "OTDownloadStore.h"
#import "OTAPIClient.h"
#import "ot_collection.h"
#import "OTSession.h"
#import "OTHTTPClient.h"
#import "OTSettings.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>
#import <stdint.h>

NSString * const OTAPIErrorDomain = @"OTAPIErrorDomain";
NSString * const OTAPIHTTPStatusKey = @"OTAPIHTTPStatus";

static NSString * const OTAPIBaseURLString = @"https://api-v2.soundcloud.com/";
/* the decompiled current app sends its private writes to this host, not api-v2 */
static NSString * const OTAPIMobileBaseURLString = @"https://api-mobile.soundcloud.com/";
static NSString * const OTAPIAPIHost = @"api-v2.soundcloud.com";
/* OTSession persists the same device id under this key */

static NSString * const OTAPIOperationFeed = @"feed";
static NSString * const OTAPIOperationTrack = @"track";
static NSString * const OTAPIOperationPlaylist = @"playlist";
static NSString * const OTAPIOperationUser = @"user";
static NSString * const OTAPIOperationMe = @"me";
static NSString * const OTAPIOperationResolve = @"resolve";
static NSString * const OTAPIOperationSearchTracks = @"searchTracks";
static NSString * const OTAPIOperationSearchUsers = @"searchUsers";
static NSString * const OTAPIOperationSearchPlaylists = @"searchPlaylists";
static NSString * const OTAPIOperationUserTracks = @"userTracks";
static NSString * const OTAPIOperationUserFollowers = @"userFollowers";
static NSString * const OTAPIOperationUserFollowings = @"userFollowings";
static NSString * const OTAPIOperationUserTopTracks = @"userTopTracks";

static const NSUInteger OTAPIDefaultPageLimit = 20;
static const NSUInteger OTAPIMaxCollectionCount = 100;
static const NSUInteger OTAPIMaxCollectionEntries = 1000;
static const NSUInteger OTAPIMaxPlaylistTrackCount = OT_PLAYLIST_MAX_ENTRIES;
static const NSUInteger OTAPIMaxResponseBytes = 8 * 1024 * 1024;

typedef void (^OTAPIResponseCompletion)(id root, NSError *error);

static NSError *OTAPIErrorWithCode(OTAPIErrorCode code, NSString *message) {
    return [NSError errorWithDomain:OTAPIErrorDomain
                               code:code
                           userInfo:[NSDictionary dictionaryWithObject:message
                                                                forKey:NSLocalizedDescriptionKey]];
}

static NSError *OTAPIMalformedError(NSString *message) {
    return OTAPIErrorWithCode(OTAPIErrorMalformedResponse, message);
}

static NSError *OTAPINotAuthorizedError(NSString *message) {
    return OTAPIErrorWithCode(OTAPIErrorNotAuthorized, message);
}

static NSError *OTAPIInvalidArgumentError(NSString *message) {
    return OTAPIErrorWithCode(OTAPIErrorInvalidArgument, message);
}

static NSString *OTAPIHTTPStatusMessage(NSInteger status) {
    if (status == 400) return @"soundcloud rejected the request";
    if (status == 401) return @"soundcloud did not authorize the request";
    if (status == 403) return @"soundcloud denied access to the request";
    if (status == 404) return @"soundcloud could not find the requested item";
    if (status == 429) return @"soundcloud rate limited the request";
    if (status >= 500) return @"soundcloud could not process the request";
    return @"soundcloud returned an error";
}

static NSError *OTAPIHTTPErrorWithStatus(NSInteger status) {
    NSString *message = OTAPIHTTPStatusMessage(status);
    if (status == 401) {
        return [NSError errorWithDomain:OTAPIErrorDomain
                                   code:OTAPIErrorUnauthorized
                               userInfo:[NSDictionary dictionaryWithObjectsAndKeys:
                                         message, NSLocalizedDescriptionKey,
                                         [NSNumber numberWithInteger:status], OTAPIHTTPStatusKey,
                                         nil]];
    }
    return [NSError errorWithDomain:OTAPIErrorDomain
                               code:OTAPIErrorHTTPStatus
                           userInfo:[NSDictionary dictionaryWithObjectsAndKeys:
                                     message, NSLocalizedDescriptionKey,
                                     [NSNumber numberWithInteger:status], OTAPIHTTPStatusKey,
                                     nil]];
}

static void OTAPIDeliverOnMain(void (^block)(void)) {
    if (block == nil) return;
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

static BOOL OTAPINumberIsBoolean(id value) {
    return CFGetTypeID((CFTypeRef)value) == CFBooleanGetTypeID();
}

static NSString *OTAPIPercentEncoded(NSString *value) {
    if (![value isKindOfClass:[NSString class]]) return nil;
    if ([value length] == 0) return @"";
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) return nil;
    const uint8_t *bytes = (const uint8_t *)[data bytes];
    NSUInteger length = [data length];
    NSMutableString *result = [NSMutableString stringWithCapacity:length * 3];
    for (NSUInteger i = 0; i < length; i++) {
        uint8_t byte = bytes[i];
        if ((byte >= 'A' && byte <= 'Z') ||
            (byte >= 'a' && byte <= 'z') ||
            (byte >= '0' && byte <= '9') ||
            byte == '-' || byte == '.' || byte == '_' || byte == '~') {
            [result appendFormat:@"%c", (char)byte];
        } else {
            [result appendFormat:@"%%%02X", (unsigned int)byte];
        }
    }
    return result;
}

static NSString *OTAPIQueryValueString(id value) {
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return nil;
}

static NSString *OTAPIURLWithQuery(NSString *URLString, NSDictionary *parameters) {
    if (![URLString isKindOfClass:[NSString class]]) return nil;
    if (parameters == nil || [parameters count] == 0) return URLString;

    NSString *fragment = nil;
    NSString *beforeFragment = URLString;
    NSRange fragmentRange = [URLString rangeOfString:@"#"];
    if (fragmentRange.location != NSNotFound) {
        beforeFragment = [URLString substringToIndex:fragmentRange.location];
        fragment = [URLString substringFromIndex:fragmentRange.location];
    }

    NSString *base = beforeFragment;
    NSString *existingQuery = nil;
    NSRange queryRange = [beforeFragment rangeOfString:@"?"];
    if (queryRange.location != NSNotFound) {
        base = [beforeFragment substringToIndex:queryRange.location];
        existingQuery = [beforeFragment substringFromIndex:queryRange.location + 1];
    }

    NSArray *keys = [[parameters allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *encodedKeys = [NSMutableArray arrayWithCapacity:[keys count]];
    for (id key in keys) {
        if (![key isKindOfClass:[NSString class]]) return nil;
        NSString *encodedKey = OTAPIPercentEncoded((NSString *)key);
        if (encodedKey == nil) return nil;
        [encodedKeys addObject:encodedKey];
    }

    NSMutableArray *segments = [NSMutableArray array];
    if ([existingQuery length] > 0) {
        NSArray *existingSegments = [existingQuery componentsSeparatedByString:@"&"];
        for (NSString *segment in existingSegments) {
            if ([segment length] == 0) continue;
            NSRange equalsRange = [segment rangeOfString:@"="];
            NSString *rawKey = equalsRange.location == NSNotFound ? segment : [segment substringToIndex:equalsRange.location];
            BOOL replaced = NO;
            for (NSUInteger i = 0; i < [keys count]; i++) {
                if ([rawKey isEqualToString:[keys objectAtIndex:i]] ||
                    [rawKey isEqualToString:[encodedKeys objectAtIndex:i]]) {
                    replaced = YES;
                    break;
                }
            }
            if (!replaced) [segments addObject:segment];
        }
    }

    for (NSUInteger i = 0; i < [keys count]; i++) {
        NSString *key = [keys objectAtIndex:i];
        NSString *value = OTAPIQueryValueString([parameters objectForKey:key]);
        if (value == nil) return nil;
        NSString *encodedValue = OTAPIPercentEncoded(value);
        if (encodedValue == nil) return nil;
        [segments addObject:[NSString stringWithFormat:@"%@=%@",
                             [encodedKeys objectAtIndex:i], encodedValue]];
    }

    NSString *query = [segments componentsJoinedByString:@"&"];
    NSMutableString *result = [NSMutableString stringWithString:base];
    if ([query length] > 0) {
        [result appendString:@"?"];
        [result appendString:query];
    }
    if (fragment != nil) [result appendString:fragment];
    return result;
}

static NSString *OTAPIURLWithParameters(NSString *URLString, NSDictionary *parameters) {
    return OTAPIURLWithQuery(URLString, parameters);
}

static NSString *OTAPIEndpointURL(NSString *path, NSDictionary *parameters) {
    return OTAPIURLWithParameters([OTAPIBaseURLString stringByAppendingString:path], parameters);
}

static NSString *OTAPIMobileEndpointURL(NSString *path, NSDictionary *parameters) {
    return OTAPIURLWithParameters([OTAPIMobileBaseURLString stringByAppendingString:path], parameters);
}

static BOOL OTAPIHTTPSURL(NSURL *URL) {
    if (![URL isKindOfClass:[NSURL class]]) return NO;
    NSString *scheme = [[URL scheme] lowercaseString];
    NSString *host = [URL host];
    return [scheme isEqualToString:@"https"] && [host length] > 0;
}

static BOOL OTAPIIsAPIURL(NSURL *URL) {
    if (!OTAPIHTTPSURL(URL)) return NO;
    if (![[[URL host] lowercaseString] isEqualToString:OTAPIAPIHost]) return NO;
    if ([URL user] != nil || [URL password] != nil) return NO;
    NSNumber *port = [URL port];
    return port == nil || [port intValue] == 443;
}


/* Public metadata provider. No credentials are sent to the instance. */
static NSURL *OTAPISoundcloakMetadataURL(NSURL *URL) {
    if (!OTAPIIsAPIURL(URL)) return nil;

    NSString *path = URL.path;

    NSString *pattern =
        @"^/(search/(tracks|users|playlists)|tracks(/[0-9]+)?|playlists/[0-9]+|users/[0-9]+(/(tracks|playlists|albums|likes|followers|followings|toptracks))?)$";

    if ([path rangeOfString:pattern
                    options:NSRegularExpressionSearch].location == NSNotFound)
        return nil;

    NSMutableArray *query = [NSMutableArray array];

    NSArray *allowed = [NSArray arrayWithObjects:
        @"q", @"limit", @"offset", @"cursor",
        @"linked_partitioning", @"ids", @"order", nil];

    for (NSString *part in
         [[URL query] componentsSeparatedByString:@"&"]) {
        NSString *key =
            [[part componentsSeparatedByString:@"="]
                objectAtIndex:0];

        if ([allowed containsObject:key])
            [query addObject:part];
    }

    NSMutableString *result = [NSMutableString stringWithFormat:
        @"%@/_/api/v2%@", [[OTSettings sharedSettings] soundcloakInstance], path];

    if (query.count) {
        [result appendString:@"?"];
        [result appendString:
            [query componentsJoinedByString:@"&"]];
    }

    return [NSURL URLWithString:result];
}




static BOOL OTAPIStringField(NSDictionary *dict, NSString *key, BOOL required, NSString **outValue) {
    id value = [dict objectForKey:key];
    if (value == nil || value == [NSNull null]) {
        if (required) return NO;
        if (outValue != NULL) *outValue = nil;
        return YES;
    }
    if (![value isKindOfClass:[NSString class]]) return NO;
    if (required && [(NSString *)value length] == 0) return NO;
    if (outValue != NULL) *outValue = value;
    return YES;
}

static BOOL OTAPINumberField(NSDictionary *dict, NSString *key, BOOL required, NSNumber **outValue) {
    id value = [dict objectForKey:key];
    if (value == nil || value == [NSNull null]) {
        if (required) return NO;
        if (outValue != NULL) *outValue = nil;
        return YES;
    }
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    if (OTAPINumberIsBoolean(value)) return NO;
    if (outValue != NULL) *outValue = value;
    return YES;
}

static BOOL OTAPIIDField(NSDictionary *dict, NSString *key, BOOL required, long long *outValue) {
    id value = [dict objectForKey:key];
    if (!value || value == [NSNull null]) {
        if (outValue) *outValue = 0;
        return !required;
    }
    NSString *text = nil;
    if ([value isKindOfClass:[NSString class]]) text = value;
    else if ([value isKindOfClass:[NSNumber class]] && !OTAPINumberIsBoolean(value))
        text = [value stringValue];
    else return NO;
    return ot_metadata_id(text.UTF8String, [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding], outValue);
}

static BOOL OTAPIIDFromURN(id value, NSString *prefix, long long *outValue) {
    if (![value isKindOfClass:[NSString class]] || ![value hasPrefix:prefix]) return NO;
    NSString *suffix = [value substringFromIndex:prefix.length];
    return ot_metadata_id(suffix.UTF8String, [suffix lengthOfBytesUsingEncoding:NSUTF8StringEncoding], outValue);
}

static BOOL OTAPIBoolField(NSDictionary *dict, NSString *key, BOOL *outValue) {
    id value = [dict objectForKey:key];
    if (value == nil || value == [NSNull null]) {
        if (outValue != NULL) *outValue = NO;
        return YES;
    }
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    if (outValue != NULL) *outValue = [(NSNumber *)value boolValue];
    return YES;
}

static BOOL OTAPICountField(NSDictionary *dict, NSString *key, NSInteger *outValue) {
    NSNumber *number = nil;
    if (!OTAPINumberField(dict, key, NO, &number)) return NO;
    if (number == nil) {
        if (outValue != NULL) *outValue = 0;
        return YES;
    }
    double value = [number doubleValue];
    if (value < 0) return NO;
    if (value > (double)NSIntegerMax) {
        if (outValue != NULL) *outValue = NSIntegerMax;
    } else {
        if (outValue != NULL) *outValue = (NSInteger)value;
    }
    return YES;
}

static BOOL OTAPICountFieldEither(NSDictionary *dict, NSString *firstKey, NSString *secondKey, NSInteger *outValue) {
    id first = [dict objectForKey:firstKey];
    if (first != nil && first != [NSNull null]) return OTAPICountField(dict, firstKey, outValue);
    return OTAPICountField(dict, secondKey, outValue);
}

static BOOL OTAPIDurationField(NSDictionary *dict, NSString *key, BOOL required, NSTimeInterval *outValue) {
    NSNumber *number = nil;
    if (!OTAPINumberField(dict, key, required, &number)) return NO;
    if (number == nil) {
        if (outValue != NULL) *outValue = 0;
        return YES;
    }
    double milliseconds = [number doubleValue];
    if (milliseconds < 0) return NO;
    if (outValue != NULL) *outValue = milliseconds / 1000.0;
    return YES;
}

static BOOL OTAPINextHref(NSDictionary *dict, NSString **outNextHref) {
    if (outNextHref != NULL) *outNextHref = nil;
    id value = [dict objectForKey:@"next_href"];
    if (value == nil || value == [NSNull null]) return YES;
    if (![value isKindOfClass:[NSString class]]) return NO;
    if ([(NSString *)value length] == 0) return YES;
    NSString *next = (NSString *)value;
    NSString *prefix = [[[OTSettings sharedSettings] soundcloakInstance] stringByAppendingString:@"/_/api/v2/"];

    if ([next hasPrefix:prefix]) {
        next = [OTAPIBaseURLString stringByAppendingString:
            [next substringFromIndex:prefix.length]];
    }

    if (outNextHref != NULL) *outNextHref = next;
    return YES;
}

static OTUser *OTAPIUserFromValue(id value) {
    if (![value isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)value;
    NSString *kind = nil;
    if (!OTAPIStringField(dict, @"kind", NO, &kind)) return nil;
    if (kind != nil && ![kind isEqualToString:@"user"]) return nil;

    long long userID = 0;
    if (!OTAPIIDField(dict, @"id", NO, &userID)) return nil;
    if (userID == 0) {
        /* the mobile api user has urn but no numeric id */
        NSString *urn = nil;
        if (!OTAPIStringField(dict, @"urn", NO, &urn)) return nil;
        if (!OTAPIIDFromURN(urn, @"soundcloud:users:", &userID)) return nil;
    }

    OTUser *user = [[[OTUser alloc] init] autorelease];
    user.userID = userID;

    NSString *text = nil;
    NSInteger count = 0;
    BOOL flag = NO;

    if (!OTAPIStringField(dict, @"urn", NO, &text)) return nil;
    user.urn = text;
    if (!OTAPIStringField(dict, @"username", NO, &text)) return nil;
    user.username = text;
    if (!OTAPIStringField(dict, @"full_name", NO, &text)) return nil;
    user.fullName = text;
    if (!OTAPIStringField(dict, @"city", NO, &text)) return nil;
    user.city = text;
    if (!OTAPIStringField(dict, @"country_code", NO, &text)) return nil;
    user.countryCode = text;
    if (!OTAPIStringField(dict, @"permalink_url", NO, &text)) return nil;
    user.permalinkURLString = text;
    if (!OTAPIStringField(dict, @"description", NO, &text)) return nil;
    user.descriptionText = text;
    if (!OTAPICountField(dict, @"followers_count", &count)) return nil;
    user.followersCount = count;
    if (!OTAPICountField(dict, @"followings_count", &count)) return nil;
    user.followingsCount = count;
    if (!OTAPICountFieldEither(dict, @"track_count", @"tracks_count", &count)) return nil;
    user.trackCount = count;
    if (!OTAPICountFieldEither(dict, @"playlist_count", @"playlists_count", &count)) return nil;
    user.playlistCount = count;
    if (!OTAPIBoolField(dict, @"verified", &flag)) return nil;
    user.verified = flag;
    return user;
}

static OTTrack *OTAPITrackFromValue(id value) {
    if (![value isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)value;

    NSString *kind = nil;
    if (!OTAPIStringField(dict, @"kind", NO, &kind)) return nil;
    if (kind != nil && ![kind isEqualToString:@"track"]) return nil;
    long long trackID = 0;
    if (!OTAPIIDField(dict, @"id", YES, &trackID) &&
        !OTAPIIDFromURN([dict objectForKey:@"urn"], @"soundcloud:tracks:", &trackID)) return nil;

    OTTrack *track = [[[OTTrack alloc] init] autorelease];
    track.trackID = trackID;

    NSString *text = nil;
    if (!OTAPIStringField(dict, @"urn", NO, &text)) return nil;
    track.urn = text;
    if (!OTAPIStringField(dict, @"title", NO, &text)) return nil;
    track.title = text;
    if (!OTAPIStringField(dict, @"secret_token", NO, &text) || text.length > 512) return nil;
    track.secretToken = text;
    if (!OTAPIStringField(dict, @"description", NO, &text)) return nil;
    track.descriptionText = text;
    if (!OTAPIStringField(dict, @"genre", NO, &text)) return nil;
    track.genre = text;
    NSString *tags = nil;
    if (OTAPIStringField(dict, @"tag_list", NO, &tags) && tags.length <= 4096) track.tagList = tags;
    if (!OTAPIStringField(dict, @"license", NO, &text)) return nil;
    track.license = text;
    if (!OTAPIStringField(dict, @"created_at", NO, &text)) return nil;
    track.createdAt = text;
    if (!OTAPIStringField(dict, @"permalink_url", NO, &text)) return nil;
    track.permalinkURLString = text;
    if (!OTAPIStringField(dict, @"policy", NO, &text)) return nil;
    track.policy = text;
    if (!OTAPIStringField(dict, @"sharing", NO, &text)) return nil;
    track.privateTrack = [text.lowercaseString isEqualToString:@"private"];
    BOOL reposted = NO;
    if (!OTAPIBoolField(dict, @"user_reposted", &reposted)) return nil;
    track.reposted = reposted;

    id userValue = [dict objectForKey:@"user"];
    if (userValue != nil && userValue != [NSNull null]) {
        OTUser *user = OTAPIUserFromValue(userValue);
        if (user == nil) return nil;
        track.user = user;
    }

    NSTimeInterval duration = 0;
    if (!OTAPIDurationField(dict, @"duration", NO, &duration)) return nil;
    track.duration = duration;
    NSTimeInterval fullDuration = duration;
    id fullDurationValue = [dict objectForKey:@"full_duration"];
    if (fullDurationValue != nil && fullDurationValue != [NSNull null]) {
        if (!OTAPIDurationField(dict, @"full_duration", YES, &fullDuration)) return nil;
        if (fullDuration <= 0) fullDuration = duration;
    }
    track.fullDuration = fullDuration;
    track.duration = ot_metadata_display_duration(duration, fullDuration);

    NSInteger count = 0;
    if (!OTAPICountField(dict, @"playback_count", &count)) return nil;
    track.playbackCount = count;
    if (!OTAPICountField(dict, @"likes_count", &count)) return nil;
    track.likesCount = count;
    if (!OTAPICountField(dict, @"reposts_count", &count)) return nil;
    track.repostCount = count;

    BOOL flag = NO;
    if (!OTAPIBoolField(dict, @"streamable", &flag)) return nil;
    track.streamable = flag;

    /* Preserve explicitly advertised links for independent open-license checks. */
    if (OTAPIStringField(dict, @"download_url", NO, &text))
        track.downloadURLString = text;

    return track;
}

static OTPlaylist *OTAPIPlaylistFromValue(id value) {
    if (![value isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)value;

    NSString *kind = nil;
    if (!OTAPIStringField(dict, @"kind", NO, &kind)) return nil;
    if (kind != nil && ![kind isEqualToString:@"playlist"]) return nil;
    long long playlistID = 0;
    if (!OTAPIIDField(dict, @"id", YES, &playlistID) &&
        !OTAPIIDFromURN([dict objectForKey:@"urn"], @"soundcloud:playlists:", &playlistID)) return nil;

    OTPlaylist *playlist = [[[OTPlaylist alloc] init] autorelease];
    playlist.playlistID = playlistID;

    NSString *text = nil;
    if (!OTAPIStringField(dict, @"urn", NO, &text)) return nil;
    if ([text length] == 0) {
        /* api-v2 playlists carry the urn only inside uri, so build the same form from the id */
        text = [NSString stringWithFormat:@"soundcloud:playlists:%lld", playlistID];
    }
    playlist.urn = text;
    if (!OTAPIStringField(dict, @"title", NO, &text)) return nil;
    playlist.title = text;
    if (!OTAPIStringField(dict, @"description", NO, &text)) return nil;
    playlist.descriptionText = text;
    if (!OTAPIStringField(dict, @"genre", NO, &text)) return nil;
    playlist.genre = text;
    if (!OTAPIStringField(dict, @"created_at", NO, &text)) return nil;
    playlist.createdAt = text;
    if (!OTAPIStringField(dict, @"permalink_url", NO, &text)) return nil;
    playlist.permalinkURLString = text;

    id userValue = [dict objectForKey:@"user"];
    if (userValue != nil && userValue != [NSNull null]) {
        OTUser *user = OTAPIUserFromValue(userValue);
        if (user == nil) return nil;
        playlist.user = user;
    }

    NSTimeInterval duration = 0;
    if (!OTAPIDurationField(dict, @"duration", NO, &duration)) return nil;
    playlist.duration = duration;

    NSInteger count = 0;
    if (!OTAPICountField(dict, @"track_count", &count)) return nil;
    playlist.trackCount = count;
    if (!OTAPICountField(dict, @"likes_count", &count)) return nil;
    playlist.likesCount = count;
    if (!OTAPICountField(dict, @"reposts_count", &count)) return nil;
    playlist.repostCount = count;

    BOOL flag = NO;
    if (!OTAPIBoolField(dict, @"is_album", &flag)) return nil;
    playlist.album = flag;
    if (!OTAPIBoolField(dict, @"streamable", &flag)) return nil;
    playlist.streamable = flag;

    NSMutableArray *tracks = [NSMutableArray array];
    id trackValues = [dict objectForKey:@"tracks"];
    if (trackValues != nil && trackValues != [NSNull null]) {
        if (![trackValues isKindOfClass:[NSArray class]]) return nil;
        NSUInteger processed = 0;
        for (id trackValue in (NSArray *)trackValues) {
            if (processed >= OTAPIMaxPlaylistTrackCount) break;
            processed++;
            OTTrack *track = OTAPITrackFromValue(trackValue);
            /* Playlist detail often contains complete objects for just a few
               tracks, followed by id/urn-only entries. Preserve their order. */
            if (!track && [trackValue isKindOfClass:[NSDictionary class]]) {
                long long trackID = 0;
                if (OTAPIIDField(trackValue, @"id", YES, &trackID) ||
                    OTAPIIDFromURN([trackValue objectForKey:@"urn"], @"soundcloud:tracks:", &trackID)) {
                    track = [[[OTTrack alloc] init] autorelease];
                    track.trackID = trackID;
                }
            }
            if (playlist.album) track.albumID = playlistID;
            if (track != nil) [tracks addObject:track];
        }
    }
    playlist.tracks = tracks;
    return playlist;
}

static OTFeedItem *OTAPIFeedItemFromValue(id value) {
    if (![value isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)value;

    NSString *type = nil;
    if (!OTAPIStringField(dict, @"type", NO, &type)) return nil;
    if (type == nil && !OTAPIStringField(dict, @"kind", NO, &type)) return nil;
    NSString *createdAt = nil;
    if (!OTAPIStringField(dict, @"created_at", NO, &createdAt)) return nil;
    NSString *caption = nil;
    if (!OTAPIStringField(dict, @"caption", NO, &caption)) return nil;
    NSString *urn = nil;
    if (!OTAPIStringField(dict, @"urn", NO, &urn)) return nil;
    if (urn == nil && !OTAPIStringField(dict, @"uuid", NO, &urn)) return nil;

    OTUser *actor = nil;
    id actorValue = [dict objectForKey:@"actor"];
    if (actorValue == nil || actorValue == [NSNull null]) actorValue = [dict objectForKey:@"user"];
    if (actorValue != nil && actorValue != [NSNull null]) {
        actor = OTAPIUserFromValue(actorValue);
        if (actor == nil) return nil;
    }

    OTTrack *track = nil;
    OTPlaylist *playlist = nil;
    id topTrackValue = [dict objectForKey:@"track"];
    if (topTrackValue != nil && topTrackValue != [NSNull null]) {
        track = OTAPITrackFromValue(topTrackValue);
        if (track == nil) return nil;
    }
    id topPlaylistValue = [dict objectForKey:@"playlist"];
    if (topPlaylistValue != nil && topPlaylistValue != [NSNull null]) {
        playlist = OTAPIPlaylistFromValue(topPlaylistValue);
        if (playlist == nil) return nil;
    }

    id originValue = [dict objectForKey:@"origin"];
    if (originValue != nil && originValue != [NSNull null]) {
        if (![originValue isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *origin = (NSDictionary *)originValue;
        NSString *originKind = nil;
        if (!OTAPIStringField(origin, @"kind", NO, &originKind)) return nil;
        if (originKind != nil && [originKind isEqualToString:@"track"]) {
            OTTrack *originTrack = OTAPITrackFromValue(origin);
            if (originTrack == nil) return nil;
            track = originTrack;
        } else if (originKind != nil && [originKind isEqualToString:@"playlist"]) {
            OTPlaylist *originPlaylist = OTAPIPlaylistFromValue(origin);
            if (originPlaylist == nil) return nil;
            playlist = originPlaylist;
        } else {
            id trackValue = [origin objectForKey:@"track"];
            if (trackValue != nil && trackValue != [NSNull null]) {
                OTTrack *originTrack = OTAPITrackFromValue(trackValue);
                if (originTrack == nil) return nil;
                track = originTrack;
            }
            id playlistValue = [origin objectForKey:@"playlist"];
            if (playlistValue != nil && playlistValue != [NSNull null]) {
                OTPlaylist *originPlaylist = OTAPIPlaylistFromValue(playlistValue);
                if (originPlaylist == nil) return nil;
                playlist = originPlaylist;
            }
            if (actor == nil) {
                id originUser = [origin objectForKey:@"user"];
                if (originUser == nil || originUser == [NSNull null]) {
                    originUser = [origin objectForKey:@"commenter"];
                }
                if (originUser != nil && originUser != [NSNull null]) {
                    actor = OTAPIUserFromValue(originUser);
                    if (actor == nil) return nil;
                }
            }
            if (caption == nil) {
                if (!OTAPIStringField(origin, @"caption", NO, &caption)) return nil;
            }
        }
    }

    if (track == nil && playlist == nil) return nil;

    OTFeedItem *item = [[[OTFeedItem alloc] init] autorelease];
    item.kind = type;
    item.track = track;
    item.playlist = playlist;
    item.actor = actor;
    item.createdAt = createdAt;
    item.caption = caption;
    item.urn = urn;
    return item;
}



static NSArray *OTAPITracksFromCollection(id collectionValue, NSString **outNextHref, BOOL *outMalformed) {
    if (outMalformed != NULL) *outMalformed = NO;
    if (outNextHref != NULL) *outNextHref = nil;
    if (![collectionValue isKindOfClass:[NSArray class]]) {
        if (outMalformed != NULL) *outMalformed = YES;
        return nil;
    }
    NSMutableArray *tracks = [NSMutableArray array];
    NSUInteger processed = 0;
    for (id entry in (NSArray *)collectionValue) {
        if (processed >= OTAPIMaxCollectionEntries) break;
        processed++;
        if ([tracks count] >= OTAPIMaxCollectionCount) break;
        if (![entry isKindOfClass:[NSDictionary class]]) {
            if (outMalformed != NULL) *outMalformed = YES;
            return nil;
        }
        OTTrack *track = OTAPITrackFromValue(entry);
        if (track != nil) [tracks addObject:track];
    }
    return tracks;
}

static NSArray *OTAPITracksFromPage(id root, NSString **outNextHref) {
    if (outNextHref != NULL) *outNextHref = nil;
    if (![root isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)root;
    NSString *nextHref = nil;
    if (!OTAPINextHref(dict, &nextHref)) return nil;
    id collection = [dict objectForKey:@"collection"];
    if (collection == nil || collection == [NSNull null]) return nil;
    BOOL malformed = NO;
    NSArray *tracks = OTAPITracksFromCollection(collection, NULL, &malformed);
    if (malformed || tracks == nil) return nil;
    if (outNextHref != NULL) *outNextHref = nextHref;
    return tracks;
}

static NSArray *OTAPIPlaylistsFromPage(id root, NSString **outNextHref) {
    if (outNextHref != NULL) *outNextHref = nil;
    if (![root isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)root;
    NSString *nextHref = nil;
    if (!OTAPINextHref(dict, &nextHref)) return nil;
    id collection = [dict objectForKey:@"collection"];
    if (collection == nil || collection == [NSNull null]) return nil;
    if (![collection isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *playlists = [NSMutableArray array];
    NSUInteger processed = 0;
    for (id entry in (NSArray *)collection) {
        if (processed >= OTAPIMaxCollectionEntries) break;
        processed++;
        if ([playlists count] >= OTAPIMaxCollectionCount) break;
        if (![entry isKindOfClass:[NSDictionary class]]) return nil;
        OTPlaylist *playlist = OTAPIPlaylistFromValue(entry);
        if (playlist != nil) [playlists addObject:playlist];
    }
    if (outNextHref != NULL) *outNextHref = nextHref;
    return playlists;
}

static NSArray *OTAPIUsersFromPage(id root, NSString **outNextHref) {
    if (outNextHref != NULL) *outNextHref = nil;
    if (![root isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)root;
    NSString *nextHref = nil;
    if (!OTAPINextHref(dict, &nextHref)) return nil;
    id collection = [dict objectForKey:@"collection"];
    if (collection == nil || collection == [NSNull null]) return nil;
    if (![collection isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *users = [NSMutableArray array];
    NSUInteger processed = 0;
    for (id entry in (NSArray *)collection) {
        if (processed >= OTAPIMaxCollectionEntries) break;
        processed++;
        if ([users count] >= OTAPIMaxCollectionCount) break;
        if (![entry isKindOfClass:[NSDictionary class]]) return nil;
        OTUser *user = OTAPIUserFromValue(entry);
        if (user != nil) [users addObject:user];
    }
    if (outNextHref != NULL) *outNextHref = nextHref;
    return users;
}

static NSArray *OTAPIWrappedTracksFromPage(id root, NSString **outNextHref) {
    if (outNextHref != NULL) *outNextHref = nil;
    if (![root isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)root;
    NSString *nextHref = nil;
    if (!OTAPINextHref(dict, &nextHref)) return nil;
    id collection = [dict objectForKey:@"collection"];
    if (collection == nil || collection == [NSNull null]) return nil;
    if (![collection isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *tracks = [NSMutableArray array];
    NSUInteger processed = 0;
    for (id entry in (NSArray *)collection) {
        if (processed >= OTAPIMaxCollectionEntries) break;
        processed++;
        if ([tracks count] >= OTAPIMaxCollectionCount) break;
        if (![entry isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *wrapper = (NSDictionary *)entry;
        id trackValue = [wrapper objectForKey:@"track"];
        OTTrack *track = nil;
        if (trackValue != nil && trackValue != [NSNull null]) {
            track = OTAPITrackFromValue(trackValue);
        } else {
            track = OTAPITrackFromValue(wrapper);
        }
        if (track != nil) [tracks addObject:track];
    }
    if (outNextHref != NULL) *outNextHref = nextHref;
    return tracks;
}

static NSArray *OTAPIHistoryTracks(id root) {
    id entries = [root isKindOfClass:[NSDictionary class]] ? [root objectForKey:@"collection"] : root;
    if (![entries isKindOfClass:[NSArray class]] || [entries count] > OTAPIMaxCollectionEntries) return nil;
    NSDictionary *page = [NSDictionary dictionaryWithObject:entries forKey:@"collection"];
    NSArray *rows = OTAPIWrappedTracksFromPage(page, NULL);
    return !rows.count && [entries count] ? nil : rows;
}

static NSArray *OTAPIFeedItemsFromPage(id root, NSString **outNextHref) {
    if (outNextHref != NULL) *outNextHref = nil;
    if (![root isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)root;
    NSString *nextHref = nil;
    if (!OTAPINextHref(dict, &nextHref)) return nil;
    id collection = [dict objectForKey:@"collection"];
    if (collection == nil || collection == [NSNull null]) return nil;
    if (![collection isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *items = [NSMutableArray array];
    NSUInteger processed = 0;
    for (id entry in (NSArray *)collection) {
        if (processed >= OTAPIMaxCollectionEntries) break;
        processed++;
        if ([items count] >= OTAPIMaxCollectionCount) break;
        if (![entry isKindOfClass:[NSDictionary class]]) return nil;
        OTFeedItem *item = OTAPIFeedItemFromValue(entry);
        if (item != nil) [items addObject:item];
    }
    if (outNextHref != NULL) *outNextHref = nextHref;
    return items;
}

static NSArray *OTAPIMixedItemsFromPage(id root, NSString **outNextHref) {
    if (outNextHref != NULL) *outNextHref = nil;
    if (![root isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = (NSDictionary *)root;
    NSString *nextHref = nil;
    if (!OTAPINextHref(dict, &nextHref)) return nil;
    id collection = [dict objectForKey:@"collection"];
    if (collection == nil || collection == [NSNull null]) return nil;
    if (![collection isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *items = [NSMutableArray array];
    NSUInteger processed = 0;
    for (id entry in (NSArray *)collection) {
        if (processed >= OTAPIMaxCollectionEntries) break;
        processed++;
        if ([items count] >= OTAPIMaxCollectionCount) break;
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *entryDict = (NSDictionary *)entry;
        NSString *kind = nil;
        if (!OTAPIStringField(entryDict, @"kind", NO, &kind)) continue;

        /* feed activities carry type, origin or actor and must not be read as bare tracks */
        BOOL feedActivity = [entryDict objectForKey:@"type"] != nil ||
                            [entryDict objectForKey:@"origin"] != nil ||
                            [entryDict objectForKey:@"actor"] != nil;
        if (feedActivity) {
            OTFeedItem *feedItem = OTAPIFeedItemFromValue(entryDict);
            if (feedItem != nil) [items addObject:feedItem];
            continue;
        }
        if (kind != nil && [kind isEqualToString:@"like"]) {
            id trackValue = [entryDict objectForKey:@"track"];
            if (trackValue != nil && trackValue != [NSNull null]) {
                OTTrack *track = OTAPITrackFromValue(trackValue);
                if (track != nil) [items addObject:track];
            }
            continue;
        }
        if (kind != nil && [kind isEqualToString:@"track"]) {
            OTTrack *track = OTAPITrackFromValue(entryDict);
            if (track != nil) [items addObject:track];
            continue;
        }
        if (kind != nil && [kind isEqualToString:@"user"]) {
            OTUser *user = OTAPIUserFromValue(entryDict);
            if (user != nil) [items addObject:user];
            continue;
        }
        if (kind != nil && [kind isEqualToString:@"playlist"]) {
            OTPlaylist *playlist = OTAPIPlaylistFromValue(entryDict);
            if (playlist != nil) [items addObject:playlist];
            continue;
        }
        if (kind == nil) {
            id trackValue = [entryDict objectForKey:@"track"];
            if (trackValue != nil && trackValue != [NSNull null]) {
                OTTrack *track = OTAPITrackFromValue(trackValue);
                if (track != nil) [items addObject:track];
                continue;
            }
            OTFeedItem *feedItem = OTAPIFeedItemFromValue(entryDict);
            if (feedItem != nil) [items addObject:feedItem];
        }
    }
    if (outNextHref != NULL) *outNextHref = nextHref;
    return items;
}





@interface OTAPIClient () {
    NSMutableDictionary *_generations;
    OTHTTPClient *_searchTransport;
    NSArray *_playlistTransports;
    NSUInteger _playlistTransportIndex;
}

- (NSUInteger)beginOperation:(NSString *)operation;
- (BOOL)isGenerationCurrent:(NSUInteger)generation forOperation:(NSString *)operation;
- (NSMutableURLRequest *)requestForURLString:(NSString *)URLString
                                       method:(NSString *)method
                                         body:(NSData *)body
                                  contentType:(NSString *)contentType;
- (void)sendRequest:(NSURLRequest *)request
           operation:(NSString *)operation
          generation:(NSUInteger)generation
          completion:(OTAPIResponseCompletion)completion;

@end

/* A track is fully displayable without transcoding metadata: the public player
   resolves audio independently. Keep bulk results keyed by ID, never by order. */
static BOOL OTPlaylistTrackHasDetails(OTTrack *track) {
    return track.trackID > 0 && track.title.length && track.user.username.length;
}

/* Keep one bounded hydration state per playlist load. All mutations and
   progress callbacks happen on the main queue, after background JSON parsing. */
static const NSUInteger OTPlaylistParallelism = 3;

@interface OTPlaylistLoad : NSObject {
@public
    OTPlaylist *playlist;
    NSArray *original;
    NSArray *ids;
    NSMutableDictionary *byID;
    NSMutableSet *pending;
    NSUInteger generation;
    NSString *instance;
    int32_t instanceGeneration;
    BOOL bulkUnsupported;
    NSUInteger publishedCount;
    NSTimeInterval lastPublished;
    BOOL finished;
    void (^progress)(OTPlaylist *);
    void (^completion)(OTPlaylist *, NSError *);
}
- (NSArray *)orderedTracksFinal:(BOOL)final;
- (void)publish;
- (void)finish:(NSError *)error;
- (void)supersede;
@end

@implementation OTPlaylistLoad

- (void)dealloc {
    [playlist release];
    [original release];
    [ids release];
    [byID release];
    [pending release];
    [instance release];
    [progress release];
    [completion release];
    [super dealloc];
}

- (NSArray *)orderedTracksFinal:(BOOL)final {
    NSMutableArray *ordered = [NSMutableArray arrayWithCapacity:original.count];
    for (OTTrack *entry in original) {
        NSNumber *key = [NSNumber numberWithLongLong:entry.trackID];
        if (!final && [pending containsObject:key]) break;
        OTTrack *track = [byID objectForKey:key];
        if (!track && entry.title.length) track = entry;
        if (!track) continue;
        if (playlist.album) track.albumID = playlist.playlistID;
        [ordered addObject:track];
    }
    return ordered;
}

- (void)publish {
    if (finished || !progress) return;
    NSArray *ordered = [self orderedTracksFinal:NO];
    if (ordered.count <= publishedCount) return;
    NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime];
    /* Do not reload a long table three rows at a time on a fast connection. */
    if (publishedCount && ordered.count - publishedCount < 8 &&
        now - lastPublished < 0.25) return;
    publishedCount = ordered.count;
    lastPublished = now;
    playlist.tracks = ordered;
    progress(playlist);
}

- (void)finish:(NSError *)error {
    if (finished) return;
    finished = YES;
    playlist.tracks = [self orderedTracksFinal:YES];
    completion(playlist, error);
}

- (void)supersede {
    if (finished) return;
    finished = YES;
    completion(nil, OTAPIErrorWithCode(OTAPIErrorSuperseded, @"a newer request replaced this one"));
}

@end

@implementation OTAPIClient

+ (OTAPIClient *)searchClient {
    static OTAPIClient *client = nil;
    @synchronized(self) {
        if (client == nil) {
            client = [[OTAPIClient alloc] init];
            client->_searchTransport =
                [[OTHTTPClient alloc] init];
        }
    }
    return client;
}

- (void)cancelSearchRequests {
    [_searchTransport cancelAll];
}

+ (OTAPIClient *)sharedClient {
    static OTAPIClient *client = nil;
    @synchronized(self) {
        if (client == nil) client = [[OTAPIClient alloc] init];
    }
    return client;
}

- (id)init {
    self = [super init];
    if (self != nil) {
        _generations = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (id)initForPlaylist {
    self = [self init];
    if (self) {
        NSMutableArray *transports = [NSMutableArray arrayWithCapacity:OTPlaylistParallelism];
        for (NSUInteger i = 0; i < OTPlaylistParallelism; i++) {
            OTHTTPClient *transport = [[[OTHTTPClient alloc] init] autorelease];
            if (transport) [transports addObject:transport];
        }
        _playlistTransports = [transports copy];
    }
    return self;
}

- (void)cancelPlaylistRequests {
    if (!_playlistTransports.count) return;
    (void)[self beginOperation:OTAPIOperationPlaylist];
    for (OTHTTPClient *transport in _playlistTransports) [transport cancelAll];
}

- (void)dealloc {
    [_playlistTransports release];
    [_searchTransport release];
    [_generations release];
    [super dealloc];
}

- (NSString *)accessToken { return nil; }
- (BOOL)isAuthorized { return NO; }

- (NSUInteger)beginOperation:(NSString *)operation {
    @synchronized(self) {
        NSNumber *current = [_generations objectForKey:operation];
        NSUInteger next = [current unsignedIntegerValue] + 1;
        [_generations setObject:[NSNumber numberWithUnsignedInteger:next] forKey:operation];
        return next;
    }
}

- (BOOL)isGenerationCurrent:(NSUInteger)generation forOperation:(NSString *)operation {
    @synchronized(self) {
        NSNumber *current = [_generations objectForKey:operation];
        return [current unsignedIntegerValue] == generation;
    }
}

- (NSMutableURLRequest *)requestForURLString:(NSString *)URLString
                                       method:(NSString *)method
                                         body:(NSData *)body
                                  contentType:(NSString *)contentType {
    if (![URLString isKindOfClass:[NSString class]]) return nil;
    NSURL *URL = [NSURL URLWithString:URLString];
    if (!OTAPIHTTPSURL(URL)) return nil;

    if ([method isEqualToString:@"GET"]) {
        NSURL *metadataURL = OTAPISoundcloakMetadataURL(URL);
        if (metadataURL != nil) URL = metadataURL;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:URL
                                                           cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                       timeoutInterval:30.0];
    [request setHTTPMethod:method];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSString *prefix = [[[OTSettings sharedSettings]
        soundcloakInstance] stringByAppendingString:@"/"];

    if (![[URL absoluteString] hasPrefix:prefix]) return nil;

    if (body != nil) [request setHTTPBody:body];
    if (contentType != nil)
        [request setValue:contentType
            forHTTPHeaderField:@"Content-Type"];
    return request;
}

- (void)sendRequest:(NSURLRequest *)request
           operation:(NSString *)operation
          generation:(NSUInteger)generation
          completion:(OTAPIResponseCompletion)completion {
    [self sendRequest:request operation:operation generation:generation retryCollection:NO completion:completion];
}

- (void)sendRequest:(NSURLRequest *)request
           operation:(NSString *)operation
          generation:(NSUInteger)generation
     retryCollection:(BOOL)retryCollection
          completion:(OTAPIResponseCompletion)completion {
    if (completion == nil) return;
    if (request == nil) {
        OTAPIDeliverOnMain(^{
            completion(nil, OTAPIInvalidArgumentError(@"the request url is invalid"));
        });
        return;
    }
    BOOL instanceMetadata = [request.URL.path hasPrefix:@"/_/api/v2/"];
    int32_t instanceGeneration = [[OTSettings sharedSettings] soundcloakGeneration];
    if (instanceMetadata && ![request.URL.absoluteString hasPrefix:
        [[[OTSettings sharedSettings] soundcloakInstance] stringByAppendingString:@"/"]]) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIErrorWithCode(OTAPIErrorSuperseded, @"Soundcloak instance changed.")); });
        return;
    }
    void (^handler)(NSData *, NSHTTPURLResponse *, NSError *) =
        ^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if ((instanceMetadata && instanceGeneration != [[OTSettings sharedSettings] soundcloakGeneration]) ||
            (operation != nil && ![self isGenerationCurrent:generation forOperation:operation])) {
            /* a newer request of the same kind won; finish this one so the caller does not spin forever */
            OTAPIDeliverOnMain(^{ completion(nil, OTAPIErrorWithCode(OTAPIErrorSuperseded, @"a newer request replaced this one")); });
            return;
        }
        if (error != nil) {
            OTAPIDeliverOnMain(^{ completion(nil, error); });
            return;
        }
        if (response == nil) {
            OTAPIDeliverOnMain(^{
                completion(nil, OTAPIMalformedError(@"soundcloud returned no response"));
            });
            return;
        }
        NSInteger status = [response statusCode];
        if (status < 200 || status > 299) {
            NSError *httpError = OTAPIHTTPErrorWithStatus(status);
            OTAPIDeliverOnMain(^{ completion(nil, httpError); });
            return;
        }
        if ([data length] > OTAPIMaxResponseBytes) {
            OTAPIDeliverOnMain(^{
                completion(nil, OTAPIMalformedError(@"soundcloud returned an oversized response"));
            });
            return;
        }
        id root = nil;
        if ([data length] > 0) {
            NSError *jsonError = nil;
            root = [NSJSONSerialization JSONObjectWithData:data
                                                  options:NSJSONReadingAllowFragments
                                                    error:&jsonError];
            if (root == nil) {
                OTAPIDeliverOnMain(^{
                    completion(nil, OTAPIMalformedError(@"soundcloud returned invalid json"));
                });
                return;
            }
        }
        OTAPIDeliverOnMain(^{
            if ((instanceMetadata && instanceGeneration != [[OTSettings sharedSettings] soundcloakGeneration]) ||
                (operation != nil && ![self isGenerationCurrent:generation forOperation:operation])) {
                completion(nil, OTAPIErrorWithCode(OTAPIErrorSuperseded, @"a newer request replaced this one"));
            } else {
                completion(root, nil);
            }
        });
    };
    OTHTTPClient *transport = _searchTransport ?: [OTHTTPClient sharedClient];
    if ([operation isEqualToString:OTAPIOperationPlaylist] && _playlistTransports.count) {
        /* One worker and one TLS cache in each lane. Never share a live SSL
           object across workers. */
        @synchronized(self) {
            transport = [_playlistTransports objectAtIndex:
                _playlistTransportIndex++ % _playlistTransports.count];
        }
    }
    [transport performRequest:request completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if (!error && (operation == nil || [self isGenerationCurrent:generation forOperation:operation]) &&
            (!instanceMetadata || instanceGeneration == [[OTSettings sharedSettings] soundcloakGeneration]) &&
            ot_collection_should_retry(retryCollection, response.statusCode, data.bytes, data.length)) {
            [self sendRequest:request operation:operation generation:generation completion:completion];
        } else {
            dispatch_async(dispatch_get_global_queue(
                DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
                handler(data, response, error);
                [pool drain];
            });
        }
    }];
}


- (void)fetchAlbumsForUserID:(long long)userID completion:(void (^)(NSArray *, NSString *, NSError *))completion {
    if (!completion) return;
    if (userID <= 0) {
        completion(nil, nil, OTAPIInvalidArgumentError(@"Invalid user"));
        return;
    }
    NSString *path = [NSString stringWithFormat:@"users/%lld/albums", userID];
    NSURLRequest *request = [self requestForURLString:OTAPIEndpointURL(path, nil) method:@"GET" body:nil contentType:nil];
    [self sendRequest:request operation:nil generation:0 completion:^(id root, NSError *error) {
        NSString *next = nil;
        NSArray *albums = OTAPIPlaylistsFromPage(root, &next);
        completion(albums, next, error ?: (albums ? nil : OTAPIMalformedError(@"Invalid albums")));
    }];
}

- (void)requestLibraryPath:(NSString *)path completion:(OTAPIResponseCompletion)completion {
    if (![path hasPrefix:@"/me/"]) {
        completion(nil, OTAPIInvalidArgumentError(@"Invalid library path"));
        return;
    }
    if (!completion) return;
    NSString *token = self.accessToken;
    if (!token.length) {
        completion(nil, OTAPINotAuthorizedError(@"Sign in to SoundCloud"));
        return;
    }
    NSString *url = [@"https://api.soundcloud.com" stringByAppendingString:path];
    NSMutableURLRequest *request = [self requestForURLString:url method:@"GET" body:nil contentType:nil];
    [request setValue:[@"OAuth " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [self sendRequest:request operation:nil generation:0 completion:completion];
}

- (void)fetchLibrarySection:(ot_library_section)section userID:(long long)userID href:(NSString *)href
                    skipped:(unsigned)skipped completion:(void (^)(NSArray *, NSString *, NSError *))completion {
    if (!self.authorized || userID <= 0 || userID != [OTSession sharedSession].user.userID) {
        completion(nil, nil, OTAPINotAuthorizedError(@"Sign in to SoundCloud"));
        return;
    }
    NSString *path = section == OT_LIBRARY_STATIONS ? @"me/library/stations" : @"me/library/all";
    NSString *url = href ? OTAPIURLWithParameters(href, nil) :
        OTAPIEndpointURL(path, [NSDictionary dictionaryWithObject:@"50" forKey:@"limit"]);
    NSURL *page = [NSURL URLWithString:url];
    if (!OTAPIIsAPIURL(page) || ![page.path isEqualToString:[@"/" stringByAppendingString:path]]) {
        completion(nil, nil, OTAPIMalformedError(@"Invalid library page URL"));
        return;
    }
    NSURLRequest *request = [self requestForURLString:url method:@"GET" body:nil contentType:nil];
    [self sendRequest:request operation:nil generation:0 retryCollection:YES completion:^(id root, NSError *error) {
        if (error || userID != [OTSession sharedSession].user.userID) {
            completion(nil, nil, error ?: OTAPIErrorWithCode(OTAPIErrorSuperseded, @"Account changed"));
            return;
        }
        NSDictionary *dict = [root isKindOfClass:[NSDictionary class]] ? root : nil;
        NSArray *items = dict ? [dict objectForKey:@"collection"] : root;
        NSString *next = nil;
        if (![items isKindOfClass:[NSArray class]] || items.count > OTAPIMaxCollectionCount ||
            !OTAPINextHref(dict, &next) || [next isEqualToString:href]) {
            completion(nil, nil, OTAPIMalformedError(@"Invalid library page"));
            return;
        }
        NSMutableArray *rows = [NSMutableArray array];
        NSUInteger parsed = 0;
        for (id entry in items) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            id item = [entry objectForKey:@"system_playlist"] ?: [entry objectForKey:@"playlist"] ?: entry;
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSString *urn = nil;
            if (!OTAPIStringField(item, @"urn", NO, &urn)) continue;
            BOOL system = [urn hasPrefix:@"soundcloud:system-playlists:"];
            OTPlaylist *playlist;
            if (system) {
                NSString *title = nil;
                NSInteger count = 0;
                if (urn.length > 256 || !OTAPIStringField(item, @"title", YES, &title) ||
                    !OTAPICountField(item, @"track_count", &count)) continue;
                playlist = [[[OTPlaylist alloc] init] autorelease];
                playlist.urn = urn;
                playlist.title = title;
                playlist.trackCount = count;
                id tracks = [item objectForKey:@"tracks"];
                if ([tracks isKindOfClass:[NSArray class]] && [tracks count]) {
                    OTTrack *first = OTAPITrackFromValue([tracks objectAtIndex:0]);
                    playlist.user = first.user;
                }
            } else {
                playlist = OTAPIPlaylistFromValue(item);
                if (!playlist) continue;
            }
            parsed++;
            if (ot_library_matches(section, system, playlist.album)) [rows addObject:playlist];
        }
        if (items.count && !parsed) {
            completion(nil, nil, OTAPIMalformedError(@"Invalid library entries"));
        } else if (ot_library_skip_page(rows.count, next.length > 0, skipped)) {
            [self fetchLibrarySection:section userID:userID href:next skipped:skipped + 1 completion:completion];
        } else if (!rows.count && next.length) {
            completion(nil, nil, OTAPIMalformedError(@"Too many empty library pages"));
        } else {
            completion(rows, next, nil);
        }
    }];
}

- (void)fetchLibrarySection:(ot_library_section)section userID:(long long)userID href:(NSString *)href
                 completion:(void (^)(NSArray *, NSString *, NSError *))completion {
    if (completion) [self fetchLibrarySection:section userID:userID href:href skipped:0 completion:completion];
}

- (void)fetchSystemPlaylist:(NSString *)urn completion:(void (^)(NSArray *, NSError *))completion {
    if (!completion) return;
    if (![urn hasPrefix:@"soundcloud:system-playlists:"] || urn.length > 256) {
        completion(nil, OTAPIInvalidArgumentError(@"Invalid station"));
        return;
    }
    [self fetchSystemPlaylist:urn excludingTrackID:0 completion:completion];
}

- (void)fetchListeningHistory:(void (^)(NSArray *, NSError *))completion {
    if (!completion) return;
    if (!self.authorized) {
        completion(nil, OTAPINotAuthorizedError(@"Sign in to SoundCloud"));
        return;
    }
    NSDictionary *params = [NSDictionary dictionaryWithObjectsAndKeys:@"25", @"limit", @"0", @"offset", @"1", @"linked_partitioning", nil];
    NSString *url = OTAPIEndpointURL(@"me/play-history/tracks", params);
    NSURLRequest *request = [self requestForURLString:url method:@"GET" body:nil contentType:nil];
    long long account = [OTSession sharedSession].user.userID;
    [self sendRequest:request operation:nil generation:0 retryCollection:YES completion:^(id root, NSError *error) {
        NSInteger status = error ? [[error.userInfo objectForKey:OTAPIHTTPStatusKey] integerValue] : 200;
        NSArray *tracks = error ? nil : OTAPIHistoryTracks(root);
        if (!ot_history_use_public_route(status, !tracks.count) || !account || account != [OTSession sharedSession].user.userID) {
            completion(tracks, error ?: (tracks ? nil : OTAPIMalformedError(@"Invalid listening history")));
            return;
        }
        [self requestLibraryPath:@"/me/recently-played/tracks" completion:^(id recent, NSError *failure) {
            NSArray *rows = failure ? nil : OTAPIHistoryTracks(recent);
            completion(rows, failure ?: (rows ? nil : OTAPIMalformedError(@"Invalid recent tracks")));
        }];
    }];
}

- (void)fetchHomeForUserID:(long long)userID completion:(void (^)(NSArray *, NSError *))completion {
    if (!completion) return;
    if (!self.authorized) {
        completion(nil, OTAPINotAuthorizedError(@"Sign in to SoundCloud"));
        return;
    }
    NSUInteger generation = [self beginOperation:@"personalHome"];
    NSString *url = OTAPIEndpointURL(@"mixed-selections", [NSDictionary dictionaryWithObject:@"12" forKey:@"limit"]);
    NSURLRequest *request = [self requestForURLString:url method:@"GET" body:nil contentType:nil];
    [self sendRequest:request operation:@"personalHome" generation:generation completion:^(id root, NSError *error) {
        NSMutableArray *tracks = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        id sections = [root isKindOfClass:[NSDictionary class]] ? [root objectForKey:@"collection"] : nil;
        NSString *firstMix = nil;
        NSUInteger budget = OTAPIMaxCollectionEntries;
        if ([sections isKindOfClass:[NSArray class]]) for (id section in sections) {
            if (!budget || tracks.count >= OTAPIMaxCollectionCount) break;
            budget--;
            if (![section isKindOfClass:[NSDictionary class]]) continue;
            id items = [section objectForKey:@"items"];
            if ([items isKindOfClass:[NSDictionary class]]) items = [items objectForKey:@"collection"];
            if (![items isKindOfClass:[NSArray class]]) continue;
            for (id item in items) {
                if (!budget || tracks.count >= OTAPIMaxCollectionCount) break;
                budget--;
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSString *urn = nil;
                if (!firstMix && OTAPIStringField(item, @"urn", NO, &urn) &&
                    [urn hasPrefix:@"soundcloud:system-playlists:"] && urn.length <= 256) firstMix = urn;
                id entries = [item objectForKey:@"tracks"];
                if (![entries isKindOfClass:[NSArray class]]) entries = [NSArray arrayWithObject:item];
                for (id entry in entries) {
                    if (!budget || tracks.count >= OTAPIMaxCollectionCount) break;
                    budget--;
                    OTTrack *track = OTAPITrackFromValue(entry);
                    if (!track.title.length) continue;
                    NSNumber *key = [NSNumber numberWithLongLong:track.trackID];
                    if ([seen containsObject:key]) continue;
                    [seen addObject:key];
                    [tracks addObject:track];
                }
            }
        }
        NSInteger status = [[error.userInfo objectForKey:OTAPIHTTPStatusKey] integerValue];
        if (tracks.count || userID <= 0 || (error && status != 403 && status != 404 && status != 410)) {
            completion(tracks, error);
            return;
        }
        if (firstMix) {
            [self fetchSystemPlaylist:firstMix completion:completion];
            return;
        }
        /* some selections contain only playlist references, use a station from the latest like */
        NSString *likes = OTAPIEndpointURL([NSString stringWithFormat:@"users/%lld/likes", userID], nil);
        NSURLRequest *seed = [self requestForURLString:likes method:@"GET" body:nil contentType:nil];
        [self sendRequest:seed operation:@"personalHome" generation:generation completion:^(id page, NSError *failure) {
            NSArray *liked = OTAPIWrappedTracksFromPage(page, NULL);
            if (!liked.count) {
                completion(liked, failure ?: (liked ? nil : OTAPIMalformedError(@"Invalid likes")));
                return;
            }
            OTTrack *track = [liked objectAtIndex:0];
            [self fetchStationForTrackID:track.trackID completion:completion];
        }];
    }];
}


- (void)fetchFeedPageAtHref:(NSString *)href
                 completion:(void (^)(NSArray *items, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationFeed];

    NSString *URLString = nil;
    if (href == nil) {
        NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                    [NSNumber numberWithUnsignedInteger:OTAPIDefaultPageLimit], @"limit",
                                    @"1", @"linked_partitioning",
                                    nil];
        URLString = OTAPIEndpointURL(@"me/activities", parameters);
    } else {
        if (![href isKindOfClass:[NSString class]] || [href length] == 0) {
            OTAPIDeliverOnMain(^{
                completion(nil, nil, OTAPIInvalidArgumentError(@"the feed page url is invalid"));
            });
            return;
        }
        NSURL *URL = [NSURL URLWithString:href];
        if (!OTAPIIsAPIURL(URL)) {
            OTAPIDeliverOnMain(^{
                completion(nil, nil, OTAPIInvalidArgumentError(@"the feed page url is not a soundcloud api url"));
            });
            return;
        }
        URLString = OTAPIURLWithParameters(href, nil);
    }
    if (URLString == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the feed page url is invalid")); });
        return;
    }
    if (![self isAuthorized]) {
        OTAPIDeliverOnMain(^{
            completion(nil, nil, OTAPINotAuthorizedError(@"sign in to view your feed"));
        });
        return;
    }
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the feed page url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationFeed
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *items = OTAPIFeedItemsFromPage(root, &nextHref);
        if (items == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned an invalid feed page"));
            return;
        }
        completion(items, nextHref, nil);
    }];
}

- (void)fetchItemsPageAtHref:(NSString *)href
                  completion:(void (^)(NSArray *items, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    if (![href isKindOfClass:[NSString class]] || [href length] == 0) {
        OTAPIDeliverOnMain(^{
            completion(nil, nil, OTAPIInvalidArgumentError(@"the page url is invalid"));
        });
        return;
    }
    NSURL *URL = [NSURL URLWithString:href];
    if (!OTAPIIsAPIURL(URL)) {
        OTAPIDeliverOnMain(^{
            completion(nil, nil, OTAPIInvalidArgumentError(@"the page url is not a soundcloud api url"));
        });
        return;
    }
    NSString *URLString = OTAPIURLWithParameters(href, nil);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the page url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:nil
            generation:0
       retryCollection:YES
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *items = OTAPIMixedItemsFromPage(root, &nextHref);
        if (items == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned an invalid page"));
            return;
        }
        completion(items, nextHref, nil);
    }];
}

- (void)requestTrackWithID:(long long)trackID
                 operation:(NSString *)operation
                generation:(NSUInteger)generation
                completion:(void (^)(OTTrack *track, NSError *error))completion {
    if (trackID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the track id is invalid")); });
        return;
    }
    NSString *path = [NSString stringWithFormat:@"tracks/%lld", trackID];
    NSString *URLString = OTAPIEndpointURL(path, nil);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:operation
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, error);
            return;
        }
        OTTrack *track = OTAPITrackFromValue(root);
        if (track == nil || track.trackID != trackID) {
            completion(nil, OTAPIMalformedError(@"soundcloud returned an invalid track"));
            return;
        }
        completion(track, nil);
    }];
}

- (void)fetchDownloadForTrack:(OTTrack *)track
                   completion:(void (^)(NSURL *url, OTTrack *metadata, NSError *error))completion {
    if (!completion) return;
    if (track.trackID <= 0) {
        completion(nil, nil, OTAPIInvalidArgumentError(@"Download unavailable."));
        return;
    }
    NSString *instanceString = [[OTSettings sharedSettings] soundcloakInstance];
    NSURL *instance = [NSURL URLWithString:instanceString];
    /* Download permission checks are removed: the official resolver enforces
       access itself. Keep the direct short-circuit so official links do not
       trigger a redundant metadata request. */
    NSURL *advertisedURL = OTDownloadResolveURL(track.downloadURLString, instance);
    NSString *officialPath = [NSString stringWithFormat:@"/tracks/%lld/download", track.trackID];
    BOOL officialAdvertised = (OTAPIIsAPIURL(advertisedURL) ||
        ([advertisedURL.host.lowercaseString isEqualToString:@"api.soundcloud.com"] &&
         (!advertisedURL.port || advertisedURL.port.intValue == 443))) &&
        [advertisedURL.path isEqualToString:officialPath];
    if (OTDownloadURLAllowed(advertisedURL, instance) || officialAdvertised) {
        completion(advertisedURL, track, nil);
        return;
    }
    /* Search and list responses can omit download links. Resolve fresh
       metadata without cancelling the track view's own request. */
    [self requestTrackWithID:track.trackID operation:nil generation:0 completion:^(OTTrack *fresh, NSError *error) {
        if (error || !fresh) {
            completion(nil, nil, error ?: OTAPIMalformedError(@"Could not resolve download."));
            return;
        }
        if (![instanceString isEqualToString:[[OTSettings sharedSettings] soundcloakInstance]]) {
            completion(nil, nil, OTAPIInvalidArgumentError(@"Soundcloak instance changed."));
            return;
        }
        NSURL *direct = OTDownloadResolveURL(fresh.downloadURLString ?: @"", instance);
        NSString *path = [NSString stringWithFormat:@"/tracks/%lld/download", fresh.trackID];
        BOOL officialDirect = (OTAPIIsAPIURL(direct) ||
            ([direct.host.lowercaseString isEqualToString:@"api.soundcloud.com"] &&
             (!direct.port || direct.port.intValue == 443))) &&
            [direct.path isEqualToString:path];
        if (OTDownloadURLAllowed(direct, instance) || officialDirect) {
            completion(direct, fresh, nil);
            return;
        }
        /* No permission gating: fall back to the instance's public progressive
           audio interface so any streamable track can be saved. The transfer
           still rejects previews and incomplete or malformed files. */
        [self fetchStreamForTrack:fresh completion:^(OTStream *stream, NSError *streamError) {
            if (streamError || !stream || !stream.progressive || stream.preview ||
                ![instanceString isEqualToString:[[OTSettings sharedSettings] soundcloakInstance]]) {
                completion(nil, nil, streamError ?: OTAPIInvalidArgumentError(@"Download unavailable."));
                return;
            }
            completion([NSURL URLWithString:stream.URLString], fresh, nil);
        }];
    }];
}

- (void)fetchTrackWithID:(long long)trackID
              completion:(void (^)(OTTrack *track, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationTrack];
    [self requestTrackWithID:trackID operation:OTAPIOperationTrack generation:generation completion:completion];
}

- (BOOL)isPlaylistLoadCurrent:(OTPlaylistLoad *)load {
    return [self isGenerationCurrent:load->generation forOperation:OTAPIOperationPlaylist] &&
        load->instanceGeneration == [[OTSettings sharedSettings] soundcloakGeneration] &&
        [load->instance isEqualToString:[[OTSettings sharedSettings] soundcloakInstance]];
}

/* Resolve only missing entries, in small waves. An error must never prevent
   the remaining callbacks from draining the wave. */
- (void)hydratePlaylistMissing:(OTPlaylistLoad *)load batch:(NSArray *)batch
                         index:(NSUInteger)index completion:(void (^)(NSError *))done {
    if (![self isPlaylistLoadCurrent:load]) {
        [load supersede];
        return;
    }
    NSMutableArray *wave = [NSMutableArray arrayWithCapacity:OTPlaylistParallelism];
    NSUInteger next = index;
    while (wave.count < OTPlaylistParallelism && next < batch.count) {
        NSNumber *key = [batch objectAtIndex:next++];
        if ([load->pending containsObject:key]) [wave addObject:key];
    }
    if (!wave.count) { done(nil); return; }

    __block size_t remaining = wave.count;
    NSMutableArray *errors = [NSMutableArray arrayWithCapacity:1];
    for (NSNumber *key in wave) {
        [self requestTrackWithID:key.longLongValue operation:OTAPIOperationPlaylist
            generation:load->generation completion:^(OTTrack *track, NSError *error) {
                BOOL current = [self isPlaylistLoadCurrent:load];
                if (current) {
                    NSInteger status = [[error.userInfo objectForKey:OTAPIHTTPStatusKey] integerValue];
                    if (error && status != 403 && status != 404 && status != 410) {
                        if (!errors.count) [errors addObject:error];
                    } else {
                        if (track.trackID == key.longLongValue && track.title.length)
                            [load->byID setObject:track forKey:key];
                        [load->pending removeObject:key];
                    }
                }
                if (!ot_playlist_wave_finish(&remaining)) return;
                NSError *failure = errors.count ? [errors objectAtIndex:0] : nil;
                if (!current) { [load supersede]; return; }
                [load publish];
                if (failure) done(failure);
                else [self hydratePlaylistMissing:load batch:batch index:next completion:done];
            }];
    }
}

- (void)hydratePlaylist:(OTPlaylistLoad *)load offset:(NSUInteger)offset {
    if (![self isPlaylistLoadCurrent:load]) { [load supersede]; return; }
    if (offset >= load->ids.count) { [load finish:nil]; return; }

    NSUInteger count = ot_playlist_progressive_batch_size(load->ids.count, offset);
    NSArray *batch = [load->ids subarrayWithRange:NSMakeRange(offset, count)];
    void (^resolveMissing)(void) = ^{
        [self hydratePlaylistMissing:load batch:batch index:0 completion:^(NSError *error) {
            if (![self isPlaylistLoadCurrent:load]) { [load supersede]; return; }
            if (error) [load finish:error];
            else [self hydratePlaylist:load offset:offset + count];
        }];
    };

    if (load->bulkUnsupported) { resolveMissing(); return; }
    NSMutableArray *strings = [NSMutableArray arrayWithCapacity:count];
    for (NSNumber *key in batch) [strings addObject:key.stringValue];
    NSDictionary *params = [NSDictionary dictionaryWithObject:
        [strings componentsJoinedByString:@","] forKey:@"ids"];
    NSURLRequest *request = [self requestForURLString:OTAPIEndpointURL(@"tracks", params)
        method:@"GET" body:nil contentType:nil];
    [self sendRequest:request operation:OTAPIOperationPlaylist generation:load->generation
        completion:^(id root, NSError *error) {
            if (![self isPlaylistLoadCurrent:load]) { [load supersede]; return; }
            NSInteger status = [[error.userInfo objectForKey:OTAPIHTTPStatusKey] integerValue];
            if (error && status != 400 && status != 404 && status != 405) {
                [load finish:error];
                return;
            }
            /* HTTP 405 definitively indicates the method is not supported.
               Avoid repeating the same failing bulk call for later batches. */
            if (status == 405) load->bulkUnsupported = YES;
            id values = [root isKindOfClass:[NSDictionary class]] ? [root objectForKey:@"collection"] : root;
            NSArray *tracks = error ? nil : OTAPITracksFromCollection(values, NULL, NULL);
            NSSet *requested = [NSSet setWithArray:batch];
            for (OTTrack *track in tracks) {
                NSNumber *key = [NSNumber numberWithLongLong:track.trackID];
                if ([requested containsObject:key] && OTPlaylistTrackHasDetails(track)) {
                    [load->byID setObject:track forKey:key];
                    [load->pending removeObject:key];
                }
            }
            [load publish];
            resolveMissing();
        }];
}

- (void)fetchPlaylistWithID:(long long)playlistID
                 completion:(void (^)(OTPlaylist *playlist, NSError *error))completion {
    [self fetchPlaylistWithID:playlistID progress:nil completion:completion];
}

- (void)fetchPlaylistWithID:(long long)playlistID
                   progress:(void (^)(OTPlaylist *playlist))progress
                 completion:(void (^)(OTPlaylist *playlist, NSError *error))completion {
    if (!completion) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationPlaylist];
    OTSettings *settings = [OTSettings sharedSettings];
    NSString *instance = [settings soundcloakInstance];
    int32_t instanceGeneration = [settings soundcloakGeneration];
    if (playlistID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the playlist id is invalid")); });
        return;
    }
    NSString *path = [NSString stringWithFormat:@"playlists/%lld", playlistID];
    NSURLRequest *request = [self requestForURLString:OTAPIEndpointURL(path, nil)
        method:@"GET" body:nil contentType:nil];
    [self sendRequest:request operation:OTAPIOperationPlaylist generation:generation
        completion:^(id root, NSError *error) {
            if (error) { completion(nil, error); return; }
            OTPlaylist *playlist = OTAPIPlaylistFromValue(root);
            if (!playlist || playlist.playlistID != playlistID) {
                completion(nil, OTAPIMalformedError(@"soundcloud returned an invalid playlist"));
                return;
            }
            OTPlaylistLoad *load = [[[OTPlaylistLoad alloc] init] autorelease];
            load->playlist = [playlist retain];
            load->original = [playlist.tracks copy];
            load->byID = [[NSMutableDictionary alloc] init];
            load->generation = generation;
            load->instance = [instance copy];
            load->instanceGeneration = instanceGeneration;
            load->progress = [progress copy];
            load->completion = [completion copy];

            NSMutableArray *ids = [NSMutableArray array];
            NSMutableSet *seen = [NSMutableSet set];
            for (OTTrack *track in load->original) {
                NSNumber *key = [NSNumber numberWithLongLong:track.trackID];
                if (OTPlaylistTrackHasDetails(track)) [load->byID setObject:track forKey:key];
                else if (track.trackID > 0 && ![seen containsObject:key]) {
                    [seen addObject:key];
                    [ids addObject:key];
                }
            }
            NSMutableArray *unresolved = [NSMutableArray arrayWithCapacity:ids.count];
            for (NSNumber *key in ids) if (![load->byID objectForKey:key]) [unresolved addObject:key];
            load->ids = [unresolved copy];
            load->pending = [[NSMutableSet alloc] initWithArray:unresolved];
            if (![self isPlaylistLoadCurrent:load]) { [load supersede]; return; }
            [load publish];
            [self hydratePlaylist:load offset:0];
        }];
}

- (void)fetchUserWithID:(long long)userID
             completion:(void (^)(OTUser *user, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationUser];
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    NSString *path = [NSString stringWithFormat:@"users/%lld", userID];
    NSString *URLString = OTAPIEndpointURL(path, nil);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationUser
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, error);
            return;
        }
        OTUser *user = OTAPIUserFromValue(root);
        if (user == nil) {
            completion(nil, OTAPIMalformedError(@"soundcloud returned an invalid user"));
            return;
        }
        completion(user, nil);
    }];
}

- (void)fetchMeWithCompletion:(void (^)(OTUser *user, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationMe];
    if (![self isAuthorized]) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPINotAuthorizedError(@"sign in to view your account")); });
        return;
    }
    NSString *URLString = OTAPIEndpointURL(@"me", nil);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationMe
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, error);
            return;
        }
        OTUser *user = OTAPIUserFromValue(root);
        if (user == nil) {
            completion(nil, OTAPIMalformedError(@"soundcloud returned an invalid user"));
            return;
        }
        completion(user, nil);
    }];
}

- (void)resolveURLString:(NSString *)URLString
              completion:(void (^)(id object, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationResolve];
    if (![URLString isKindOfClass:[NSString class]] || [URLString length] == 0) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the resolve url is empty")); });
        return;
    }
    NSString *requestURLString = OTAPIEndpointURL(@"resolve", [NSDictionary dictionaryWithObject:URLString forKey:@"url"]);
    NSMutableURLRequest *request = [self requestForURLString:requestURLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationResolve
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, error);
            return;
        }
        if (![root isKindOfClass:[NSDictionary class]]) {
            completion(nil, OTAPIMalformedError(@"soundcloud returned an invalid resolve result"));
            return;
        }
        NSString *kind = nil;
        if (!OTAPIStringField((NSDictionary *)root, @"kind", YES, &kind)) {
            completion(nil, OTAPIMalformedError(@"soundcloud returned an invalid resolve result"));
            return;
        }
        id object = nil;
        if ([kind isEqualToString:@"track"]) {
            object = OTAPITrackFromValue(root);
        } else if ([kind isEqualToString:@"playlist"]) {
            object = OTAPIPlaylistFromValue(root);
        } else if ([kind isEqualToString:@"user"]) {
            object = OTAPIUserFromValue(root);
        }
        if (object == nil) {
            completion(nil, OTAPIMalformedError(@"soundcloud returned an unsupported resolve result"));
            return;
        }
        completion(object, nil);
    }];
}

- (void)searchTracks:(NSString *)query
               offset:(NSUInteger)offset
           completion:(void (^)(NSArray *tracks, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationSearchTracks];
    if (![query isKindOfClass:[NSString class]] || [query length] == 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the search query is empty")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                query, @"q",
                                [NSNumber numberWithUnsignedInteger:15], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *URLString = OTAPIEndpointURL(@"search/tracks", parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationSearchTracks
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *tracks = OTAPITracksFromPage(root, &nextHref);
        if (tracks == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid search results"));
            return;
        }
        completion(tracks, nextHref, nil);
    }];
}

- (void)searchUsers:(NSString *)query
              offset:(NSUInteger)offset
          completion:(void (^)(NSArray *users, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationSearchUsers];
    if (![query isKindOfClass:[NSString class]] || [query length] == 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the search query is empty")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                query, @"q",
                                [NSNumber numberWithUnsignedInteger:15], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *URLString = OTAPIEndpointURL(@"search/users", parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationSearchUsers
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *users = OTAPIUsersFromPage(root, &nextHref);
        if (users == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid search results"));
            return;
        }
        completion(users, nextHref, nil);
    }];
}

- (void)searchPlaylists:(NSString *)query
                 offset:(NSUInteger)offset
             completion:(void (^)(NSArray *playlists, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationSearchPlaylists];
    if (![query isKindOfClass:[NSString class]] || [query length] == 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the search query is empty")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                query, @"q",
                                [NSNumber numberWithUnsignedInteger:15], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *URLString = OTAPIEndpointURL(@"search/playlists", parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationSearchPlaylists
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *playlists = OTAPIPlaylistsFromPage(root, &nextHref);
        if (playlists == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid search results"));
            return;
        }
        completion(playlists, nextHref, nil);
    }];
}

- (void)fetchUserTracks:(long long)userID
                 offset:(NSUInteger)offset
             completion:(void (^)(NSArray *tracks, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationUserTracks];
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSNumber numberWithUnsignedInteger:OTAPIDefaultPageLimit], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *path = [NSString stringWithFormat:@"users/%lld/tracks", userID];
    NSString *URLString = OTAPIEndpointURL(path, parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationUserTracks
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *tracks = OTAPITracksFromPage(root, &nextHref);
        if (tracks == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid user tracks"));
            return;
        }
        completion(tracks, nextHref, nil);
    }];
}

- (void)fetchUserPlaylists:(long long)userID
                    offset:(NSUInteger)offset
                completion:(void (^)(NSArray *playlists, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSNumber numberWithUnsignedInteger:OTAPIDefaultPageLimit], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *path = [NSString stringWithFormat:@"users/%lld/playlists", userID];
    NSString *URLString = OTAPIEndpointURL(path, parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:nil
            generation:0
       retryCollection:YES
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *playlists = OTAPIPlaylistsFromPage(root, &nextHref);
        if (playlists == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid user playlists"));
            return;
        }
        completion(playlists, nextHref, nil);
    }];
}

- (void)fetchUserLikes:(long long)userID
                offset:(NSUInteger)offset
            completion:(void (^)(NSArray *tracks, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSNumber numberWithUnsignedInteger:OTAPIDefaultPageLimit], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *path = [NSString stringWithFormat:@"users/%lld/likes", userID];
    NSString *URLString = OTAPIEndpointURL(path, parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:nil
            generation:0
       retryCollection:YES
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *tracks = OTAPIWrappedTracksFromPage(root, &nextHref);
        if (tracks == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid liked tracks"));
            return;
        }
        for (OTTrack *track in tracks) track.likedByAccount = userID;
        completion(tracks, nextHref, nil);
    }];
}

- (void)fetchUserFollowers:(long long)userID
                    offset:(NSUInteger)offset
                completion:(void (^)(NSArray *users, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationUserFollowers];
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSNumber numberWithUnsignedInteger:OTAPIDefaultPageLimit], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *path = [NSString stringWithFormat:@"users/%lld/followers", userID];
    NSString *URLString = OTAPIEndpointURL(path, parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationUserFollowers
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *users = OTAPIUsersFromPage(root, &nextHref);
        if (users == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid followers"));
            return;
        }
        completion(users, nextHref, nil);
    }];
}

- (void)fetchUserFollowings:(long long)userID
                     offset:(NSUInteger)offset
                 completion:(void (^)(NSArray *users, NSString *nextHref, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationUserFollowings];
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSNumber numberWithUnsignedInteger:OTAPIDefaultPageLimit], @"limit",
                                [NSNumber numberWithUnsignedInteger:offset], @"offset",
                                nil];
    NSString *path = [NSString stringWithFormat:@"users/%lld/followings", userID];
    NSString *URLString = OTAPIEndpointURL(path, parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationUserFollowings
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, nil, error);
            return;
        }
        NSString *nextHref = nil;
        NSArray *users = OTAPIUsersFromPage(root, &nextHref);
        if (users == nil) {
            completion(nil, nil, OTAPIMalformedError(@"soundcloud returned invalid followings"));
            return;
        }
        completion(users, nextHref, nil);
    }];
}

- (void)fetchUserTopTracks:(long long)userID
                completion:(void (^)(NSArray *tracks, NSError *error))completion {
    if (completion == nil) return;
    NSUInteger generation = [self beginOperation:OTAPIOperationUserTopTracks];
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    NSDictionary *parameters = [NSDictionary dictionaryWithObject:
                                [NSNumber numberWithUnsignedInteger:OTAPIDefaultPageLimit] forKey:@"limit"];
    NSString *path = [NSString stringWithFormat:@"users/%lld/toptracks", userID];
    NSString *URLString = OTAPIEndpointURL(path, parameters);
    NSMutableURLRequest *request = [self requestForURLString:URLString method:@"GET" body:nil contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:OTAPIOperationUserTopTracks
            generation:generation
            completion:^(id root, NSError *error) {
        if (error != nil) {
            completion(nil, error);
            return;
        }
        NSArray *tracks = OTAPITracksFromPage(root, NULL);
        if (tracks == nil) {
            completion(nil, OTAPIMalformedError(@"soundcloud returned invalid top tracks"));
            return;
        }
        completion(tracks, nil);
    }];
}

- (void)fetchEditableTrack:(OTTrack *)track completion:(void (^)(NSDictionary *, NSError *))completion {
    if (!completion) return;
    if (!self.authorized || track.trackID <= 0 || !track.user.userID || track.user.userID != [OTSession sharedSession].user.userID) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPINotAuthorizedError(@"only the artist can edit a track")); });
        return;
    }
    NSString *path = [NSString stringWithFormat:@"tracks/%lld", track.trackID];
    NSURLRequest *request = [self requestForURLString:OTAPIEndpointURL(path, nil) method:@"GET" body:nil contentType:nil];
    [self sendRequest:request operation:nil generation:0 completion:^(id root, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        OTTrack *fresh = OTAPITrackFromValue(root);
        NSString *sharing = nil;
        NSString *caption = nil;
        /* the metadata PUT replaces all five fields, so a partial feed item can erase the description */
        if (!fresh || fresh.trackID != track.trackID || fresh.user.userID != track.user.userID ||
            !fresh.title.length || ![root objectForKey:@"description"] || ![root objectForKey:@"genre"] ||
            ![root objectForKey:@"caption"] || !OTAPIStringField(root, @"caption", NO, &caption) ||
            !OTAPIStringField(root, @"sharing", YES, &sharing) ||
            !([sharing isEqualToString:@"public"] || [sharing isEqualToString:@"private"])) {
            completion(nil, OTAPIMalformedError(@"incomplete track metadata"));
            return;
        }
        completion([NSDictionary dictionaryWithObjectsAndKeys:fresh.title, @"title", fresh.descriptionText ?: @"", @"description",
                    fresh.genre ?: @"", @"genre", caption ?: @"", @"caption", sharing, @"sharing", nil], nil);
    }];
}

- (void)updateTrack:(OTTrack *)track metadata:(NSDictionary *)metadata completion:(void (^)(NSError *))completion {
    if (!completion) return;
    if (!self.authorized || track.trackID <= 0 || !track.user.userID || track.user.userID != [OTSession sharedSession].user.userID) {
        OTAPIDeliverOnMain(^{ completion(OTAPINotAuthorizedError(@"only the artist can edit a track")); });
        return;
    }
    for (NSString *key in [NSArray arrayWithObjects:@"title", @"description", @"genre", @"caption", @"sharing", nil]) {
        if (![[metadata objectForKey:key] isKindOfClass:[NSString class]]) {
            OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"missing track metadata")); });
            return;
        }
    }
    NSString *sharing = [metadata objectForKey:@"sharing"];
    if (metadata.count != 5 || ![[metadata objectForKey:@"title"] length] ||
        !([sharing isEqualToString:@"public"] || [sharing isEqualToString:@"private"])) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"invalid track metadata")); });
        return;
    }
    NSError *failure = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:metadata options:0 error:&failure];
    if (!body || body.length > 256 * 1024) {
        OTAPIDeliverOnMain(^{ completion(failure ?: OTAPIInvalidArgumentError(@"invalid track metadata size")); });
        return;
    }
    NSString *path = [NSString stringWithFormat:@"tracks/soundcloud:tracks:%lld/metadata", track.trackID];
    NSURLRequest *request = [self requestForURLString:OTAPIMobileEndpointURL(path, nil) method:@"PUT"
                                                body:body contentType:@"application/json; charset=utf-8"];
    [self sendRequest:request operation:nil generation:0 completion:^(id root, NSError *error) {
        if (error) {
            completion(error);
            return;
        }
        NSDictionary *dict = [root isKindOfClass:[NSDictionary class]] ? root : nil;
        long long resultID = 0;
        NSString *title = nil;
        if ((!OTAPIIDField(dict, @"id", YES, &resultID) && !OTAPIIDFromURN([dict objectForKey:@"urn"], @"soundcloud:tracks:", &resultID)) ||
            resultID != track.trackID || !OTAPIStringField(dict, @"title", YES, &title) || !title.length) {
            completion(OTAPIMalformedError(@"invalid updated track"));
            return;
        }
        track.title = title;
        track.descriptionText = [metadata objectForKey:@"description"];
        track.genre = [metadata objectForKey:@"genre"];
        track.privateTrack = [sharing isEqualToString:@"private"];
        completion(nil);
    }];
}

- (void)fetchStationForTrackID:(long long)trackID completion:(void (^)(NSArray *, NSError *))completion {
    if (!completion) return;
    if (trackID <= 0) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"invalid station track")); });
        return;
    }
    NSString *urn = [NSString stringWithFormat:@"soundcloud:system-playlists:track-stations:%lld", trackID];
    [self fetchSystemPlaylist:urn excludingTrackID:trackID completion:completion];
}

- (void)fetchSystemPlaylist:(NSString *)urn excludingTrackID:(long long)excludedID
                 completion:(void (^)(NSArray *, NSError *))completion {
    NSString *path = [@"system-playlists/" stringByAppendingString:OTAPIPercentEncoded(urn)];
    NSURLRequest *request = [self requestForURLString:OTAPIEndpointURL(path, nil) method:@"GET" body:nil contentType:nil];
    [self sendRequest:request operation:nil generation:0 completion:^(id root, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        NSDictionary *station = [root isKindOfClass:[NSDictionary class]] ? root : nil;
        NSArray *items = [station objectForKey:@"tracks"];
        if (![urn isEqual:[station objectForKey:@"urn"]] || ![items isKindOfClass:[NSArray class]] ||
            items.count > OTAPIMaxCollectionEntries) {
            completion(nil, OTAPIMalformedError(@"invalid station response"));
            return;
        }
        /* station entries carry only ids, and the bulk lookup can return them out of order */
        NSMutableArray *ids = [NSMutableArray array];
        for (id item in items) {
            long long value = 0;
            if (![item isKindOfClass:[NSDictionary class]] || !OTAPIIDField(item, @"id", YES, &value) || value <= 0) {
                completion(nil, OTAPIMalformedError(@"invalid station track"));
                return;
            }
            NSString *key = [NSString stringWithFormat:@"%lld", value];
            if (value != excludedID && ![ids containsObject:key]) [ids addObject:key];
            if (ids.count == OTAPIMaxCollectionCount) break;
        }
        if (!ids.count) {
            completion([NSArray array], nil);
            return;
        }
        NSDictionary *params = [NSDictionary dictionaryWithObject:[ids componentsJoinedByString:@","] forKey:@"ids"];
        NSURLRequest *details = [self requestForURLString:OTAPIEndpointURL(@"tracks", params) method:@"GET" body:nil contentType:nil];
        [self sendRequest:details operation:nil generation:0 completion:^(id result, NSError *failure) {
            NSArray *tracks = failure ? nil : OTAPITracksFromCollection(result, NULL, NULL);
            if (!tracks) {
                completion(nil, failure ?: OTAPIMalformedError(@"invalid station tracks"));
                return;
            }
            NSMutableDictionary *byID = [NSMutableDictionary dictionary];
            for (OTTrack *track in tracks) {
                if (!track.title.length || [track.policy isEqualToString:@"BLOCK"] || [track.policy isEqualToString:@"SNIP"]) continue;
                [byID setObject:track forKey:[NSString stringWithFormat:@"%lld", track.trackID]];
            }
            NSMutableArray *ordered = [NSMutableArray array];
            for (NSString *key in ids) {
                OTTrack *track = [byID objectForKey:key];
                if (track) [ordered addObject:track];
            }
            completion(ordered, nil);
        }];
    }];
}

- (void)addTrackID:(long long)trackID toPlaylistID:(long long)playlistID
          newTitle:(NSString *)title isPublic:(BOOL)isPublic completion:(void (^)(NSError *))completion {
    if (!completion) return;
    if (trackID <= 0 || playlistID < 0 || (playlistID == 0 ? !title.length || title.length > 255 : title != nil)) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"invalid playlist or track")); });
        return;
    }
    if (![self isAuthorized]) {
        OTAPIDeliverOnMain(^{ completion(OTAPINotAuthorizedError(@"sign in to change playlists")); });
        return;
    }
    NSString *urn = [NSString stringWithFormat:@"soundcloud:tracks:%lld", trackID];
    NSString *path;
    NSDictionary *payload;
    if (playlistID) {
        /* appending one urn keeps tracks outside the loaded page and concurrent edits intact */
        path = [NSString stringWithFormat:@"playlists/soundcloud:playlists:%lld/tracks", playlistID];
        payload = [NSDictionary dictionaryWithObject:urn forKey:@"track_urn"];
    } else {
        path = @"playlists";
        NSDictionary *meta = [NSDictionary dictionaryWithObjectsAndKeys:title, @"title",
                              [NSNumber numberWithBool:isPublic], @"public", nil];
        payload = [NSDictionary dictionaryWithObjectsAndKeys:meta, @"playlist",
                   [NSArray arrayWithObject:urn], @"track_urns", nil];
    }
    NSError *failure = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&failure];
    if (!body) {
        OTAPIDeliverOnMain(^{ completion(failure ?: OTAPIInvalidArgumentError(@"invalid playlist data")); });
        return;
    }
    NSURLRequest *request = [self requestForURLString:OTAPIMobileEndpointURL(path, nil) method:@"POST"
                                                body:body contentType:@"application/json; charset=utf-8"];
    [self sendRequest:request operation:nil generation:0 completion:^(id root, NSError *error) {
        if (error) {
            completion(error);
            return;
        }
        NSDictionary *dict = [root isKindOfClass:[NSDictionary class]] ? root : nil;
        NSDictionary *created = [dict objectForKey:@"playlist"];
        long long createdID = 0;
        if ((root && !dict) || [dict objectForKey:@"error"] || [dict objectForKey:@"errors"] ||
            (!playlistID && (![created isKindOfClass:[NSDictionary class]] ||
             (!OTAPIIDField(created, @"id", YES, &createdID) &&
              !OTAPIIDFromURN([created objectForKey:@"urn"], @"soundcloud:playlists:", &createdID))))) {
            completion(OTAPIMalformedError(@"invalid playlist response"));
            return;
        }
        completion(nil);
    }];
}

- (void)fetchStreamForTrack:(OTTrack *)track
                 completion:(void (^)(OTStream *stream, NSError *error))completion {
    if (completion == nil) return;
    if (![track isKindOfClass:[OTTrack class]]) {
        OTAPIDeliverOnMain(^{ completion(nil, OTAPIInvalidArgumentError(@"the track is invalid")); });
        return;
    }

    /* Public, streamable audio through the instance's
       supported player interface. */

    NSURL *publicPage =
        [NSURL URLWithString:track.permalinkURLString];

    BOOL publicTrack = track.isStreamable;

    if (publicTrack &&
        [[publicPage.scheme lowercaseString] isEqualToString:@"https"] &&
        [[publicPage.host lowercaseString] isEqualToString:@"soundcloud.com"] &&
        [publicPage.path rangeOfString:@"^/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+$"
            options:NSRegularExpressionSearch].location != NSNotFound) {

        OTStream *stream = [[[OTStream alloc] init] autorelease];

        stream.URLString =
            [[[[OTSettings sharedSettings] soundcloakInstance] stringByAppendingString:@"/_/api/restream"]
                stringByAppendingString:publicPage.path];

        stream.progressive = YES;
        stream.preview = NO;
        stream.mimeType = @"audio/mp4";
        stream.duration = track.duration;

        OTAPIDeliverOnMain(^{ completion(stream, nil); });
        return;
    }

    NSString *reason = !track.isStreamable ? @"This track is not streamable" :
        @"Invalid public track address";

    OTAPIDeliverOnMain(^{
        completion(nil, OTAPIErrorWithCode(
            OTAPIErrorStreamUnavailable, reason));
    });
}

- (void)setTrackLiked:(BOOL)liked
             trackID:(long long)trackID
          completion:(void (^)(NSError *error))completion {
    if (completion == nil) return;
    if (trackID <= 0) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the track id is invalid")); });
        return;
    }
    NSString *token = self.accessToken;
    if (!token.length) {
        OTAPIDeliverOnMain(^{ completion(OTAPINotAuthorizedError(@"sign in to change your account")); });
        return;
    }
    NSString *URLString = [NSString stringWithFormat:@"https://api.soundcloud.com/likes/tracks/soundcloud:tracks:%lld", trackID];
    NSMutableURLRequest *request = [self requestForURLString:URLString
                                                      method:liked ? @"POST" : @"DELETE"
                                                        body:nil
                                                 contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [request setValue:[@"OAuth " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [self sendRequest:request
             operation:nil
            generation:0
            completion:^(id root, NSError *error) {
        completion(error);
    }];
}

- (void)setPlaylistLiked:(BOOL)liked
              playlistID:(long long)playlistID
              completion:(void (^)(NSError *error))completion {
    if (completion == nil) return;
    if (playlistID <= 0) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the playlist id is invalid")); });
        return;
    }
    if (![self isAuthorized]) {
        OTAPIDeliverOnMain(^{ completion(OTAPINotAuthorizedError(@"sign in to change your account")); });
        return;
    }
    NSString *target = [NSString stringWithFormat:@"soundcloud:playlists:%lld", playlistID];
    NSDictionary *like = [NSDictionary dictionaryWithObject:target forKey:@"target_urn"];
    NSDictionary *payload = [NSDictionary dictionaryWithObject:[NSArray arrayWithObject:like] forKey:@"likes"];
    NSError *jsonError = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonError];
    if (body == nil) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the like request could not be encoded")); });
        return;
    }
    NSString *URLString = OTAPIMobileEndpointURL(liked ? @"likes/playlists/create" : @"likes/playlists/delete", nil);
    NSMutableURLRequest *request = [self requestForURLString:URLString
                                                      method:@"POST"
                                                        body:body
                                                 contentType:@"application/json; charset=utf-8"];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:nil
            generation:0
            completion:^(id root, NSError *error) {
        completion(error);
    }];
}

- (void)setUserFollowed:(BOOL)followed
                 userID:(long long)userID
             completion:(void (^)(NSError *error))completion {
    if (completion == nil) return;
    if (userID <= 0) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the user id is invalid")); });
        return;
    }
    if (![self isAuthorized]) {
        OTAPIDeliverOnMain(^{ completion(OTAPINotAuthorizedError(@"sign in to change your account")); });
        return;
    }
    NSString *path = [NSString stringWithFormat:@"follows/users/soundcloud:users:%lld", userID];
    NSString *URLString = OTAPIMobileEndpointURL(path, nil);
    NSMutableURLRequest *request = [self requestForURLString:URLString
                                                      method:followed ? @"POST" : @"DELETE"
                                                        body:nil
                                                 contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:nil
            generation:0
            completion:^(id root, NSError *error) {
        completion(error);
    }];
}

- (void)setTrackReposted:(BOOL)reposted
                 trackID:(long long)trackID
              completion:(void (^)(NSError *error))completion {
    if (completion == nil) return;
    if (trackID <= 0) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the track id is invalid")); });
        return;
    }
    if (![self isAuthorized]) {
        OTAPIDeliverOnMain(^{ completion(OTAPINotAuthorizedError(@"sign in to change your account")); });
        return;
    }
    NSString *path = [NSString stringWithFormat:@"reposts/tracks/soundcloud:tracks:%lld", trackID];
    NSString *URLString = OTAPIMobileEndpointURL(path, nil);
    NSMutableURLRequest *request = [self requestForURLString:URLString
                                                      method:reposted ? @"POST" : @"DELETE"
                                                        body:nil
                                                 contentType:nil];
    if (request == nil) {
        OTAPIDeliverOnMain(^{ completion(OTAPIInvalidArgumentError(@"the request url is invalid")); });
        return;
    }
    [self sendRequest:request
             operation:nil
            generation:0
            completion:^(id root, NSError *error) {
        completion(error);
    }];
}

@end
