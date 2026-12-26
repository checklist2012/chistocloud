#import "OTUserCell.h"
#import "OTCompat.h"
#import "OTDetail.h"
#import "OTFormat.h"
#import "OTLocalization.h"
#import "OTTheme.h"
#include <math.h>


@implementation OTUserCell {
    UILabel *_usernameLabel;
    UILabel *_fullNameLabel;
    UILabel *_followersLabel;
}

@synthesize user = _user;

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    OTStyleCell(self);
    _usernameLabel = [OTDetailLabel(OTFont(15.0f, YES), OTColorText()) retain];
    [self.contentView addSubview:_usernameLabel];
    _fullNameLabel = [OTDetailLabel(OTFont(13.0f, NO), OTColorTextSecondary()) retain];
    [self.contentView addSubview:_fullNameLabel];
    _followersLabel = [OTDetailLabel(OTFont(11.0f, NO), OTColorTextTertiary()) retain];
    [self.contentView addSubview:_followersLabel];
    return self;
}

- (void)dealloc {
    [_user release];
    [_usernameLabel release];
    [_fullNameLabel release];
    [_followersLabel release];
    [super dealloc];
}

+ (CGFloat)height {
    return OTIsPad() ? 64.0f : 58.0f;
}

- (void)configureWithUser:(OTUser *)user {
    self.user = user;
    NSString *username = user.username;
    NSString *fullName = user.fullName;
    if (username.length == 0 && fullName.length > 0) {
        username = fullName;
        fullName = nil;
    }
    _usernameLabel.text = username ?: @"";
    _usernameLabel.hidden = (username.length == 0);
    _fullNameLabel.text = fullName ?: @"";
    _fullNameLabel.hidden = (fullName.length == 0);
    if (user.followersCount > 0) {
        _followersLabel.text = OTDetailFormatCount(user.followersCount, OTL(@"%@ follower"), OTL(@"%@ followers"));
        _followersLabel.hidden = NO;
    } else {
        _followersLabel.text = @"";
        _followersLabel.hidden = YES;
    }
    self.accessibilityLabel = username.length ? username : OTL(@"User");
    [self setNeedsLayout];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.user = nil;
    _usernameLabel.text = @"";
    _usernameLabel.hidden = YES;
    _fullNameLabel.text = @"";
    _fullNameLabel.hidden = YES;
    _followersLabel.text = @"";
    _followersLabel.hidden = YES;
    self.accessibilityLabel = nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    BOOL pad = OTIsPad();
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;
    CGFloat margin = pad ? 16.0f : 12.0f;
    CGFloat textX = margin;
    CGFloat textWidth = MAX(20.0f, width - textX - margin);

    CGFloat usernameHeight = pad ? 20.0f : 19.0f;
    CGFloat fullNameHeight = pad ? 18.0f : 17.0f;
    CGFloat followersHeight = pad ? 15.0f : 14.0f;
    BOOL hasUsername = !_usernameLabel.hidden;
    BOOL hasFullName = !_fullNameLabel.hidden;
    BOOL hasFollowers = !_followersLabel.hidden;
    CGFloat total = hasUsername ? usernameHeight : 0.0f;
    if (hasFullName) total += (hasUsername ? 1.0f : 0.0f) + fullNameHeight;
    if (hasFollowers) total += ((hasUsername || hasFullName) ? 2.0f : 0.0f) + followersHeight;
    CGFloat y = ceilf((height - total) / 2.0f);

    if (hasUsername) {
        _usernameLabel.frame = CGRectMake(textX, y, textWidth, usernameHeight);
        y += usernameHeight;
    } else {
        _usernameLabel.frame = CGRectZero;
    }
    if (hasFullName) {
        if (hasUsername) y += 1.0f;
        _fullNameLabel.frame = CGRectMake(textX, y, textWidth, fullNameHeight);
        y += fullNameHeight;
    }
    if (hasFollowers) {
        if (hasUsername || hasFullName) y += 2.0f;
        _followersLabel.frame = CGRectMake(textX, y, textWidth, followersHeight);
    }
}

@end
