#ifndef CHISTOCLOUD_MODELS_H
#define CHISTOCLOUD_MODELS_H

#import <Foundation/Foundation.h>

/* value objects for the soundcloud responses; parsing and validation live in OTAPIClient */
@interface OTUser : NSObject
@property (nonatomic, assign) long long followedByAccount;
@property (nonatomic, assign) long long userID;
@property (nonatomic, copy) NSString *urn;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *fullName;
@property (nonatomic, copy) NSString *city;
@property (nonatomic, copy) NSString *countryCode;
@property (nonatomic, copy) NSString *permalinkURLString;
@property (nonatomic, copy) NSString *descriptionText;
@property (nonatomic, assign) NSInteger followersCount;
@property (nonatomic, assign) NSInteger followingsCount;
@property (nonatomic, assign) NSInteger trackCount;
@property (nonatomic, assign) NSInteger playlistCount;
@property (nonatomic, assign, getter=isVerified) BOOL verified;
@end

@interface OTTrack : NSObject
@property (nonatomic, assign) long long likedByAccount;
@property (nonatomic, assign) long long albumID;
@property (nonatomic, assign) BOOL privateTrack;
@property (nonatomic, assign) BOOL reposted;
@property (nonatomic, assign) long long trackID;
@property (nonatomic, copy) NSString *urn;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) OTUser *user;
@property (nonatomic, copy) NSString *secretToken;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) NSTimeInterval fullDuration;
@property (nonatomic, assign) NSInteger playbackCount;
@property (nonatomic, assign) NSInteger likesCount;
@property (nonatomic, assign) NSInteger repostCount;
@property (nonatomic, copy) NSString *descriptionText;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *tagList;
@property (nonatomic, copy) NSString *license;
@property (nonatomic, copy) NSString *createdAt;
@property (nonatomic, copy) NSString *permalinkURLString;
@property (nonatomic, assign, getter=isStreamable) BOOL streamable;
@property (nonatomic, copy) NSString *downloadURLString;
@property (nonatomic, copy) NSString *policy;
@end

@interface OTPlaylist : NSObject
@property (nonatomic, assign) long long playlistID;
@property (nonatomic, assign) BOOL localPlaylist;
@property (nonatomic, copy) NSString *urn;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, retain) OTUser *user;
@property (nonatomic, copy) NSString *descriptionText;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *createdAt;
@property (nonatomic, copy) NSString *permalinkURLString;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) NSInteger trackCount;
@property (nonatomic, assign) NSInteger likesCount;
@property (nonatomic, assign) NSInteger repostCount;
@property (nonatomic, assign, getter=isAlbum) BOOL album;
@property (nonatomic, assign, getter=isStreamable) BOOL streamable;
@property (nonatomic, retain) NSArray *tracks;
@end

@interface OTFeedItem : NSObject
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, retain) OTTrack *track;
@property (nonatomic, retain) OTPlaylist *playlist;
@property (nonatomic, retain) OTUser *actor;
@property (nonatomic, copy) NSString *createdAt;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, copy) NSString *urn;
@end

@interface OTStream : NSObject
@property (nonatomic, assign) BOOL preview;
@property (nonatomic, assign) BOOL progressive;
@property (nonatomic, copy) NSString *URLString;
@property (nonatomic, copy) NSString *preset;
@property (nonatomic, copy) NSString *mimeType;
@property (nonatomic, assign) NSTimeInterval duration;
@end

#endif /* CHISTOCLOUD_MODELS_H */
