#include "ot_playlist.h"
#import "OTNotice.h"
#import "OTPlaylistViewController.h"
#import "OTCompat.h"
#import "OTAPIClient.h"
#import "OTDetail.h"
#import "OTFormat.h"
#import "OTLocalization.h"
#import "OTPlayer.h"
#import "OTDownloads.h"
#import "OTDownloadStore.h"
#import "OTTheme.h"
#import "OTTrackCell.h"
#import "OTUserViewController.h"
#include <math.h>
#include <stdlib.h>

typedef enum {
    OTPlaylistRowKindNone = 0,
    OTPlaylistRowKindTrack,
    OTPlaylistRowKindLoading,
    OTPlaylistRowKindRetry,
    OTPlaylistRowKindEmpty
} OTPlaylistRowKind;

static UIFont *OTPlaylistTitleFont(void) { return [UIFont boldSystemFontOfSize:OTIsPad() ? 21.0f : 19.0f]; }
static UIFont *OTPlaylistPerformerFont(void) { return [UIFont systemFontOfSize:OTIsPad() ? 15.0f : 14.0f]; }
static UIFont *OTPlaylistMetaFont(void) { return [UIFont systemFontOfSize:OTIsPad() ? 13.0f : 12.0f]; }
static UIFont *OTPlaylistDescriptionFont(void) { return [UIFont systemFontOfSize:OTIsPad() ? 15.0f : 14.0f]; }
static CGFloat OTPlaylistActionsHeight(void) { return OTIsPad() ? 54.0f : 48.0f; }
static CGFloat OTPlaylistPlayHeight(void) { return OTIsPad() ? 42.0f : 38.0f; }

static UILabel *OTPlaylistLabel(UIFont *font, UIColor *color) {
    UILabel *label = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    label.backgroundColor = [UIColor clearColor];
    label.font = font;
    label.textColor = color;
    return label;
}
static UIButton *OTPlaylistButton(id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:15.0f];
    [button setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    [button setTitleColor:OTColorTextTertiary() forState:UIControlStateDisabled];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}
static void OTPlaylistAlert(UIViewController *owner, NSString *title, NSString *message) {
    if (!owner.isViewLoaded || !owner.view.window ||
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    OTNotice *alert = [[[OTNotice alloc] initWithTitle:title message:message delegate:nil
        cancelButtonTitle:OTL(@"OK") otherButtonTitles:nil] autorelease];
    [alert show];
}
static CGFloat OTPlaylistActionRowHeight(void) { return OTIsPad() ? 50.0f : 44.0f; }
static CGFloat OTPlaylistLoadingRowHeight(void) { return OTIsPad() ? 56.0f : 48.0f; }

@interface OTPlaylistViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation OTPlaylistViewController {
    UITableView *_table;
    UIView *_header;
    UILabel *_titleLabel;
    UIButton *_performerButton;
    UILabel *_metaLabel;
    UILabel *_descriptionLabel;
    UIButton *_playButton;
    UIButton *_shuffleButton;
    UIBarButtonItem *_downloadButton;
    NSMutableArray *_tracks;
    OTAPIClient *_playlistClient;
    NSUInteger _queueGeneration;
    NSError *_playlistError;
    NSUInteger _playlistGeneration;
    BOOL _loadingPlaylist;
    CGFloat _lastTableWidth;
}

@synthesize playlist = _playlist;

- (id)initWithPlaylist:(OTPlaylist *)playlist {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _playlist = [playlist retain];
    _tracks = [[NSMutableArray alloc] init];
    _playlistClient = [[OTAPIClient alloc] initForPlaylist];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _table.dataSource = nil;
    _table.delegate = nil;
    [_playlist release];
    [_table release];
    [_header release];
    [_titleLabel release];
    [_performerButton release];
    [_metaLabel release];
    [_descriptionLabel release];
    [_playButton release];
    [_shuffleButton release];
    [_downloadButton release];
    [_tracks release];
    [_playlistClient release];
    [_playlistError release];
    [super dealloc];
}

- (void)setPlaylist:(OTPlaylist *)playlist {
    if (_playlist == playlist) return;
    [_playlist release];
    _playlist = [playlist retain];
    if (self.isViewLoaded) [self loadPlaylistData];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = OTL(@"Playlist");
    self.view.backgroundColor = OTColorBackground();
    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    OTStyleTable(_table);
    [self.view addSubview:_table];
    [self buildHeader];
    _table.tableHeaderView = _header;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(downloadStatusChanged:)
                                                 name:OTDownloadStatusDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(downloadsChanged:)
                                                 name:OTDownloadsDidChangeNotification object:nil];
    _downloadButton = [[UIBarButtonItem alloc] initWithTitle:OTL(@"Download")
        style:UIBarButtonItemStylePlain target:self action:@selector(downloadTapped:)];
    self.navigationItem.rightBarButtonItem = _downloadButton;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
                                                 name:OTLanguageDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    [self loadPlaylistData];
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
        [_table reloadData];
    }
}

- (void)buildHeader {
    _header = [[UIView alloc] initWithFrame:CGRectZero];
    _header.backgroundColor = [UIColor clearColor];
    _titleLabel = [OTPlaylistLabel(OTPlaylistTitleFont(), OTColorText()) retain];
    _titleLabel.numberOfLines = 0;
    _titleLabel.lineBreakMode = OTLineBreakWordWrap;
    [_header addSubview:_titleLabel];
    _performerButton = [OTPlaylistButton(self, @selector(performerTapped:)) retain];
    _performerButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    _performerButton.titleLabel.lineBreakMode = OTLineBreakTailTruncation;
    _performerButton.titleLabel.font = OTPlaylistPerformerFont();
    [_header addSubview:_performerButton];
    _metaLabel = [OTPlaylistLabel(OTPlaylistMetaFont(), OTColorTextSecondary()) retain];
    [_header addSubview:_metaLabel];
    _descriptionLabel = [OTPlaylistLabel(OTPlaylistDescriptionFont(), OTColorText()) retain];
    _descriptionLabel.numberOfLines = 0;
    _descriptionLabel.lineBreakMode = OTLineBreakWordWrap;
    [_header addSubview:_descriptionLabel];
    _playButton = [OTPlaylistButton(self, @selector(playAllTapped:)) retain];
    [_header addSubview:_playButton];
    _shuffleButton = [OTPlaylistButton(self, @selector(shuffleAllTapped:)) retain];
    [_header addSubview:_shuffleButton];
}

- (void)loadPlaylistData {
    _queueGeneration = 0;
    _playlistGeneration++;
    [_playlistClient cancelPlaylistRequests];
    _loadingPlaylist = NO;
    [_playlistError release];
    _playlistError = nil;
    [_tracks removeAllObjects];
    /* A search result may provide the first few complete entries. Show only
       that prefix until the API's ordered hydration finishes. */
    for (id value in _playlist.tracks) {
        if (![value isKindOfClass:[OTTrack class]]) break;
        OTTrack *track = value;
        if (track.trackID <= 0 || !track.title.length ||
            (!_playlist.localPlaylist && !track.user.username.length)) break;
        [_tracks addObject:track];
    }
    if (_playlist && _playlist.playlistID <= 0) {
        _playlistError = [OTDetailMalformedError(OTL(@"This playlist cannot be loaded.")) retain];
    }
    [self refreshPlaylistContent];
    [_table reloadData];
    if (_playlist && _playlist.playlistID > 0 && !_playlist.localPlaylist) [self fetchPlaylist];
}

- (void)fetchPlaylist {
    if (!_playlist || _playlist.playlistID <= 0 || _loadingPlaylist || _playlist.localPlaylist) return;
    _loadingPlaylist = YES;
    [_playlistError release];
    _playlistError = nil;
    NSUInteger generation = _playlistGeneration;
    long long playlistID = _playlist.playlistID;
    [(_playlistClient ?: [OTAPIClient sharedClient]) fetchPlaylistWithID:playlistID progress:^(OTPlaylist *playlist) {
        if (generation != _playlistGeneration || playlist.tracks.count < _tracks.count) return;
        [self applyFetchedPlaylist:playlist finished:NO];
    } completion:^(OTPlaylist *playlist, NSError *error) {
        OTDetailPerformOnMain(^{
            if (generation != _playlistGeneration) return;
            _loadingPlaylist = NO;
            if (playlist == nil) {
                NSError *failure = error ?: OTDetailMalformedError(OTL(@"The playlist response was invalid"));
                [_playlistError release];
                _playlistError = [failure retain];
                [self refreshPlaylistContent];
                [_table reloadData];
                return;
            }
            [self applyFetchedPlaylist:playlist finished:YES];
            if (error) {
                _playlistError = [error retain];
                [self refreshPlaylistContent];
                [_table reloadData];
            }
        });
    }];
    [self downloadStatusChanged:nil];
    [_table reloadData];
}

- (void)applyFetchedPlaylist:(OTPlaylist *)playlist finished:(BOOL)finished {
    NSUInteger prefix = _tracks.count;
    if (_queueGeneration && prefix && [playlist.tracks isKindOfClass:[NSArray class]] && playlist.tracks.count > prefix) {
        NSUInteger index = 0;
        for (; index < prefix; index++) {
            OTTrack *track = [playlist.tracks objectAtIndex:index];
            if (![track isKindOfClass:[OTTrack class]] || track.trackID != [[_tracks objectAtIndex:index] trackID]) break;
        }
        if (index == prefix) {
            NSRange tail = NSMakeRange(prefix, playlist.tracks.count - prefix);
            [[OTPlayer sharedPlayer] appendPage:[playlist.tracks subarrayWithRange:tail] toQueue:_queueGeneration];
        }
    }
    [playlist retain];
    [_playlist release];
    _playlist = playlist;
    _loadingPlaylist = !finished;
    [_playlistError release];
    _playlistError = nil;
    [_tracks removeAllObjects];
    if ([playlist.tracks isKindOfClass:[NSArray class]]) {
        for (id value in playlist.tracks) {
            if ([value isKindOfClass:[OTTrack class]] && [(OTTrack *)value title].length) [_tracks addObject:value];
        }
    }
    [self refreshPlaylistContent];
    [_table reloadData];
}

- (NSString *)performerName {
    if (!_playlist.user) return @"";
    if (_playlist.user.username.length > 0) return _playlist.user.username;
    return _playlist.user.fullName ?: @"";
}

- (NSInteger)effectiveTrackCount {
    if (!_playlist) return 0;
    if (_playlist.trackCount > 0) return _playlist.trackCount;
    if ([_playlist.tracks isKindOfClass:[NSArray class]]) return (NSInteger)[_playlist.tracks count];
    return (NSInteger)[_tracks count];
}

- (NSTimeInterval)effectiveDuration {
    if (!_playlist) return 0.0;
    if (_playlist.duration > 0.0) return _playlist.duration;
    NSTimeInterval total = 0.0;
    NSArray *tracks = [_playlist.tracks isKindOfClass:[NSArray class]] ? _playlist.tracks : _tracks;
    for (id value in tracks) {
        if ([value isKindOfClass:[OTTrack class]]) total += ((OTTrack *)value).duration;
    }
    return total;
}

- (void)updateMeta {
    if (!_metaLabel) return;
    NSMutableArray *parts = [NSMutableArray array];
    NSInteger count = [self effectiveTrackCount];
    if (count > 0) [parts addObject:OTDetailFormatCount(count, OTL(@"%@ track"), OTL(@"%@ tracks"))];
    NSTimeInterval duration = [self effectiveDuration];
    if (duration > 0.0) [parts addObject:OTFormatDuration(duration)];
    if (_playlist.localPlaylist || (!_loadingPlaylist && count > (NSInteger)_tracks.count)) {
        [parts addObject:[NSString stringWithFormat:OTL(_playlist.localPlaylist ? @"%lu of %ld offline" : @"%lu of %ld loaded"),
                          (unsigned long)_tracks.count, (long)count]];
    }
    _metaLabel.text = [parts componentsJoinedByString:@"  ·  "];
    _metaLabel.hidden = (_metaLabel.text.length == 0);
}

- (void)updateHeaderButtons {
    [_playButton setTitle:OTL(@"Play all") forState:UIControlStateNormal];
    [_shuffleButton setTitle:OTL(@"Shuffle all") forState:UIControlStateNormal];
    [_playButton setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    [_shuffleButton setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    _playButton.enabled = _tracks.count > 0;
    _shuffleButton.enabled = _tracks.count > 0;
    [self downloadStatusChanged:nil];
}

- (void)downloadStatusChanged:(NSNotification *)note {
    if (!_downloadButton) return;
    if (_playlist.localPlaylist) {
        _downloadButton.title = OTL(@"Remove");
        _downloadButton.enabled = [OTDownloads savingPlaylistID] != _playlist.playlistID;
    } else {
        BOOL current = _playlist.playlistID > 0 && [OTDownloads savingPlaylistID] == _playlist.playlistID;
        _downloadButton.title = current ? [NSString stringWithFormat:@"%lu/%lu",
            (unsigned long)[OTDownloads playlistProcessed], (unsigned long)[OTDownloads playlistTotal]] : OTL(@"Download");
        _downloadButton.enabled = _playlist.playlistID > 0 && !_loadingPlaylist && _tracks.count > 0 && ![OTDownloads isSaving];
    }
    _downloadButton.tintColor = OTColorAccent();
}

- (void)downloadsChanged:(NSNotification *)note {
    if (!_playlist.localPlaylist || !self.isViewLoaded) return;
    long long playlistID = _playlist.playlistID;
    [OTDownloads loadPlaylists:^(NSArray *items, NSError *error) {
        if (error || !_playlist.localPlaylist || _playlist.playlistID != playlistID) return;
        for (OTPlaylist *item in items) {
            if (item.playlistID == playlistID) {
                [self applyFetchedPlaylist:item finished:YES];
                return;
            }
        }
        [_tracks removeAllObjects];
        [self refreshPlaylistContent];
        [_table reloadData];
    }];
}

- (void)downloadTapped:(id)sender {
    if (!_playlist) return;
    if (_playlist.localPlaylist) {
        [OTDownloads removePlaylist:_playlist completion:^(NSError *error) {
            if (error) OTPlaylistAlert(self, OTL(@"Could not remove download."), error.localizedDescription);
            else if (self.navigationController.topViewController == self)
                [self.navigationController popViewControllerAnimated:YES];
        }];
        return;
    }
    if (!_downloadButton.enabled) return;
    /* Use the fully hydrated list, never the ID-only placeholders. */
    OTPlaylist *snapshot = [[[OTPlaylist alloc] init] autorelease];
    snapshot.playlistID = _playlist.playlistID;
    snapshot.title = _playlist.title;
    snapshot.user = _playlist.user;
    snapshot.trackCount = [self effectiveTrackCount];
    snapshot.tracks = [NSArray arrayWithArray:_tracks];
    [OTDownloads savePlaylist:snapshot completion:^(NSUInteger saved, NSUInteger total, NSError *error) {
        [self downloadStatusChanged:nil];
        if (ot_playlist_all_saved(saved, total, error != nil)) {
            OTPlaylistAlert(self, [NSString stringWithFormat:OTL(@"\"%@\" - available offline in library!"),
                snapshot.title ?: OTL(@"Playlist")], nil);
        } else {
            NSString *message = [NSString stringWithFormat:OTL(@"%lu of %lu tracks saved in Library."),
                (unsigned long)saved, (unsigned long)total];
            if (error) message = [message stringByAppendingFormat:@"\n%@", OTDownloadErrorMessage(error)];
            OTPlaylistAlert(self, OTL(saved ? @"Playlist partially downloaded" : @"Download failed."), message);
        }
    }];
}

- (void)refreshPlaylistContent {
    if (!self.isViewLoaded) return;
    _titleLabel.textColor = OTColorText();
    _titleLabel.font = OTPlaylistTitleFont();
    _performerButton.titleLabel.font = OTPlaylistPerformerFont();
    [_performerButton setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    _metaLabel.textColor = OTColorTextSecondary();
    _metaLabel.font = OTPlaylistMetaFont();
    _descriptionLabel.textColor = OTColorText();
    _descriptionLabel.font = OTPlaylistDescriptionFont();
    if (!_playlist) {
        _titleLabel.text = OTL(@"Playlist unavailable");
        _downloadButton.enabled = NO;
        _performerButton.hidden = YES;
        _metaLabel.hidden = YES;
        _descriptionLabel.hidden = YES;
        _playButton.hidden = YES;
        _shuffleButton.hidden = YES;
        [self recalcHeader];
        return;
    }
    _titleLabel.text = _playlist.title ?: @"";
    NSString *performer = [self performerName];
    [_performerButton setTitle:performer forState:UIControlStateNormal];
    _performerButton.hidden = (performer.length == 0);
    _performerButton.enabled = (!_playlist.localPlaylist && _playlist.user.userID > 0);
    _descriptionLabel.text = OTPlainText(_playlist.descriptionText ?: @"");
    _descriptionLabel.hidden = (_descriptionLabel.text.length == 0);
    _playButton.hidden = NO;
    _shuffleButton.hidden = NO;
    [self updateMeta];
    [self updateHeaderButtons];
    [self recalcHeader];
}


- (CGFloat)layoutHeaderForWidth:(CGFloat)width {
    CGFloat margin = OTDetailMargin();
    CGFloat contentWidth = MAX(0.0f, width - margin * 2.0f);
    BOOL pad = OTIsPad();
    CGFloat bottomPadding = pad ? 18.0f : 14.0f;
    if (!_playlist) {
        _titleLabel.textAlignment = OTTextAlignmentCenter;
        NSString *text = _titleLabel.text ?: @"";
        CGFloat titleHeight = OTTextHeight(text, _titleLabel.font, contentWidth);
        _titleLabel.frame = CGRectMake(margin, margin, contentWidth, titleHeight);
        return ceilf(margin + titleHeight + bottomPadding);
    }
    CGFloat y = margin;
    CGFloat textX = margin;
    CGFloat textWidth = contentWidth;
    CGFloat textY = y;
    NSString *title = _titleLabel.text ?: @"";
    CGFloat titleHeight = OTTextHeight(title, _titleLabel.font, textWidth);
    _titleLabel.textAlignment = OTTextAlignmentLeft;
    _titleLabel.frame = CGRectMake(textX, textY, textWidth, titleHeight);
    textY += titleHeight;
    if (!_performerButton.hidden) {
        if (textY > y) textY += 4.0f;
        CGFloat height = pad ? 22.0f : 20.0f;
        _performerButton.titleLabel.textAlignment = OTTextAlignmentLeft;
        _performerButton.frame = CGRectMake(textX, textY, textWidth, height);
        textY += height;
    }
    if (!_metaLabel.hidden) {
        if (textY > y) textY += 4.0f;
        CGFloat height = pad ? 18.0f : 16.0f;
        _metaLabel.textAlignment = OTTextAlignmentLeft;
        _metaLabel.frame = CGRectMake(textX, textY, textWidth, height);
        textY += height;
    }
    y = textY;
    y += pad ? 14.0f : 12.0f;
    CGFloat actionsHeight = OTPlaylistActionsHeight();
    CGFloat actionGap = pad ? 12.0f : 8.0f;
    CGFloat primaryWidth = MAX(40.0f, floorf((contentWidth - actionGap) / 2.0f));
    CGFloat primaryY = y + floorf((actionsHeight - OTPlaylistPlayHeight()) / 2.0f);
    _playButton.frame = CGRectMake(margin, primaryY, primaryWidth, OTPlaylistPlayHeight());
    _shuffleButton.frame = CGRectMake(margin + primaryWidth + actionGap, primaryY, primaryWidth, OTPlaylistPlayHeight());
    y += actionsHeight;
    NSString *description = _descriptionLabel.text ?: @"";
    if (description.length > 0) {
        y += pad ? 16.0f : 14.0f;
        CGFloat descriptionHeight = OTTextHeight(description, _descriptionLabel.font, contentWidth);
        _descriptionLabel.frame = CGRectMake(margin, y, contentWidth, descriptionHeight);
        y += descriptionHeight;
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

- (void)languageChanged:(NSNotification *)notification {
    self.title = OTL(@"Playlist");
    [self refreshPlaylistContent];
    [_table reloadData];
}

- (void)themeChanged:(NSNotification *)notification {
    self.view.backgroundColor = OTColorBackground();
    OTStyleTable(_table);
    [self refreshPlaylistContent];
    [_table reloadData];
}

- (void)performerTapped:(id)sender {
    if (!_playlist.user || _playlist.user.userID <= 0 || !self.navigationController) return;
    OTUserViewController *controller = [[OTUserViewController alloc] initWithUser:_playlist.user];
    [self.navigationController pushViewController:controller animated:YES];
    [controller release];
}

- (void)playAllTapped:(id)sender {
    if ([_tracks count] == 0) return;
    OTPlayer *player = [OTPlayer sharedPlayer];
    [player setShuffling:NO];
    [player playTracks:[NSArray arrayWithArray:_tracks] startingAt:0];
    _queueGeneration = player.queueGeneration;
}

- (void)shuffleAllTapped:(id)sender {
    if ([_tracks count] == 0) return;
    NSUInteger start = (NSUInteger)(arc4random() % (u_int32_t)[_tracks count]);
    OTPlayer *player = [OTPlayer sharedPlayer];
    [player setShuffling:YES];
    [player playTracks:[NSArray arrayWithArray:_tracks] startingAt:start];
    _queueGeneration = player.queueGeneration;
}

- (void)playTrackAtIndex:(NSUInteger)index {
    if (index >= [_tracks count]) return;
    NSArray *queue = [NSArray arrayWithArray:_tracks];
    OTTrack *track = (OTTrack *)[queue objectAtIndex:index];
    OTPlayer *player = [OTPlayer sharedPlayer];
    NSArray *currentQueue = player.queue;
    if (currentQueue != nil && [currentQueue isEqualToArray:queue]) {
        if ([player isCurrentTrack:track]) {
            if (player.state == OTPlayerStatePaused) [player resume];
            else if (player.state == OTPlayerStateEnded || player.state == OTPlayerStateFailed ||
                     player.state == OTPlayerStateIdle) {
                [player playQueueIndex:index];
            }
        } else {
            [player playQueueIndex:index];
        }
    } else {
        [player playTracks:queue startingAt:index];
    }
    _queueGeneration = player.queueGeneration;
}

- (OTPlaylistRowKind)rowKindAtIndexPath:(NSIndexPath *)indexPath {
    if (!_playlist || indexPath.section != 0) return OTPlaylistRowKindNone;
    if ((NSUInteger)indexPath.row < [_tracks count]) return OTPlaylistRowKindTrack;
    if ((NSUInteger)indexPath.row > [_tracks count]) return OTPlaylistRowKindNone;
    if (_loadingPlaylist) return OTPlaylistRowKindLoading;
    if (_playlistError != nil) return OTPlaylistRowKindRetry;
    if ([_tracks count] == 0) return OTPlaylistRowKindEmpty;
    return OTPlaylistRowKindNone;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return _playlist ? 1 : 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!_playlist || section != 0) return 0;
    NSInteger rows = (NSInteger)[_tracks count];
    if (_loadingPlaylist || _playlistError != nil || [_tracks count] == 0) rows += 1;
    return rows;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    OTPlaylistRowKind kind = [self rowKindAtIndexPath:indexPath];
    if (kind == OTPlaylistRowKindTrack) {
        static NSString * const trackIdentifier = @"OTTrackCell";
        OTTrackCell *cell = (OTTrackCell *)[tableView dequeueReusableCellWithIdentifier:trackIdentifier];
        if (!cell) {
            cell = [[[OTTrackCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:trackIdentifier] autorelease];
        }
        [cell configureWithTrack:[_tracks objectAtIndex:(NSUInteger)indexPath.row]];
        return cell;
    }
    static NSString * const rowIdentifier = @"OTPlaylistRow";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:rowIdentifier];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                       reuseIdentifier:rowIdentifier] autorelease];
        OTStyleCell(cell);
    }
    cell.accessoryView = nil;
    cell.selectionStyle = OTCellSelectionStyle();
    cell.textLabel.numberOfLines = 1;
    cell.textLabel.lineBreakMode = OTLineBreakTailTruncation;
    cell.textLabel.font = OTFont(14.0f, NO);
    cell.textLabel.textColor = OTColorText();
    cell.textLabel.text = @"";
    switch (kind) {
        case OTPlaylistRowKindLoading: {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = OTL(@"Loading playlist...");
            cell.textLabel.textColor = OTColorTextSecondary();
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                                                (OTThemeIsDark() ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray)];
            spinner.hidesWhenStopped = YES;
            [spinner startAnimating];
            cell.accessoryView = spinner;
            [spinner release];
            break;
        }
        case OTPlaylistRowKindRetry:
            if (_playlist.playlistID > 0) {
                cell.textLabel.text = OTL(@"Could not load playlist. Try again");
                cell.textLabel.textColor = OTColorAccent();
            } else {
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
                cell.textLabel.text = OTL(@"This playlist cannot be loaded.");
                cell.textLabel.textColor = OTColorTextTertiary();
            }
            break;
        case OTPlaylistRowKindEmpty:
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.text = OTL(@"This playlist is empty.");
            cell.textLabel.textColor = OTColorTextTertiary();
            break;
        default:
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    OTPlaylistRowKind kind = [self rowKindAtIndexPath:indexPath];
    if (kind == OTPlaylistRowKindTrack) return [OTTrackCell height];
    if (kind == OTPlaylistRowKindLoading) return OTPlaylistLoadingRowHeight();
    if (kind != OTPlaylistRowKindNone) return OTPlaylistActionRowHeight();
    return 0.0f;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    OTPlaylistRowKind kind = [self rowKindAtIndexPath:indexPath];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (kind == OTPlaylistRowKindTrack) {
        [self playTrackAtIndex:(NSUInteger)indexPath.row];
    } else if (kind == OTPlaylistRowKindRetry && _playlist.playlistID > 0) {
        [self fetchPlaylist];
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
