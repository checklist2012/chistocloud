#import "OTSession.h"
#import "OTDownloads.h"
#import "OTRootScreen.h"
#import "OTAPIClient.h"
#import "OTTrackListViewController.h"
#import "OTCompat.h"
#import "OTDetail.h"
#import "OTLocalization.h"
#import "OTPlayer.h"
#import "OTTheme.h"
#import "OTChrome.h"
#import "OTTrackCell.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>

@interface OTTrackListViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation OTTrackListViewController {
    BOOL _offlineOnly;
    NSString *_listTitle;
    OTTrackPageLoader _loader;
    NSMutableArray *_tracks;
    NSArray *_filtered;
    UIImageView *_searchStrip;
    OTSearchField *_search;
    UIButton *_play;
    UIButton *_shuffle;
    UIButton *_sort;
    BOOL _likes;
    long long _likesOwner;
    BOOL _alphabetical;
    NSUInteger _searchPages;
    NSString *_nextHref;
    NSError *_error;
    UITableView *_table;
    OTDetailFooterView *_footer;
    NSUInteger _generation;
    NSUInteger _queueGeneration;
    BOOL _loading;
    BOOL _hasLoaded;
}

+ (instancetype)downloads {
    OTTrackPageLoader loader = ^(NSString *href, void (^done)(NSArray *, NSString *, NSError *)) {
        [OTDownloads loadTracks:^(NSArray *tracks, NSError *error) { done(tracks, nil, error); }];
    };
    OTTrackListViewController *list = [[[self alloc] initWithTitle:OTL(@"Downloads") loader:loader] autorelease];
    list->_offlineOnly = YES;
    [[NSNotificationCenter defaultCenter] addObserver:list selector:@selector(refreshTapped:)
        name:OTDownloadsDidChangeNotification object:nil];
    return list;
}

+ (instancetype)likesForUserID:(long long)userID {
    OTTrackPageLoader loader = ^(NSString *nextHref, void (^completion)(NSArray *tracks, NSString *nextHref, NSError *error)) {
        if (nextHref.length > 0) {
            [[OTAPIClient sharedClient] fetchItemsPageAtHref:nextHref completion:completion];
        } else {
            [[OTAPIClient sharedClient] fetchUserLikes:userID offset:0 completion:completion];
        }
    };
    OTTrackListViewController *list = [[[self alloc] initWithTitle:OTL(@"Liked tracks") loader:loader] autorelease];
    list->_likes = YES;
    list->_likesOwner = userID;
    return list;
}

- (id)initWithTitle:(NSString *)title loader:(OTTrackPageLoader)loader {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _listTitle = [title copy];
    _loader = [loader copy];
    _tracks = [[NSMutableArray alloc] init];
    return self;
}

- (id)initWithTitle:(NSString *)title tracks:(NSArray *)tracks {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _listTitle = [title copy];
    _tracks = [[NSMutableArray alloc] init];
    if ([tracks isKindOfClass:[NSArray class]]) {
        for (id value in tracks) {
            if ([value isKindOfClass:[OTTrack class]]) [_tracks addObject:value];
        }
    }
    _hasLoaded = YES;
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_listTitle release];
    [_loader release];
    _table.delegate = nil;
    _table.dataSource = nil;
    [_search removeTarget:self action:NULL forControlEvents:UIControlEventAllEvents];
    [_filtered release];
    [_tracks release];
    [_nextHref release];
    [_error release];
    [_table release];
    [_footer release];
    [super dealloc];
}

- (NSArray *)visibleTracks {
    return _filtered ?: _tracks;
}

- (BOOL)containsCurrentTrack {
    OTPlayer *player = [OTPlayer sharedPlayer];
    for (OTTrack *track in [self visibleTracks]) if ([player isCurrentTrack:track]) return YES;
    return NO;
}

- (void)styleLikesHeader {
    if (!_likes) return;
    BOOL classic = OTThemeIsClassic();
    _table.tableHeaderView.backgroundColor = OTChromeGroupedBackground();
    _searchStrip.image = classic ? OTChromeBarImage(44) : nil;
    if (classic) {
        OTChromeStyleButton(_play, [UIColor whiteColor], 23);
        OTChromeStyleButton(_shuffle, [UIColor colorWithWhite:0.28f alpha:1], 23);
    } else {
        for (UIButton *button in [NSArray arrayWithObjects:_play, _shuffle, nil]) {
            [button setBackgroundImage:nil forState:UIControlStateNormal];
            button.layer.borderWidth = 0;
            button.backgroundColor = [UIColor clearColor];
        }
    }
    [_shuffle setImage:OTIcon(@"shuffle", 21, classic ? [UIColor whiteColor] : OTColorText()) forState:UIControlStateNormal];
    [_sort setTitleColor:classic ? [UIColor whiteColor] : OTColorText() forState:UIControlStateNormal];
    [_sort setTitleColor:classic ? [UIColor blackColor] : OTColorAccent() forState:UIControlStateSelected];
    [self updatePlay:nil];
}

- (void)updatePlay:(NSNotification *)note {
    if (!_likes) return;
    BOOL pause = [OTPlayer sharedPlayer].playing && [self containsCurrentTrack];
    [_play setImage:OTIcon(pause ? @"pause" : @"play", 20, OTThemeIsClassic() ? [UIColor blackColor] : OTColorBackground()) forState:UIControlStateNormal];
    _play.backgroundColor = OTThemeIsClassic() ? [UIColor whiteColor] : OTColorText();
    _play.accessibilityLabel = OTL(pause ? @"Pause" : @"Play");
    _play.enabled = _shuffle.enabled = [self visibleTracks].count > 0;
}

- (void)playList:(UIButton *)sender {
    NSArray *rows = [self visibleTracks];
    if (!rows.count) return;
    OTPlayer *player = [OTPlayer sharedPlayer];
    if (sender == _play && [self containsCurrentTrack]) {
        [player togglePlayPause];
        return;
    }
    [player playList:rows shuffled:sender == _shuffle];
    _queueGeneration = [OTPlayer sharedPlayer].queueGeneration;
    [self loadQueuePage:nil];
}

- (void)filterTracks {
    if (!_likes) return;
    [_filtered release];
    _filtered = nil;
    NSString *query = [_search.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (query.length || _alphabetical) {
        NSMutableArray *rows = [NSMutableArray array];
        NSStringCompareOptions options = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
        for (OTTrack *track in _tracks) {
            if (!query.length || [(track.title ?: @"") rangeOfString:query options:options].location != NSNotFound ||
                [(track.user.username ?: @"") rangeOfString:query options:options].location != NSNotFound)
                [rows addObject:track];
        }
        if (_alphabetical) [rows sortUsingDescriptors:[NSArray arrayWithObject:
            [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]]];
        _filtered = [rows copy];
    }
    [self updateSearchHint];
    [self updatePlay:nil];
}

- (void)updateSearchHint {
    [_search setSearchHint:[NSString stringWithFormat:OTL(@"Search %lu tracks"), (unsigned long)_tracks.count]];
}

- (void)searchChanged:(UITextField *)bar {
    NSString *text = bar.text;
    _queueGeneration = 0;
    _searchPages = 0;
    [self filterTracks];
    [self updateFooter];
    [_table reloadData];
    if (text.length && _filtered.count < 12 && !_loading && _nextHref && !_error) [self loadNextPage];
}

- (void)submitSearch:(UITextField *)bar {
    [bar resignFirstResponder];
}

- (void)sortTapped {
    _queueGeneration = 0;
    _alphabetical = !_alphabetical;
    _sort.selected = _alphabetical;
    [self filterTracks];
    [_table reloadData];
}

- (void)loadQueuePage:(NSNotification *)note {
    if (![[OTPlayer sharedPlayer] needsPageForQueue:_queueGeneration]) return;
    [self loadNextPage];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(loadQueuePage:)
        name:OTPlayerDidChangeNotification object:nil];
    self.title = _listTitle;
    self.view.backgroundColor = OTThemeIsClassic() ? OTChromeGroupedBackground() : OTColorBackground();
    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = [OTTrackCell height];
    OTStyleTable(_table);
    [self.view addSubview:_table];
    if (_likes) {
        _table.separatorStyle = UITableViewCellSeparatorStyleNone;
        UIView *header = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, _table.bounds.size.width, 106)] autorelease];
        _searchStrip = [[[UIImageView alloc] initWithFrame:CGRectMake(0, 0, header.bounds.size.width, 48)] autorelease];
        _searchStrip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [header addSubview:_searchStrip];
        _search = [[[OTSearchField alloc] initWithFrame:CGRectZero] autorelease];
        [_search addTarget:self action:@selector(searchChanged:) forControlEvents:UIControlEventEditingChanged];
        [_search addTarget:self action:@selector(submitSearch:) forControlEvents:UIControlEventEditingDidEndOnExit];
        [header addSubview:_search];
        [self updateSearchHint];
        _sort = [UIButton buttonWithType:UIButtonTypeCustom];
        [_sort setTitle:@"A↓" forState:UIControlStateNormal];
        _sort.accessibilityLabel = OTL(@"Sort by title");
        [_sort addTarget:self action:@selector(sortTapped) forControlEvents:UIControlEventTouchUpInside];
        [header addSubview:_sort];
        _play = [UIButton buttonWithType:UIButtonTypeCustom];
        _play.layer.cornerRadius = 23;
        _shuffle = [UIButton buttonWithType:UIButtonTypeCustom];
        _shuffle.accessibilityLabel = OTL(@"Shuffle");
        for (UIButton *button in [NSArray arrayWithObjects:_play, _shuffle, nil]) {
            [button addTarget:self action:@selector(playList:) forControlEvents:UIControlEventTouchUpInside];
            [header addSubview:button];
        }
        _table.tableHeaderView = header;
        [self styleLikesHeader];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updatePlay:)
            name:OTPlayerDidChangeNotification object:nil];
    }
    _footer = [[OTDetailFooterView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, _table.bounds.size.width,
                                                                   [OTDetailFooterView preferredHeight])];
    if (_loader) self.navigationItem.rightBarButtonItem = OTRootScreenRefreshItem(self, @selector(refreshTapped:));
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
                                                 name:OTLanguageDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    if (_loader && !_loading && !_hasLoaded && _error == nil) {
        [self reload];
    } else {
        [self updateFooter];
        [_table reloadData];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = OTSafeAreaInsetsForView(self.view);
    CGFloat available = MAX(0.0f, bounds.size.width - safe.left - safe.right);
    CGFloat width = OTDetailReadableWidth(available);
    _table.frame = CGRectMake(safe.left + floorf((available - width) / 2.0f), 0.0f, width, bounds.size.height);
    if (_likes) {
        _search.frame = CGRectMake(12, 6, MAX(0, width - 66), 36);
        _sort.frame = CGRectMake(width - 50, 2, 44, 44);
        _play.frame = CGRectMake(width - 64, 54, 46, 46);
        _shuffle.frame = CGRectMake(width - 118, 54, 46, 46);
    }
    if (_table.tableFooterView == _footer) {
        CGRect frame = _footer.frame;
        frame.size.width = width;
        _footer.frame = frame;
    }
}

- (void)reload {
    if (!_loader) {
        /* the static initializer has no source to fetch again */
        [self updateFooter];
        [_table reloadData];
        return;
    }
    _queueGeneration = 0;
    _generation++;
    _loading = NO;
    [_error release];
    _error = nil;
    [_nextHref release];
    _nextHref = nil;
    [_tracks removeAllObjects];
    [self filterTracks];
    _hasLoaded = NO;
    [self updateFooter];
    [_table reloadData];
    if (_table) {
        [_table setContentOffset:CGPointMake(0.0f, -_table.contentInset.top) animated:NO];
    }
    if (_loader) [self loadPageWithHref:nil];
}

- (void)loadPageWithHref:(NSString *)href {
    if (!_loader || _loading) return;
    _loading = YES;
    [_error release];
    _error = nil;
    [self updateFooter];
    [_table reloadData];
    NSUInteger generation = _generation;
    OTTrackPageLoader loader = _loader;
    NSString *requestHref = [href copy];
    void (^completion)(NSArray *, NSString *, NSError *) = ^(NSArray *tracks, NSString *nextHref, NSError *error) {
        OTDetailPerformOnMain(^{
            [self applyTracks:tracks nextHref:nextHref error:error generation:generation requestHref:requestHref];
        });
    };
    loader(href, completion);
    [requestHref release];
}

- (void)applyTracks:(NSArray *)tracks nextHref:(NSString *)nextHref error:(NSError *)error
         generation:(NSUInteger)generation requestHref:(NSString *)requestHref {
    if (generation != _generation) return;
    _loading = NO;
    if (error != nil || ![tracks isKindOfClass:[NSArray class]]) {
        NSError *failure = error ?: OTDetailMalformedError(OTL(@"The list response was invalid"));
        [_error release];
        _error = [failure retain];
    } else {
        NSUInteger added = 0;
        for (id value in tracks) {
            if ([value isKindOfClass:[OTTrack class]]) {
                if (_likes && _likesOwner == [OTSession sharedSession].user.userID) ((OTTrack *)value).likedByAccount = _likesOwner;
                [_tracks addObject:value];
                added++;
            }
        }
        [_nextHref release];
        _nextHref = [OTDetailSanitizedNextHref(nextHref, requestHref, added) copy];
        _hasLoaded = YES;
        [_error release];
        _error = nil;
    }
    [self filterTracks];
    if (requestHref && !error && _queueGeneration && [tracks isKindOfClass:[NSArray class]]) {
        NSArray *page = tracks;
        if (_filtered) {
            NSMutableArray *matches = [NSMutableArray array];
            for (OTTrack *track in _filtered)
                if ([tracks indexOfObjectIdenticalTo:track] != NSNotFound) [matches addObject:track];
            page = matches;
        }
        [[OTPlayer sharedPlayer] appendPage:page toQueue:_queueGeneration];
    }
    [self updateFooter];
    [_table reloadData];
    if (_search.text.length && _filtered.count < 12 && _nextHref && !_error && !_loading && _searchPages < 10 && self.view.window) {
        _searchPages++;
        [self loadNextPage];
    }
}

- (void)loadNextPage {
    if (!_loader || _loading || _error != nil || _nextHref == nil) return;
    [self loadPageWithHref:_nextHref];
}

- (void)updateFooter {
    if (!_table) return;
    NSString *loadingText = nil;
    NSString *message = nil;
    NSString *retry = nil;
    if (_loading) {
        loadingText = _tracks.count > 0 ? OTL(@"Loading more tracks...") : OTL(@"Loading tracks...");
    } else if (_error != nil) {
        message = _tracks.count > 0 ? OTL(@"Could not load more tracks.") : OTL(@"Could not load tracks.");
        retry = OTL(@"Try again");
    } else if (![self visibleTracks].count) {
        message = OTL(@"No tracks yet.");
        if (_nextHref != nil) retry = OTL(@"Load more");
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

- (void)footerRetryTapped:(id)sender {
    if (_loading) return;
    if (_loader && _nextHref != nil) {
        [self loadNextPage];
    } else {
        [self reload];
    }
}

- (void)refreshTapped:(id)sender {
    [self reload];
}

- (void)languageChanged:(NSNotification *)notification {
    [self updateSearchHint];
    if (_loader) self.navigationItem.rightBarButtonItem = OTRootScreenRefreshItem(self, @selector(refreshTapped:));
    [self updateFooter];
    [_table reloadData];
}

- (void)themeChanged:(NSNotification *)notification {
    self.view.backgroundColor = OTThemeIsClassic() ? OTChromeGroupedBackground() : OTColorBackground();
    OTStyleTable(_table);
    [self styleLikesHeader];
    [_footer setNeedsLayout];
    [_table reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[self visibleTracks].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString * const identifier = @"OTTrackCell";
    OTTrackCell *cell = (OTTrackCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[[OTTrackCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier] autorelease];
    OTTrack *track = [[self visibleTracks] objectAtIndex:(NSUInteger)indexPath.row];
    cell.hidePlayCount = _offlineOnly;
    [cell configureWithTrack:track];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [OTTrackCell height];
}


- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [_search resignFirstResponder];
    NSArray *queue = [NSArray arrayWithArray:[self visibleTracks]];
    if ((NSUInteger)indexPath.row >= queue.count) return;
    [[OTPlayer sharedPlayer] playTracks:queue startingAt:(NSUInteger)indexPath.row];
    _queueGeneration = [OTPlayer sharedPlayer].queueGeneration;
    [self loadQueuePage:nil];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != _table || !_loader || _loading || _error != nil || _nextHref == nil) return;
    if (_search.text.length && !scrollView.dragging && !scrollView.decelerating) return;
    CGFloat threshold = 120.0f;
    if (scrollView.contentOffset.y + scrollView.bounds.size.height >= scrollView.contentSize.height - threshold) {
        [self loadNextPage];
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
