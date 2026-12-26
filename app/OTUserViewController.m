#import "OTRootScreen.h"
#import "OTUserViewController.h"
#import "OTCompat.h"
#import "OTAPIClient.h"
#import "OTDetail.h"
#import "OTFormat.h"
#import "OTLocalization.h"
#import "OTPlayer.h"
#import "OTPlaylistCell.h"
#import "OTPlaylistViewController.h"
#import "OTSession.h"
#import "OTTheme.h"
#import "OTTrackCell.h"
#import "OTUserListViewController.h"
#include <math.h>

typedef enum {
    OTUserTabTracks = 0,
    OTUserTabPlaylists = 1,
    OTUserTabLikes = 2
} OTUserTabKind;

@interface OTDetailUserTab : NSObject
@property (nonatomic, retain) NSMutableArray *items;
@property (nonatomic, copy) NSString *nextHref;
@property (nonatomic, retain) NSError *error;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL loaded;
@end

@implementation OTDetailUserTab

@synthesize items = _items;
@synthesize nextHref = _nextHref;
@synthesize error = _error;
@synthesize generation = _generation;
@synthesize loading = _loading;
@synthesize loaded = _loaded;

- (id)init {
    self = [super init];
    if (!self) return nil;
    _items = [[NSMutableArray alloc] init];
    return self;
}

- (void)dealloc {
    [_items release];
    [_nextHref release];
    [_error release];
    [super dealloc];
}

@end

static UIFont *OTUserNameFont(void) { return OTFont(OTIsPad() ? 20.0f : 18.0f, YES); }
static UIFont *OTUserFullNameFont(void) { return OTFont(OTIsPad() ? 15.0f : 14.0f, NO); }
static UIFont *OTUserCityFont(void) { return OTFont(OTIsPad() ? 13.0f : 12.0f, NO); }
static UIFont *OTUserDescriptionFont(void) { return OTFont(OTIsPad() ? 15.0f : 14.0f, NO); }
static CGFloat OTUserStatsHeight(void) { return OTIsPad() ? 46.0f : 42.0f; }
static CGFloat OTUserSegmentHeight(void) { return OTIsPad() ? 32.0f : 29.0f; }

static NSArray *OTUserItemsOfClass(NSArray *items, Class itemClass) {
    NSMutableArray *filtered = [NSMutableArray array];
    if (![items isKindOfClass:[NSArray class]]) return filtered;
    for (id value in items) {
        if ([value isKindOfClass:itemClass]) [filtered addObject:value];
    }
    return filtered;
}

@interface OTUserViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation OTUserViewController {
    UITableView *_table;
    UIView *_header;
    UILabel *_usernameLabel;
    UILabel *_fullNameLabel;
    UILabel *_cityLabel;
    OTDetailStatButton *_followersButton;
    OTDetailStatButton *_followingsButton;
    OTDetailStatButton *_tracksStatButton;
    OTDetailStatButton *_playlistsStatButton;
    UILabel *_descriptionLabel;
    OTDetailPrimaryButton *_followButton;
    UIButton *_profileRetryButton;
    UISegmentedControl *_segments;
    NSArray *_tabs;
    NSUInteger _selectedTab;
    NSUInteger _queueGeneration;
    NSUInteger _queueTab;
    OTDetailFooterView *_footer;
    BOOL _profileLoaded;
    BOOL _profileLoading;
    NSError *_profileError;
    NSUInteger _profileGeneration;
    NSUInteger _sessionGeneration;
    NSUInteger _userGeneration;
    BOOL _lastSignedIn;
    long long _lastUserID;
    BOOL _following;
    BOOL _followInFlight;
    NSInteger _localFollowersCount;
    CGFloat _lastTableWidth;
}

@synthesize user = _user;

- (id)initWithUser:(OTUser *)user {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _user = [user retain];
    _tabs = [[NSArray alloc] initWithObjects:
             [[[OTDetailUserTab alloc] init] autorelease],
             [[[OTDetailUserTab alloc] init] autorelease],
             [[[OTDetailUserTab alloc] init] autorelease], nil];
    _selectedTab = OTUserTabTracks;
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _table.dataSource = nil;
    _table.delegate = nil;
    [_user release];
    [_table release];
    [_header release];
    [_usernameLabel release];
    [_fullNameLabel release];
    [_cityLabel release];
    [_followersButton release];
    [_followingsButton release];
    [_tracksStatButton release];
    [_playlistsStatButton release];
    [_descriptionLabel release];
    [_followButton release];
    [_profileRetryButton release];
    [_segments release];
    [_tabs release];
    [_footer release];
    [_profileError release];
    [super dealloc];
}

- (void)setUser:(OTUser *)user {
    if (_user == user) return;
    [_user release];
    _user = [user retain];
    if (self.isViewLoaded) [self loadUserData];
}

- (void)loadQueuePage:(NSNotification *)note {
    if (![[OTPlayer sharedPlayer] needsPageForQueue:_queueGeneration]) return;
    OTDetailUserTab *tab = [self tabAtIndex:_queueTab];
    if (tab.nextHref && !tab.error && !tab.loading) [self loadTabPage:_queueTab];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(loadQueuePage:)
        name:OTPlayerDidChangeNotification object:nil];
    self.title = OTL(@"Profile");
    self.view.backgroundColor = OTColorBackground();
    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    OTStyleTable(_table);
    [self.view addSubview:_table];
    [self buildHeader];
    _table.tableHeaderView = _header;
    _footer = [[OTDetailFooterView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, _table.bounds.size.width,
                                                                   [OTDetailFooterView preferredHeight])];
    self.navigationItem.rightBarButtonItem = OTRootScreenRefreshItem(self, @selector(refreshTapped:));
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionChanged:)
                                                 name:OTSessionDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
                                                 name:OTLanguageDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    OTSession *session = [OTSession sharedSession];
    _lastSignedIn = session.isSignedIn;
    _lastUserID = session.user ? session.user.userID : 0;
    [self loadUserData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = OTSafeAreaInsetsForView(self.view);
    CGFloat available = MAX(0.0f, bounds.size.width - safe.left - safe.right);
    CGFloat width = OTDetailReadableWidth(available);
    _table.frame = CGRectMake(safe.left + floorf((available - width) / 2.0f), 0.0f, width, bounds.size.height);
    if (fabsf((float)(width - _lastTableWidth)) > 0.5f) {
        _lastTableWidth = width;
        [self recalcHeader];
        [self reloadTable];
    } else if (_table.tableFooterView == _footer) {
        CGRect frame = _footer.frame;
        frame.size.width = width;
        _footer.frame = frame;
    }
}

- (void)buildHeader {
    _header = [[UIView alloc] initWithFrame:CGRectZero];
    _header.backgroundColor = [UIColor clearColor];
    _usernameLabel = [OTDetailLabel(OTUserNameFont(), OTColorText()) retain];
    _usernameLabel.numberOfLines = 0;
    _usernameLabel.lineBreakMode = OTLineBreakWordWrap;
    [_header addSubview:_usernameLabel];
    _fullNameLabel = [OTDetailLabel(OTUserFullNameFont(), OTColorTextSecondary()) retain];
    [_header addSubview:_fullNameLabel];
    _cityLabel = [OTDetailLabel(OTUserCityFont(), OTColorTextTertiary()) retain];
    [_header addSubview:_cityLabel];
    _followersButton = [[OTDetailStatButton alloc] initWithCaption:OTL(@"Followers")
                                                            target:self
                                                            action:@selector(followersTapped:)];
    _followingsButton = [[OTDetailStatButton alloc] initWithCaption:OTL(@"Following")
                                                             target:self
                                                             action:@selector(followingsTapped:)];
    _tracksStatButton = [[OTDetailStatButton alloc] initWithCaption:OTL(@"Tracks") target:nil action:NULL];
    _playlistsStatButton = [[OTDetailStatButton alloc] initWithCaption:OTL(@"Playlists") target:nil action:NULL];
    [_header addSubview:_followersButton];
    [_header addSubview:_followingsButton];
    [_header addSubview:_tracksStatButton];
    [_header addSubview:_playlistsStatButton];
    _descriptionLabel = [OTDetailLabel(OTUserDescriptionFont(), OTColorText()) retain];
    _descriptionLabel.numberOfLines = 0;
    _descriptionLabel.lineBreakMode = OTLineBreakWordWrap;
    [_header addSubview:_descriptionLabel];
    _profileRetryButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _profileRetryButton.titleLabel.font = OTFont(13.0f, YES);
    [_profileRetryButton setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    [_profileRetryButton setTitle:OTL(@"Could not load profile. Try again") forState:UIControlStateNormal];
    [_profileRetryButton addTarget:self action:@selector(profileRetryTapped:) forControlEvents:UIControlEventTouchUpInside];
    _profileRetryButton.hidden = YES;
    [_header addSubview:_profileRetryButton];
    _followButton = [[OTDetailPrimaryButton buttonWithCaption:OTL(@"Follow") icon:@"plus"
                                                       target:self action:@selector(followTapped:)] retain];
    [_header addSubview:_followButton];
    NSArray *segmentItems = [NSArray arrayWithObjects:OTL(@"Tracks"), OTL(@"Playlists"), OTL(@"Likes"), nil];
    _segments = [[UISegmentedControl alloc] initWithItems:segmentItems];
    _segments.segmentedControlStyle = UISegmentedControlStyleBar;
    _segments.tintColor = OTColorChrome();
    _segments.selectedSegmentIndex = 0;
    [_segments addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    [_header addSubview:_segments];
}

- (void)loadUserData {
    _queueGeneration = 0;
    _userGeneration++;
    _profileGeneration++;
    _profileLoaded = NO;
    _profileLoading = NO;
    [_profileError release];
    _profileError = nil;
    _following = _user.followedByAccount > 0 && _user.followedByAccount == [OTSession sharedSession].user.userID;
    _followInFlight = NO;
    _localFollowersCount = _user ? _user.followersCount : 0;
    for (OTDetailUserTab *tab in _tabs) {
        tab.generation++;
        tab.loading = NO;
        tab.loaded = NO;
        [tab.items removeAllObjects];
        [tab setNextHref:nil];
        [tab setError:nil];
    }
    _selectedTab = OTUserTabTracks;
    if (_segments) _segments.selectedSegmentIndex = 0;
    [self refreshUserContent];
    [self reloadTable];
    if (!_user) return;
    [self fetchProfile];
    if (_user.userID > 0) [self loadTabPage:_selectedTab];
}

- (OTDetailUserTab *)tabAtIndex:(NSUInteger)index {
    if (index >= [_tabs count]) return nil;
    return (OTDetailUserTab *)[_tabs objectAtIndex:index];
}

- (void)fetchProfile {
    if (!_user || _user.userID <= 0 || _profileLoading) return;
    _profileLoading = YES;
    _profileGeneration++;
    NSUInteger generation = _profileGeneration;
    [_profileError release];
    _profileError = nil;
    long long userID = _user.userID;
    [self refreshUserContent];
    [[OTAPIClient sharedClient] fetchUserWithID:userID completion:^(OTUser *user, NSError *error) {
        OTDetailPerformOnMain(^{
            if (generation != _profileGeneration) return;
            _profileLoading = NO;
            if (error != nil || user == nil || user.userID != userID) {
                NSError *failure = error ?: OTDetailMalformedError(OTL(@"The profile response was invalid"));
                [_profileError release];
                _profileError = [failure retain];
                [self refreshUserContent];
                return;
            }
            [self applyProfile:user];
        });
    }];
}

- (void)applyProfile:(OTUser *)user {
    _localFollowersCount = user.followersCount;
    [_user release];
    _user = [user retain];
    _profileLoaded = YES;
    _profileLoading = NO;
    [_profileError release];
    _profileError = nil;
    [self refreshUserContent];
    [_table reloadData];
}

- (NSString *)performerName {
    if (!_user) return @"";
    if (_user.username.length > 0) return _user.username;
    return _user.fullName ?: @"";
}

- (void)updateStats {
    if (!_followersButton) return;
    BOOL show = _profileLoaded;
    _followersButton.hidden = !show;
    _followingsButton.hidden = !show;
    _tracksStatButton.hidden = !show;
    _playlistsStatButton.hidden = !show;
    NSInteger followings = _user ? _user.followingsCount : 0;
    NSInteger tracks = _user ? _user.trackCount : 0;
    NSInteger playlists = _user ? _user.playlistCount : 0;
    [_followersButton setValue:OTFormatCount(_localFollowersCount) caption:OTL(@"Followers")];
    [_followingsButton setValue:OTFormatCount(followings) caption:OTL(@"Following")];
    [_tracksStatButton setValue:OTFormatCount(tracks) caption:OTL(@"Tracks")];
    [_playlistsStatButton setValue:OTFormatCount(playlists) caption:OTL(@"Playlists")];
}

- (void)updateFollowButton {
    if (!_followButton) return;
    OTSession *session = [OTSession sharedSession];
    BOOL isSelf = session.isSignedIn && session.user && _user && _user.userID > 0 &&
                  session.user.userID == _user.userID;
    BOOL show = _user && _user.userID > 0 && !isSelf;
    _followButton.hidden = YES;
    _followButton.enabled = show && !_followInFlight;
    if (show) {
        [_followButton setCaption:(_following ? OTL(@"Following") : OTL(@"Follow"))
                             icon:(_following ? @"check" : @"plus")];
        [_followButton setActive:_following];
    }
}

- (void)updateProfileRetry {
    if (!_profileRetryButton) return;
    BOOL show = _profileError != nil && _user && _user.userID > 0;
    _profileRetryButton.hidden = !show;
    if (show) {
        [_profileRetryButton setTitle:OTL(@"Could not load profile. Try again") forState:UIControlStateNormal];
    }
}

- (void)refreshUserContent {
    if (!self.isViewLoaded) return;
    _usernameLabel.textColor = OTColorText();
    _usernameLabel.font = OTUserNameFont();
    _fullNameLabel.textColor = OTColorTextSecondary();
    _fullNameLabel.font = OTUserFullNameFont();
    _cityLabel.textColor = OTColorTextTertiary();
    _cityLabel.font = OTUserCityFont();
    _descriptionLabel.textColor = OTColorText();
    _descriptionLabel.font = OTUserDescriptionFont();
    [_profileRetryButton setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    _segments.tintColor = OTColorChrome();
    if (!_user) {
        _usernameLabel.text = OTL(@"Profile unavailable");
        _usernameLabel.hidden = NO;
        _fullNameLabel.hidden = YES;
        _cityLabel.hidden = YES;
        _descriptionLabel.hidden = YES;
        _profileRetryButton.hidden = YES;
        _followButton.hidden = YES;
        _segments.hidden = YES;
        [self updateStats];
        [self recalcHeader];
        return;
    }
    NSString *username = _user.username;
    NSString *fullName = _user.fullName;
    if (username.length == 0 && fullName.length > 0) {
        username = fullName;
        fullName = nil;
    }
    _usernameLabel.text = username ?: @"";
    _usernameLabel.hidden = (username.length == 0);
    _fullNameLabel.text = fullName ?: @"";
    _fullNameLabel.hidden = (fullName.length == 0);
    _cityLabel.text = _user.city ?: @"";
    _cityLabel.hidden = (_cityLabel.text.length == 0);
    _descriptionLabel.text = OTPlainText(_user.descriptionText ?: @"");
    _descriptionLabel.hidden = (_descriptionLabel.text.length == 0);
    _segments.hidden = NO;
    [_segments setTitle:OTL(@"Tracks") forSegmentAtIndex:0];
    [_segments setTitle:OTL(@"Playlists") forSegmentAtIndex:1];
    [_segments setTitle:OTL(@"Likes") forSegmentAtIndex:2];
    _segments.selectedSegmentIndex = (NSInteger)_selectedTab;
    [self updateStats];
    [self updateFollowButton];
    [self updateProfileRetry];
    [self recalcHeader];
}


- (CGFloat)layoutHeaderForWidth:(CGFloat)width {
    CGFloat margin = OTDetailMargin();
    CGFloat contentWidth = MAX(0.0f, width - margin * 2.0f);
    BOOL pad = OTIsPad();
    CGFloat bottomPadding = pad ? 18.0f : 14.0f;
    if (!_user) {
        _usernameLabel.textAlignment = OTTextAlignmentCenter;
        NSString *text = _usernameLabel.text ?: @"";
        CGFloat textHeight = OTTextHeight(text, _usernameLabel.font, contentWidth);
        _usernameLabel.frame = CGRectMake(margin, margin, contentWidth, textHeight);
        return ceilf(margin + textHeight + bottomPadding);
    }
    CGFloat y = margin;
    NSArray *stats = [NSArray arrayWithObjects:_followersButton, _followingsButton,
                      _tracksStatButton, _playlistsStatButton, nil];
    CGFloat textX = margin;
    CGFloat textWidth = contentWidth;
    CGFloat textY = y;
    NSString *username = _usernameLabel.text ?: @"";
    CGFloat usernameHeight = OTTextHeight(username, _usernameLabel.font, textWidth);
    _usernameLabel.textAlignment = OTTextAlignmentLeft;
    _usernameLabel.frame = CGRectMake(textX, textY, textWidth, usernameHeight);
    textY += usernameHeight;
    if (!_fullNameLabel.hidden) {
        if (textY > y) textY += 2.0f;
        CGFloat height = pad ? 20.0f : 18.0f;
        _fullNameLabel.textAlignment = OTTextAlignmentLeft;
        _fullNameLabel.frame = CGRectMake(textX, textY, textWidth, height);
        textY += height;
    }
    if (!_cityLabel.hidden) {
        if (textY > y) textY += 1.0f;
        CGFloat height = pad ? 18.0f : 16.0f;
        _cityLabel.textAlignment = OTTextAlignmentLeft;
        _cityLabel.frame = CGRectMake(textX, textY, textWidth, height);
        textY += height;
    }
    if (_profileLoaded) {
        textY += 10.0f;
        CGFloat statsHeight = OTUserStatsHeight();
        CGFloat statWidth = floorf(textWidth / 4.0f);
        for (NSUInteger index = 0; index < [stats count]; index++) {
            UIView *stat = [stats objectAtIndex:index];
            stat.frame = CGRectMake(textX + statWidth * (CGFloat)index, textY, statWidth, statsHeight);
        }
        textY += statsHeight;
    }
    if (!_profileRetryButton.hidden) {
        textY += 8.0f;
        CGFloat height = pad ? 24.0f : 22.0f;
        _profileRetryButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        _profileRetryButton.titleLabel.textAlignment = OTTextAlignmentLeft;
        _profileRetryButton.frame = CGRectMake(textX, textY, textWidth, height);
        textY += height;
    }
    if (!_descriptionLabel.hidden) {
        textY += 12.0f;
        CGFloat height = OTTextHeight(_descriptionLabel.text ?: @"", _descriptionLabel.font, textWidth);
        _descriptionLabel.textAlignment = OTTextAlignmentLeft;
        _descriptionLabel.frame = CGRectMake(textX, textY, textWidth, height);
        textY += height;
    }
    y = textY;
    if (_segments && !_segments.hidden) {
        y += pad ? 14.0f : 12.0f;
        CGFloat segmentWidth = contentWidth;
        CGFloat segmentHeight = OTUserSegmentHeight();
        _segments.frame = CGRectMake(margin + floorf((contentWidth - segmentWidth) / 2.0f), y,
                                     segmentWidth, segmentHeight);
        y += segmentHeight;
    }
    y += bottomPadding;
    return ceilf(y);
}

- (void)recalcHeader {
    if (!_table || !_header) return;
    CGFloat width = _table.bounds.size.width;
    if (width <= 0.0f) return;
    CGFloat height = [self layoutHeaderForWidth:width];
    if (fabsf((float)(_header.frame.size.width - width)) > 0.5f || fabsf((float)(_header.frame.size.height - height)) > 0.5f) {
        _header.frame = CGRectMake(0.0f, 0.0f, width, height);
        _table.tableHeaderView = _header;
    }
}

- (void)reloadTable {
    [self updateFooter];
    [_table reloadData];
}

- (void)updateFooter {
    if (!_table) return;
    if (!_user) {
        [_footer stopLoading];
        _table.tableFooterView = nil;
        return;
    }
    OTDetailUserTab *tab = [self tabAtIndex:_selectedTab];
    if (!tab) {
        [_footer stopLoading];
        _table.tableFooterView = nil;
        return;
    }
    BOOL more = ([tab.items count] > 0);
    NSString *loadingText = nil;
    NSString *message = nil;
    NSString *retry = nil;
    if (tab.loading) {
        loadingText = [self loadingTextForTab:_selectedTab more:more];
    } else if (tab.error != nil) {
        message = [self errorTextForTab:_selectedTab more:more];
        retry = OTL(@"Try again");
    } else if ([tab.items count] == 0) {
        message = [self emptyTextForTab:_selectedTab];
        if (tab.nextHref != nil) retry = OTL(@"Load more");
    }
    if (!loadingText && !message) {
        [_footer stopLoading];
        _table.tableFooterView = nil;
        return;
    }
    _footer.frame = CGRectMake(0.0f, 0.0f, _table.bounds.size.width, [OTDetailFooterView preferredHeight]);
    if (loadingText) {
        [_footer showLoading:loadingText];
    } else {
        [_footer showMessage:message retryTitle:retry target:self action:@selector(footerRetryTapped:)];
    }
    _table.tableFooterView = _footer;
}

- (NSString *)loadingTextForTab:(NSUInteger)index more:(BOOL)more {
    if (index == OTUserTabPlaylists) return more ? OTL(@"Loading more playlists...") : OTL(@"Loading playlists...");
    if (index == OTUserTabLikes) return more ? OTL(@"Loading more liked tracks...") : OTL(@"Loading liked tracks...");
    return more ? OTL(@"Loading more tracks...") : OTL(@"Loading tracks...");
}

- (NSString *)errorTextForTab:(NSUInteger)index more:(BOOL)more {
    if (index == OTUserTabPlaylists) return more ? OTL(@"Could not load more playlists.") : OTL(@"Could not load playlists.");
    if (index == OTUserTabLikes) return more ? OTL(@"Could not load more liked tracks.") : OTL(@"Could not load liked tracks.");
    return more ? OTL(@"Could not load more tracks.") : OTL(@"Could not load tracks.");
}

- (NSString *)emptyTextForTab:(NSUInteger)index {
    if (index == OTUserTabPlaylists) return OTL(@"No playlists yet.");
    if (index == OTUserTabLikes) return OTL(@"No liked tracks yet.");
    return OTL(@"No tracks yet.");
}

- (void)resetCurrentTabAndLoad {
    OTDetailUserTab *tab = [self tabAtIndex:_selectedTab];
    if (!tab) return;
    if (_selectedTab == _queueTab) _queueGeneration = 0;
    tab.generation++;
    tab.loading = NO;
    tab.loaded = NO;
    [tab.items removeAllObjects];
    [tab setNextHref:nil];
    [tab setError:nil];
    [self reloadTable];
    if (_user && _user.userID > 0) [self loadTabPage:_selectedTab];
}

- (void)loadTabPage:(NSUInteger)index {
    if (index >= [_tabs count] || !_user || _user.userID <= 0) return;
    OTDetailUserTab *tab = [self tabAtIndex:index];
    if (tab.loading) return;
    tab.loading = YES;
    [tab setError:nil];
    if (index == _selectedTab) [self reloadTable];
    NSUInteger generation = tab.generation;
    long long userID = _user.userID;
    NSString *nextHref = tab.nextHref;
    NSString *requestHref = [nextHref copy];
    OTDetailPageLoader loader = [self pageLoaderForTab:index userID:userID];
    void (^completion)(NSArray *, NSString *, NSError *) = ^(NSArray *items, NSString *href, NSError *error) {
        OTDetailPerformOnMain(^{
            [self applyTabPage:items nextHref:href error:error index:index generation:generation
                   requestHref:requestHref];
        });
    };
    loader(nextHref, completion);
    [requestHref release];
}

- (OTDetailPageLoader)pageLoaderForTab:(NSUInteger)index userID:(long long)userID {
    BOOL playlistsTab = (index == OTUserTabPlaylists);
    BOOL likesTab = (index == OTUserTabLikes);
    Class itemClass = playlistsTab ? [OTPlaylist class] : [OTTrack class];
    OTDetailPageLoader loader = ^(NSString *nextHref, void (^completion)(NSArray *items, NSString *nextHref, NSError *error)) {
        if (nextHref.length > 0) {
            [[OTAPIClient sharedClient] fetchItemsPageAtHref:nextHref
                                                  completion:^(NSArray *items, NSString *href, NSError *error) {
                if (error != nil) {
                    completion(nil, nil, error);
                    return;
                }
                if (![items isKindOfClass:[NSArray class]]) {
                    completion(nil, nil, OTDetailMalformedError(OTL(@"The list response was invalid")));
                    return;
                }
                completion(OTUserItemsOfClass(items, itemClass), href, nil);
            }];
            return;
        }
        if (playlistsTab) {
            [[OTAPIClient sharedClient] fetchUserPlaylists:userID offset:0 completion:completion];
        } else if (likesTab) {
            [[OTAPIClient sharedClient] fetchUserLikes:userID offset:0 completion:completion];
        } else {
            [[OTAPIClient sharedClient] fetchUserTracks:userID offset:0 completion:completion];
        }
    };
    return [[loader copy] autorelease];
}

- (void)applyTabPage:(NSArray *)items nextHref:(NSString *)href error:(NSError *)error
               index:(NSUInteger)index generation:(NSUInteger)generation
         requestHref:(NSString *)requestHref {
    if (index >= [_tabs count]) return;
    OTDetailUserTab *tab = [self tabAtIndex:index];
    if (generation != tab.generation) return;
    tab.loading = NO;
    if (error != nil || ![items isKindOfClass:[NSArray class]]) {
        NSError *failure = error ?: OTDetailMalformedError(OTL(@"The list response was invalid"));
        [tab setError:failure];
    } else {
        Class expected = (index == OTUserTabPlaylists) ? [OTPlaylist class] : [OTTrack class];
        NSUInteger added = 0;
        for (id value in items) {
            if ([value isKindOfClass:expected]) {
                [tab.items addObject:value];
                added++;
            }
        }
        [tab setNextHref:OTDetailSanitizedNextHref(href, requestHref, added)];
        tab.loaded = YES;
        if (requestHref && index == _queueTab)
            [[OTPlayer sharedPlayer] appendPage:items toQueue:_queueGeneration];
        [tab setError:nil];
    }
    if (index == _selectedTab) [self reloadTable];
}

- (void)footerRetryTapped:(id)sender {
    OTDetailUserTab *tab = [self tabAtIndex:_selectedTab];
    if (!tab || tab.loading) return;
    if (tab.error != nil && tab.nextHref == nil) {
        [self resetCurrentTabAndLoad];
    } else if (tab.nextHref != nil) {
        [self loadTabPage:_selectedTab];
    } else {
        [self resetCurrentTabAndLoad];
    }
}

- (void)refreshTapped:(id)sender {
    if (_user && _user.userID > 0) [self fetchProfile];
    [self resetCurrentTabAndLoad];
}

- (void)profileRetryTapped:(id)sender {
    [self fetchProfile];
}

- (OTUserPageLoader)pageLoaderForRelationship:(BOOL)followers {
    long long userID = _user ? _user.userID : 0;
    OTUserPageLoader loader = ^(NSString *nextHref, void (^completion)(NSArray *users, NSString *nextHref, NSError *error)) {
        if (nextHref.length > 0) {
            [[OTAPIClient sharedClient] fetchItemsPageAtHref:nextHref
                                                  completion:^(NSArray *items, NSString *href, NSError *error) {
                if (error != nil) {
                    completion(nil, nil, error);
                    return;
                }
                if (![items isKindOfClass:[NSArray class]]) {
                    completion(nil, nil, OTDetailMalformedError(OTL(@"The list response was invalid")));
                    return;
                }
                completion(OTUserItemsOfClass(items, [OTUser class]), href, nil);
            }];
            return;
        }
        if (followers) {
            [[OTAPIClient sharedClient] fetchUserFollowers:userID offset:0 completion:completion];
        } else {
            [[OTAPIClient sharedClient] fetchUserFollowings:userID offset:0 completion:completion];
        }
    };
    return [[loader copy] autorelease];
}

- (void)followersTapped:(id)sender {
    if (!_user || _user.userID <= 0 || !self.navigationController) return;
    OTUserListViewController *controller =
        [[OTUserListViewController alloc] initWithTitle:OTL(@"Followers")
                                                 loader:[self pageLoaderForRelationship:YES]];
    [self.navigationController pushViewController:controller animated:YES];
    [controller release];
}

- (void)followingsTapped:(id)sender {
    if (!_user || _user.userID <= 0 || !self.navigationController) return;
    OTUserListViewController *controller =
        [[OTUserListViewController alloc] initWithTitle:OTL(@"Following")
                                                 loader:[self pageLoaderForRelationship:NO]];
    [self.navigationController pushViewController:controller animated:YES];
    [controller release];
}

- (void)followTapped:(id)sender {
    if (!_user || _user.userID <= 0 || _followInFlight) return;
    OTSession *session = [OTSession sharedSession];
    if (!session.isSignedIn) {
        (void)(self);
        return;
    }
    if (session.user && session.user.userID == _user.userID) return;
    BOOL desired = !_following;
    _followInFlight = YES;
    [self updateFollowButton];
    NSUInteger userGeneration = _userGeneration;
    NSUInteger sessionGeneration = _sessionGeneration;
    long long userID = _user.userID;
    [[OTAPIClient sharedClient] setUserFollowed:desired userID:userID completion:^(NSError *error) {
        OTDetailPerformOnMain(^{
            if (userGeneration != _userGeneration || sessionGeneration != _sessionGeneration) return;
            _followInFlight = NO;
            if (error != nil) {
                [self updateFollowButton];
                OTDetailShowError(self, OTL(@"Could not update follow"), error);
                return;
            }
            _following = desired;
            _user.followedByAccount = desired ? [OTSession sharedSession].user.userID : 0;
            if (_profileLoaded && _user) {
                _localFollowersCount = MAX(0, _localFollowersCount + (desired ? 1 : -1));
                _user.followersCount = _localFollowersCount;
            }
            [self refreshUserContent];
        });
    }];
}

- (void)sessionChanged:(NSNotification *)notification {
    OTSession *session = [OTSession sharedSession];
    BOOL signedIn = session.isSignedIn;
    long long userID = session.user ? session.user.userID : 0;
    BOOL signedInChanged = (signedIn != _lastSignedIn);
    BOOL uiChanged = signedInChanged || (userID != _lastUserID);
    BOOL accountChanged = signedInChanged || (_lastUserID > 0 && userID != _lastUserID);
    _lastSignedIn = signedIn;
    _lastUserID = userID;
    if (!uiChanged) return;
    if (accountChanged) {
        _sessionGeneration++;
        _followInFlight = NO;
        _following = NO;
    }
    [self refreshUserContent];
}

- (void)languageChanged:(NSNotification *)notification {
    self.title = OTL(@"Profile");
    self.navigationItem.rightBarButtonItem = OTRootScreenRefreshItem(self, @selector(refreshTapped:));
    [self refreshUserContent];
    [self reloadTable];
}

- (void)themeChanged:(NSNotification *)notification {
    self.view.backgroundColor = OTColorBackground();
    OTStyleTable(_table);
    [_footer setNeedsLayout];
    [self refreshUserContent];
    [self reloadTable];
}

- (void)segmentChanged:(UISegmentedControl *)sender {
    NSUInteger index = (NSUInteger)sender.selectedSegmentIndex;
    if (index >= [_tabs count] || index == _selectedTab) return;
    _selectedTab = index;
    OTDetailUserTab *tab = [self tabAtIndex:index];
    if (_user && _user.userID > 0 && !tab.loading && !tab.loaded && tab.error == nil && tab.nextHref == nil) {
        [self loadTabPage:index];
    } else {
        [self reloadTable];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (OTDetailUserTab *)currentTab {
    return [self tabAtIndex:_selectedTab];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!_user || section != 0) return 0;
    return (NSInteger)[[self currentTab].items count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *items = [self currentTab].items;
    if ((NSUInteger)indexPath.row >= [items count]) return nil;
    id value = [items objectAtIndex:(NSUInteger)indexPath.row];
    if (_selectedTab == OTUserTabPlaylists && [value isKindOfClass:[OTPlaylist class]]) {
        static NSString * const playlistIdentifier = @"OTPlaylistCell";
        OTPlaylistCell *cell = (OTPlaylistCell *)[tableView dequeueReusableCellWithIdentifier:playlistIdentifier];
        if (!cell) {
            cell = [[[OTPlaylistCell alloc] initWithStyle:UITableViewCellStyleDefault
                                          reuseIdentifier:playlistIdentifier] autorelease];
        }
        [cell configureWithPlaylist:(OTPlaylist *)value];
        return cell;
    }
    static NSString * const trackIdentifier = @"OTTrackCell";
    OTTrackCell *cell = (OTTrackCell *)[tableView dequeueReusableCellWithIdentifier:trackIdentifier];
    if (!cell) {
        cell = [[[OTTrackCell alloc] initWithStyle:UITableViewCellStyleDefault
                                   reuseIdentifier:trackIdentifier] autorelease];
    }
    [cell configureWithTrack:(OTTrack *)value];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_selectedTab == OTUserTabPlaylists) return [OTPlaylistCell height];
    return [OTTrackCell height];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray *items = [self currentTab].items;
    if ((NSUInteger)indexPath.row >= [items count]) return;
    id value = [items objectAtIndex:(NSUInteger)indexPath.row];
    if (_selectedTab == OTUserTabPlaylists) {
        if (![value isKindOfClass:[OTPlaylist class]] || !self.navigationController) return;
        OTPlaylistViewController *controller =
            [[OTPlaylistViewController alloc] initWithPlaylist:(OTPlaylist *)value];
        [self.navigationController pushViewController:controller animated:YES];
        [controller release];
        return;
    }
    if (![value isKindOfClass:[OTTrack class]] || !self.navigationController) return;
    [[OTPlayer sharedPlayer] playTracks:[NSArray arrayWithArray:items] startingAt:(NSUInteger)indexPath.row];
    _queueTab = _selectedTab;
    _queueGeneration = [OTPlayer sharedPlayer].queueGeneration;
    [self loadQueuePage:nil];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != _table || !_user || _user.userID <= 0) return;
    OTDetailUserTab *tab = [self currentTab];
    if (!tab || tab.loading || tab.error != nil || tab.nextHref == nil) return;
    CGFloat threshold = 120.0f;
    if (scrollView.contentOffset.y + scrollView.bounds.size.height >= scrollView.contentSize.height - threshold) {
        [self loadTabPage:_selectedTab];
    }
}


- (BOOL)shouldAutorotate {
    return YES;
}

- (OTOrientationMask)supportedInterfaceOrientations {
    if (OTIsPad()) return UIInterfaceOrientationMaskAll;
    return UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscapeLeft |
           UIInterfaceOrientationMaskLandscapeRight;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    if (OTIsPad()) return YES;
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

@end
