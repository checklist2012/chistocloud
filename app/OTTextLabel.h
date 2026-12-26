#import <UIKit/UIKit.h>

@interface OTTextLabel : UILabel
@end

@interface OTTextButton : UIControl
@property(nonatomic, readonly) OTTextLabel *label;
@end

CGSize OTTextMeasure(NSString *text, UIFont *font, CGFloat width, NSInteger lines);
