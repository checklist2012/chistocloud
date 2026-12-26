#import "OTTextLabel.h"
#import "OTMiniPlayerView.h"
#import "OTPlayer.h"
#import "OTModels.h"
#import "OTAPIClient.h"
#import "OTSession.h"
#import "OTDetail.h"
#import <QuartzCore/QuartzCore.h>
#import "OTTheme.h"
#import "OTChrome.h"
#import "OTLocalization.h"
#import "OTCompat.h"

#include "ot_player_drag.h"
#include <math.h>

static const CGFloat OTMiniPlayerHeight = 52.0f;

@interface OTMiniPlayerView () <UIGestureRecognizerDelegate> {
    UIView *_pages;
    UILabel *_neighborTitle;
    UILabel *_neighborArtist;
    UIPanGestureRecognizer *_pan;
    BOOL _sliding;
    BOOL _dragging;
    CGFloat _pageWidth;
    id<OTMiniPlayerViewDelegate> _delegate;
    UILabel *_titleLabel;
    UILabel *_artistLabel;
    UIButton *_playButton;
    UIView *_progressTrack;
    UIView *_progressFill;
    OTTrack *_track;
}
- (void)commonInit;
- (void)installObservers;
- (void)applyTheme;
- (void)refresh;
- (void)updateProgress;
- (void)playerDidChange:(NSNotification *)notification;
- (void)playerDidTick:(NSNotification *)notification;
- (void)themeDidChange:(NSNotification *)notification;
- (void)playPressed:(id)sender;
@end

@implementation OTMiniPlayerView

@synthesize delegate = _delegate;

+ (CGFloat)preferredHeight {
    return OTMiniPlayerHeight;
}

- (void)commonInit {
    self.opaque = YES;
    self.clipsToBounds = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    _pages = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    _pages.clipsToBounds = YES;
    _pages.userInteractionEnabled = NO;
    [self addSubview:_pages];
    _neighborTitle = [[[OTTextLabel alloc] initWithFrame:CGRectZero] autorelease];
    _neighborArtist = [[[OTTextLabel alloc] initWithFrame:CGRectZero] autorelease];
    _neighborTitle.backgroundColor = _neighborArtist.backgroundColor = [UIColor clearColor];
    _neighborTitle.lineBreakMode = _neighborArtist.lineBreakMode = OTLineBreakTailTruncation;
    _neighborTitle.isAccessibilityElement = _neighborArtist.isAccessibilityElement = NO;
    [_pages addSubview:_neighborTitle];
    [_pages addSubview:_neighborArtist];
    _pan = [[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragTrack:)] autorelease];
    _pan.maximumNumberOfTouches = 1;
    _pan.delegate = self;
    [self addGestureRecognizer:_pan];

    _titleLabel = [[OTTextLabel alloc] initWithFrame:CGRectZero];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.lineBreakMode = OTLineBreakTailTruncation;
    _titleLabel.numberOfLines = 1;
    [_pages addSubview:_titleLabel];

    _artistLabel = [[OTTextLabel alloc] initWithFrame:CGRectZero];
    _artistLabel.backgroundColor = [UIColor clearColor];
    _artistLabel.lineBreakMode = OTLineBreakTailTruncation;
    _artistLabel.numberOfLines = 1;
    [_pages addSubview:_artistLabel];

    _playButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _playButton.adjustsImageWhenHighlighted = YES;
    _playButton.accessibilityLabel = OTL(@"Play");
    [_playButton addTarget:self action:@selector(playPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_playButton];


    _progressTrack = [[UIView alloc] initWithFrame:CGRectZero];
    _progressTrack.userInteractionEnabled = NO;
    [self addSubview:_progressTrack];

    _progressFill = [[UIView alloc] initWithFrame:CGRectZero];
    _progressFill.userInteractionEnabled = NO;
    [_progressTrack addSubview:_progressFill];

    [self installObservers];
    [self applyTheme];
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    [self commonInit];
    return self;
}

- (id)initWithCoder:(NSCoder *)decoder {
    self = [super initWithCoder:decoder];
    if (!self) return nil;
    [self commonInit];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _pan.delegate = nil;
    _delegate = nil;
    [_titleLabel release];
    [_artistLabel release];
    [_playButton release];
    [_progressFill release];
    [_progressTrack release];
    [_track release];
    [super dealloc];
}

- (void)installObservers {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(playerDidChange:) name:OTSessionDidChangeNotification object:nil];
    NSString *change = OTPlayerDidChangeNotification;
    NSString *tick = OTPlayerDidTickNotification;
    NSString *theme = OTThemeDidChangeNotification;
    if (change) [center addObserver:self selector:@selector(playerDidChange:) name:change object:nil];
    if (tick) [center addObserver:self selector:@selector(playerDidTick:) name:tick object:nil];
    if (theme) [center addObserver:self selector:@selector(themeDidChange:) name:theme object:nil];
}

- (void)drawRect:(CGRect)rect {
    if (OTThemeIsClassic()) OTChromeDrawPlayerBackground(self.bounds);
    else {
        [OTColorSurfaceHigh() setFill];
        UIRectFill(rect);
    }
}

- (void)applyTheme {
    self.contentMode = UIViewContentModeRedraw;
    [self setNeedsDisplay];
    self.backgroundColor = OTColorSurfaceHigh();
    _titleLabel.font = OTFont(14, YES);
    _artistLabel.font = OTFont(12, NO);
    _titleLabel.shadowColor = OTThemeIsClassic() ? (OTThemeIsDark() ? [UIColor blackColor] : [UIColor whiteColor]) : nil;
    _titleLabel.shadowOffset = CGSizeMake(0, 1);
    _titleLabel.textColor = OTColorText();
    _artistLabel.textColor = OTColorTextSecondary();
    _neighborTitle.font = _titleLabel.font;
    _neighborTitle.textColor = _titleLabel.textColor;
    _neighborTitle.shadowColor = _titleLabel.shadowColor;
    _neighborTitle.shadowOffset = _titleLabel.shadowOffset;
    _neighborArtist.font = _artistLabel.font;
    _neighborArtist.textColor = _artistLabel.textColor;
    _progressTrack.backgroundColor = OTColorDivider();
    _progressFill.backgroundColor = OTColorAccent();
    [self refresh];
}

- (void)refresh {
    OTPlayer *player = [OTPlayer sharedPlayer];
    OTTrack *track = player.track;
    if (track != _track) {
        _dragging = NO;
        _pages.bounds = (CGRect){CGPointZero, _pages.bounds.size};
        [_track release];
        _track = [track retain];
    }
    _titleLabel.text = track.title ?: @"";
    _artistLabel.text = (track.user && track.user.username.length) ? track.user.username : @"";
    BOOL hasTrack = track != nil;
    _playButton.enabled = hasTrack;
    BOOL playing = hasTrack && ([player isPlaying] || player.state == OTPlayerStateLoading);
    UIColor *iconColor = hasTrack ? OTColorText() : OTColorTextTertiary();
    [_playButton setImage:OTIcon(playing ? @"pause" : @"play", 22.0f, iconColor) forState:UIControlStateNormal];
    _playButton.accessibilityLabel = OTL(playing ? @"Pause" : @"Play");
    [self updateProgress];
    [self setNeedsLayout];
}

- (void)updateProgress {
    OTPlayer *player = [OTPlayer sharedPlayer];
    OTTrack *track = player.track;
    NSTimeInterval duration = player.duration;
    if (duration <= 0.0 && track) duration = track.duration;
    CGFloat progress = 0.0f;
    if (track && duration > 0.0) {
        NSTimeInterval position = player.position;
        if (position > 0.0) {
            progress = (CGFloat)(position / duration);
            if (!isfinite(progress) || progress < 0.0f) progress = 0.0f;
            if (progress > 1.0f) progress = 1.0f;
        }
    }
    CGFloat trackWidth = _progressTrack.bounds.size.width;
    _progressFill.frame = CGRectMake(0.0f, 0.0f, floorf(trackWidth * progress), _progressTrack.bounds.size.height);
    _progressFill.hidden = (track == nil || progress <= 0.0f);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    if (width <= 0.0f || height <= 0.0f) return;

    _playButton.frame = CGRectMake(0, 0, 48, height);
    CGFloat textX = 52;
    CGFloat textRight = width - 12.0f;
    CGFloat textWidth = MAX(0.0f, textRight - textX);
    CGFloat textTop = MAX(0.0f, floorf((height - 33.0f) * 0.5f));
    if (_pageWidth != textWidth) {
        _dragging = NO;
        _neighborTitle.text = nil;
        _neighborArtist.text = nil;
        _pageWidth = textWidth;
        _pages.bounds = CGRectMake(0, 0, textWidth, 33);
    }
    _pages.frame = CGRectMake(textX, textTop, textWidth, 33);
    _titleLabel.frame = CGRectMake(0, 0, textWidth, 18);
    _artistLabel.frame = CGRectMake(0, 18, textWidth, 15);

    _progressTrack.frame = CGRectMake(0.0f, height - 2.0f, width, 2.0f);
    [self updateProgress];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture != _pan) return YES;
    CGPoint speed = [_pan velocityInView:self];
    return !_sliding && _track && _pageWidth > 0 && fabs(speed.x) > fabs(speed.y);
}

- (OTTrack *)neighborForStep:(NSInteger)step {
    OTPlayer *player = [OTPlayer sharedPlayer];
    NSArray *queue = player.queue;
    NSInteger count = (NSInteger)queue.count;
    if (count < 2 || player.queueIndex >= queue.count) return nil;
    NSInteger index = (NSInteger)player.queueIndex + step;
    if (index < 0 || index >= count) {
        if (player.repeatMode != OTPlayerRepeatAll) return nil;
        index = index < 0 ? count - 1 : 0;
    }
    return [queue objectAtIndex:(NSUInteger)index];
}

- (void)dragTrack:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) _dragging = YES;
    if (!_dragging) return;
    CGFloat drag = [pan translationInView:self].x;
    NSInteger step = drag < 0 ? 1 : -1;
    OTTrack *neighbor = [self neighborForStep:step];
    CGFloat stride = _pageWidth + 12;
    _neighborTitle.frame = CGRectOffset(_titleLabel.frame, step * stride, 0);
    _neighborArtist.frame = CGRectOffset(_artistLabel.frame, step * stride, 0);
    _neighborTitle.text = neighbor.title;
    _neighborArtist.text = neighbor.user.username;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        CGFloat offset = neighbor ? MIN(stride, fabs(drag)) : MIN(24, fabs(drag) * 0.2);
        _pages.bounds = CGRectMake(step * offset, 0, _pageWidth, 33);
        return;
    }
    _dragging = NO;
    BOOL advance = neighbor && pan.state == UIGestureRecognizerStateEnded &&
        ot_mini_player_step(_pageWidth, drag, [pan velocityInView:self].x) == step;
    _sliding = YES;
    OTTrack *current = _track;
    [UIView animateWithDuration:OTReduceMotion() ? 0 : 0.18 animations:^{
        _pages.bounds = CGRectMake(advance ? step * stride : 0, 0, _pageWidth, 33);
    } completion:^(BOOL finished) {
        _sliding = NO;
        _pages.bounds = CGRectMake(0, 0, _pageWidth, 33);
        if (!finished || !advance || _track != current || _pageWidth + 12 != stride) return;
        if (neighbor != [self neighborForStep:step]) return;
        if (step > 0) [[OTPlayer sharedPlayer] next];
        else [[OTPlayer sharedPlayer] previous];
    }];
}

- (void)playerDidChange:(NSNotification *)notification {
    (void)notification;
    [self refresh];
}

- (void)playerDidTick:(NSNotification *)notification {
    (void)notification;
    [self updateProgress];
}

- (void)themeDidChange:(NSNotification *)notification {
    (void)notification;
    [self applyTheme];
}

- (void)playPressed:(id)sender {
    (void)sender;
    OTPlayer *player = [OTPlayer sharedPlayer];
    if (!player.track) return;
    [player togglePlayPause];
}


- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    UITouch *touch = [touches anyObject];
    if (!touch) return;
    if (![self pointInside:[touch locationInView:self] withEvent:event]) return;
    if ([_delegate respondsToSelector:@selector(miniPlayerViewDidTap:)]) [_delegate miniPlayerViewDidTap:self];
}

@end
