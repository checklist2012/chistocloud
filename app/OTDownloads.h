#import <Foundation/Foundation.h>

@class OTTrack;
@class OTPlaylist;

extern NSString *const OTDownloadsDidChangeNotification;
extern NSString *const OTDownloadStatusDidChangeNotification;

@interface OTDownloads : NSObject
+ (BOOL)isSaving;
+ (NSString *)lastDownloadResult;
+ (long long)savingPlaylistID;
+ (NSUInteger)playlistProcessed;
+ (NSUInteger)playlistTotal;
+ (BOOL)canSaveTrack:(OTTrack *)track;
+ (NSURL *)fileForTrackID:(long long)trackID;
+ (void)loadTracks:(void (^)(NSArray *, NSError *))completion;
+ (void)saveTrack:(OTTrack *)track completion:(void (^)(NSError *))completion;
+ (void)loadPlaylists:(void (^)(NSArray *, NSError *))completion;
+ (void)savePlaylist:(OTPlaylist *)playlist
          completion:(void (^)(NSUInteger saved, NSUInteger total, NSError *error))completion;
+ (void)removePlaylist:(OTPlaylist *)playlist completion:(void (^)(NSError *))completion;
+ (void)removeTrack:(OTTrack *)track completion:(void (^)(NSError *))completion;
@end
