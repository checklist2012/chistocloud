#import "OTRootViewController.h"
#import "OTBackSwipe.h"
#import <QuartzCore/QuartzCore.h>
#import "OTTheme.h"
#import "OTChrome.h"
#import "OTLocalization.h"
#import "OTSearchViewController.h"
#import "OTLibraryViewController.h"
#import "OTSettingsViewController.h"
#import "OTSettings.h"
#import "OTMiniPlayerView.h"
#import "OTPlayerViewController.h"
#import "OTPlayer.h"

@interface OTTabBackground : UIView
@end

@implementation OTTabBackground
- (void)drawRect:(CGRect)rect {
    OTChromeDrawTabBarBackground(self.bounds);
}
@end

@interface OTTabBarButton : UIControl {
    UIImageView *_iconView;
    UILabel *_label;
    NSString *_iconName;
    NSString *_selectedIconName;
    NSString *_title;
    BOOL _selected;
}
- (id)initWithTitle:(NSString *)title icon:(NSString *)icon selectedIcon:(NSString *)selectedIcon;
- (void)setSelectedTab:(BOOL)selected;
@end

@implementation OTTabBarButton

- (id)initWithTitle:(NSString *)title icon:(NSString *)icon selectedIcon:(NSString *)selectedIcon {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _title = [title copy];
    _iconName = [icon copy];
    _selectedIconName = [selectedIcon copy];
    _iconView = [[UIImageView alloc] init];
    _iconView.contentMode = UIViewContentModeCenter;
    [self addSubview:_iconView];
    _label = [[UILabel alloc] init];
    _label.backgroundColor = [UIColor clearColor];
    _label.textAlignment = OTTextAlignmentCenter;
    _label.text = _title;
    [self addSubview:_label];
    self.accessibilityLabel = _title;
    return self;
}

- (void)dealloc {
    [_iconView release];
    [_label release];
    [_iconName release];
    [_selectedIconName release];
    [_title release];
    [super dealloc];
}

- (void)setSelectedTab:(BOOL)selected {
    _selected = selected;
    UIColor *color = selected ? OTColorText() : OTColorTextTertiary();
    if (OTThemeIsClassic()) color = selected ? [UIColor whiteColor] : [UIColor colorWithWhite:0.73f alpha:1];
    self.backgroundColor = OTThemeIsClassic() && selected ? [UIColor colorWithWhite:1 alpha:0.14f] : [UIColor clearColor];
    _label.shadowColor = OTThemeIsClassic() ? [UIColor blackColor] : nil;
    _label.shadowOffset = CGSizeMake(0, -1);
    _iconView.image = OTIcon(selected ? _selectedIconName : _iconName, 23.0f, color);
    _label.textColor = color;
    self.accessibilityTraits = selected ? UIAccessibilityTraitSelected : 0;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    CGFloat height = MIN(self.bounds.size.height, OTChromeTabBarHeight);
    CGFloat y = floor((height - 38.0f) * 0.5f);
    _iconView.frame = CGRectMake(0, y, width, 24);
    _label.font = OTFont(11.0f, NO);
    _label.frame = CGRectMake(0, y + 24, width, 14);
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.55f : 1.0f;
}

@end

@implementation OTRootNavigationController {
    OTBackSwipe *_backSwipe;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // iOS 5 may unload a hidden navigation view under memory pressure
    [_backSwipe invalidate];
    [_backSwipe release];
    _backSwipe = [[OTBackSwipe alloc] initWithNavigationController:self];
}

- (void)dealloc {
    [_backSwipe invalidate];
    [_backSwipe release];
    [super dealloc];
}

- (id)initWithRootViewController:(UIViewController *)rootViewController {
    self = [super initWithRootViewController:rootViewController];
    if (self) OTStyleNavigationBar(self.navigationBar);
    return self;
}

- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    if (self.viewControllers.count && !controller.navigationItem.leftBarButtonItem)
        controller.navigationItem.leftBarButtonItem = OTBackBarItem(self, @selector(backPressed));
    [super pushViewController:controller animated:animated];
}

- (void)backPressed {
    [self popViewControllerAnimated:YES];
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (OTOrientationMask)supportedInterfaceOrientations {
    if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) return UIInterfaceOrientationMaskAll;
    return UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscapeLeft | UIInterfaceOrientationMaskLandscapeRight;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) return YES;
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

@end

@interface OTRootViewController () <OTMiniPlayerViewDelegate> {
    NSArray *_controllers;
    NSMutableArray *_buttons;
    UIView *_stage;
    UIView *_tabBar;
    UISegmentedControl *_chistoSegments;
    UIView *_tabTopLine;
    OTMiniPlayerView *_miniPlayer;
    NSUInteger _selected;
    BOOL _observersInstalled;
}
- (void)refreshChromeAnimated:(BOOL)animated;
@end

@implementation OTRootViewController

- (id)init {
    self = [super init];
    if (self) _selected = 0;
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_controllers release];
    [_buttons release];
    [_stage release];
    [_chistoSegments release];
    [_tabBar release];
    [_tabTopLine release];
    [_miniPlayer release];
    [super dealloc];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = OTColorBackground();
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _stage = [[UIView alloc] initWithFrame:self.view.bounds];
    [self.view addSubview:_stage];
    _miniPlayer = [[OTMiniPlayerView alloc] initWithFrame:CGRectZero];
    _miniPlayer.delegate = self;
    _miniPlayer.hidden = YES;
    [_stage addSubview:_miniPlayer];
    _tabBar = [[OTTabBackground alloc] initWithFrame:CGRectZero];
    _tabBar.contentMode = UIViewContentModeRedraw;
    _tabBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _tabBar.backgroundColor = OTColorBackground();
    _tabBar.clipsToBounds = YES;
    _tabTopLine = [[UIView alloc] initWithFrame:CGRectZero];
    [_tabBar setNeedsDisplay];
    _chistoSegments.tintColor = OTColorText();
    _tabTopLine.backgroundColor = OTThemeIsClassic() ? [UIColor blackColor] : OTColorDivider();
    _tabTopLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_tabBar addSubview:_tabTopLine];
    [_stage addSubview:_tabBar];
    [self rebuildControllersPreservingSelection:NO];
    [self refreshChromeAnimated:NO];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerChanged:)
                                                 name:OTPlayerDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged:)
                                                 name:OTLanguageDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeChanged:)
                                                 name:OTThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scaleChanged:)
                                                 name:OTInterfaceScaleDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshLibrary:)
        name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter]
        addObserver:self
        selector:@selector(scaleChanged:)
        name:UIApplicationDidChangeStatusBarFrameNotification
        object:nil];

    _observersInstalled = YES;
}

- (id)newControllerForTab:(NSUInteger)tab {
    UIViewController *root = nil;
    switch (tab) {
        case 0: root = [[[OTSearchViewController alloc] init] autorelease]; break;
        case 1: root = [[[OTLibraryViewController alloc] init] autorelease]; break;
        default: root = [[[OTSettingsViewController alloc] init] autorelease]; break;
    }
    return [[[OTRootNavigationController alloc] initWithRootViewController:root] autorelease];
}

- (void)rebuildControllersPreservingSelection:(BOOL)preserve {
    NSUInteger previous = preserve ? _selected : 0;
    for (UIViewController *child in _controllers) {
        [child willMoveToParentViewController:nil];
        [child.view removeFromSuperview];
        [child removeFromParentViewController];
    }
    [_controllers release];
    NSMutableArray *controllers = [NSMutableArray array];
    for (NSUInteger tab = 0; tab < 3; tab++) {
        UIViewController *controller = [self newControllerForTab:tab];
        [self addChildViewController:controller];
        controller.view.autoresizingMask = UIViewAutoresizingNone;
        controller.view.clipsToBounds = YES;
        controller.view.frame = CGRectZero;
        [_stage addSubview:controller.view];
        [controller didMoveToParentViewController:self];
        [controllers addObject:controller];
    }
    _controllers = [[NSArray alloc] initWithArray:controllers];
    [_buttons release];
    _buttons = [[NSMutableArray alloc] init];
    for (UIView *view in [_tabBar subviews]) {
        if ([view isKindOfClass:[OTTabBarButton class]]) [view removeFromSuperview];
    }

    [_chistoSegments removeFromSuperview];
    [_chistoSegments release];

    _chistoSegments = [[UISegmentedControl alloc]
        initWithItems:[NSArray arrayWithObjects:
            OTL(@"Search"),
            OTL(@"Library"),
            OTL(@"Settings"), nil]];

    _chistoSegments.tintColor = OTColorText();
    _chistoSegments.selectedSegmentIndex = MIN(previous, 2);
    if ([_chistoSegments respondsToSelector:NSSelectorFromString(@"setApportionsSegmentWidthsByContent:")])
        _chistoSegments.apportionsSegmentWidthsByContent = NO;
    {
        UIFont *font = OTFont(15.0f, NO);
        NSDictionary *attributes = [NSDictionary dictionaryWithObject:font
            forKey:(UIDevice.currentDevice.systemVersion.floatValue >= 7.0f ? NSFontAttributeName : UITextAttributeFont)];
        [_chistoSegments setTitleTextAttributes:attributes forState:UIControlStateNormal];
        [_chistoSegments setTitleTextAttributes:attributes forState:UIControlStateSelected];
    }

    [_chistoSegments addTarget:self
                        action:@selector(chistoSegmentChanged:)
              forControlEvents:UIControlEventValueChanged];

    [_tabBar addSubview:_chistoSegments];

    _selected = MIN(previous, 2);
    [self selectTab:_selected];
    [self.view setNeedsLayout];
}

- (void)refreshLibrary:(NSNotification *)note {
    if (_selected >= _controllers.count) return;
    UINavigationController *navigation = [_controllers objectAtIndex:_selected];
    UIViewController *root = navigation.viewControllers.count ? [navigation.viewControllers objectAtIndex:0] : nil;
    if ([root isKindOfClass:[OTLibraryViewController class]]) [(OTLibraryViewController *)root refreshHistory];
}

- (void)tabPressed:(id)sender {
    NSUInteger tab = (NSUInteger)[(UIView *)sender tag];
    if (tab == _selected) {
        UINavigationController *nav = [_controllers objectAtIndex:tab];
        if (nav.viewControllers.count > 1) [nav popToRootViewControllerAnimated:YES];
        [self refreshLibrary:nil];
        return;
    }
    [self selectTab:tab];
    [self refreshLibrary:nil];
}

- (void)chistoSegmentChanged:(UISegmentedControl *)sender {
    if (sender.selectedSegmentIndex >= 0)
        [self selectTab:(NSUInteger)sender.selectedSegmentIndex];
    [self refreshLibrary:nil];
}

- (void)selectTab:(NSUInteger)tab {
    if (tab >= _controllers.count) return;

    [self.view setNeedsLayout];

    if (self.view.window)
        [self.view layoutIfNeeded];

    _selected = tab;
    _chistoSegments.selectedSegmentIndex = tab;
    for (NSUInteger index = 0; index < _controllers.count; index++) {
        UIViewController *controller = [_controllers objectAtIndex:index];
        controller.view.hidden = index != tab;
        if (index < _buttons.count) [(OTTabBarButton *)[_buttons objectAtIndex:index] setSelectedTab:index == tab];
    }
}

- (void)playerChanged:(NSNotification *)note {
    [self refreshChromeAnimated:YES];
}

- (void)languageChanged:(NSNotification *)note {
    /* the settings screen is one of the controllers being replaced by the rebuild */
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isViewLoaded) [self rebuildControllersPreservingSelection:YES];
    });
}

- (void)scaleChanged:(NSNotification *)note {
    [self.view setNeedsLayout];
}

- (void)themeChanged:(NSNotification *)note {
    self.view.window.backgroundColor = OTColorBackground();
    for (UINavigationController *navigation in _controllers) OTStyleNavigationBar(navigation.navigationBar);
    _tabBar.backgroundColor = OTColorBackground();
    [_tabBar setNeedsDisplay];
    _chistoSegments.tintColor = OTColorText();
    _tabTopLine.backgroundColor = OTThemeIsClassic() ? [UIColor blackColor] : OTColorDivider();
    for (NSUInteger i = 0; i < _buttons.count; i++) {
        [[_buttons objectAtIndex:i] setSelectedTab:i == _selected];
    }
    self.view.backgroundColor = OTColorBackground();
    [self refreshChromeAnimated:NO];
}

- (void)refreshChromeAnimated:(BOOL)animated {
    BOOL hasTrack = [OTPlayer sharedPlayer].track != nil;
    _miniPlayer.hidden = !hasTrack;
    [self.view setNeedsLayout];
    (void)animated;
    if (self.view.window) [self.view layoutIfNeeded];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = OTChromeLayoutScaledContent(_stage, self.view);
    CGRect bounds = _stage.bounds;
    CGFloat tabHeight = OTChromeTabBarHeight;
    CGFloat top = safe.top;

    // Legacy iOS: reserve the actual status-bar overlap.
    CGFloat hostHeight = self.view.bounds.size.height;
    CGFloat inverseScale = hostHeight > 0
        ? bounds.size.height / hostHeight : 1.0f;

    CGFloat reservedTop = 0.0f;

    SEL guideSelector = NSSelectorFromString(@"topLayoutGuide");

    if ([self respondsToSelector:guideSelector]) {
        id guide = [self performSelector:guideSelector];
        reservedTop = [[guide valueForKey:@"length"] floatValue];
    }

    UIApplication *application = [UIApplication sharedApplication];
    UIWindow *window = self.view.window;

    if (window && !application.statusBarHidden) {
        CGRect windowRect = [window convertRect:application.statusBarFrame
                                     fromWindow:nil];

        CGRect localRect = [self.view convertRect:windowRect
                                        fromView:window];

        CGRect overlap = CGRectIntersection(self.view.bounds, localRect);

        if (!CGRectIsNull(overlap) &&
            CGRectGetMinY(overlap) <= CGRectGetMinY(self.view.bounds) + 1 &&
            CGRectGetWidth(overlap) > self.view.bounds.size.width * 0.5f) {
            reservedTop = MAX(reservedTop, CGRectGetHeight(overlap));
        }
    }

    top = MAX(top, reservedTop * inverseScale);
    CGFloat width = bounds.size.width;

    _tabBar.frame = CGRectMake(0, top, width, tabHeight);
    _tabTopLine.frame = CGRectMake(0, tabHeight - 1, width, 1);

    CGFloat segmentWidth = MIN(MAX(0, width - 24), 420.0f);
    _chistoSegments.frame = CGRectMake(
        floor((width - segmentWidth) / 2),
        floor((tabHeight - 30) / 2),
        segmentWidth, 30);
    CGFloat buttonWidth = width / 3.0f;
    for (NSUInteger index = 0; index < _buttons.count; index++) {
        CGFloat x = floor(buttonWidth * index);
        CGFloat right = floor(buttonWidth * (index + 1));
        [(UIView *)[_buttons objectAtIndex:index]
            setFrame:CGRectMake(x, 0, right - x, tabHeight)];
    }

    CGFloat miniHeight = _miniPlayer.hidden ? 0 : [OTMiniPlayerView preferredHeight];
    CGFloat bottom = bounds.size.height - safe.bottom;
    _miniPlayer.frame = CGRectMake(0, bottom - miniHeight, width, miniHeight);

    CGFloat contentTop = CGRectGetMaxY(_tabBar.frame);
    CGFloat contentBottom = bottom - miniHeight;

    for (UIViewController *controller in _controllers) {
        controller.view.frame = CGRectMake(
            0, contentTop, width,
            MAX(0, contentBottom - contentTop));
    }

    [_stage bringSubviewToFront:_tabBar];
    [_stage bringSubviewToFront:_miniPlayer];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_miniPlayer refresh];
}


- (void)miniPlayerViewDidTap:(OTMiniPlayerView *)view {
    if (self.presentedViewController) return;
    OTPlayerViewController *player = [[[OTPlayerViewController alloc] init] autorelease];
    [self presentViewController:player animated:YES completion:nil];
}

- (OTOrientationMask)supportedInterfaceOrientations {
    if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) return UIInterfaceOrientationMaskAll;
    return UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscapeLeft | UIInterfaceOrientationMaskLandscapeRight;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation {
    if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) return YES;
    return orientation != UIInterfaceOrientationPortraitUpsideDown;
}

@end
