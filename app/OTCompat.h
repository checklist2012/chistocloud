#ifndef CHISTOCLOUD_COMPAT_H
#define CHISTOCLOUD_COMPAT_H

#include <Availability.h>

/* the old UIKit spellings on the 5.0 and 6.1 sdks, the current ones on the arm64 sdk */
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
#define OTOrientationMask UIInterfaceOrientationMask
#else
#define OTOrientationMask NSUInteger
#endif

#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 60000
#define OTTextAlignmentLeft NSTextAlignmentLeft
#define OTTextAlignmentCenter NSTextAlignmentCenter
#define OTTextAlignmentRight NSTextAlignmentRight
#define OTLineBreakWordWrap NSLineBreakByWordWrapping
#define OTLineBreakCharWrap NSLineBreakByCharWrapping
#define OTLineBreakClip NSLineBreakByClipping
#define OTLineBreakHeadTruncation NSLineBreakByTruncatingHead
#define OTLineBreakTailTruncation NSLineBreakByTruncatingTail
#define OTLineBreakMiddleTruncation NSLineBreakByTruncatingMiddle
#else
#define OTTextAlignmentLeft UITextAlignmentLeft
#define OTTextAlignmentCenter UITextAlignmentCenter
#define OTTextAlignmentRight UITextAlignmentRight
#define OTLineBreakWordWrap UILineBreakModeWordWrap
#define OTLineBreakCharWrap UILineBreakModeCharacterWrap
#define OTLineBreakClip UILineBreakModeClip
#define OTLineBreakHeadTruncation UILineBreakModeHeadTruncation
#define OTLineBreakTailTruncation UILineBreakModeTailTruncation
#define OTLineBreakMiddleTruncation UILineBreakModeMiddleTruncation
#endif

#endif /* CHISTOCLOUD_COMPAT_H */
