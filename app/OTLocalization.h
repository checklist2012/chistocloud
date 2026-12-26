#ifndef CHISTOCLOUD_LOCALIZATION_H
#define CHISTOCLOUD_LOCALIZATION_H

#import <Foundation/Foundation.h>

extern NSString * const OTLanguageDidChangeNotification;

/* English keys are the source text; a missing Russian entry falls back to the key */
NSString *OTL(NSString *key);
NSString *OTCurrentLanguage(void);
void OTSetCurrentLanguage(NSString *language);

#endif /* CHISTOCLOUD_LOCALIZATION_H */
