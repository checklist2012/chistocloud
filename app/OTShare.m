#import "OTSettings.h"
#import "OTNotice.h"
#import "OTModels.h"
#import "OTShare.h"
#import "OTLocalization.h"

@interface OTSharePopoverKeeper : NSObject <UIPopoverControllerDelegate> {
    UIPopoverController *_popover;
}
+ (OTSharePopoverKeeper *)sharedKeeper;
- (void)presentPopover:(UIPopoverController *)popover fromView:(UIView *)view;
@end

@implementation OTSharePopoverKeeper

+ (OTSharePopoverKeeper *)sharedKeeper {
    static OTSharePopoverKeeper *keeper;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keeper = [[OTSharePopoverKeeper alloc] init];
    });
    return keeper;
}

- (void)presentPopover:(UIPopoverController *)popover fromView:(UIView *)view {
    [_popover release];
    _popover = [popover retain];
    _popover.delegate = self;
    [_popover presentPopoverFromRect:view.bounds inView:view
            permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
}

- (void)popoverControllerDidDismissPopover:(UIPopoverController *)popoverController {
    if (_popover == popoverController) {
        [_popover release];
        _popover = nil;
    }
}

- (void)dealloc {
    _popover.delegate = nil;
    [_popover release];
    [super dealloc];
}

@end

@implementation OTShare

+ (NSString *)linkForTrack:(OTTrack *)track {
    NSURL *url = [NSURL URLWithString:
        track.permalinkURLString ?: @""];

    if ([url.path rangeOfString:
        @"^/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+$"
        options:NSRegularExpressionSearch].location
        == NSNotFound || !url.path.length) {
        return nil;
    }

    return [[[OTSettings sharedSettings]
        soundcloakInstance] stringByAppendingString:url.path];
}

+ (void)shareText:(NSString *)text URLString:(NSString *)URLString
             from:(UIViewController *)controller sourceView:(UIView *)sourceView {
    if (!controller) return;
    NSURL *URL = URLString.length ? [NSURL URLWithString:URLString] : nil;
    if (NSClassFromString(@"UIActivityViewController")) {
        NSMutableArray *items = [NSMutableArray array];
        if (text.length) [items addObject:text];
        if (URL) [items addObject:URL];
        if (!items.count) return;
        UIActivityViewController *activity = [[[UIActivityViewController alloc] initWithActivityItems:items
                                                                               applicationActivities:nil] autorelease];
        UIView *anchor = sourceView ?: controller.view;
        if ([[UIDevice currentDevice] userInterfaceIdiom] == UIUserInterfaceIdiomPad) {
            if ([activity respondsToSelector:NSSelectorFromString(@"popoverPresentationController")]) {
                id popover = [activity valueForKey:@"popoverPresentationController"];
                [popover setValue:anchor forKey:@"sourceView"];
                [popover setValue:[NSValue valueWithCGRect:anchor.bounds] forKey:@"sourceRect"];
                [popover setValue:[NSNumber numberWithUnsignedInteger:UIPopoverArrowDirectionAny] forKey:@"permittedArrowDirections"];
                [controller presentViewController:activity animated:YES completion:nil];
                return;
            }
            UIPopoverController *popover = [[UIPopoverController alloc] initWithContentViewController:activity];
            [[OTSharePopoverKeeper sharedKeeper] presentPopover:popover fromView:anchor];
            [popover release];
            return;
        }
        [controller presentViewController:activity animated:YES completion:nil];
        return;
    }
    [self copyText:URLString ?: text];
    OTNotice *alert = [[[OTNotice alloc] initWithTitle:nil
                                                     message:OTL(@"Link copied")
                                                    delegate:nil
                                           cancelButtonTitle:OTL(@"OK")
                                           otherButtonTitles:nil] autorelease];
    [alert show];
}

+ (void)copyText:(NSString *)text {
    if (!text.length) return;
    [UIPasteboard generalPasteboard].string = text;
}

+ (void)openURLString:(NSString *)URLString {
    NSURL *URL = URLString.length ? [NSURL URLWithString:URLString] : nil;
    if (URL) [[UIApplication sharedApplication] openURL:URL];
}

@end
