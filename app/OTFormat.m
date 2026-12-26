#import "OTTextLabel.h"
#import "OTFormat.h"
#import "OTLocalization.h"
#include <math.h>

static NSDateFormatter *OTISO8601Formatter(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        [formatter setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease]];
        [formatter setTimeZone:[NSTimeZone timeZoneWithAbbreviation:@"UTC"]];
        [formatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ss'Z'"];
    });
    return formatter;
}

static NSDate *OTDateFromString(NSString *string) {
    if (!string.length) return nil;
    NSDate *date = [OTISO8601Formatter() dateFromString:string];
    if (date) return date;
    /* some payloads carry fractional seconds; the old formatter does not take them */
    NSRange dot = [string rangeOfString:@"."];
    if (dot.location != NSNotFound) {
        NSRange z = [string rangeOfString:@"Z" options:NSBackwardsSearch];
        if (z.location != NSNotFound) {
            date = [OTISO8601Formatter() dateFromString:[NSString stringWithFormat:@"%@Z", [string substringToIndex:dot.location]]];
        }
    }
    return date;
}

NSString *OTFormatDuration(NSTimeInterval seconds) {
    if (seconds <= 0.0 || !isfinite(seconds)) return @"0:00";
    long long whole = (long long)llround(seconds);
    long long hours = whole / 3600;
    long long minutes = (whole % 3600) / 60;
    long long secs = whole % 60;
    if (hours > 0) return [NSString stringWithFormat:@"%lld:%02lld:%02lld", hours, minutes, secs];
    return [NSString stringWithFormat:@"%lld:%02lld", minutes, secs];
}

NSString *OTFormatCount(NSInteger count) {
    if (count < 0) count = 0;
    if (count >= 1000000) {
        double value = (double)count / 1000000.0;
        NSString *number = value >= 10.0 ? [NSString stringWithFormat:@"%.0f", value] : [NSString stringWithFormat:@"%.1f", value];
        if ([number hasSuffix:@".0"]) number = [number substringToIndex:number.length - 2];
        return [number stringByAppendingString:@"M"];
    }
    if (count >= 1000) {
        double value = (double)count / 1000.0;
        NSString *number = value >= 100.0 ? [NSString stringWithFormat:@"%.0f", value] : [NSString stringWithFormat:@"%.1f", value];
        if ([number hasSuffix:@".0"]) number = [number substringToIndex:number.length - 2];
        return [number stringByAppendingString:@"K"];
    }
    return [NSString stringWithFormat:@"%ld", (long)count];
}

NSString *OTFormatRelativeDate(NSString *ISO8601String) {
    NSDate *date = OTDateFromString(ISO8601String);
    if (!date) return @"";
    NSTimeInterval age = [[NSDate date] timeIntervalSinceDate:date];
    if (age < 60.0) return OTL(@"just now");
    if (age < 3600.0) return [NSString stringWithFormat:OTL(@"%d min ago"), (int)(age / 60.0)];
    if (age < 86400.0) return [NSString stringWithFormat:OTL(@"%d h ago"), (int)(age / 3600.0)];
    if (age < 7.0 * 86400.0) return [NSString stringWithFormat:OTL(@"%d d ago"), (int)(age / 86400.0)];
    NSDateFormatter *formatter = [[[NSDateFormatter alloc] init] autorelease];
    [formatter setDateStyle:NSDateFormatterMediumStyle];
    [formatter setTimeStyle:NSDateFormatterNoStyle];
    return [formatter stringFromDate:date];
}

NSString *OTPlainText(NSString *text) {
    if (!text.length) return @"";
    NSString *stripped = [text stringByReplacingOccurrencesOfString:@"<br>" withString:@"\n"];
    stripped = [stripped stringByReplacingOccurrencesOfString:@"<br/>" withString:@"\n"];
    stripped = [stripped stringByReplacingOccurrencesOfString:@"<br />" withString:@"\n"];
    return stripped;
}

CGSize OTTextSize(NSString *text, UIFont *font) {
    return OTTextMeasure(text, font, 100000.0f, 1);
}

CGFloat OTTextHeight(NSString *text, UIFont *font, CGFloat width) {
    return OTTextMeasure(text, font, width, 0).height;
}
