#import "OTTrackMenu.h"
#import "OTPlayerViewController.h"
#import "OTPlayer.h"
#import "OTDownloads.h"
#import "OTLocalization.h"
#import "OTModels.h"
#import "OTTheme.h"
#import "OTChrome.h"
#import "OTFormat.h"
#import "OTCompat.h"
#import "OTQueueViewController.h"
#import "OTRootViewController.h"

#import <MediaPlayer/MediaPlayer.h>
#include <math.h>

@interface OTPlayerViewController () {
    UINavigationBar *_bar;
    UIBarButtonItem *_downloadItem;
    UILabel *_titleLabel;
    UILabel *_artistLabel;
    UILabel *_elapsed;
    UILabel *_remaining;
    UILabel *_status;
    UISlider *_seek;
    MPVolumeView *_volume;
    UIButton *_previous;
    UIButton *_play;
    UIButton *_next;
    UIButton *_repeat;
    BOOL _scrubbing;
}
@end

@implementation OTPlayerViewController

- (id)init {
    self = [super init];
    if (self) {
        self.modalPresentationStyle = UIModalPresentationFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCoverVertical;
    }
    return self;
}

- (UILabel *)label:(CGFloat)size bold:(BOOL)bold {
    UILabel *label = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor whiteColor];
    label.font = bold ? [UIFont boldSystemFontOfSize:size]
                      : [UIFont systemFontOfSize:size];
    label.textAlignment = OTTextAlignmentCenter;
    [self.view addSubview:label];
    return label;
}

- (UIButton *)button:(NSString *)icon action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setImage:OTIcon(icon, 34, [UIColor whiteColor])
            forState:UIControlStateNormal];
    [button addTarget:self action:action
     forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [UIColor blackColor];

    _bar = [[[UINavigationBar alloc] initWithFrame:CGRectZero] autorelease];
    _bar.barStyle = UIBarStyleBlack;
    _bar.translucent = NO;
    _bar.tintColor = [UIColor whiteColor];

    if ([_bar respondsToSelector:
        NSSelectorFromString(@"setBarTintColor:")]) {
        [_bar setValue:[UIColor blackColor]
                forKey:@"barTintColor"];
    }

    if ([self.view respondsToSelector:
        NSSelectorFromString(@"setTintColor:")]) {
        [self.view setValue:[UIColor whiteColor]
                    forKey:@"tintColor"];
    }

    UINavigationItem *item = [[[UINavigationItem alloc]
        initWithTitle:@""] autorelease];

    item.leftBarButtonItem = [[[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        target:self action:@selector(closePressed:)] autorelease];

    UIBarButtonItem *queueItem = [[[UIBarButtonItem alloc]
        initWithTitle:OTL(@"Queue")
        style:UIBarButtonItemStylePlain
        target:self action:@selector(queuePressed:)] autorelease];
    _downloadItem = [[[UIBarButtonItem alloc] initWithTitle:OTL(@"Download")
        style:UIBarButtonItemStylePlain target:self action:@selector(downloadPressed:)] autorelease];
    item.rightBarButtonItems = [NSArray arrayWithObjects:queueItem, _downloadItem, nil];

    [_bar pushNavigationItem:item animated:NO];
    [self.view addSubview:_bar];

    _titleLabel = [self label:22 bold:YES];
    _titleLabel.numberOfLines = 2;

    _artistLabel = [self label:17 bold:NO];
    _artistLabel.textColor = [UIColor lightGrayColor];

    _elapsed = [self label:12 bold:NO];
    _remaining = [self label:12 bold:NO];

    _elapsed.textAlignment = OTTextAlignmentLeft;
    _remaining.textAlignment = OTTextAlignmentRight;

    _status = [self label:13 bold:NO];
    _status.numberOfLines = 2;
    _status.textColor = [UIColor lightGrayColor];

    _seek = [[[UISlider alloc] initWithFrame:CGRectZero] autorelease];
    _seek.minimumValue = 0;
    _seek.maximumValue = 1;
    _seek.continuous = YES;
    _seek.minimumTrackTintColor = [UIColor whiteColor];
    _seek.maximumTrackTintColor = [UIColor darkGrayColor];

    [_seek addTarget:self action:@selector(seekBegin:)
      forControlEvents:UIControlEventTouchDown];

    [_seek addTarget:self action:@selector(seekChanged:)
      forControlEvents:UIControlEventValueChanged];

    [_seek addTarget:self action:@selector(seekEnd:)
      forControlEvents:UIControlEventTouchUpInside |
                       UIControlEventTouchUpOutside];

    [_seek addTarget:self action:@selector(seekCancel:)
      forControlEvents:UIControlEventTouchCancel];

    [self.view addSubview:_seek];

    _previous = [self button:@"previous" action:@selector(previousPressed:)];
    _play = [self button:@"play" action:@selector(playPressed:)];
    _next = [self button:@"next" action:@selector(nextPressed:)];

    _repeat = [UIButton buttonWithType:UIButtonTypeCustom];
    _repeat.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    _repeat.titleLabel.adjustsFontSizeToFitWidth = YES;
    [_repeat addTarget:self action:@selector(repeatPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_repeat];

    _volume = [[[MPVolumeView alloc] initWithFrame:CGRectZero] autorelease];
    _volume.showsVolumeSlider = YES;
    _volume.showsRouteButton = YES;

    if ([_volume respondsToSelector:
        NSSelectorFromString(@"setTintColor:")]) {
        [_volume setValue:[UIColor whiteColor]
                   forKey:@"tintColor"];
    }

    for (UIView *view in _volume.subviews) {
        if ([view isKindOfClass:[UISlider class]]) {
            UISlider *slider = (UISlider *)view;
            slider.minimumTrackTintColor = [UIColor whiteColor];
            slider.maximumTrackTintColor = [UIColor darkGrayColor];
        }
    }
    [self.view addSubview:_volume];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

    [nc addObserver:self selector:@selector(refresh:)
        name:OTPlayerDidChangeNotification object:nil];

    [nc addObserver:self selector:@selector(refresh:)
        name:OTPlayerDidTickNotification object:nil];

    [nc addObserver:self selector:@selector(refreshDownload:)
        name:OTDownloadStatusDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(refreshDownload:)
        name:OTDownloadsDidChangeNotification object:nil];
    [self refresh:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[UIApplication sharedApplication]
        setStatusBarStyle:(UIStatusBarStyle)1 animated:NO];
    [self refresh:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[UIApplication sharedApplication]
        setStatusBarStyle:OTThemeStatusBarStyle() animated:NO];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    CGRect status = [UIApplication sharedApplication].statusBarFrame;
    CGRect local = [self.view convertRect:status fromView:nil];
    CGRect overlap = CGRectIntersection(self.view.bounds, local);

    CGFloat top = CGRectIsNull(overlap) ? 0 : CGRectGetMaxY(overlap);
    top = MAX(0, MIN(top, 44));

    _bar.frame = CGRectMake(0, top, w, 44);

    CGFloat start = top + 44;
    CGFloat width = MIN(w - 40, 480);
    CGFloat x = (w - width) / 2;

    CGFloat available = MAX(1, h - start);
    CGFloat scale = MIN(1, available / 330.0);
    CGFloat y = start + MAX(4, (available - 330 * scale) / 2);

    _titleLabel.frame = CGRectMake(x, y, width, 54 * scale);
    y += 54 * scale;

    _artistLabel.frame = CGRectMake(x, y, width, 26 * scale);
    y += 36 * scale;

    _seek.frame = CGRectMake(x, y, width, 32 * scale);
    y += 32 * scale;

    _elapsed.frame = CGRectMake(x, y, width / 2, 20 * scale);
    _remaining.frame = CGRectMake(x + width / 2, y,
                                  width / 2, 20 * scale);
    y += 30 * scale;

    CGFloat side = width / 4;
    CGFloat controls = 72 * scale;

    _previous.frame = CGRectMake(x, y, side, controls);
    _play.frame = CGRectMake(x + side, y, side, controls);
    _next.frame = CGRectMake(x + side * 2, y, side, controls);
    _repeat.frame = CGRectMake(x + side * 3, y, side, controls);
    y += 88 * scale;

    _volume.frame = CGRectMake(x, y, width, 32 * scale);
    y += 36 * scale;

    _status.frame = CGRectMake(x, y, width, 42 * scale);
}

- (NSTimeInterval)trackDuration {
    OTPlayer *p = [OTPlayer sharedPlayer];
    NSTimeInterval d = p.duration;
    if (!isfinite(d) || d <= 0) d = p.track.duration;
    return isfinite(d) && d > 0 ? d : 0;
}

- (void)showPosition:(NSTimeInterval)position {
    NSTimeInterval duration = [self trackDuration];
    if (!isfinite(position)) position = 0;
    position = MAX(0, MIN(position, duration));

    _elapsed.text = OTFormatDuration(position);
    _remaining.text = [NSString stringWithFormat:@"-%@",
        OTFormatDuration(duration - position)];
}

- (void)refresh:(NSNotification *)note {
    OTPlayer *p = [OTPlayer sharedPlayer];
    OTTrack *track = p.track;
    if (!note || ![note.name isEqualToString:OTPlayerDidTickNotification])
        [self refreshDownload:nil];

    _titleLabel.text = track ? track.title : @"Nothing playing";
    _artistLabel.text = track.user.username ?: @"";

    NSTimeInterval duration = [self trackDuration];

    if (!_scrubbing) {
        NSTimeInterval pos = isfinite(p.position) ? p.position : 0;
        _seek.value = duration > 0 ?
            MAX(0, MIN(1, pos / duration)) : 0;
        [self showPosition:pos];
    }

    _seek.enabled = track != nil && duration > 0;
    _previous.enabled = track != nil;
    _play.enabled = track != nil;
    _next.enabled = p.hasNextTrack;
    _repeat.enabled = track != nil;
    if (!note || ![note.name isEqualToString:OTPlayerDidTickNotification]) {
        NSString *mode = p.repeatMode == OTPlayerRepeatOne ? OTL(@"Repeat one") :
            (p.repeatMode == OTPlayerRepeatAll ? OTL(@"Repeat all") : OTL(@"Repeat off"));
        [_repeat setTitle:mode forState:UIControlStateNormal];
        [_repeat setTitleColor:p.repeatMode == OTPlayerRepeatOff ? [UIColor lightGrayColor] : [UIColor whiteColor] forState:UIControlStateNormal];
        _repeat.accessibilityLabel = mode;
    }

    BOOL playing = p.isPlaying || p.state == OTPlayerStateLoading;

    [_play setImage:OTIcon(playing ? @"pause" : @"play",
                          44, [UIColor whiteColor])
           forState:UIControlStateNormal];

    _play.accessibilityLabel = playing ? @"Pause" : @"Play";

    if (p.state == OTPlayerStateFailed)
        _status.text = p.failureMessage;
    else if (p.showsLoadingIndicator)
        _status.text = @"Loading...";
    else
        _status.text = @"";
}

- (void)refreshDownload:(NSNotification *)note {
    OTTrack *track = [OTPlayer sharedPlayer].track;
    BOOL saved = [OTDownloads fileForTrackID:track.trackID] != nil;
    _downloadItem.title = saved ? OTL(@"Saved") :
        ([OTDownloads isSaving] ? OTL(@"Downloading…") : OTL(@"Download"));
    _downloadItem.enabled = !saved && ![OTDownloads isSaving] && [OTDownloads canSaveTrack:track];
}

- (void)downloadPressed:(id)sender {
    OTTrack *track = [OTPlayer sharedPlayer].track;
    if (![OTDownloads canSaveTrack:track] || [OTDownloads isSaving]) return;
    [OTTrackMenu downloadTrack:track from:self];
}

- (void)seekBegin:(UISlider *)sender {
    _scrubbing = YES;
}

- (void)seekChanged:(UISlider *)sender {
    [self showPosition:sender.value * [self trackDuration]];
}

- (void)seekEnd:(UISlider *)sender {
    _scrubbing = NO;
    [[OTPlayer sharedPlayer]
        seekToTime:sender.value * [self trackDuration]];
}

- (void)seekCancel:(UISlider *)sender {
    _scrubbing = NO;
    [self refresh:nil];
}

- (void)playPressed:(id)sender {
    OTPlayer *p = [OTPlayer sharedPlayer];
    if (p.state == OTPlayerStateFailed) [p resume];
    else [p togglePlayPause];
}

- (void)repeatPressed:(id)sender {
    OTPlayer *p = [OTPlayer sharedPlayer];
    [p setRepeatMode:p.repeatMode == OTPlayerRepeatOff ? OTPlayerRepeatOne :
        (p.repeatMode == OTPlayerRepeatOne ? OTPlayerRepeatAll : OTPlayerRepeatOff)];
}

- (void)previousPressed:(id)sender {
    [[OTPlayer sharedPlayer] previous];
}

- (void)nextPressed:(id)sender {
    [[OTPlayer sharedPlayer] next];
}

- (void)closePressed:(id)sender {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)queuePressed:(id)sender {
    if (self.presentedViewController) return;

    OTQueueViewController *queue = [[OTQueueViewController alloc] init];
    UINavigationController *nav = [[OTRootNavigationController alloc]
        initWithRootViewController:queue];

    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];

    [nav release];
    [queue release];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [super dealloc];
}

@end
