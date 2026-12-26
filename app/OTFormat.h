#ifndef CHISTOCLOUD_FORMAT_H
#define CHISTOCLOUD_FORMAT_H

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NSString *OTFormatDuration(NSTimeInterval seconds);
NSString *OTFormatCount(NSInteger count);
NSString *OTFormatRelativeDate(NSString *ISO8601String);
NSString *OTPlainText(NSString *text);
CGSize OTTextSize(NSString *text, UIFont *font);
CGFloat OTTextHeight(NSString *text, UIFont *font, CGFloat width);

#endif /* CHISTOCLOUD_FORMAT_H */
