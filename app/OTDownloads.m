#import "OTDownloads.h"
#import <UIKit/UIKit.h>
#import "OTAPIClient.h"
#import "OTLocalization.h"
#import "OTSettings.h"
#import "OTDownloadStore.h"
#import "OTDownloadTransfer.h"
#import <dispatch/dispatch.h>
#include "ot_download.h"
#include "ot_playlist.h"

NSString *const OTDownloadsDidChangeNotification = @"OTDownloadsDidChangeNotification";
NSString *const OTDownloadStatusDidChangeNotification = @"OTDownloadStatusDidChangeNotification";

/* only one transfer owns the staging directory, even if its sheet has closed */
static BOOL saving;
static BOOL removing;
static long long savingPlaylist;
static NSUInteger playlistProcessed;
static NSUInteger playlistTotal;

static NSString *const OTLastDownloadKey = @"OTLastDownloadResult";

/* Offline transfers must survive screen lock and backgrounding. A single
   background task is kept alive for the whole job and renewed after every
   completed track, so long playlists do not hit the per-task time limit. */
static UIBackgroundTaskIdentifier otDownloadBackgroundTask;
static BOOL otDownloadBackgroundActive;
static BOOL otDownloadBackgroundExpired = NO;

static dispatch_queue_t OTDownloadQueue(void) {
    static dispatch_once_t once;
    static dispatch_queue_t queue;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("ru.checklist2012.chistocloud.downloads", NULL);
    });
    return queue;
}

static void OTEndDownloadBackground(void) {
    if (!otDownloadBackgroundActive) return;
    UIBackgroundTaskIdentifier task = otDownloadBackgroundTask;
    otDownloadBackgroundActive = NO;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}

static void OTBeginDownloadBackground(void) {
    if (otDownloadBackgroundActive) return;
    otDownloadBackgroundExpired = NO;
    UIBackgroundTaskIdentifier task = [[UIApplication sharedApplication]
        beginBackgroundTaskWithExpirationHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            otDownloadBackgroundExpired = YES;
            OTEndDownloadBackground();
        });
    }];
    if (task != UIBackgroundTaskInvalid) {
        otDownloadBackgroundTask = task;
        otDownloadBackgroundActive = YES;
    }
}

#define OT_DISPATCH_DOWNLOAD(block) dispatch_async(OTDownloadQueue(), block)

static void OTRecordDownloadResult(NSError *error) {
    // When saving a playlist, retain the last failed item, not the next success.
    if (!error && savingPlaylist) return;
    NSString *message = error ? OTDownloadErrorMessage(error) : OTL(@"Download completed.");
    [[NSUserDefaults standardUserDefaults] setObject:message forKey:OTLastDownloadKey];
}

static void OTNotifyDownloadStatus(void) {
    [[NSNotificationCenter defaultCenter] postNotificationName:OTDownloadStatusDidChangeNotification object:nil];
}

static void OTSetSaving(BOOL value) {
    saving = value;
    OTNotifyDownloadStatus();
}

@interface OTDownloads ()
+ (void)saveOneTrack:(OTTrack *)track completion:(void (^)(NSError *))completion;
@end

@implementation OTDownloads

+ (NSString *)lastDownloadResult {
    return [[NSUserDefaults standardUserDefaults] stringForKey:OTLastDownloadKey] ?: OTL(@"No download result yet.");
}

+ (BOOL)isSaving { return saving || removing || savingPlaylist != 0; }
+ (long long)savingPlaylistID { return savingPlaylist; }
+ (NSUInteger)playlistProcessed { return playlistProcessed; }
+ (NSUInteger)playlistTotal { return playlistTotal; }

+ (BOOL)canSaveTrack:(OTTrack *)track {
    /* No client-side download permission gate; the server enforces access. */
    return track.trackID > 0;
}

+ (NSURL *)fileForTrackID:(long long)trackID {
    return OTStoredAudioFile(trackID);
}

+ (void)loadTracks:(void (^)(NSArray *, NSError *))completion {
    if (!completion) return;
    OT_DISPATCH_DOWNLOAD(^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSError *error = nil;
        NSArray *tracks = OTStoredTracks(&error);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(tracks, error); });
        [pool drain];
    });
}

+ (void)saveTrack:(OTTrack *)track completion:(void (^)(NSError *))completion {
    if (!completion) return;
    if ([self isSaving]) {
        completion(OTDownloadError(@"A download is already running."));
        return;
    }
    OTBeginDownloadBackground();
    [self saveOneTrack:track completion:^(NSError *error) {
        OTEndDownloadBackground();
        completion(error);
    }];
}

+ (void)saveOneTrack:(OTTrack *)track completion:(void (^)(NSError *))completion {
    if (!completion) return;
    if ([self fileForTrackID:track.trackID]) {
        OTRecordDownloadResult(nil);
        completion(nil);
        return;
    }
    if (![self canSaveTrack:track]) {
        NSError *error = OTDownloadDiagnosticError(@"Download unavailable.", OTDownloadErrorUnavailable, @"metadata M1");
        OTRecordDownloadResult(error);
        completion(error);
        return;
    }
    if (saving) {
        completion(OTDownloadError(@"A download is already running."));
        return;
    }
    OTSetSaving(YES);
    NSString *instance = [[OTSettings sharedSettings] soundcloakInstance];
    int32_t generation = [[OTSettings sharedSettings] soundcloakGeneration];
    [[OTAPIClient sharedClient] fetchDownloadForTrack:track completion:^(NSURL *url, OTTrack *metadata, NSError *failure) {
        BOOL changed = generation != [[OTSettings sharedSettings] soundcloakGeneration] ||
            ![instance isEqualToString:[[OTSettings sharedSettings] soundcloakInstance]];
        if (failure || !url || !metadata || changed) {
            OTSetSaving(NO);
            NSError *error = changed ? OTDownloadDiagnosticError(@"Soundcloak instance changed.", OTDownloadErrorTransport, @"metadata M7") :
                (failure ?: OTDownloadDiagnosticError(@"Download failed.", OTDownloadErrorUnavailable, @"metadata M7"));
            OTRecordDownloadResult(error);
            completion(error);
            return;
        }
        /* Renew the background lease before each file transfer. */
        OTEndDownloadBackground();
        OTBeginDownloadBackground();
        NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithLongLong:metadata.trackID], @"id", metadata.title ?: track.title ?: @"", @"title",
            [NSNumber numberWithLongLong:metadata.user.userID ?: track.user.userID], @"user",
            metadata.user.username ?: track.user.username ?: @"", @"artist",
            [NSNumber numberWithDouble:metadata.fullDuration ?: metadata.duration], @"duration",
            metadata.license ?: @"", @"license", metadata.permalinkURLString ?: @"", @"permalink", nil];
        OT_DISPATCH_DOWNLOAD(^{
            NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
            NSError *error = OTDownloadTransfer(url, [NSURL URLWithString:instance], info, generation);
            dispatch_async(dispatch_get_main_queue(), ^{
                OTSetSaving(NO);
                OTRecordDownloadResult(error);
                if (!error && !savingPlaylist)
                    [[NSNotificationCenter defaultCenter] postNotificationName:OTDownloadsDidChangeNotification object:nil];
                completion(error);
            });
            [pool drain];
        });
    }];
}

+ (void)loadPlaylists:(void (^)(NSArray *, NSError *))completion {
    if (!completion) return;
    OT_DISPATCH_DOWNLOAD(^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSError *error = nil;
        NSArray *playlists = OTStoredPlaylists(&error);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(playlists, error); });
        [pool drain];
    });
}

+ (void)finishPlaylistDownload:(OTPlaylist *)playlist saved:(NSArray *)ids total:(NSUInteger)total
                        error:(NSError *)error completion:(void (^)(NSUInteger, NSUInteger, NSError *))completion {
    OT_DISPATCH_DOWNLOAD(^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSError *failure = OTStorePlaylist(playlist, ids, total) ?: error;
        dispatch_async(dispatch_get_main_queue(), ^{
            savingPlaylist = 0;
            if (failure || ids.count == total) OTRecordDownloadResult(failure);
            else if (![[NSUserDefaults standardUserDefaults] objectForKey:OTLastDownloadKey])
                OTRecordDownloadResult(OTDownloadError(@"Some tracks could not be downloaded."));
            playlistProcessed = playlistTotal = 0;
            OTEndDownloadBackground();
            OTNotifyDownloadStatus();
            [[NSNotificationCenter defaultCenter] postNotificationName:OTDownloadsDidChangeNotification object:nil];
            completion(ids.count, total, failure);
        });
        [pool drain];
    });
}

+ (void)savePlaylistStep:(OTPlaylist *)playlist tracks:(NSArray *)tracks index:(NSUInteger)index
                   saved:(NSMutableArray *)ids total:(NSUInteger)total instance:(NSString *)instance
              completion:(void (^)(NSUInteger, NSUInteger, NSError *))completion {
    if (![instance isEqualToString:[[OTSettings sharedSettings] soundcloakInstance]]) {
        [self finishPlaylistDownload:playlist saved:ids total:total
            error:OTDownloadError(@"Soundcloak instance changed.") completion:completion];
        return;
    }
    if (index >= tracks.count || otDownloadBackgroundExpired) {
        NSError *expired = otDownloadBackgroundExpired ?
            OTDownloadError(@"Background download time expired. Reopen the app to continue.") : nil;
        [self finishPlaylistDownload:playlist saved:ids total:total error:expired completion:completion];
        return;
    }
    OTTrack *track = [tracks objectAtIndex:index];
    [self saveOneTrack:track completion:^(NSError *error) {
        if (!error) [ids addObject:[NSNumber numberWithLongLong:track.trackID]];
        playlistProcessed = index + 1;
        OTNotifyDownloadStatus();
        NSInteger status = [[error.userInfo objectForKey:OTAPIHTTPStatusKey] integerValue];
        BOOL stop = error && ([error.domain isEqualToString:@"OTHTTPErrorDomain"] ||
            [error.domain isEqualToString:NSURLErrorDomain] ||
            ([error.domain isEqualToString:OTDownloadErrorDomain] &&
                (error.code == OTDownloadErrorTransport || error.code == OTDownloadErrorStorage)) ||
            [error.domain isEqualToString:NSCocoaErrorDomain] || status == 429 || status >= 500);
        if (stop) {
            [self finishPlaylistDownload:playlist saved:ids total:total error:error completion:completion];
            return;
        }
        /* Already-downloaded entries can complete synchronously. Yield so a
           500-track playlist never recurses on the main-thread stack. */
        dispatch_async(dispatch_get_main_queue(), ^{
            [self savePlaylistStep:playlist tracks:tracks index:index + 1 saved:ids
                              total:total instance:instance completion:completion];
        });
    }];
}

+ (void)savePlaylist:(OTPlaylist *)playlist completion:(void (^)(NSUInteger, NSUInteger, NSError *))completion {
    if (!completion) return;
    NSUInteger total = ot_playlist_expected_total(playlist.tracks.count, playlist.trackCount);
    if ([self isSaving] || playlist.playlistID <= 0 || !playlist.tracks.count || playlist.tracks.count > OT_PLAYLIST_MAX_ENTRIES) {
        completion(0, total, OTDownloadError([self isSaving] ? @"A download is already running." : @"Download unavailable."));
        return;
    }
    OTBeginDownloadBackground();
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:OTLastDownloadKey];
    savingPlaylist = playlist.playlistID;
    playlistProcessed = 0;
    playlistTotal = playlist.tracks.count;
    OTNotifyDownloadStatus();
    [self savePlaylistStep:playlist tracks:[NSArray arrayWithArray:playlist.tracks] index:0
                      saved:[NSMutableArray array] total:total
                   instance:[[OTSettings sharedSettings] soundcloakInstance] completion:completion];
}

+ (void)removePlaylist:(OTPlaylist *)playlist completion:(void (^)(NSError *))completion {
    if (!completion) return;
    if (playlist.playlistID <= 0 || [self isSaving]) {
        completion(OTDownloadError(@"Could not remove download."));
        return;
    }
    removing = YES;
    OTNotifyDownloadStatus();
    NSString *path = OTPlaylistPath(playlist.playlistID);
    OT_DISPATCH_DOWNLOAD(^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSError *error = nil;
        [[NSFileManager defaultManager] removeItemAtPath:path error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            removing = NO;
            OTNotifyDownloadStatus();
            if (!error) [[NSNotificationCenter defaultCenter] postNotificationName:OTDownloadsDidChangeNotification object:nil];
            completion(error);
        });
        [pool drain];
    });
}

+ (void)removeTrack:(OTTrack *)track completion:(void (^)(NSError *))completion {
    if (!completion) return;
    if ([self isSaving] || track.trackID <= 0) {
        completion(OTDownloadError([self isSaving] ? @"A download is already running." : @"Could not remove download."));
        return;
    }
    removing = YES;
    OTNotifyDownloadStatus();
    NSString *directory = OTDownloadDirectory(track.trackID);
    OT_DISPATCH_DOWNLOAD(^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSError *error = nil;
        BOOL removed = [[NSFileManager defaultManager] removeItemAtPath:directory error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            removing = NO;
            OTNotifyDownloadStatus();
            if (removed) [[NSNotificationCenter defaultCenter] postNotificationName:OTDownloadsDidChangeNotification object:nil];
            completion(error);
        });
        [pool drain];
    });
}

@end
