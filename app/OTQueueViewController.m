#import "OTTextLabel.h"
#import "OTQueueViewController.h"
#import "OTPlayer.h"
#import "OTTrackMenu.h"
#import "OTModels.h"
#import "OTTheme.h"
#import "OTChrome.h"
#import "OTFormat.h"
#import "OTLocalization.h"
#import "OTCompat.h"

static const CGFloat OTQueueRowHeight = 56.0f;
static const CGFloat OTQueueRowHeightPad = 64.0f;

@interface OTQueueTrackCell : UITableViewCell {
    UILabel *_titleLabel;
    UILabel *_artistLabel;
    UIImageView *_currentMark;
}
- (void)configureWithTrack:(OTTrack *)track current:(BOOL)current;
@end

@implementation OTQueueTrackCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    OTStyleCell(self);
    _titleLabel = [[OTTextLabel alloc] initWithFrame:CGRectZero];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.font = OTFont(OTIsPad() ? 17.0f : 15.0f, YES);
    _titleLabel.lineBreakMode = OTLineBreakTailTruncation;
    _titleLabel.numberOfLines = 1;
    [self.contentView addSubview:_titleLabel];
    _artistLabel = [[OTTextLabel alloc] initWithFrame:CGRectZero];
    _artistLabel.backgroundColor = [UIColor clearColor];
    _artistLabel.textColor = OTColorTextSecondary();
    _artistLabel.font = OTFont(OTIsPad() ? 13.0f : 12.0f, NO);
    _artistLabel.lineBreakMode = OTLineBreakTailTruncation;
    _artistLabel.numberOfLines = 1;
    [self.contentView addSubview:_artistLabel];
    _currentMark = [[UIImageView alloc] initWithImage:OTIcon(@"play", 14.0f, OTColorAccent())];
    _currentMark.contentMode = UIViewContentModeCenter;
    return self;
}

- (void)dealloc {
    [_titleLabel release];
    [_artistLabel release];
    [_currentMark release];
    [super dealloc];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _titleLabel.text = @"";
    _artistLabel.text = @"";
    self.accessoryView = nil;
}

- (void)configureWithTrack:(OTTrack *)track current:(BOOL)current {
    _titleLabel.text = track.title ?: @"";
    _artistLabel.text = (track.user && track.user.username.length) ? track.user.username : @"";
    _titleLabel.textColor = current ? OTColorAccent() : OTColorText();
    self.accessoryView = current ? _currentMark : nil;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;
    BOOL pad = OTIsPad();
    CGFloat margin = pad ? 14.0f : 10.0f;
    CGFloat textX = margin;
    CGFloat textWidth = MAX(0.0f, width - textX - margin);
    CGFloat titleHeight = 20.0f;
    CGFloat artistHeight = 17.0f;
    CGFloat textTop = MAX(0.0f, floorf((height - titleHeight - artistHeight - 1.0f) * 0.5f));
    _titleLabel.frame = CGRectMake(textX, textTop, textWidth, titleHeight);
    _artistLabel.frame = CGRectMake(textX, textTop + titleHeight + 1.0f, textWidth, artistHeight);
}

@end

@interface OTQueueViewController ()
- (void)installObservers;
- (void)playerDidChange:(NSNotification *)notification;
- (void)donePressed:(id)sender;
- (BOOL)canRemoveRowAtIndexPath:(NSIndexPath *)indexPath;
@end

@implementation OTQueueViewController

- (id)init {
    return [super initWithStyle:UITableViewStylePlain];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = OTL(@"Queue");
    self.navigationItem.rightBarButtonItem = OTBarButtonItem(OTL(@"Done"), self, @selector(donePressed:));
    OTStyleTable(self.tableView);
    self.tableView.rowHeight = OTIsPad() ? OTQueueRowHeightPad : OTQueueRowHeight;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    self.tableView.backgroundColor = OTColorCanvas();
    UILongPressGestureRecognizer *hold = [[[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(heldQueueTrack:)] autorelease];
    hold.minimumPressDuration = 0.45;
    hold.cancelsTouchesInView = YES;
    [self.tableView addGestureRecognizer:hold];
    [self installObservers];
}

- (void)heldQueueTrack:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || self.tableView.editing) return;
    NSIndexPath *index = [self.tableView indexPathForRowAtPoint:[gesture locationInView:self.tableView]];
    NSArray *tracks = [OTPlayer sharedPlayer].queue;
    if (!index || (NSUInteger)index.row >= tracks.count) return;
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:index];
    [OTTrackMenu showTrack:[tracks objectAtIndex:(NSUInteger)index.row] from:self anchor:cell];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}

- (void)installObservers {
    NSString *change = OTPlayerDidChangeNotification;
    if (!change) return;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerDidChange:) name:change object:nil];
}

- (void)playerDidChange:(NSNotification *)notification {
    (void)notification;
    if (!self.isViewLoaded) return;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)[[OTPlayer sharedPlayer].queue count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString * const identifier = @"OTQueueTrackCell";
    OTQueueTrackCell *cell = (OTQueueTrackCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[[OTQueueTrackCell alloc] initWithStyle:UITableViewCellStyleDefault
                                         reuseIdentifier:identifier] autorelease];
    }
    OTPlayer *player = [OTPlayer sharedPlayer];
    NSArray *queue = player.queue;
    OTTrack *track = nil;
    if ((NSUInteger)indexPath.row < [queue count]) {
        id item = [queue objectAtIndex:(NSUInteger)indexPath.row];
        if ([item isKindOfClass:[OTTrack class]]) track = (OTTrack *)item;
    }
    [cell configureWithTrack:track current:((NSUInteger)indexPath.row == player.queueIndex)];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    OTPlayer *player = [OTPlayer sharedPlayer];
    if ((NSUInteger)indexPath.row >= [player.queue count]) return;
    [player playQueueIndex:(NSUInteger)indexPath.row];
}

- (BOOL)canRemoveRowAtIndexPath:(NSIndexPath *)indexPath {
    OTPlayer *player = [OTPlayer sharedPlayer];
    NSUInteger row = (NSUInteger)indexPath.row;
    if (row >= [player.queue count]) return NO;
    return row != player.queueIndex;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    return [self canRemoveRowAtIndexPath:indexPath];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    return [self canRemoveRowAtIndexPath:indexPath] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
                                            forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    if (![self canRemoveRowAtIndexPath:indexPath]) {
        [tableView reloadData];
        return;
    }
    [[OTPlayer sharedPlayer] removeQueueTrackAtIndex:(NSUInteger)indexPath.row];
    [tableView reloadData];
}

- (void)donePressed:(id)sender {
    (void)sender;
    UINavigationController *navigation = self.navigationController;
    if (navigation) {
        [navigation dismissViewControllerAnimated:YES completion:nil];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

@end
