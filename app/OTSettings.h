#ifndef CHISTOCLOUD_SETTINGS_H
#define CHISTOCLOUD_SETTINGS_H

#import <Foundation/Foundation.h>
#include <stdint.h>

extern NSString * const OTInterfaceScaleDidChangeNotification;

@interface OTSettings : NSObject
+ (OTSettings *)sharedSettings;
- (NSString *)soundcloakInstance;
- (int32_t)soundcloakGeneration;
- (BOOL)setSoundcloakInstance:(NSString *)value;
- (NSInteger)interfaceScalePercent;
- (void)setInterfaceScalePercent:(NSInteger)percent;
- (NSString *)language;
- (void)setLanguage:(NSString *)language;
@end

#endif /* CHISTOCLOUD_SETTINGS_H */
