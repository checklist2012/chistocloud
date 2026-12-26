#import "OTTrackMenu.h"
#import "OTTextLabel.h"
#import "OTTrackCell.h"
#import "OTPlayer.h"
#import <QuartzCore/QuartzCore.h>
#import "OTTheme.h"
#import "OTChrome.h"
#import "OTFormat.h"
#import "OTLocalization.h"

@interface OTTrackCell () <UIGestureRecognizerDelegate>
@end

@implementation OTTrackCell {
    UILabel *_titleLabel;
    UILabel *_userLabel;
    UILabel *_statsLabel;
    UIImageView *_playIcon;
    UIView *_bars;
    UIButton *_more;
    BOOL _playing;
}

@synthesize track = _track;
@synthesize hidePlayCount = _hidePlayCount;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    OTStyleCell(self);
    _titleLabel = [[OTTextLabel alloc] init];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.textColor = OTColorText();
    _titleLabel.font = OTFont(15.0f, YES);
    _titleLabel.lineBreakMode = OTLineBreakTailTruncation;
    [self.contentView addSubview:_titleLabel];
    _userLabel = [[OTTextLabel alloc] init];
    _userLabel.backgroundColor = [UIColor clearColor];
    _userLabel.textColor = OTColorTextSecondary();
    _userLabel.font = OTFont(13.0f, NO);
    _userLabel.lineBreakMode = OTLineBreakTailTruncation;
    [self.contentView addSubview:_userLabel];
    _statsLabel = [[OTTextLabel alloc] init];
    _statsLabel.backgroundColor = [UIColor clearColor];
    _statsLabel.textColor = OTColorTextTertiary();
    _statsLabel.font = OTFont(11.0f, NO);
    _statsLabel.lineBreakMode = OTLineBreakTailTruncation;
    [self.contentView addSubview:_statsLabel];
    _playIcon = [[UIImageView alloc] init];
    [self.contentView addSubview:_playIcon];
    _more = [UIButton buttonWithType:UIButtonTypeCustom];
    _more.frame = CGRectMake(0, 0, 44, 44);
    _more.accessibilityLabel = OTL(@"More");
    [_more addTarget:self action:@selector(openMenu:) forControlEvents:UIControlEventTouchUpInside];
    self.accessoryView = _more;
    UILongPressGestureRecognizer *hold = [[[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(heldTrack:)] autorelease];
    hold.minimumPressDuration = 0.45;
    hold.delegate = self;
    hold.cancelsTouchesInView = YES;
    [self addGestureRecognizer:hold];
    _bars = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    _bars.userInteractionEnabled = NO;
    [self.contentView addSubview:_bars];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updatePlayback:)
        name:OTPlayerDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_track release];
    [_titleLabel release];
    [_userLabel release];
    [_statsLabel release];
    [_playIcon release];
    [super dealloc];
}

+ (CGFloat)height {
    return OTIsPad() ? 64.0f : 58.0f;
}

- (void)openMenu:(UIView *)button {
    UIResponder *owner = self.nextResponder;
    while (owner && ![owner isKindOfClass:[UIViewController class]]) owner = owner.nextResponder;
    if (_track && owner) [OTTrackMenu showTrack:_track from:(UIViewController *)owner anchor:button];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    for (UIView *view = touch.view; view && view != self; view = view.superview)
        if ([view isKindOfClass:[UIControl class]]) return NO;
    return YES;
}

- (void)heldTrack:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan && _track)
        [self openMenu:self];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updatePlayback:nil];
}

- (void)configureWithTrack:(OTTrack *)track {
    self.track = track;
    self.backgroundColor = OTThemeIsClassic() ? OTColorSurface() : OTColorCanvas();
    if (OTThemeIsClassic()) {
        if (![self.backgroundView isKindOfClass:[UIImageView class]])
            self.backgroundView = [[[UIImageView alloc] initWithFrame:self.bounds] autorelease];
        ((UIImageView *)self.backgroundView).image = OTChromePlateImage();
    } else {
        self.backgroundView = nil;
    }
    _titleLabel.shadowColor = OTThemeIsClassic() ? (OTThemeIsDark() ? [UIColor blackColor] : [UIColor whiteColor]) : nil;
    _titleLabel.shadowOffset = CGSizeMake(0, 1);
    _titleLabel.font = OTFont(OTThemeIsClassic() ? 16 : 15, YES);
    _userLabel.font = OTFont(13, NO);
    _statsLabel.font = OTFont(11, NO);
    _titleLabel.textColor = OTColorText();
    _userLabel.textColor = OTColorTextSecondary();
    _playIcon.image = OTIcon(@"play", 14, OTColorTextSecondary());
    [_more setImage:OTIcon(@"overflow", 20, OTColorTextSecondary()) forState:UIControlStateNormal];
    _titleLabel.text = track.title ?: @"";
    _userLabel.text = track.user.username ?: @"";
    [self updatePlayback:nil];
    [self setNeedsLayout];
}

- (void)updatePlayback:(NSNotification *)note {
    OTPlayer *player = [OTPlayer sharedPlayer];
    _playing = _track && player.playing && [player isCurrentTrack:_track];
    _statsLabel.textColor = _playing ? OTColorAccent() : OTColorTextSecondary();
    if (_hidePlayCount) {
        _statsLabel.text = !_track ? @"" : _playing ? OTL(@"Now Playing") :
            OTFormatDuration(_track.duration);
    } else {
        _statsLabel.text = !_track ? @"" : _playing ? OTL(@"Now Playing") :
            [NSString stringWithFormat:@"%@ · %@", OTFormatCount(_track.playbackCount), OTFormatDuration(_track.duration)];
    }
    _playIcon.hidden = !_track || _playing || _hidePlayCount;
    _bars.hidden = !_playing;
    if (!_playing || !self.window) {
        while (_bars.layer.sublayers.count) [[_bars.layer.sublayers lastObject] removeFromSuperlayer];
    } else if (!_bars.layer.sublayers.count) {
        const CGFloat heights[] = {9, 7, 10, 5};
        for (int i = 0; i < 4; i++) {
            CALayer *bar = [CALayer layer];
            bar.backgroundColor = OTColorAccent().CGColor;
            bar.anchorPoint = CGPointMake(0.5, 1);
            bar.bounds = CGRectMake(0, 0, 1.5, heights[i]);
            bar.position = CGPointMake(1 + i * 3, 11);
            [_bars.layer addSublayer:bar];
        }
    }
    [self setNeedsLayout];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.track = nil;
    [self updatePlayback:nil];
    _titleLabel.text = @"";
    _userLabel.text = @"";
    _statsLabel.text = @"";
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    BOOL pad = OTIsPad();
    CGFloat margin = pad ? 16.0f : 12.0f;
    CGFloat textX = margin;
    CGFloat top = MAX(0.0f, floorf(
        (self.contentView.bounds.size.height - 51.0f) / 2.0f));
    CGFloat titleWidth = MAX(20.0f, width - textX - margin);
    _titleLabel.frame = CGRectMake(textX, top, titleWidth, 19.0f);
    _userLabel.frame = CGRectMake(textX, top + 19.0f, titleWidth, 17.0f);
    _bars.frame = CGRectMake(textX, top + 37.0f, 14, 13);
    _playIcon.frame = CGRectMake(textX - 2, top + 37.0f, 14, 14);
    CGFloat indent = _playing ? 16 : (_hidePlayCount ? 0 : 13);
    _statsLabel.frame = CGRectMake(textX + indent, top + 36.0f, MAX(0, titleWidth - indent), 15);
}

@end
