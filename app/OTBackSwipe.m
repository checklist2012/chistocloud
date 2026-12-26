#import "OTBackSwipe.h"
#import "OTTheme.h"
#import <QuartzCore/QuartzCore.h>
#include "ot_back_swipe.h"

@interface OTBackSwipe () <UIGestureRecognizerDelegate> {
    UINavigationController *_navigation;
    UIPanGestureRecognizer *_pan;
    UIGestureRecognizer *_systemPan;
    BOOL _systemEnabled;
    UIView *_front;
    UIView *_back;
    UIView *_shade;
    UIView *_host;
    NSUInteger _index;
    CGRect _bounds;
    CGPoint _center;
    CGAffineTransform _frontTransform;
    CGAffineTransform _backTransform;
    CGFloat _width;
}
@end

@implementation OTBackSwipe

- (id)initWithNavigationController:(UINavigationController *)navigation {
    self = [super init];
    if (!self) return nil;
    _navigation = navigation;
    // iOS 7 can otherwise pop the same controller twice
    if ([navigation respondsToSelector:NSSelectorFromString(@"interactivePopGestureRecognizer")]) {
        _systemPan = [[navigation valueForKey:@"interactivePopGestureRecognizer"] retain];
        _systemEnabled = _systemPan.enabled;
        _systemPan.enabled = NO;
    }
    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
    _pan.maximumNumberOfTouches = 1;
    _pan.delegate = self;
    [navigation.view addGestureRecognizer:_pan];
    return self;
}

- (void)invalidate {
    _pan.delegate = nil;
    [_pan removeTarget:self action:@selector(panned:)];
    [_pan.view removeGestureRecognizer:_pan];
    _systemPan.enabled = _systemEnabled;
    _navigation = nil;
    [self finish:NO];
}

- (void)dealloc {
    [_pan release];
    [_systemPan release];
    [super dealloc];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    BOOL edge = [touch locationInView:_navigation.view].x < 24;
    for (UIView *view = touch.view; view && view != _navigation.view; view = view.superview) {
        if ([view isKindOfClass:[UITextView class]]) return NO;
        if ([view isKindOfClass:[UIControl class]] && ![view isKindOfClass:[UIButton class]]) return NO;
        if (view.accessibilityViewIsModal) return NO;
        if (edge || ![view isKindOfClass:[UIScrollView class]]) continue;
        UIScrollView *scroll = (UIScrollView *)view;
        if (scroll.scrollEnabled && scroll.contentSize.width > scroll.bounds.size.width + 1 &&
            scroll.contentOffset.x > -scroll.contentInset.left + 1) return NO;
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (_front || _navigation.presentedViewController) return NO;
    if (_navigation.viewControllers.count < 2 && (_navigation.parentViewController || !_navigation.presentingViewController)) return NO;
    UIViewController *top = _navigation.topViewController;
    if (!top.isViewLoaded || !top.view.window || top != _navigation.visibleViewController) return NO;
    UIView *back = top.navigationItem.leftBarButtonItem.customView;
    if (back && !back.userInteractionEnabled) return NO;
    for (UIView *view = top.view; view; view = view.superview) {
        if (view.layer.animationKeys.count) return NO;
        if (view == _navigation.view) break;
    }
    CGPoint speed = [_pan velocityInView:_navigation.view];
    return speed.x > fabs(speed.y);
}

- (void)begin {
    NSArray *stack = _navigation.viewControllers;
    UIView *front = _navigation.topViewController.view;
    if (!front.superview || front.bounds.size.width <= 0 || !stack.count) return;
    _width = front.bounds.size.width;
    _front = [front retain];
    _frontTransform = front.transform;
    if (stack.count == 1) return;
    UIViewController *previous = [stack objectAtIndex:stack.count - 2];
    _back = [previous.view retain];
    _host = [_back.superview retain];
    _index = [_host.subviews indexOfObjectIdenticalTo:_back];
    _bounds = _back.bounds;
    _center = _back.center;
    _backTransform = _back.transform;
    // preserve a table controller's scroll offset when the previous page has rotated
    CGRect bounds = _bounds;
    bounds.size = front.bounds.size;
    _back.transform = CGAffineTransformIdentity;
    _back.bounds = bounds;
    _back.center = front.center;
    [front.superview insertSubview:_back belowSubview:front];
    [_back setNeedsLayout];
    [_back layoutIfNeeded];
    _shade = [[UIView alloc] initWithFrame:front.frame];
    _shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18f];
    _shade.userInteractionEnabled = NO;
    [front.superview insertSubview:_shade belowSubview:front];
}

- (void)moveTo:(CGFloat)progress {
    _front.transform = CGAffineTransformTranslate(_frontTransform, progress * _width, 0);
    _back.transform = CGAffineTransformMakeTranslation(-0.3f * _width * (1 - progress), 0);
    _shade.alpha = 1 - progress;
}

- (void)finish:(BOOL)pop {
    if (!_front) return;
    UIViewController *top = _navigation.topViewController;
    NSArray *stack = _navigation.viewControllers;
    pop = pop && top.isViewLoaded && top.view == _front && _front.bounds.size.width == _width && !_navigation.presentedViewController;
    if (_back) {
        pop = pop && stack.count > 1 && [[stack objectAtIndex:stack.count - 2] view] == _back;
        if (pop) [_navigation popViewControllerAnimated:NO];
        if (!pop && _navigation.topViewController.view != _back) {
            [_back removeFromSuperview];
            _back.bounds = _bounds;
            _back.center = _center;
            if (_host) [_host insertSubview:_back atIndex:MIN(_index, _host.subviews.count)];
        }
        _back.transform = _backTransform;
    } else if (pop && stack.count == 1 && _navigation.presentingViewController) {
        if ([top respondsToSelector:@selector(cancelFromBackSwipe)]) [(id<OTBackSwipeModal>)top cancelFromBackSwipe];
        else [_navigation dismissViewControllerAnimated:NO completion:nil];
    }
    _front.transform = _frontTransform;
    [_shade removeFromSuperview];
    [_shade release];
    _shade = nil;
    [_host release];
    _host = nil;
    [_back release];
    _back = nil;
    [_front release];
    _front = nil;
}

- (void)panned:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) [self begin];
    if (!_front) return;
    CGFloat x = [pan translationInView:_navigation.view].x;
    CGFloat speed = [pan velocityInView:_navigation.view].x;
    ot_back_swipe plan = ot_back_swipe_plan(_width, x, speed, pan.state == UIGestureRecognizerStateEnded);
    [self moveTo:plan.progress];
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) return;
    [UIView animateWithDuration:OTReduceMotion() ? 0 : plan.duration delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        [self moveTo:plan.pop ? 1 : 0];
    } completion:^(BOOL finished) {
        [self finish:finished && plan.pop];
    }];
}

@end
