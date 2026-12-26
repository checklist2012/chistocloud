#import "OTLibraryViewController.h"
#import "OTCompat.h"
#import "OTRootScreen.h"
#import "OTTrackListViewController.h"
#import "OTPlaylistListViewController.h"
#import "OTTheme.h"
#import "OTLocalization.h"
#import "OTSettingsViewController.h"

@interface OTLibraryViewController () <UITableViewDataSource, UITableViewDelegate> {
    UITableView *_table;
}
- (void)showSettings;
- (void)languageChanged:(NSNotification *)note;
@end

@implementation OTLibraryViewController

- (id)init {
    return [super init];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_table release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = OTColorCanvas();

    _table = [[UITableView alloc]
        initWithFrame:OTRootScreenReadableFrame(self.view.bounds)
        style:UITableViewStylePlain];

    _table.dataSource = self;
    _table.delegate = self;

    OTStyleTable(_table);
    [self.view addSubview:_table];

    [[NSNotificationCenter defaultCenter]
        addObserver:self
        selector:@selector(languageChanged:)
        name:OTLanguageDidChangeNotification
        object:nil];

    [self languageChanged:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _table.frame = OTRootScreenReadableFrame(self.view.bounds);
}

- (void)languageChanged:(NSNotification *)note {
    (void)note;

    self.title = OTL(@"Library");

    UIBarButtonItem *gear = [[[UIBarButtonItem alloc] initWithTitle:OTL(@"Settings")
        style:UIBarButtonItemStylePlain target:self action:@selector(showSettings)] autorelease];
    gear.tintColor = OTColorAccent();

    self.navigationItem.leftBarButtonItem = gear;
    self.navigationItem.rightBarButtonItem = nil;

    [_table reloadData];
}

- (void)showSettings {
    OTSettingsViewController *page =
        [[[OTSettingsViewController alloc] init] autorelease];

    [self.navigationController pushViewController:page animated:YES];
}

- (void)refreshHistory {
    if (self.isViewLoaded) [_table reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 2;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return 0.0f;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return OTIsPad() ? 54.0f : 48.0f;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"OTDownloadsCell"];
    if (!cell) {
        cell = [[[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleDefault
            reuseIdentifier:@"OTDownloadsCell"] autorelease];
    }
    OTStyleCell(cell);
    cell.backgroundColor = OTColorCanvas();
    cell.textLabel.font = [UIFont systemFontOfSize:16];
    cell.textLabel.text = OTL(indexPath.row == 0 ? @"Downloads" : @"Downloaded playlists");
    cell.textLabel.textColor = OTColorText();
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UIViewController *page = indexPath.row == 0 ?
        (UIViewController *)[OTTrackListViewController downloads] : (UIViewController *)[OTPlaylistListViewController downloads];
    [self.navigationController pushViewController:page animated:YES];
}

@end
