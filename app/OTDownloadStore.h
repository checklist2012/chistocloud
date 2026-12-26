#import <Foundation/Foundation.h>

@class OTTrack;
@class OTPlaylist;

extern NSString *const OTDownloadErrorDomain;
typedef enum { OTDownloadErrorUnavailable = 1, OTDownloadErrorTransport = 2,
               OTDownloadErrorStorage = 3 } OTDownloadErrorCode;

NSError *OTDownloadError(NSString *message);
NSError *OTDownloadDiagnosticError(NSString *message, NSInteger code, NSString *diagnostic);
NSString *OTDownloadErrorMessage(NSError *error);
NSError *OTDownloadErrorWithCode(NSString *message, NSInteger code);
NSString *OTDownloadRoot(void);
NSString *OTDownloadDirectory(long long trackID);
NSString *OTPlaylistPath(long long playlistID);
NSURL *OTStoredAudioFile(long long trackID);
NSArray *OTStoredTracks(NSError **error);
NSArray *OTStoredPlaylists(NSError **error);
NSError *OTStorePlaylist(OTPlaylist *playlist, NSArray *ids, NSUInteger total);
NSError *OTStoreRecord(NSDictionary *record, NSString *path);
