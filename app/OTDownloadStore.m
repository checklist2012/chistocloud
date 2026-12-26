#import "OTDownloadStore.h"
#import "OTModels.h"
#import "OTLocalization.h"
#import "OTAPIClient.h"
#include "ot_playlist.h"

NSString *const OTDownloadErrorDomain = @"OTDownloadError";

NSString *OTDownloadRoot(void) {
    NSString *library = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) lastObject];
    return [library stringByAppendingPathComponent:@"Overtone/Downloads"];
}

NSString *OTDownloadDirectory(long long trackID) {
    return [OTDownloadRoot() stringByAppendingPathComponent:[NSString stringWithFormat:@"%lld", trackID]];
}

NSError *OTDownloadDiagnosticError(NSString *message, NSInteger code, NSString *diagnostic) {
    NSMutableDictionary *details = [NSMutableDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
    if (diagnostic.length) [details setObject:diagnostic forKey:@"OTDownloadDiagnostic"];
    return [NSError errorWithDomain:OTDownloadErrorDomain code:code userInfo:details];
}

NSError *OTDownloadErrorWithCode(NSString *message, NSInteger code) {
    return OTDownloadDiagnosticError(message, code, nil);
}

NSError *OTDownloadError(NSString *message) {
    return OTDownloadErrorWithCode(message, OTDownloadErrorUnavailable);
}

NSString *OTDownloadErrorMessage(NSError *error) {
    if (!error) return @"";
    NSString *code = [error.userInfo objectForKey:@"OTDownloadDiagnostic"];
    // Do not display or retain arbitrary network response bodies or signed links.
    NSString *message = [error.domain isEqualToString:OTDownloadErrorDomain] ?
        OTL(error.localizedDescription) : OTL(@"Download failed.");
    if (!code.length) {
        NSInteger status = [[error.userInfo objectForKey:OTAPIHTTPStatusKey] integerValue];
        code = status ? [NSString stringWithFormat:@"metadata %@ %ld; HTTP %ld", error.domain, (long)error.code, (long)status] :
            [NSString stringWithFormat:@"%@ %ld", error.domain, (long)error.code];
    }
    return [NSString stringWithFormat:@"%@\n[%@]", message, code];
}

static NSURL *OTDownloadFile(NSString *directory, NSDictionary *record) {
    NSString *file = [record objectForKey:@"file"];
    NSNumber *size = [record objectForKey:@"size"];
    if (![file isKindOfClass:[NSString class]] || ![file hasPrefix:@"audio."] ||
        ![file isEqualToString:file.lastPathComponent] || ![size isKindOfClass:[NSNumber class]] || !size.unsignedLongValue) return nil;
    NSString *path = [directory stringByAppendingPathComponent:file];
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    if (![attributes.fileType isEqual:NSFileTypeRegular] || attributes.fileSize != size.unsignedLongLongValue) return nil;
    return [NSURL fileURLWithPath:path];
}

/* Playlist manifests point at the same per-track files as Downloads. */
static NSString *OTPlaylistRoot(void) {
    return [OTDownloadRoot() stringByAppendingPathComponent:@".playlists"];
}

NSString *OTPlaylistPath(long long playlistID) {
    return [OTPlaylistRoot() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"%lld.plist", playlistID]];
}

static OTTrack *OTLocalTrackWithRecord(long long trackID, NSDictionary *info) {
    if (trackID <= 0) return nil;
    NSString *directory = OTDownloadDirectory(trackID);
    if (![[info objectForKey:@"id"] isEqual:[NSNumber numberWithLongLong:trackID]] ||
        ![[info objectForKey:@"title"] isKindOfClass:[NSString class]] ||
        ![[info objectForKey:@"artist"] isKindOfClass:[NSString class]] ||
        ![[info objectForKey:@"user"] isKindOfClass:[NSNumber class]] ||
        ![[info objectForKey:@"duration"] isKindOfClass:[NSNumber class]] || !OTDownloadFile(directory, info)) return nil;
    OTTrack *track = [[[OTTrack alloc] init] autorelease];
    track.trackID = trackID;
    track.title = [info objectForKey:@"title"];
    track.duration = [[info objectForKey:@"duration"] doubleValue];
    track.fullDuration = track.duration;
    track.user = [[[OTUser alloc] init] autorelease];
    track.user.username = [info objectForKey:@"artist"];
    track.user.userID = [[info objectForKey:@"user"] longLongValue];
    id license = [info objectForKey:@"license"];
    if ([license isKindOfClass:[NSString class]]) track.license = license;
    id permalink = [info objectForKey:@"permalink"];
    if ([permalink isKindOfClass:[NSString class]]) track.permalinkURLString = permalink;
    track.streamable = YES;
    return track;
}

static OTTrack *OTLocalTrack(long long trackID) {
    if (trackID <= 0) return nil;
    return OTLocalTrackWithRecord(trackID, [NSDictionary dictionaryWithContentsOfFile:
        [OTDownloadDirectory(trackID) stringByAppendingPathComponent:@"track.plist"]]);
}

NSURL *OTStoredAudioFile(long long trackID) {
    if (trackID <= 0) return nil;
    NSString *directory = OTDownloadDirectory(trackID);
    NSDictionary *record = [NSDictionary dictionaryWithContentsOfFile:
        [directory stringByAppendingPathComponent:@"track.plist"]];
    if (![[record objectForKey:@"id"] isEqual:[NSNumber numberWithLongLong:trackID]]) return nil;
    return OTDownloadFile(directory, record);
}

NSArray *OTStoredTracks(NSError **outError) {
    NSError *error = nil;
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:OTDownloadRoot() error:&error];
    if ([error.domain isEqual:NSCocoaErrorDomain] &&
        (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError)) error = nil;
    NSMutableArray *records = [NSMutableArray array];
    for (NSString *name in names) {
        long long trackID = name.longLongValue;
        if (trackID <= 0 || ![name isEqual:OTDownloadDirectory(trackID).lastPathComponent]) continue;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
            [OTDownloadDirectory(trackID) stringByAppendingPathComponent:@"track.plist"]];
        OTTrack *track = OTLocalTrackWithRecord(trackID, info);
        if (!track) continue;
        id saved = [info objectForKey:@"saved"];
        [records addObject:[NSDictionary dictionaryWithObjectsAndKeys:track, @"track",
            [saved isKindOfClass:[NSDate class]] ? saved : [NSDate distantPast], @"saved", nil]];
    }
    [records sortUsingDescriptors:[NSArray arrayWithObject:[NSSortDescriptor sortDescriptorWithKey:@"saved" ascending:NO]]];
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSDictionary *info in records) [tracks addObject:[info objectForKey:@"track"]];
    if (outError) *outError = error;
    return tracks;
}

NSArray *OTStoredPlaylists(NSError **outError) {
    NSError *error = nil;
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:OTPlaylistRoot() error:&error];
    if ([error.domain isEqual:NSCocoaErrorDomain] &&
        (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError)) error = nil;
    NSMutableArray *records = [NSMutableArray array];
    for (NSString *name in names) {
        long long playlistID = name.longLongValue;
        if (playlistID <= 0 || ![name isEqual:OTPlaylistPath(playlistID).lastPathComponent]) continue;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:OTPlaylistPath(playlistID)];
        NSArray *ids = [info objectForKey:@"tracks"];
        NSString *title = [info objectForKey:@"title"];
        if (![ids isKindOfClass:[NSArray class]] || ![title isKindOfClass:[NSString class]] ||
            ids.count > OT_PLAYLIST_MAX_ENTRIES || ![[info objectForKey:@"id"] isEqual:[NSNumber numberWithLongLong:playlistID]]) continue;
        OTPlaylist *playlist = [[[OTPlaylist alloc] init] autorelease];
        playlist.playlistID = playlistID;
        playlist.localPlaylist = YES;
        playlist.title = title;
        playlist.user = [[[OTUser alloc] init] autorelease];
        id artist = [info objectForKey:@"artist"];
        playlist.user.username = [artist isKindOfClass:[NSString class]] ? artist : @"";
        id total = [info objectForKey:@"total"];
        playlist.trackCount = [total isKindOfClass:[NSNumber class]] ? [total integerValue] : (NSInteger)ids.count;
        NSMutableArray *tracks = [NSMutableArray array];
        NSMutableDictionary *cached = [NSMutableDictionary dictionary];
        for (id key in ids) {
            if (![key isKindOfClass:[NSNumber class]]) continue;
            OTTrack *track = [cached objectForKey:key];
            if (!track) {
                track = OTLocalTrack([key longLongValue]);
                if (track) [cached setObject:track forKey:key];
            }
            if (!track) continue;
            playlist.duration += track.duration;
            [tracks addObject:track];
        }
        playlist.tracks = tracks;
        id saved = [info objectForKey:@"saved"];
        [records addObject:[NSDictionary dictionaryWithObjectsAndKeys:playlist, @"playlist",
            [saved isKindOfClass:[NSDate class]] ? saved : [NSDate distantPast], @"saved", nil]];
    }
    [records sortUsingDescriptors:[NSArray arrayWithObject:[NSSortDescriptor sortDescriptorWithKey:@"saved" ascending:NO]]];
    NSMutableArray *playlists = [NSMutableArray array];
    for (NSDictionary *record in records) [playlists addObject:[record objectForKey:@"playlist"]];
    if (outError) *outError = error;
    return playlists;
}

NSError *OTStoreRecord(NSDictionary *record, NSString *path) {
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:record
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    if (!data || ![data writeToFile:path options:NSDataWritingAtomic error:&error])
        return error ?: OTDownloadErrorWithCode(@"Could not save download.", OTDownloadErrorStorage);
    return nil;
}

NSError *OTStorePlaylist(OTPlaylist *playlist, NSArray *ids, NSUInteger total) {
    if (!ids.count) return nil;
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:OTPlaylistRoot()
        withIntermediateDirectories:YES attributes:nil error:&error])
        return error ?: OTDownloadErrorWithCode(@"Could not save download.", OTDownloadErrorStorage);
    NSDictionary *record = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithLongLong:playlist.playlistID], @"id", playlist.title ?: @"", @"title",
        playlist.user.username ?: @"", @"artist", [NSNumber numberWithUnsignedInteger:total], @"total",
        ids, @"tracks", [NSDate date], @"saved", nil];
    return OTStoreRecord(record, OTPlaylistPath(playlist.playlistID));
}
