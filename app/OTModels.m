#import "OTModels.h"

@implementation OTUser
@synthesize followedByAccount = _followedByAccount;

@synthesize userID = _userID;
@synthesize urn = _urn;
@synthesize username = _username;
@synthesize fullName = _fullName;
@synthesize city = _city;
@synthesize countryCode = _countryCode;
@synthesize permalinkURLString = _permalinkURLString;
@synthesize descriptionText = _descriptionText;
@synthesize followersCount = _followersCount;
@synthesize followingsCount = _followingsCount;
@synthesize trackCount = _trackCount;
@synthesize playlistCount = _playlistCount;
@synthesize verified = _verified;

- (void)dealloc {
    [_urn release];
    [_username release];
    [_fullName release];
    [_city release];
    [_countryCode release];
    [_permalinkURLString release];
    [_descriptionText release];
    [super dealloc];
}

@end

@implementation OTTrack
@synthesize likedByAccount = _likedByAccount;

@synthesize albumID = _albumID;
@synthesize privateTrack = _privateTrack;
@synthesize reposted = _reposted;

@synthesize trackID = _trackID;
@synthesize urn = _urn;
@synthesize title = _title;
@synthesize user = _user;
@synthesize secretToken = _secretToken;
@synthesize duration = _duration;
@synthesize fullDuration = _fullDuration;
@synthesize playbackCount = _playbackCount;
@synthesize likesCount = _likesCount;
@synthesize repostCount = _repostCount;
@synthesize descriptionText = _descriptionText;
@synthesize genre = _genre;
@synthesize tagList = _tagList;
@synthesize license = _license;
@synthesize createdAt = _createdAt;
@synthesize permalinkURLString = _permalinkURLString;
@synthesize streamable = _streamable;
@synthesize downloadURLString = _downloadURLString;
@synthesize policy = _policy;

- (void)dealloc {
    [_urn release];
    [_title release];
    [_user release];
    [_secretToken release];
    [_downloadURLString release];
    [_descriptionText release];
    [_genre release];
    [_tagList release];
    [_license release];
    [_createdAt release];
    [_permalinkURLString release];
    [_policy release];
    [super dealloc];
}

@end

@implementation OTPlaylist

@synthesize playlistID = _playlistID;
@synthesize localPlaylist = _localPlaylist;
@synthesize urn = _urn;
@synthesize title = _title;
@synthesize user = _user;
@synthesize descriptionText = _descriptionText;
@synthesize genre = _genre;
@synthesize createdAt = _createdAt;
@synthesize permalinkURLString = _permalinkURLString;
@synthesize duration = _duration;
@synthesize trackCount = _trackCount;
@synthesize likesCount = _likesCount;
@synthesize repostCount = _repostCount;
@synthesize album = _album;
@synthesize streamable = _streamable;
@synthesize tracks = _tracks;

- (void)dealloc {
    [_urn release];
    [_title release];
    [_user release];
    [_descriptionText release];
    [_genre release];
    [_createdAt release];
    [_permalinkURLString release];
    [_tracks release];
    [super dealloc];
}

@end

@implementation OTFeedItem

@synthesize kind = _kind;
@synthesize track = _track;
@synthesize playlist = _playlist;
@synthesize actor = _actor;
@synthesize createdAt = _createdAt;
@synthesize caption = _caption;
@synthesize urn = _urn;

- (void)dealloc {
    [_kind release];
    [_track release];
    [_playlist release];
    [_actor release];
    [_createdAt release];
    [_caption release];
    [_urn release];
    [super dealloc];
}

@end

@implementation OTStream
@synthesize preview = _preview;
@synthesize progressive = _progressive;

@synthesize URLString = _URLString;
@synthesize preset = _preset;
@synthesize mimeType = _mimeType;
@synthesize duration = _duration;

- (void)dealloc {
    [_URLString release];
    [_preset release];
    [_mimeType release];
    [super dealloc];
}

@end
