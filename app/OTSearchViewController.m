#import "OTSearchViewController.h"
#import "ot_search_field.h"
#import <QuartzCore/QuartzCore.h>
#import "OTCompat.h"
#import "OTTextLabel.h"
#import "OTRootScreen.h"
#import "OTAPIClient.h"
#import "OTSettings.h"
#import "OTPlayer.h"
#import "OTUserViewController.h"
#import "OTPlaylistViewController.h"
#import "OTTrackCell.h"
#import "OTUserCell.h"
#import "OTPlaylistCell.h"
#import "OTTheme.h"
#import "OTFormat.h"
#import "OTChrome.h"
#import "OTLocalization.h"
#import "OTModels.h"
#import <dispatch/dispatch.h>
#include <math.h>



typedef enum {
    OTSearchScopeTracks = 0,
    OTSearchScopePeople,
    OTSearchScopePlaylists
} OTSearchScope;

typedef enum {
    OTSearchStateIdle = 0,
    OTSearchStateLoading,
    OTSearchStateLoaded,
    OTSearchStateFailed
} OTSearchState;

/* UIScrollViewKeyboardDismissModeOnDrag is 1; the mode and its setter are absent from the ios 6.1 sdk */
static void OTSearchEnableKeyboardDismissOnDrag(UIScrollView *scrollView) {
    SEL selector = NSSelectorFromString(@"setKeyboardDismissMode:");
    if (scrollView == nil || ![scrollView respondsToSelector:selector]) return;
    NSMethodSignature *signature = [scrollView methodSignatureForSelector:selector];
    if (signature == nil) return;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    [invocation setTarget:scrollView];
    [invocation setSelector:selector];
    NSInteger mode = 1;
    [invocation setArgument:&mode atIndex:2];
    [invocation invoke];
}

@interface OTSearchViewController () <UITableViewDataSource, UITableViewDelegate> {
    OTSearchField *_searchBar;
    UISegmentedControl *_segments;
    NSArray *_scopeButtons;
    UITableView *_table;
    NSArray *_results;
    NSString *_nextHref;
    NSString *_query;
    NSCache *_searchCache;
    OTSearchState _state;
    NSUInteger _generation;
    NSUInteger _queueGeneration;
    BOOL _loadingMore;
    BOOL _pageFailed;
    CGFloat _layoutWidth;
}
- (void)layoutContent;
- (OTSearchScope)currentScope;
- (Class)resultClassForScope;
- (NSString *)trimmedSearchBarText;
- (void)resetToIdle;
- (void)performSearchForQuery:(NSString *)query;
- (void)finishFirstPageWithItems:(NSArray *)items nextHref:(NSString *)nextHref error:(NSError *)error;
- (NSArray *)validatedResultsFromArray:(NSArray *)items;
- (NSString *)sanitizedNextHref:(NSString *)nextHref previousHref:(NSString *)previousHref itemCount:(NSUInteger)itemCount;
- (void)loadNextPage;
- (NSIndexPath *)footerIndexPath;
- (OTRootScreenStatusCell *)statusCell;
- (void)retrySearch:(id)sender;
- (void)retryNextPage:(id)sender;
@end

@implementation OTSearchViewController

- (id)init {
    self = [super init];
    if (self) {
        _state = OTSearchStateIdle;
        _layoutWidth = -1.0f;
        _searchCache = [[NSCache alloc] init];
        [_searchCache setCountLimit:24];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_searchBar removeTarget:self action:NULL forControlEvents:UIControlEventAllEvents];
    [_searchBar release];
    [_segments release];
    [_scopeButtons release];
    [_table release];
    [_results release];
    [_nextHref release];
    [_searchCache release];
    [_query release];
    [super dealloc];
}

- (void)loadQueuePage:(NSNotification *)note {
    if (![[OTPlayer sharedPlayer] needsPageForQueue:_queueGeneration]) return;
    [self loadNextPage];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(loadQueuePage:)
        name:OTPlayerDidChangeNotification object:nil];
    self.title = OTL(@"Search");
    self.view.backgroundColor = OTChromeGroupedBackground();

    _searchBar = [[OTSearchField alloc] initWithFrame:CGRectZero];
    [_searchBar addTarget:self action:@selector(submitSearch:) forControlEvents:UIControlEventEditingDidEndOnExit];
    [_searchBar setSearchHint:OTL(@"Search Soundcloak")];
    [self.view addSubview:_searchBar];

    _segments = [[UISegmentedControl alloc] initWithItems:
                 [NSArray arrayWithObjects:OTL(@"Tracks"), OTL(@"People"), OTL(@"Playlists"), nil]];
    _segments.segmentedControlStyle = UISegmentedControlStyleBar;
    _segments.selectedSegmentIndex = 0;
    _segments.tintColor = OTColorAccent();
    [_segments addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_segments];

    NSMutableArray *buttons = [NSMutableArray array];
    for (NSUInteger i = 0; i < _segments.numberOfSegments; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        button.layer.cornerRadius = 16;
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        [button addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:button];
        [buttons addObject:button];
    }
    _scopeButtons = [buttons copy];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.dataSource = self;
    _table.delegate = self;
    _table.alwaysBounceVertical = YES;
    OTStyleTable(_table);
    [self.view addSubview:_table];
    OTSearchEnableKeyboardDismissOnDrag(_table);

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
                                                 name:OTLanguageDidChangeNotification object:nil];
    [self layoutContent];
    [_table reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutContent];
}



- (void)layoutScopeButtonsInFrame:(CGRect)frame {
    CGFloat titles = 0;
    for (UIButton *button in _scopeButtons) {
        button.titleLabel.font = OTModernFont(14, YES);
        [button setTitle:[_segments titleForSegmentAtIndex:button.tag] forState:UIControlStateNormal];
        titles += ceil(OTTextSize(button.currentTitle, button.titleLabel.font).width);
        button.selected = button.tag == _segments.selectedSegmentIndex;
        button.backgroundColor = button.selected ? OTColorText() : OTColorSurfaceHigh();
        [button setTitleColor:OTColorText() forState:UIControlStateNormal];
        [button setTitleColor:OTColorBackground() forState:UIControlStateSelected];
    }
    CGFloat padding = ot_search_scope_padding(frame.size.width, titles);
    CGFloat scale = MIN(1, MAX(0, frame.size.width - 48) / MAX(1, titles));
    CGFloat x = frame.origin.x + 16;
    for (UIButton *button in _scopeButtons) {
        CGFloat width = floor(ceil(OTTextSize(button.currentTitle, button.titleLabel.font).width) * scale);
        button.frame = CGRectMake(x, frame.origin.y, width + 2 * padding, frame.size.height);
        x = CGRectGetMaxX(button.frame) + 8;
    }
}

- (void)layoutContent {
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = OTSafeAreaInsetsForView(self.view);
    CGRect content = OTRootScreenReadableFrame(UIEdgeInsetsInsetRect(bounds, UIEdgeInsetsMake(0, safe.left, 0, safe.right)));
    BOOL idle = _state == OTSearchStateIdle;
    if (idle && OTIsPad()) {
        CGFloat available = bounds.size.width - safe.left - safe.right;
        content.size.width = MIN(1080, MAX(0, available - 20));
        content.origin.x = safe.left + floor((available - content.size.width) / 2);
    }
    _searchBar.frame = CGRectMake(content.origin.x + 14, 6, MAX(0, content.size.width - 28), 36);
    CGFloat y = 48;
    _segments.hidden = YES;
    for (UIButton *button in _scopeButtons) button.hidden = NO;
    {
        [self layoutScopeButtonsInFrame:CGRectMake(content.origin.x, y + 4, content.size.width, 32)];
        y += 44;
    }
    _table.frame = CGRectMake(content.origin.x, y, content.size.width, MAX(0, bounds.size.height - y));
    if (_table.tableHeaderView) _table.tableHeaderView = nil;
    if (fabsf((float)(content.size.width - _layoutWidth)) > 0.5f) {
        _layoutWidth = content.size.width;
        [_table reloadData];
    }
}

- (OTSearchScope)currentScope {
    NSInteger index = _segments.selectedSegmentIndex;
    if (index == 1) return OTSearchScopePeople;
    if (index == 2) return OTSearchScopePlaylists;
    return OTSearchScopeTracks;
}

- (Class)resultClassForScope {
    switch ([self currentScope]) {
        case OTSearchScopeTracks: return [OTTrack class];
        case OTSearchScopePeople: return [OTUser class];
        default: return [OTPlaylist class];
    }
}


- (NSString *)trimmedSearchBarText {
    NSString *text = _searchBar.text;
    if (![text isKindOfClass:[NSString class]]) return @"";
    return [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}


- (void)resetToIdle {
    _generation++;
    [[OTAPIClient searchClient] cancelSearchRequests];
    _queueGeneration = 0;
    [_query release];
    _query = nil;
    [_results release];
    _results = nil;
    [_nextHref release];
    _nextHref = nil;
    _state = OTSearchStateIdle;
    [self layoutContent];
    _loadingMore = NO;
    _pageFailed = NO;
    if (self.isViewLoaded) {
        [_table reloadData];
        [_table setContentOffset:CGPointZero animated:NO];
    }
}

- (void)performSearchForQuery:(NSString *)query {
    if (![query isKindOfClass:[NSString class]] ||
        query.length == 0) {
        [self resetToIdle];
        return;
    }

    NSUInteger generation = ++_generation;
    OTAPIClient *client = [OTAPIClient searchClient];
    [client cancelSearchRequests];

    _queueGeneration = 0;

    [_query release];
    _query = [query copy];

    [_results release];
    _results = nil;

    [_nextHref release];
    _nextHref = nil;

    _loadingMore = NO;
    _pageFailed = NO;

    OTSearchScope scope = [self currentScope];
    OTSettings *settings = [OTSettings sharedSettings];
    int32_t instanceGeneration = [settings soundcloakGeneration];

    NSArray *cacheKey = [NSArray arrayWithObjects:
        [settings soundcloakInstance] ?: @"",
        [NSNumber numberWithInt:instanceGeneration],
        [NSNumber numberWithInteger:scope],
        query,
        nil];

    NSDictionary *cached = [_searchCache objectForKey:cacheKey];

    NSTimeInterval now =
        [[NSProcessInfo processInfo] systemUptime];

    if (cached) {
        NSTimeInterval age =
            now - [[cached objectForKey:@"time"] doubleValue];

        if (age >= 0 && age < 60.0) {
            [self finishFirstPageWithItems:
                [cached objectForKey:@"items"]
                nextHref:[cached objectForKey:@"next"]
                error:nil];

            [self layoutContent];
            [_table setContentOffset:CGPointZero animated:NO];
            return;
        }

        [_searchCache removeObjectForKey:cacheKey];
    }

    _state = OTSearchStateLoading;
    [self layoutContent];
    [_table reloadData];
    [_table setContentOffset:CGPointZero animated:NO];

    void (^complete)(NSArray *, NSString *, NSError *) =
        ^(NSArray *items, NSString *nextHref, NSError *error) {
            if (generation != _generation) return;

            if (instanceGeneration !=
                [[OTSettings sharedSettings] soundcloakGeneration]) {
                [self resetToIdle];
                return;
            }

            [self finishFirstPageWithItems:items
                nextHref:nextHref error:error];

            if (_state == OTSearchStateLoaded && _results) {
                NSDictionary *entry =
                    [NSDictionary dictionaryWithObjectsAndKeys:
                        _results, @"items",
                        _nextHref ?: @"", @"next",
                        [NSNumber numberWithDouble:
                            [[NSProcessInfo processInfo] systemUptime]],
                        @"time", nil];

                [_searchCache setObject:entry forKey:cacheKey];
            }
        };

    switch (scope) {
        case OTSearchScopeTracks:
            [client searchTracks:query offset:0 completion:complete];
            break;
        case OTSearchScopePeople:
            [client searchUsers:query offset:0 completion:complete];
            break;
        case OTSearchScopePlaylists:
            [client searchPlaylists:query offset:0 completion:complete];
            break;
    }
}

- (NSArray *)validatedResultsFromArray:(NSArray *)items {
    NSMutableArray *valid = [NSMutableArray array];
    Class expected = [self resultClassForScope];
    for (id item in items) {
        if ([item isKindOfClass:expected]) [valid addObject:item];
        else NSLog(@"chistocloud: search returned an unexpected item");
    }
    return valid;
}

- (NSString *)sanitizedNextHref:(NSString *)nextHref previousHref:(NSString *)previousHref itemCount:(NSUInteger)itemCount {
    if (itemCount == 0) return nil;
    if (![nextHref isKindOfClass:[NSString class]] || nextHref.length == 0) return nil;
    if (previousHref != nil && [nextHref isEqualToString:previousHref]) return nil;
    return nextHref;
}

- (void)finishFirstPageWithItems:(NSArray *)items nextHref:(NSString *)nextHref error:(NSError *)error {
    if (error != nil || ![items isKindOfClass:[NSArray class]]) {
        _state = OTSearchStateFailed;
        [_results release];
        _results = nil;
        [_nextHref release];
        _nextHref = nil;
        if (error != nil) NSLog(@"chistocloud: search failed: %@", error);
        else NSLog(@"chistocloud: the search response was not an array");
    } else {
        NSArray *valid = [self validatedResultsFromArray:items];
        _state = OTSearchStateLoaded;
        [_results release];
        _results = [valid copy];
        NSString *next = [self sanitizedNextHref:nextHref previousHref:nil itemCount:valid.count];
        [_nextHref release];
        _nextHref = [next copy];
        _pageFailed = NO;
        _loadingMore = NO;
    }
    [_table reloadData];
}

- (NSIndexPath *)footerIndexPath {
    if (_state != OTSearchStateLoaded || _nextHref.length == 0 || _results.count == 0) return nil;
    return [NSIndexPath indexPathForRow:(NSInteger)_results.count inSection:0];
}

- (void)loadNextPage {
    if (_state != OTSearchStateLoaded || _pageFailed || _loadingMore) return;
    if (_nextHref.length == 0) return;
    NSString *href = [[_nextHref copy] autorelease];
    NSUInteger generation = _generation;
    _loadingMore = YES;
    _pageFailed = NO;
    [_table reloadData];
    [[OTAPIClient searchClient] fetchItemsPageAtHref:href completion:^(NSArray *items, NSString *nextHref, NSError *error) {
        if (generation != _generation) return;
        _loadingMore = NO;
        if (error != nil || ![items isKindOfClass:[NSArray class]]) {
            _pageFailed = YES;
            if (error != nil) NSLog(@"chistocloud: could not load the next search page: %@", error);
            else NSLog(@"chistocloud: the search page response was not an array");
        } else {
            NSArray *valid = [self validatedResultsFromArray:items];
            if (valid.count > 0 && _results != nil) {
                NSMutableArray *merged = [NSMutableArray arrayWithArray:_results];
                [merged addObjectsFromArray:valid];
                [_results release];
                _results = [merged copy];
            }
            NSString *next = [self sanitizedNextHref:nextHref previousHref:href itemCount:valid.count];
            [_nextHref release];
            _nextHref = [next copy];
            _pageFailed = NO;
            [[OTPlayer sharedPlayer] appendPage:valid toQueue:_queueGeneration];
        }
        [_table reloadData];
    }];
}

- (void)retrySearch:(id)sender {
    NSString *trimmed = [self trimmedSearchBarText];
    if (trimmed.length == 0) {
        [self resetToIdle];
        return;
    }
    [self performSearchForQuery:trimmed];
}

- (void)retryNextPage:(id)sender {
    if (_state != OTSearchStateLoaded || _nextHref.length == 0 || _loadingMore) return;
    _pageFailed = NO;
    [self loadNextPage];
}

- (OTRootScreenStatusCell *)statusCell {
    OTRootScreenStatusCell *cell = (OTRootScreenStatusCell *)[_table dequeueReusableCellWithIdentifier:@"OTSearchStatusCell"];
    if (!cell) {
        cell = [[[OTRootScreenStatusCell alloc] initWithStyle:UITableViewCellStyleDefault
                                               reuseIdentifier:@"OTSearchStatusCell"] autorelease];
    }
    return cell;
}

- (void)scopeChanged:(id)sender {
    if (sender != _segments) {
        NSInteger index = [(UIButton *)sender tag];
        if (index == _segments.selectedSegmentIndex) return;
        _segments.selectedSegmentIndex = index;
    }

    NSString *query = [self trimmedSearchBarText];
    if (_query.length > 0 && [query isEqualToString:_query]) {
        [self performSearchForQuery:query];
    } else {
        [self resetToIdle];
    }
}



- (void)submitSearch:(UITextField *)searchBar {
    NSString *query = [self trimmedSearchBarText];
    [searchBar resignFirstResponder];
    if (query.length == 0) {
        [self resetToIdle];
        return;
    }
    [self performSearchForQuery:query];
}

- (void)themeChanged:(NSNotification *)note {
    self.view.backgroundColor = OTChromeGroupedBackground();
    OTStyleTable(_table);
    [self languageChanged:note];
}

- (void)languageChanged:(NSNotification *)note {
    self.title = OTL(@"Search");
    if (!self.isViewLoaded) return;
    [_searchBar setSearchHint:OTL(@"Search Soundcloak")];
    _table.tableHeaderView = nil;
    [_segments setTitle:OTL(@"Tracks") forSegmentAtIndex:0];
    [_segments setTitle:OTL(@"People") forSegmentAtIndex:1];
    [_segments setTitle:OTL(@"Playlists") forSegmentAtIndex:2];
    [self layoutContent];
    [_table reloadData];
}



- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (_state == OTSearchStateIdle) return 0;
    if (_state == OTSearchStateLoaded) {
        if (_results.count == 0) return 1;
        return (NSInteger)_results.count + (_nextHref.length > 0 ? 1 : 0);
    }
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_state == OTSearchStateIdle) return [self statusCell];
    if (_state == OTSearchStateLoading) {
        OTRootScreenStatusCell *cell = [self statusCell];
        [cell configureWithMessage:OTL(@"Searching...") showsSpinner:YES actionTitle:nil target:nil action:NULL];
        return cell;
    }
    if (_state == OTSearchStateFailed) {
        OTRootScreenStatusCell *cell = [self statusCell];
        [cell configureWithMessage:OTL(@"Couldn't complete the search") showsSpinner:NO
                       actionTitle:OTL(@"Try again") target:self action:@selector(retrySearch:)];
        return cell;
    }
    if (_results.count == 0) {
        OTRootScreenStatusCell *cell = [self statusCell];
        NSString *message = [NSString stringWithFormat:OTL(@"No results for \"%@\""), _query ?: @""];
        [cell configureWithMessage:message showsSpinner:NO actionTitle:nil target:nil action:NULL];
        return cell;
    }
    if (indexPath.row < (NSInteger)_results.count) {
        OTSearchScope scope = [self currentScope];
        if (scope == OTSearchScopeTracks) {
            OTTrackCell *cell = (OTTrackCell *)[tableView dequeueReusableCellWithIdentifier:@"OTSearchTrackCell"];
            if (!cell) {
                cell = [[[OTTrackCell alloc] initWithStyle:UITableViewCellStyleDefault
                                           reuseIdentifier:@"OTSearchTrackCell"] autorelease];
            }
            OTStyleCell(cell);
            [cell configureWithTrack:[_results objectAtIndex:(NSUInteger)indexPath.row]];
            return cell;
        }
        if (scope == OTSearchScopePeople) {
            OTUserCell *cell = (OTUserCell *)[tableView dequeueReusableCellWithIdentifier:@"OTSearchUserCell"];
            if (!cell) {
                cell = [[[OTUserCell alloc] initWithStyle:UITableViewCellStyleDefault
                                          reuseIdentifier:@"OTSearchUserCell"] autorelease];
            }
            OTStyleCell(cell);
            [cell configureWithUser:[_results objectAtIndex:(NSUInteger)indexPath.row]];
            return cell;
        }
        OTPlaylistCell *cell = (OTPlaylistCell *)[tableView dequeueReusableCellWithIdentifier:@"OTSearchPlaylistCell"];
        if (!cell) {
            cell = [[[OTPlaylistCell alloc] initWithStyle:UITableViewCellStyleDefault
                                          reuseIdentifier:@"OTSearchPlaylistCell"] autorelease];
        }
        OTStyleCell(cell);
        [cell configureWithPlaylist:[_results objectAtIndex:(NSUInteger)indexPath.row]];
        return cell;
    }
    OTRootScreenStatusCell *cell = [self statusCell];
    if (_pageFailed) {
        [cell configureWithMessage:OTL(@"Couldn't load more") showsSpinner:NO
                       actionTitle:OTL(@"Try again") target:self action:@selector(retryNextPage:)];
    } else {
        [cell configureWithMessage:OTL(@"Loading more...") showsSpinner:YES actionTitle:nil target:nil action:NULL];
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (_state == OTSearchStateIdle) return 0;
    if (_state == OTSearchStateLoading) return [OTRootScreenStatusCell heightWithAction:NO];
    if (_state == OTSearchStateFailed) return [OTRootScreenStatusCell heightWithAction:YES];
    if (_results.count == 0) return [OTRootScreenStatusCell heightWithAction:NO];
    if (indexPath.row < (NSInteger)_results.count) {
        OTSearchScope scope = [self currentScope];
        if (scope == OTSearchScopeTracks) return [OTTrackCell height];
        if (scope == OTSearchScopePeople) return [OTUserCell height];
        return [OTPlaylistCell height];
    }
    return [OTRootScreenStatusCell heightWithAction:_pageFailed];
}



- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    NSIndexPath *footer = [self footerIndexPath];
    if (footer == nil || ![footer isEqual:indexPath]) return;
    if (_loadingMore || _pageFailed) return;
    /* reloading from inside a display callback can disturb the table's own layout pass */
    OTSearchViewController *blockSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [blockSelf loadNextPage];
    });
}


- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (![_table respondsToSelector:NSSelectorFromString(@"setKeyboardDismissMode:")]) {
        [_searchBar resignFirstResponder];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (_state == OTSearchStateIdle) return;
    if (_state != OTSearchStateLoaded) return;
    if (indexPath.row >= (NSInteger)_results.count) return;
    [_searchBar resignFirstResponder];
    id item = [_results objectAtIndex:(NSUInteger)indexPath.row];
    OTSearchScope scope = [self currentScope];
    if (scope == OTSearchScopeTracks) {
        [[OTPlayer sharedPlayer]
            playTracks:_results
            startingAt:(NSUInteger)indexPath.row];
        _queueGeneration = [OTPlayer sharedPlayer].queueGeneration;
        [self loadQueuePage:nil];
    } else if (scope == OTSearchScopePeople) {
        OTUserViewController *controller = [[[OTUserViewController alloc] initWithUser:(OTUser *)item] autorelease];
        [self.navigationController pushViewController:controller animated:YES];
    } else {
        OTPlaylistViewController *controller = [[[OTPlaylistViewController alloc] initWithPlaylist:(OTPlaylist *)item] autorelease];
        [self.navigationController pushViewController:controller animated:YES];
    }
}

@end
