#import "OTSettingsViewController.h"
#import "OTCompat.h"
#import "OTRootScreen.h"
#import "OTDownloads.h"
#import "OTSettings.h"
#import "OTLibraryViewController.h"
#import "OTTheme.h"
#import "OTRootViewController.h"
#import "OTChrome.h"
#import "OTLocalization.h"
#import "OTModels.h"
#import "OTFormat.h"
#import <QuartzCore/QuartzCore.h>
#include "ot_interface_scale.h"
#include <math.h>

@interface OTScaleSlider : UIControl {
    UILabel *_title;
    UILabel *_value;
    CGFloat _fraction;
    int _percent;
    BOOL _pressed;
    CGFloat _trackLeft;
    CGFloat _trackRight;
    int _initialPercent;
}
- (void)resetToStoredScale;
@end

@implementation OTScaleSlider

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentMode = UIViewContentModeRedraw;
    self.isAccessibilityElement = YES;
    // old UIKit does not always export UIAccessibilityTraitAdjustable
    self.accessibilityTraits = (UIAccessibilityTraits)(1 << 12);
    _title = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    _title.font = OTFont(16, YES);
    _title.adjustsFontSizeToFitWidth = YES;
    _title.backgroundColor = [UIColor clearColor];
    [self addSubview:_title];
    _value = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    _value.font = OTFont(15, YES);
    _value.textAlignment = OTTextAlignmentCenter;
    _value.layer.cornerRadius = 14;
    _value.clipsToBounds = YES;
    [self addSubview:_value];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    _title.frame = CGRectMake(16, 8, MAX(0, width - 104), 28);
    _value.frame = CGRectMake(width - 80, 8, 64, 28);
}

- (void)showFraction:(CGFloat)fraction {
    _fraction = MAX(0, MIN(1, fraction));
    _percent = ot_scale_at_fraction(_fraction);
    _value.text = [NSString stringWithFormat:@"%d%%", _percent];
    self.accessibilityValue = _value.text;
    [self setNeedsDisplay];
}

- (void)resetToStoredScale {
    _pressed = NO;
    _title.text = OTL(@"Interface scale");
    self.accessibilityLabel = _title.text;
    _title.textColor = OTColorText();
    _value.textColor = OTColorAccent();
    _value.backgroundColor = [OTColorAccent() colorWithAlphaComponent:0.14f];
    [self showFraction:([OTSettings sharedSettings].interfaceScalePercent - OT_SCALE_MIN) /
                       (CGFloat)(OT_SCALE_MAX - OT_SCALE_MIN)];
}

- (void)drawRect:(CGRect)rect {
    CGFloat right = self.bounds.size.width - 20;
    CGFloat x = 20 + _fraction * (right - 20);
    if (OTThemeIsClassic()) {
        OTChromeDrawScaleSlider(CGRectMake(20, 59, right - 20, 10), x, _pressed);
        return;
    }
    CGFloat gap = _pressed ? 7 : 8;
    UIColor *accent = OTColorAccent();
    for (int i = 0; i < 2; i++) {
        CGFloat start = i ? x + gap : 20;
        CGFloat end = i ? right : x - gap;
        if (end - start <= 8) continue;
        CGRect bar = CGRectMake(start, 56, end - start, 16);
        UIRectCorner corners = i ? UIRectCornerTopRight | UIRectCornerBottomRight :
                                   UIRectCornerTopLeft | UIRectCornerBottomLeft;
        [(i ? OTColorSurfaceHigh() : accent) setFill];
        [[UIBezierPath bezierPathWithRoundedRect:bar byRoundingCorners:corners cornerRadii:CGSizeMake(8, 8)] fill];
    }
    if (right - x - gap >= 10) {
        [accent setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(right - 10, 62, 4, 4)] fill];
    }
    if (_pressed) {
        [[accent colorWithAlphaComponent:0.18f] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x - 20, 44, 40, 40)] fill];
    }
    CGFloat half = _pressed ? 1 : 2;
    [accent setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x - half, 48, 2 * half, 32) cornerRadius:half] fill];
}

- (void)moveToTouch:(UITouch *)touch {
    CGFloat x = [touch locationInView:self.window.rootViewController.view].x;
    [self showFraction:ot_scale_drag_fraction(x, _trackLeft, _trackRight)];
    [[OTSettings sharedSettings] setInterfaceScalePercent:_percent];
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if ([touch locationInView:self].y < 40) return NO;
    // the slider changes width at each scale step. keep the original track in unscaled coordinates
    UIView *host = self.window.rootViewController.view;
    _trackLeft = [self convertPoint:CGPointMake(20, 64) toView:host].x;
    _trackRight = [self convertPoint:CGPointMake(self.bounds.size.width - 20, 64) toView:host].x;
    if (_trackRight <= _trackLeft) return NO;
    _initialPercent = _percent;
    _pressed = YES;
    [self moveToTouch:touch];
    return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self moveToTouch:touch];
    return YES;
}

- (void)commitPercent:(int)percent {
    if (percent < OT_SCALE_MIN || percent > OT_SCALE_MAX) return;
    _pressed = NO;
    [self showFraction:(percent - OT_SCALE_MIN) / (CGFloat)(OT_SCALE_MAX - OT_SCALE_MIN)];
    [[OTSettings sharedSettings] setInterfaceScalePercent:percent];
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (touch) [self moveToTouch:touch];
    [self commitPercent:_percent];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    if (_pressed) [self commitPercent:_initialPercent];
}

- (void)accessibilityIncrement { [self commitPercent:_percent + OT_SCALE_STEP]; }
- (void)accessibilityDecrement { [self commitPercent:_percent - OT_SCALE_STEP]; }

@end

typedef enum {
    OTMoreBasic,
    OTMoreInstance,
    OTMoreDownloadResult,
    OTMoreCount
} OTMoreRow;

typedef enum {
    OTBasicScale,
    OTBasicLanguage,
    OTBasicCount
} OTBasicSection;


@interface OTSettingsViewController () <UITableViewDataSource, UITableViewDelegate, UIAlertViewDelegate> {
    UITableView *_table;
    BOOL _basic;
    CGFloat _layoutWidth;
}
- (void)layoutTable;
- (void)reloadTable;
- (void)selectLanguage:(NSString *)language;
@end

@implementation OTSettingsViewController

- (id)init {
    self = [super init];
    if (self) _layoutWidth = -1.0f;
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_table release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = OTL(_basic ? @"General" : @"Settings");
    self.view.backgroundColor = OTChromeGroupedBackground();

    _table = [[UITableView alloc] initWithFrame:OTRootScreenReadableFrame(self.view.bounds)
                                          style:UITableViewStylePlain];
    _table.dataSource = self;
    _table.delegate = self;
    OTChromeStyleGroupedTable(_table);
    _table.alwaysBounceVertical = YES;
    [self.view addSubview:_table];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
                                                 name:OTLanguageDidChangeNotification object:nil];

    [self layoutTable];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutTable];
}

- (void)layoutTable {
    CGRect frame = OTRootScreenReadableFrame(self.view.bounds);
    if (OTThemeIsClassic()) frame = CGRectInset(frame, 10, 0);
    _table.frame = frame;
    // reloading General here removes the slider during its own drag
    if (!_basic && fabsf((float)(frame.size.width - _layoutWidth)) > 0.5f) {
        _layoutWidth = frame.size.width;
        [self reloadTable];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadTable];
}


- (void)reloadTable {
    [_table reloadData];
}

- (void)themeChanged:(NSNotification *)note {
    self.view.backgroundColor = OTChromeGroupedBackground();
    OTChromeStyleGroupedTable(_table);
    [self.view setNeedsLayout];
    [self languageChanged:note];
}

- (void)languageChanged:(NSNotification *)note {
    self.title = OTL(_basic ? @"General" : @"Settings");
    if (self.isViewLoaded) [self reloadTable];
}

- (void)selectLanguage:(NSString *)language {
    NSString *chosen = [language isEqualToString:@"ru"] ? @"ru" : @"en";
    if ([chosen isEqualToString:[[OTSettings sharedSettings] language]]) return;
    [[OTSettings sharedSettings] setLanguage:chosen];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return _basic ? OTBasicCount : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!_basic) return OTMoreCount;
    return section == OTBasicLanguage ? 2 : 1;
}

- (void)styleSettingsCell:(UITableViewCell *)cell atIndexPath:(NSIndexPath *)path {
    if (OTThemeIsClassic()) {
        NSInteger rows = [self tableView:_table numberOfRowsInSection:path.section];
        OTChromeStyleGroupedCell(cell, path.row == 0, path.row == rows - 1);
    } else {
        if (cell.backgroundView) {
            cell.backgroundView = nil;
            cell.selectedBackgroundView = nil;
        }
        OTStyleCell(cell);
        cell.backgroundColor = OTColorCanvas();
    }
}

- (UITableViewCell *)basicCellAtIndexPath:(NSIndexPath *)path {
    if (path.section == OTBasicScale) {
        UITableViewCell *cell = [_table dequeueReusableCellWithIdentifier:@"OTScale"];
        if (!cell) {
            cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"OTScale"] autorelease];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            OTScaleSlider *slider = [[[OTScaleSlider alloc] initWithFrame:cell.contentView.bounds] autorelease];
            slider.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            slider.tag = 101;
            [cell.contentView addSubview:slider];
        }
        [self styleSettingsCell:cell atIndexPath:path];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        [(OTScaleSlider *)[cell.contentView viewWithTag:101] resetToStoredScale];
        return cell;
    }
    UITableViewCell *cell = [_table dequeueReusableCellWithIdentifier:@"OTBasic"];
    if (!cell) cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"OTBasic"] autorelease];
    [self styleSettingsCell:cell atIndexPath:path];
    cell.detailTextLabel.text = nil;
    BOOL selected = NO;
    if (path.section == OTBasicLanguage) {
        NSString *language = path.row ? @"ru" : @"en";
        cell.textLabel.text = path.row ? @"Русский" : @"English";
        selected = [[OTSettings sharedSettings].language isEqualToString:language];
    }
    cell.accessoryView = selected ? OTCheckmarkView() : nil;
    cell.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    if (_basic) return [self basicCellAtIndexPath:path];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"OTMore"];
    if (!cell) cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"OTMore"] autorelease];
    [self styleSettingsCell:cell atIndexPath:path];
    cell.accessoryView = OTDisclosureView();
    cell.detailTextLabel.text = nil;
    cell.detailTextLabel.font = OTFont(13, NO);
    switch (path.row) {
        case OTMoreBasic:
            cell.textLabel.text = OTL(@"Basic settings");
            cell.detailTextLabel.text = [[OTSettings sharedSettings].language isEqualToString:@"ru"] ? @"Русский" : @"English";
            break;
        case OTMoreInstance:
            cell.textLabel.text = OTL(@"Soundcloak instance");
            cell.detailTextLabel.text = [[OTSettings sharedSettings] soundcloakInstance];
            break;
        case OTMoreDownloadResult:
            cell.textLabel.text = OTL(@"Last download result");
            cell.detailTextLabel.text = OTL(@"Tap to view or copy");
            break;
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)path {
    if (_basic) {
        if (path.section == OTBasicScale) return 94;
        return 44;
    }
    return 66;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return _basic && section != OTBasicScale ? [OTRootScreenHeaderView height] : 0;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (!_basic || section == OTBasicScale) return nil;
    NSString *title = @"Language";
    return [[[OTRootScreenHeaderView alloc] initWithTitle:OTL(title)] autorelease];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (_basic) {
        if (path.section == OTBasicScale) return;
        if (path.section == OTBasicLanguage) {
            [self selectLanguage:path.row ? @"ru" : @"en"];
        } else {
            (void)self;
        }
        return;
    }
    switch (path.row) {
        case OTMoreBasic: {
            OTSettingsViewController *basic = [[[OTSettingsViewController alloc] init] autorelease];
            basic->_basic = YES;
            [self.navigationController pushViewController:basic animated:YES];
            break;
        }
        case OTMoreInstance: {
            UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:OTL(@"Soundcloak instance") message:OTL(@"HTTPS address. Leave empty to restore default. Restart the app after changing.") delegate:self cancelButtonTitle:OTL(@"Cancel") otherButtonTitles:OTL(@"Save"), nil] autorelease];
            alert.tag = 9021;
            alert.alertViewStyle = UIAlertViewStylePlainTextInput;
            UITextField *field = [alert textFieldAtIndex:0];
            field.text = [[OTSettings sharedSettings] soundcloakInstance];
            field.keyboardType = UIKeyboardTypeURL;
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            [alert show];
            break;
        }
        case OTMoreDownloadResult: {
            UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:OTL(@"Last download result")
                message:[OTDownloads lastDownloadResult] delegate:self
                cancelButtonTitle:OTL(@"OK") otherButtonTitles:OTL(@"Copy"), nil] autorelease];
            alert.tag = 9022;
            [alert show];
            break;
        }
    }
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (index == alert.cancelButtonIndex) return;
    if (alert.tag == 9022) {
        [UIPasteboard generalPasteboard].string = alert.message;
        return;
    }
    if (alert.tag != 9021) return;
    if (![[OTSettings sharedSettings] setSoundcloakInstance:[alert textFieldAtIndex:0].text]) {
        UIAlertView *error = [[[UIAlertView alloc] initWithTitle:OTL(@"Invalid HTTPS address") message:nil delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] autorelease];
        [error show];
    }
    [_table reloadData];
}

@end
