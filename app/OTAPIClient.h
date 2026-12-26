#ifndef CHISTOCLOUD_API_CLIENT_H
#define CHISTOCLOUD_API_CLIENT_H

#import <Foundation/Foundation.h>
#import "OTModels.h"
#include "ot_collection.h"

extern NSString * const OTAPIErrorDomain;

/* error codes for OTAPIErrorDomain; transport failures keep their OTHTTPErrorDomain error */
typedef enum {
    OTAPIErrorHTTPStatus = 1,
    OTAPIErrorUnauthorized = 2,
    OTAPIErrorMalformedResponse = 3,
    OTAPIErrorNotAuthorized = 4,
    OTAPIErrorInvalidArgument = 5,
    OTAPIErrorStreamUnavailable = 6,
    OTAPIErrorSnippetOnly = 7,
    OTAPIErrorSuperseded = 8
} OTAPIErrorCode;

/* the http status attached to OTAPIErrorHTTPStatus and OTAPIErrorUnauthorized */
extern NSString * const OTAPIHTTPStatusKey;

/* the public api-v2 endpoints and the private calls that use the oauth token. every completion runs on the main thread */
@interface OTAPIClient : NSObject
@property (nonatomic, readonly, copy) NSString *accessToken;
@property (nonatomic, readonly, getter=isAuthorized) BOOL authorized;
+ (OTAPIClient *)sharedClient;
/* A view owns its playlist client; its workers cannot block playback or search. */
- (id)initForPlaylist;
- (void)cancelPlaylistRequests;
+ (OTAPIClient *)searchClient;
- (void)cancelSearchRequests;

/* public and account reads */
- (void)fetchAlbumsForUserID:(long long)userID completion:(void (^)(NSArray *, NSString *, NSError *))completion;
- (void)fetchLibrarySection:(ot_library_section)section userID:(long long)userID href:(NSString *)href
                 completion:(void (^)(NSArray *, NSString *, NSError *))completion;
- (void)fetchSystemPlaylist:(NSString *)urn completion:(void (^)(NSArray *, NSError *))completion;
- (void)fetchListeningHistory:(void (^)(NSArray *tracks, NSError *error))completion;
- (void)fetchHomeForUserID:(long long)userID completion:(void (^)(NSArray *tracks, NSError *error))completion;
- (void)fetchFeedPageAtHref:(NSString *)href
                 completion:(void (^)(NSArray *items, NSString *nextHref, NSError *error))completion;
/* follows an opaque api-v2 next_href page; returns tracks, users, playlists or feed items */
- (void)fetchItemsPageAtHref:(NSString *)href
                  completion:(void (^)(NSArray *items, NSString *nextHref, NSError *error))completion;
- (void)fetchDownloadForTrack:(OTTrack *)track
                   completion:(void (^)(NSURL *url, OTTrack *metadata, NSError *error))completion;
- (void)fetchTrackWithID:(long long)trackID
              completion:(void (^)(OTTrack *track, NSError *error))completion;
- (void)fetchPlaylistWithID:(long long)playlistID
                 completion:(void (^)(OTPlaylist *playlist, NSError *error))completion;
- (void)fetchPlaylistWithID:(long long)playlistID
                   progress:(void (^)(OTPlaylist *playlist))progress
                 completion:(void (^)(OTPlaylist *playlist, NSError *error))completion;
- (void)fetchUserWithID:(long long)userID
             completion:(void (^)(OTUser *user, NSError *error))completion;
- (void)fetchMeWithCompletion:(void (^)(OTUser *user, NSError *error))completion;
- (void)resolveURLString:(NSString *)URLString
              completion:(void (^)(id object, NSError *error))completion;

/* pages of items; callers keep the returned nextHref for the next request */
- (void)searchTracks:(NSString *)query
               offset:(NSUInteger)offset
           completion:(void (^)(NSArray *tracks, NSString *nextHref, NSError *error))completion;
- (void)searchUsers:(NSString *)query
             offset:(NSUInteger)offset
         completion:(void (^)(NSArray *users, NSString *nextHref, NSError *error))completion;
- (void)searchPlaylists:(NSString *)query
                 offset:(NSUInteger)offset
             completion:(void (^)(NSArray *playlists, NSString *nextHref, NSError *error))completion;
- (void)fetchUserTracks:(long long)userID
                 offset:(NSUInteger)offset
             completion:(void (^)(NSArray *tracks, NSString *nextHref, NSError *error))completion;
- (void)fetchUserPlaylists:(long long)userID
                    offset:(NSUInteger)offset
                completion:(void (^)(NSArray *playlists, NSString *nextHref, NSError *error))completion;
- (void)fetchUserLikes:(long long)userID
                offset:(NSUInteger)offset
            completion:(void (^)(NSArray *tracks, NSString *nextHref, NSError *error))completion;
- (void)fetchUserFollowers:(long long)userID
                    offset:(NSUInteger)offset
                completion:(void (^)(NSArray *users, NSString *nextHref, NSError *error))completion;
- (void)fetchUserFollowings:(long long)userID
                     offset:(NSUInteger)offset
                 completion:(void (^)(NSArray *users, NSString *nextHref, NSError *error))completion;
- (void)fetchUserTopTracks:(long long)userID
                completion:(void (^)(NSArray *tracks, NSError *error))completion;
- (void)fetchEditableTrack:(OTTrack *)track completion:(void (^)(NSDictionary *metadata, NSError *error))completion;
- (void)updateTrack:(OTTrack *)track metadata:(NSDictionary *)metadata completion:(void (^)(NSError *error))completion;
- (void)fetchStationForTrackID:(long long)trackID completion:(void (^)(NSArray *tracks, NSError *error))completion;
/* a zero playlist id creates a playlist containing the track */
- (void)addTrackID:(long long)trackID toPlaylistID:(long long)playlistID
          newTitle:(NSString *)title isPublic:(BOOL)isPublic completion:(void (^)(NSError *error))completion;
- (void)fetchStreamForTrack:(OTTrack *)track
                 completion:(void (^)(OTStream *stream, NSError *error))completion;

/* private writes; a missing token returns an error without a request */
- (void)setTrackLiked:(BOOL)liked
             trackID:(long long)trackID
          completion:(void (^)(NSError *error))completion;
- (void)setPlaylistLiked:(BOOL)liked
              playlistID:(long long)playlistID
              completion:(void (^)(NSError *error))completion;
- (void)setUserFollowed:(BOOL)followed
                 userID:(long long)userID
             completion:(void (^)(NSError *error))completion;
- (void)setTrackReposted:(BOOL)reposted
                 trackID:(long long)trackID
              completion:(void (^)(NSError *error))completion;
@end

#endif /* CHISTOCLOUD_API_CLIENT_H */
