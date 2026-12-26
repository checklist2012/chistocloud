#import "OTNotice.h"
#import "OTLocalization.h"
#import <objc/runtime.h>
#import <stdarg.h>
#import <dispatch/dispatch.h>

void OTOpenExternalURL(NSString *address) {
    if (![[UIApplication sharedApplication] openURL:[NSURL URLWithString:address]]) {
        OTNotice *alert = [[[OTNotice alloc] initWithTitle:OTL(@"Could not open link")
            message:address delegate:nil cancelButtonTitle:OTL(@"OK") otherButtonTitles:nil] autorelease];
        [alert show];
    }
}

/* UIKit's public legacy dialog APIs are available on every supported SDK.
   On iOS 9 UIKit renders them with the system appearance. */
@protocol OTNoticeControllerFactory <NSObject>
+ (id)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(NSInteger)style;
@end
@protocol OTNoticeActionFactory <NSObject>
+ (id)actionWithTitle:(NSString *)title style:(NSInteger)style handler:(void (^)(id action))handler;
@end
@protocol OTNoticeController <NSObject>
- (void)addAction:(id)action;
@end

@interface OTNotice () <UIAlertViewDelegate, UIActionSheetDelegate>
- (void)finish:(NSInteger)index;
- (void)clearDialogs;
@end

@implementation OTNotice {
    NSString *_title;
    NSString *_message;
    NSMutableArray *_buttons;
    UIAlertView *_alert;
    UIViewController *_controller;
    UIActionSheet *_sheet;
    BOOL _closing;
}
@synthesize delegate = _delegate, tag = _tag;

- (id)initWithTitle:(NSString *)title message:(NSString *)message delegate:(id<OTNoticeDelegate>)delegate
  cancelButtonTitle:(NSString *)cancel otherButtonTitles:(NSString *)first, ... {
    if ((self = [super init])) {
        _title = [title copy];
        _message = [message copy];
        _delegate = delegate;
        _buttons = [[NSMutableArray alloc] initWithObjects:cancel ?: OTL(@"OK"), nil];
        va_list args;
        va_start(args, first);
        for (NSString *s = first; s; s = va_arg(args, NSString *)) [self addButtonWithTitle:s];
        va_end(args);
    }
    return self;
}
- (void)dealloc {
    _alert.delegate = nil;
    _sheet.delegate = nil;
    [_alert release];
    [_controller release];
    [_sheet release];
    [_title release];
    [_message release];
    [_buttons release];
    [super dealloc];
}
- (void)addButtonWithTitle:(NSString *)title {
    if (title && !_alert && !_sheet && !_controller) [_buttons addObject:title];
}
- (void)show { [self showFromView:nil]; }

- (void)showFromView:(UIView *)anchor {
    if (_alert || _sheet || _controller || _closing) return;
    if (anchor.window) {
        _sheet = [[UIActionSheet alloc] initWithTitle:_title delegate:self
            cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        for (NSUInteger i = 1; i < _buttons.count; ++i) [_sheet addButtonWithTitle:[_buttons objectAtIndex:i]];
        _sheet.cancelButtonIndex = [_sheet addButtonWithTitle:[_buttons objectAtIndex:0]];
        objc_setAssociatedObject(_sheet, @selector(showFromView:), self, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad)
            [_sheet showFromRect:anchor.bounds inView:anchor animated:YES];
        else
            [_sheet showInView:anchor.window];
        return;
    }
    Class controllerClass = NSClassFromString(@"UIAlertController");
    Class actionClass = NSClassFromString(@"UIAlertAction");
    UIViewController *presenter = [UIApplication sharedApplication].keyWindow.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if (controllerClass && actionClass && presenter.view.window) {
        _controller = [[(id<OTNoticeControllerFactory>)controllerClass
            alertControllerWithTitle:_title message:_message preferredStyle:1] retain];
        id<OTNoticeController> native = (id<OTNoticeController>)_controller;
        for (NSUInteger i = 0; i < _buttons.count; ++i) {
            id action = [(id<OTNoticeActionFactory>)actionClass actionWithTitle:[_buttons objectAtIndex:i]
                style:i == 0 ? 1 : 0 handler:^(id unused) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                        dispatch_get_main_queue(), ^{ [self finish:(NSInteger)i]; });
                }];
            [native addAction:action];
        }
        if ([_controller.view respondsToSelector:NSSelectorFromString(@"setTintColor:")])
            [_controller.view setValue:[UIColor blackColor] forKey:@"tintColor"];
        [presenter presentViewController:_controller animated:YES completion:nil];
        return;
    }
    _alert = [[UIAlertView alloc] initWithTitle:_title message:_message delegate:self
        cancelButtonTitle:[_buttons objectAtIndex:0] otherButtonTitles:nil];
    for (NSUInteger i = 1; i < _buttons.count; ++i) [_alert addButtonWithTitle:[_buttons objectAtIndex:i]];
    objc_setAssociatedObject(_alert, @selector(showFromView:), self, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [_alert show];
}

- (void)clearDialogs {
    [_controller release];
    _controller = nil;
    if (_alert) {
        _alert.delegate = nil;
        objc_setAssociatedObject(_alert, @selector(showFromView:), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [_alert release];
        _alert = nil;
    }
    if (_sheet) {
        _sheet.delegate = nil;
        objc_setAssociatedObject(_sheet, @selector(showFromView:), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [_sheet release];
        _sheet = nil;
    }
}
- (void)invalidate {
    if (_closing) return;
    [self retain];
    _closing = YES;
    _delegate = nil;
    _alert.delegate = nil;
    _sheet.delegate = nil;
    if (_controller.presentingViewController) [_controller dismissViewControllerAnimated:NO completion:nil];
    [_alert dismissWithClickedButtonIndex:0 animated:NO];
    [_sheet dismissWithClickedButtonIndex:0 animated:NO];
    [self clearDialogs];
    [self release];
}
- (void)finish:(NSInteger)index {
    if (_closing) return;
    [self retain];
    _closing = YES;
    id<OTNoticeDelegate> target = _delegate;
    _delegate = nil;
    [self clearDialogs];
    [target notice:self didDismissWithButtonIndex:index];
    [self release];
}
- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    [self finish:index];
}
- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    [self finish:index == sheet.cancelButtonIndex || index < 0 ? 0 : index + 1];
}
@end
