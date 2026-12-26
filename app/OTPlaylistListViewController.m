#import "OTDownloads.h"
#import "OTRootScreen.h"
#import "OTAPIClient.h"
#import "OTTrackListViewController.h"
#import "OTPlaylistListViewController.h"
#import "OTCompat.h"
#import "OTDetail.h"
#import "OTLocalization.h"
#import "OTPlaylistCell.h"
#import "OTPlaylistViewController.h"
#import "OTTheme.h"
#include <math.h>

@interface OTPlaylistListViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation OTPlaylistListViewController {
    NSString *_listTitle;
    OTPlaylistPageLoader _loader;
    NSMutableArray *_playlists;
    NSString *_nextHref;
    NSError *_error;
    UITableView *_table;
    OTDetailFooterView *_footer;
    NSUInteger _generation;
    BOOL _loading;
    BOOL _hasLoaded;
}

+ (instancetype)downloads {
    OTPlaylistPageLoader loader = ^(NSString *href, void (^done)(NSArray *, NSString *, NSError *)) {
        [OTDownloads loadPlaylists:^(NSArray *items, NSError *error) { done(items, nil, error); }];
    };
    OTPlaylistListViewController *page = [[[self alloc] initWithTitle:OTL(@"Downloaded playlists") loader:loader] autorelease];
    [[NSNotificationCenter defaultCenter] addObserver:page selector:@selector(downloadsChanged:)
        name:OTDownloadsDidChangeNotification object:nil];
    return page;
}

- (void)downloadsChanged:(NSNotification *)note {
    if (self.isViewLoaded) [self reload];
}

- (id)initWithTitle:(NSString *)title loader:(OTPlaylistPageLoader)loader {
    self = [super initWithNibName:nil bundle:nil];
    if (!self) return nil;
    _listTitle = [title copy];
    _loader = [loader copy];
    _playlists = [[NSMutableArray alloc] init];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_listTitle release];
    [_loader release];
    [_playlists release];
    [_nextHref release];
    [_error release];
    [_table release];
    [_footer release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _listTitle;
    self.view.backgroundColor = OTColorBackground();
    _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = [OTPlaylistCell height];
    OTStyleTable(_table);
    [self.view addSubview:_table];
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
    if (_table.tableFooterView == _footer) {
        CGRect frame = _footer.frame;
        frame.size.width = width;
        _footer.frame = frame;
    }
}

- (void)reload {
    _generation++;
    _loading = NO;
    [_error release];
    _error = nil;
    [_nextHref release];
    _nextHref = nil;
    [_playlists removeAllObjects];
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
    OTPlaylistPageLoader loader = _loader;
    NSString *requestHref = [href copy];
    void (^completion)(NSArray *, NSString *, NSError *) = ^(NSArray *playlists, NSString *nextHref, NSError *error) {
        OTDetailPerformOnMain(^{
            [self applyPlaylists:playlists nextHref:nextHref error:error generation:generation requestHref:requestHref];
        });
    };
    loader(href, completion);
    [requestHref release];
}

- (void)applyPlaylists:(NSArray *)playlists nextHref:(NSString *)nextHref error:(NSError *)error
            generation:(NSUInteger)generation requestHref:(NSString *)requestHref {
    if (generation != _generation) return;
    _loading = NO;
    if (error != nil || ![playlists isKindOfClass:[NSArray class]]) {
        NSError *failure = error ?: OTDetailMalformedError(OTL(@"The list response was invalid"));
        [_error release];
        _error = [failure retain];
    } else {
        NSUInteger added = 0;
        for (id value in playlists) {
            if ([value isKindOfClass:[OTPlaylist class]]) {
                [_playlists addObject:value];
                added++;
            }
        }
        [_nextHref release];
        _nextHref = [OTDetailSanitizedNextHref(nextHref, requestHref, added) copy];
        _hasLoaded = YES;
        [_error release];
        _error = nil;
    }
    [self updateFooter];
    [_table reloadData];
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
        loadingText = _playlists.count > 0 ? OTL(@"Loading more playlists...") : OTL(@"Loading playlists...");
    } else if (_error != nil) {
        message = _playlists.count > 0 ? OTL(@"Could not load more playlists.") : OTL(@"Could not load playlists.");
        retry = OTL(@"Try again");
    } else if (_playlists.count == 0) {
        message = OTL(@"No playlists yet.");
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
    if (_loader) self.navigationItem.rightBarButtonItem = OTRootScreenRefreshItem(self, @selector(refreshTapped:));
    [self updateFooter];
    [_table reloadData];
}

- (void)themeChanged:(NSNotification *)notification {
    self.view.backgroundColor = OTColorBackground();
    OTStyleTable(_table);
    [_footer setNeedsLayout];
    [_table reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[_playlists count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString * const identifier = @"OTPlaylistCell";
    OTPlaylistCell *cell = (OTPlaylistCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[[OTPlaylistCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier] autorelease];
    OTPlaylist *playlist = [_playlists objectAtIndex:(NSUInteger)indexPath.row];
    [cell configureWithPlaylist:playlist];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [OTPlaylistCell height];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row >= _playlists.count || !self.navigationController) return;
    OTPlaylist *playlist = [_playlists objectAtIndex:(NSUInteger)indexPath.row];
    if ([playlist.urn hasPrefix:@"soundcloud:system-playlists:"]) {
        OTTrackPageLoader loader = ^(NSString *href, void (^done)(NSArray *, NSString *, NSError *)) {
            [[OTAPIClient sharedClient] fetchSystemPlaylist:playlist.urn completion:^(NSArray *items, NSError *error) {
                done(items, nil, error);
            }];
        };
        OTTrackListViewController *page = [[[OTTrackListViewController alloc] initWithTitle:playlist.title loader:loader] autorelease];
        [self.navigationController pushViewController:page animated:YES];
        return;
    }
    OTPlaylistViewController *controller = [[OTPlaylistViewController alloc] initWithPlaylist:playlist];
    [self.navigationController pushViewController:controller animated:YES];
    [controller release];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != _table || !_loader || _loading || _error != nil || _nextHref == nil) return;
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
