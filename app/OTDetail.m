#import "OTNotice.h"
#import "OTTextLabel.h"
#import "OTDetail.h"
#import "OTCompat.h"
#import "OTAPIClient.h"
#import "OTFormat.h"
#import "OTLocalization.h"
#import "OTTheme.h"
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#import <math.h>

static const CGFloat OTDetailPadContentWidth = 720.0f;

CGFloat OTDetailReadableWidth(CGFloat availableWidth) {
    if (availableWidth <= 0.0f) return 0.0f;
    return OTIsPad() ? MIN(availableWidth, OTDetailPadContentWidth) : availableWidth;
}

CGFloat OTDetailMargin(void) {
    return OTIsPad() ? 16.0f : 12.0f;
}

CGFloat OTDetailFooterHeight(void) {
    return OTIsPad() ? 64.0f : 56.0f;
}

NSString *OTDetailFormatCount(NSInteger count, NSString *singularFormat, NSString *pluralFormat) {
    if (count < 0) count = 0;
    NSString *format = (count == 1 && singularFormat.length) ? singularFormat : pluralFormat;
    if (!format.length) format = @"%@";
    return [NSString stringWithFormat:format, OTFormatCount(count)];
}

NSString *OTDetailSanitizedNextHref(NSString *nextHref, NSString *requestHref, NSUInteger addedCount) {
    if (addedCount == 0) return nil;
    if (![nextHref isKindOfClass:[NSString class]] || nextHref.length == 0) return nil;
    if ([requestHref isKindOfClass:[NSString class]] && requestHref.length > 0 &&
        [nextHref isEqualToString:requestHref]) return nil;
    return nextHref;
}

UILabel *OTDetailLabel(UIFont *font, UIColor *color) {
    UILabel *label = [[[OTTextLabel alloc] initWithFrame:CGRectZero] autorelease];
    label.backgroundColor = [UIColor clearColor];
    label.opaque = NO;
    label.font = font;
    label.textColor = color;
    label.lineBreakMode = OTLineBreakTailTruncation;
    return label;
}

NSError *OTDetailMalformedError(NSString *message) {
    return [NSError errorWithDomain:OTAPIErrorDomain
                               code:OTAPIErrorMalformedResponse
                           userInfo:[NSDictionary dictionaryWithObject:(message ?: @"")
                                                                forKey:NSLocalizedDescriptionKey]];
}

void OTDetailPerformOnMain(void (^block)(void)) {
    if (!block) return;
    if ([NSThread isMainThread]) {
        block();
        return;
    }
    dispatch_async(dispatch_get_main_queue(), block);
}

static void OTDetailPresentAlert(UIViewController *controller, NSString *title, NSString *message) {
    if (!controller || !controller.isViewLoaded || controller.view.window == nil) return;
    OTNotice *alert = [[OTNotice alloc] initWithTitle:title
                                                    message:message
                                                   delegate:nil
                                          cancelButtonTitle:OTL(@"OK")
                                          otherButtonTitles:nil];
    [alert show];
    [alert release];
}

void OTDetailShowMessage(UIViewController *controller, NSString *title, NSString *message) {
    if (![NSThread isMainThread]) {
        OTDetailPerformOnMain(^{ OTDetailShowMessage(controller, title, message); });
        return;
    }
    OTDetailPresentAlert(controller, title, message);
}

void OTDetailShowError(UIViewController *controller, NSString *title, NSError *error) {
    if (![NSThread isMainThread]) {
        OTDetailPerformOnMain(^{ OTDetailShowError(controller, title, error); });
        return;
    }
    NSString *message = error.localizedDescription;
    if (!message.length) message = OTL(@"Please try again.");
    OTDetailPresentAlert(controller, title, message);
}

@implementation OTDetailPrimaryButton {
    NSString *_captionText;
    NSString *_iconName;
    BOOL _active;
}

+ (id)buttonWithCaption:(NSString *)caption icon:(NSString *)iconName target:(id)target action:(SEL)action {
    return [[[self alloc] initWithCaption:caption icon:iconName target:target action:action] autorelease];
}

- (id)initWithCaption:(NSString *)caption icon:(NSString *)iconName target:(id)target action:(SEL)action {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.titleLabel.font = OTFont(14.0f, YES);
    self.titleLabel.textAlignment = OTTextAlignmentCenter;
    self.titleLabel.lineBreakMode = OTLineBreakTailTruncation;
    self.adjustsImageWhenHighlighted = NO;
    OTStylePrimaryButton(self);
    if (target && action) [self addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [self setCaption:caption icon:iconName];
    return self;
}

- (void)applyAppearance {
    UIColor *background = _active ? OTColorSurfaceHigh() : OTColorText();
    UIColor *foreground = _active ? OTColorText() : OTColorBackground();
    self.backgroundColor = background;
    [self setTitle:_captionText forState:UIControlStateNormal];
    [self setTitleColor:foreground forState:UIControlStateNormal];
    [self setTitleColor:foreground forState:UIControlStateHighlighted];
    UIImage *image = _iconName.length ? OTIcon(_iconName, 18.0f, foreground) : nil;
    [self setImage:image forState:UIControlStateNormal];
    self.accessibilityLabel = _captionText;
    [self setNeedsLayout];
}

- (void)setCaption:(NSString *)caption icon:(NSString *)iconName {
    [_captionText release];
    _captionText = [caption copy];
    [_iconName release];
    _iconName = [iconName copy];
    [self applyAppearance];
}

- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;
    [self applyAppearance];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.alpha = enabled ? 1.0f : 0.45f;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.7f : (self.enabled ? 1.0f : 0.45f);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    self.layer.cornerRadius = MIN(25.0f, height * 0.5f);
    CGFloat iconSide = _iconName.length ? 18.0f : 0.0f;
    CGFloat gap = (_iconName.length && _captionText.length) ? 7.0f : 0.0f;
    CGFloat available = MAX(0.0f, width - iconSide - gap - 16.0f);
    CGSize titleSize = OTTextSize(_captionText, self.titleLabel.font);
    CGFloat titleWidth = MIN(ceilf(titleSize.width), available);
    CGFloat total = iconSide + gap + titleWidth;
    CGFloat x = MAX(8.0f, ceilf((width - total) / 2.0f));
    if (iconSide > 0.0f) {
        self.imageView.frame = CGRectMake(x, ceilf((height - iconSide) / 2.0f), iconSide, iconSide);
        x += iconSide + gap;
    }
    self.titleLabel.frame = CGRectMake(x, 0.0f, titleWidth, height);
}

- (void)dealloc {
    [_captionText release];
    [_iconName release];
    [super dealloc];
}

@end

@implementation OTDetailStatButton {
    UILabel *_valueLabel;
    UILabel *_captionLabel;
}

- (id)initWithCaption:(NSString *)caption target:(id)target action:(SEL)action {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    _valueLabel = [OTDetailLabel(OTFont(15.0f, YES), OTColorAccent()) retain];
    _valueLabel.textAlignment = OTTextAlignmentCenter;
    [self addSubview:_valueLabel];
    _captionLabel = [OTDetailLabel(OTFont(10.0f, NO), OTColorTextSecondary()) retain];
    _captionLabel.textAlignment = OTTextAlignmentCenter;
    _captionLabel.numberOfLines = 1;
    [self addSubview:_captionLabel];
    if (target && action) {
        [self addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
        self.accessibilityTraits = UIAccessibilityTraitButton;
    } else {
        self.userInteractionEnabled = NO;
    }
    [self setValue:@"" caption:caption];
    return self;
}

- (void)setValue:(NSString *)value caption:(NSString *)caption {
    _valueLabel.text = value ?: @"";
    _captionLabel.text = caption ?: @"";
    self.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", _valueLabel.text, _captionLabel.text];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _valueLabel.textColor = OTColorAccent();
    _captionLabel.textColor = OTColorTextSecondary();
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    CGFloat valueHeight = ceilf(height * 0.58f);
    _valueLabel.frame = CGRectMake(0.0f, 0.0f, width, valueHeight);
    _captionLabel.frame = CGRectMake(0.0f, valueHeight, width, MAX(0.0f, height - valueHeight));
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.55f : 1.0f;
}

- (void)dealloc {
    [_valueLabel release];
    [_captionLabel release];
    [super dealloc];
}

@end

@implementation OTDetailFooterView {
    UIActivityIndicatorView *_spinner;
    UILabel *_label;
    UIButton *_retryButton;
    BOOL _loading;
}

+ (CGFloat)preferredHeight {
    return OTDetailFooterHeight();
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _spinner.frame = CGRectMake(0.0f, 0.0f, 20.0f, 20.0f);
    _spinner.hidesWhenStopped = YES;
    [self addSubview:_spinner];
    _label = [OTDetailLabel(OTFont(13.0f, NO), OTColorTextSecondary()) retain];
    _label.textAlignment = OTTextAlignmentCenter;
    _label.numberOfLines = 2;
    _label.lineBreakMode = OTLineBreakTailTruncation;
    [self addSubview:_label];
    _retryButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _retryButton.titleLabel.font = OTFont(13.0f, YES);
    [_retryButton setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    _retryButton.hidden = YES;
    [self addSubview:_retryButton];
    return self;
}

- (void)stopLoading {
    _loading = NO;
    [_spinner stopAnimating];
    [self setNeedsLayout];
}

- (void)showLoading:(NSString *)text {
    _loading = YES;
    _label.text = text ?: @"";
    [_retryButton removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    _retryButton.hidden = YES;
    [_retryButton setTitle:@"" forState:UIControlStateNormal];
    _spinner.hidden = NO;
    [_spinner startAnimating];
    [self setNeedsLayout];
}

- (void)showMessage:(NSString *)text retryTitle:(NSString *)title target:(id)target action:(SEL)action {
    _loading = NO;
    [_spinner stopAnimating];
    _label.text = text ?: @"";
    [_retryButton removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    if (title.length && target && action) {
        [_retryButton setTitle:title forState:UIControlStateNormal];
        [_retryButton addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
        _retryButton.hidden = NO;
    } else {
        [_retryButton setTitle:@"" forState:UIControlStateNormal];
        _retryButton.hidden = YES;
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.textColor = OTColorTextSecondary();
    [_retryButton setTitleColor:OTColorAccent() forState:UIControlStateNormal];
    _spinner.color = OTThemeIsDark() ? [UIColor whiteColor] : [UIColor grayColor];
    CGFloat width = self.bounds.size.width;
    CGFloat height = self.bounds.size.height;
    if (_loading) {
        CGFloat spinnerWidth = _spinner.bounds.size.width;
        CGFloat spinnerHeight = _spinner.bounds.size.height;
        CGFloat total = spinnerHeight + 2.0f + 18.0f;
        CGFloat y = floorf((height - total) / 2.0f);
        _spinner.frame = CGRectMake(ceilf((width - spinnerWidth) / 2.0f), y, spinnerWidth, spinnerHeight);
        _label.frame = CGRectMake(0.0f, y + spinnerHeight + 2.0f, width, 18.0f);
    } else if (!_retryButton.hidden) {
        _label.frame = CGRectMake(0.0f, 6.0f, width, 18.0f);
        _retryButton.frame = CGRectMake(0.0f, 24.0f, width, MAX(20.0f, height - 30.0f));
    } else {
        _label.frame = CGRectMake(0.0f, ceilf((height - 20.0f) / 2.0f), width, 20.0f);
    }
}

- (void)dealloc {
    [_spinner release];
    [_label release];
    [_retryButton release];
    [super dealloc];
}

@end
