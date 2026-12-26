#import "OTTextLabel.h"
#import "OTRootScreen.h"
#import "OTCompat.h"
#import "OTTheme.h"
#import "OTChrome.h"
#import "OTFormat.h"
#import "OTLocalization.h"
#import "OTModels.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>

static CGFloat OTRootScreenTextMargin(void) {
    return OTIsPad() ? 16.0f : 12.0f;
}


CGRect OTRootScreenReadableFrame(CGRect bounds) {
    CGFloat width = bounds.size.width;
    if (OTIsPad() && width > 600.0f) width = MIN(width - 48.0f, 720.0f);
    if (width < 0.0f) width = 0.0f;
    CGFloat x = bounds.origin.x + floorf((bounds.size.width - width) / 2.0f);
    return CGRectMake(x, bounds.origin.y, width, bounds.size.height);
}

UIBarButtonItem *OTRootScreenRefreshItem(id target, SEL action) {
    UIBarButtonItem *item = OTIconBarItem(@"refresh", target, action);
    item.customView.accessibilityLabel = OTL(@"Refresh");
    item.customView.frame = CGRectMake(0, 0, 44, 44);
    return item;
}

@implementation OTRootScreenHeaderView

- (id)initWithTitle:(NSString *)title {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = OTChromeGroupedBackground();
    self.opaque = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _label = [[OTTextLabel alloc] init];
    _label.backgroundColor = [UIColor clearColor];
    _label.textColor = OTColorTextSecondary();
    if (OTThemeIsClassic()) {
        _label.shadowColor = OTThemeIsDark() ? [UIColor blackColor] : [UIColor whiteColor];
        _label.shadowOffset = CGSizeMake(0, 1);
    }
    _label.font = OTFont(OTIsPad() ? 15.0f : 14.0f, YES);
    _label.lineBreakMode = OTLineBreakTailTruncation;
    _label.text = title ?: @"";
    [self addSubview:_label];
    return self;
}

- (void)dealloc {
    [_label release];
    [super dealloc];
}

+ (CGFloat)height {
    return OTIsPad() ? 40.0f : 32.0f;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat margin = OTRootScreenTextMargin();
    _label.frame = CGRectMake(margin, 0.0f, MAX(0.0f, self.bounds.size.width - margin * 2.0f), self.bounds.size.height);
}

@end

@implementation OTRootScreenFooterView

- (id)initWithText:(NSString *)text {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = OTChromeGroupedBackground();
    self.opaque = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _label = [[OTTextLabel alloc] init];
    _label.backgroundColor = [UIColor clearColor];
    _label.textColor = OTColorTextSecondary();
    _label.font = OTFont(13.0f, NO);
    _label.lineBreakMode = OTLineBreakWordWrap;
    _label.numberOfLines = 0;
    _label.text = text ?: @"";
    [self addSubview:_label];
    return self;
}

- (void)dealloc {
    [_label release];
    [super dealloc];
}

+ (CGFloat)heightForText:(NSString *)text width:(CGFloat)width {
    if (!text.length) return 0.0f;
    CGFloat margin = OTRootScreenTextMargin();
    return OTTextHeight(text, OTFont(13.0f, NO), MAX(0.0f, width - margin * 2.0f)) + 12.0f;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat margin = OTRootScreenTextMargin();
    _label.frame = CGRectMake(margin, 6.0f, MAX(0.0f, self.bounds.size.width - margin * 2.0f), MAX(0.0f, self.bounds.size.height - 12.0f));
}

@end

@implementation OTRootScreenStatusCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    OTStyleCell(self);
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _messageLabel = [[OTTextLabel alloc] init];
    _messageLabel.backgroundColor = [UIColor clearColor];
    _messageLabel.textColor = OTColorTextSecondary();
    _messageLabel.font = OTFont(14.0f, NO);
    _messageLabel.textAlignment = OTTextAlignmentCenter;
    _messageLabel.lineBreakMode = OTLineBreakWordWrap;
    _messageLabel.numberOfLines = 0;
    [self.contentView addSubview:_messageLabel];
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                (OTThemeIsDark() ? UIActivityIndicatorViewStyleWhite : UIActivityIndicatorViewStyleGray)];
    _spinner.hidesWhenStopped = YES;
    [self.contentView addSubview:_spinner];
    _actionButton = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    [_actionButton addTarget:self action:@selector(actionPressed:) forControlEvents:UIControlEventTouchUpInside];
    _actionButton.hidden = YES;
    [self.contentView addSubview:_actionButton];
    return self;
}

- (void)dealloc {
    [_messageLabel release];
    [_actionButton release];
    [_spinner release];
    [super dealloc];
}

+ (CGFloat)heightWithAction:(BOOL)hasAction {
    if (hasAction) return OTIsPad() ? 104.0f : 96.0f;
    return OTIsPad() ? 64.0f : 56.0f;
}

- (void)configureWithMessage:(NSString *)message
                showsSpinner:(BOOL)showsSpinner
                 actionTitle:(NSString *)actionTitle
                      target:(id)target
                      action:(SEL)action {
    _messageLabel.text = message ?: @"";
    _messageLabel.hidden = message.length == 0;
    _spinner.hidden = !showsSpinner;
    if (showsSpinner) [_spinner startAnimating];
    else [_spinner stopAnimating];
    _hasAction = actionTitle.length > 0 && target != nil && action != NULL;
    _actionTarget = _hasAction ? target : nil;
    _action = _hasAction ? action : NULL;
    if (_hasAction) {
        OTStylePrimaryButton(_actionButton);
        [_actionButton setTitle:actionTitle forState:UIControlStateNormal];
        _actionButton.hidden = NO;
    } else {
        [_actionButton setTitle:nil forState:UIControlStateNormal];
        _actionButton.hidden = YES;
    }
    [self setNeedsLayout];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [_spinner stopAnimating];
    _spinner.hidden = YES;
    _messageLabel.text = @"";
    _actionButton.hidden = YES;
    _actionTarget = nil;
    _action = NULL;
    _hasAction = NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    CGFloat side = 16.0f;
    CGFloat width = MAX(0.0f, bounds.size.width - side * 2.0f);
    if (_hasAction) {
        CGFloat labelHeight = MIN(44.0f, MAX(0.0f, bounds.size.height - 58.0f));
        _messageLabel.frame = CGRectMake(side, 10.0f, width, labelHeight);
        UIFont *font = _actionButton.titleLabel.font;
        NSString *title = [_actionButton titleForState:UIControlStateNormal] ?: @"";
        CGSize titleSize = OTTextSize(title, font);
        CGFloat buttonWidth = MIN(width, MAX(96.0f, ceilf(titleSize.width) + 40.0f));
        CGFloat buttonHeight = 36.0f;
        _actionButton.frame = CGRectMake(floorf((bounds.size.width - buttonWidth) / 2.0f),
                                         bounds.size.height - 10.0f - buttonHeight, buttonWidth, buttonHeight);
        return;
    }
    if (!_spinner.hidden) {
        CGSize spinnerSize = _spinner.bounds.size;
        CGFloat top = 8.0f;
        _spinner.frame = CGRectMake(floorf((bounds.size.width - spinnerSize.width) / 2.0f), top,
                                    spinnerSize.width, spinnerSize.height);
        CGFloat labelTop = top + spinnerSize.height + 2.0f;
        _messageLabel.frame = CGRectMake(side, labelTop, width, MAX(0.0f, bounds.size.height - labelTop - 4.0f));
    } else {
        _messageLabel.frame = CGRectMake(side, 0.0f, width, bounds.size.height);
    }
}

- (void)actionPressed:(id)sender {
    if (!_hasAction || _actionTarget == nil || _action == NULL) return;
    if ([_actionTarget respondsToSelector:_action]) [_actionTarget performSelector:_action withObject:self];
}

@end

@implementation OTRootScreenProfileCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    OTStyleCell(self);
    _nameLabel = [[OTTextLabel alloc] init];
    _nameLabel.backgroundColor = [UIColor clearColor];
    _nameLabel.textColor = OTColorText();
    _nameLabel.font = OTFont(16.0f, YES);
    _nameLabel.lineBreakMode = OTLineBreakTailTruncation;
    [self.contentView addSubview:_nameLabel];
    return self;
}

- (void)dealloc {
    [_nameLabel release];
    [super dealloc];
}

+ (CGFloat)height {
    return OTIsPad() ? 88.0f : 74.0f;
}

- (void)configureWithUser:(OTUser *)user {
    NSString *name = nil;
    if (user != nil) {
        name = user.username.length ? user.username : user.fullName;
    }
    if (name.length == 0) name = OTL(@"Signed in");
    _nameLabel.textColor = OTColorText();
    _nameLabel.text = name;
    self.accessoryView = user != nil ? OTDisclosureView() : nil;
    self.selectionStyle = user != nil ? OTCellSelectionStyle() : UITableViewCellSelectionStyleNone;
    [self setNeedsLayout];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _nameLabel.text = @"";
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    BOOL pad = OTIsPad();
    CGFloat margin = pad ? 16.0f : 12.0f;
    CGFloat textX = margin;
    CGFloat textWidth = MAX(0.0f, bounds.size.width - textX - margin);
    _nameLabel.frame = CGRectMake(textX, floorf((bounds.size.height - 20.0f) / 2.0f), textWidth, 20.0f);
}

@end
