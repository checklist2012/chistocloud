#import "OTNotice.h"
#import "OTTrackMenu.h"
#import "OTPlayer.h"
#import "OTDownloads.h"
#import "OTDownloadStore.h"
#import "OTShare.h"
#import "OTLocalization.h"
#import "OTUserViewController.h"
#import <objc/runtime.h>
#import <dispatch/dispatch.h>

/* Runtime interfaces keep the armv7 build compatible with the 6.1 SDK. */
@protocol OTAlertControllerFactory <NSObject>
+ (id)alertControllerWithTitle:(NSString *)title message:(NSString *)message preferredStyle:(NSInteger)style;
@end
@protocol OTAlertActionFactory <NSObject>
+ (id)actionWithTitle:(NSString *)title style:(NSInteger)style handler:(void (^)(id action))handler;
@end
@protocol OTAlertPopover <NSObject>
- (void)setSourceView:(UIView *)view;
- (void)setSourceRect:(CGRect)rect;
@end
@protocol OTAlertController <NSObject>
- (void)addAction:(id)action;
- (id<OTAlertPopover>)popoverPresentationController;
@end

typedef enum {
    OTNativeDownload, OTNativeRemove, OTNativePlayNext, OTNativeQueue,
    OTNativeArtist, OTNativeCopy, OTNativeShare, OTNativeCancel
} OTNativeAction;

static UIViewController *OTMenuPresenter(UIViewController *owner) {
    UIViewController *presenter = owner;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    return presenter;
}

static void OTMenuMessage(UIViewController *owner, NSString *title, NSString *message) {
    if (!owner.isViewLoaded || !owner.view.window ||
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    OTNotice *alert = [[[OTNotice alloc] initWithTitle:OTL(title) message:OTL(message)
        delegate:nil cancelButtonTitle:OTL(@"OK") otherButtonTitles:nil] autorelease];
    [alert show];
}

static NSString *OTNativeTitle(OTNativeAction action) {
    switch (action) {
        case OTNativeDownload: return OTL(@"Download");
        case OTNativeRemove: return OTL(@"Remove download");
        case OTNativePlayNext: return OTL(@"Play next");
        case OTNativeQueue: return OTL(@"Add to queue");
        case OTNativeArtist: return OTL(@"Go to artist");
        case OTNativeCopy: return OTL(@"Copy link");
        case OTNativeShare: return OTL(@"Share");
        case OTNativeCancel: return OTL(@"Cancel");
    }
    return @"";
}

@interface OTNativeMenuHandler : NSObject <UIActionSheetDelegate> {
    OTTrack *_track;
    UIViewController *_owner;
    NSArray *_actions;
}
- (id)initWithTrack:(OTTrack *)track owner:(UIViewController *)owner actions:(NSArray *)actions;
- (void)performAction:(OTNativeAction)action;
@end

@implementation OTNativeMenuHandler
- (id)initWithTrack:(OTTrack *)track owner:(UIViewController *)owner actions:(NSArray *)actions {
    if ((self = [super init])) {
        _track = [track retain];
        _owner = [owner retain];
        _actions = [actions copy];
    }
    return self;
}
- (void)dealloc {
    [_track release];
    [_owner release];
    [_actions release];
    [super dealloc];
}
- (void)performAction:(OTNativeAction)action {
    switch (action) {
        case OTNativeDownload:
            [OTTrackMenu downloadTrack:_track from:_owner];
            break;
        case OTNativeRemove:
            [OTDownloads removeTrack:_track completion:^(NSError *error) {
                if (error) OTMenuMessage(_owner, @"Could not remove download.", error.localizedDescription);
            }];
            break;
        case OTNativePlayNext:
        case OTNativeQueue:
            [[OTPlayer sharedPlayer] enqueueTracks:[NSArray arrayWithObject:_track]
                                      afterCurrent:action == OTNativePlayNext];
            break;
        case OTNativeArtist: {
            OTUserViewController *artist = [[[OTUserViewController alloc] initWithUser:_track.user] autorelease];
            [_owner.navigationController pushViewController:artist animated:YES];
            break;
        }
        case OTNativeCopy:
            [OTShare copyText:[OTShare linkForTrack:_track]];
            break;
        case OTNativeShare:
            if (_owner.isViewLoaded && _owner.view.window)
                [OTShare shareText:_track.title URLString:[OTShare linkForTrack:_track]
                              from:OTMenuPresenter(_owner) sourceView:_owner.view];
            break;
        case OTNativeCancel:
            break;
    }
}
- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    if (index >= 0 && (NSUInteger)index < _actions.count)
        [self performAction:(OTNativeAction)[[_actions objectAtIndex:(NSUInteger)index] intValue]];
}
@end

@implementation OTTrackMenu
+ (void)downloadTrack:(OTTrack *)track from:(UIViewController *)owner {
    if (!track) return;
    [OTDownloads saveTrack:track completion:^(NSError *error) {
        if (error) OTMenuMessage(owner, @"Download failed.", OTDownloadErrorMessage(error));
        else OTMenuMessage(owner, [NSString stringWithFormat:OTL(@"\"%@\" - available offline in library!"),
                    track.title ?: OTL(@"Track")], nil);
    }];
}

+ (void)showTrack:(OTTrack *)track from:(UIViewController *)owner anchor:(UIView *)anchor {
    if (!track || !owner || !owner.isViewLoaded || !owner.view.window || owner.presentedViewController) return;
    [[UIMenuController sharedMenuController] setMenuVisible:NO animated:NO];
    NSMutableArray *actions = [NSMutableArray array];
    BOOL saved = [OTDownloads fileForTrackID:track.trackID] != nil;
    if (saved) [actions addObject:[NSNumber numberWithInt:OTNativeRemove]];
    else if ([OTDownloads canSaveTrack:track]) [actions addObject:[NSNumber numberWithInt:OTNativeDownload]];
    if (saved || [OTDownloads canSaveTrack:track] || track.isStreamable) {
        [actions addObject:[NSNumber numberWithInt:OTNativePlayNext]];
        [actions addObject:[NSNumber numberWithInt:OTNativeQueue]];
    }
    if (track.user.userID > 0 && owner.navigationController)
        [actions addObject:[NSNumber numberWithInt:OTNativeArtist]];
    if (track.trackID > 0 && !track.privateTrack && !track.secretToken.length) {
        [actions addObject:[NSNumber numberWithInt:OTNativeCopy]];
        [actions addObject:[NSNumber numberWithInt:OTNativeShare]];
    }
    [actions addObject:[NSNumber numberWithInt:OTNativeCancel]];
    OTNativeMenuHandler *handler = [[[OTNativeMenuHandler alloc] initWithTrack:track owner:owner actions:actions] autorelease];
    if (!anchor.window) anchor = owner.view;

    Class controllerClass = NSClassFromString(@"UIAlertController");
    Class actionClass = NSClassFromString(@"UIAlertAction");
    if (controllerClass && actionClass) {
        UIViewController *sheet = [(id<OTAlertControllerFactory>)controllerClass
            alertControllerWithTitle:track.title message:track.user.username preferredStyle:0];
        id<OTAlertController> native = (id<OTAlertController>)sheet;
        for (NSNumber *value in actions) {
            OTNativeAction action = (OTNativeAction)value.intValue;
            NSInteger style = action == OTNativeCancel ? 1 : action == OTNativeRemove ? 2 : 0;
            id item = [(id<OTAlertActionFactory>)actionClass actionWithTitle:OTNativeTitle(action)
                style:style handler:^(id unused) {
                    if (action != OTNativeCancel) {
                        /* Let the system dismiss the sheet before presenting another one. */
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{ [handler performAction:action]; });
                    }
                }];
            [native addAction:item];
        }
        if ([sheet.view respondsToSelector:NSSelectorFromString(@"setTintColor:")])
            [sheet.view setValue:[UIColor blackColor] forKey:@"tintColor"];
        id<OTAlertPopover> popover = [native popoverPresentationController];
        [popover setSourceView:anchor];
        [popover setSourceRect:anchor.bounds];
        [owner presentViewController:sheet animated:YES completion:nil];
        return;
    }
    UIActionSheet *sheet = [[[UIActionSheet alloc] initWithTitle:track.title delegate:handler
        cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil] autorelease];
    objc_setAssociatedObject(sheet, @selector(showTrack:from:anchor:), handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSNumber *value in actions) {
        OTNativeAction action = (OTNativeAction)value.intValue;
        NSInteger index = [sheet addButtonWithTitle:OTNativeTitle(action)];
        if (action == OTNativeCancel) sheet.cancelButtonIndex = index;
        if (action == OTNativeRemove) sheet.destructiveButtonIndex = index;
    }
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad)
        [sheet showFromRect:anchor.bounds inView:anchor animated:YES];
    else
        [sheet showInView:owner.view];
}
@end
