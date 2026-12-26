#import "OTTextLabel.h"
#import "OTTheme.h"
#import <CoreText/CoreText.h>

static BOOL OTMapsGlyph(CTFontRef font, const unichar *chars, CFIndex count) {
    CGGlyph glyphs[2] = {0, 0};
    BOOL mapped = CTFontGetGlyphsForCharacters(font, chars, glyphs, count);
    /* ios 5 can return a missing glyph for the first half of a surrogate pair */
    return glyphs[0] && (mapped || count == 1 || kCFCoreFoundationVersionNumber >= 793.0);
}

static CTFontRef OTFallbackFont(CTFontRef base, const unichar *chars, CFIndex count) {
    static NSString *const files[] = {
        @"NotoSansMath-Regular.ttf", @"NotoSansSymbols-Regular.ttf", @"NotoSansSymbols2-Regular.ttf",
        @"Unifont.otf", @"UnifontUpper.otf"
    };
    static CTFontRef probes[5];
    static BOOL tried[5];
    static NSCache *coverage;
    if (OTMapsGlyph(base, chars, count)) return NULL;
    if (!coverage) {
        coverage = [[NSCache alloc] init];
        coverage.countLimit = 4096;
    }
    NSString *key = [NSString stringWithCharacters:chars length:count];
    NSNumber *result = [coverage objectForKey:key];
    if (!result) {
        BOOL system = NO;
        if (count == 1 || kCFCoreFoundationVersionNumber >= 793.0) {
            CTFontRef substitute = CTFontCreateForString(base, (CFStringRef)key, CFRangeMake(0, count));
            if (substitute) {
                CFStringRef name = CTFontCopyPostScriptName(substitute);
                system = name && !CFStringFind(name, CFSTR("LastResort"), 0).length && OTMapsGlyph(substitute, chars, count);
                if (name) CFRelease(name);
                CFRelease(substitute);
            }
        }
        NSUInteger index = 0;
        for (NSUInteger i = 0; !system && i < 5; i++) {
            if (!tried[i]) {
                tried[i] = YES;
                NSURL *url = [[NSBundle mainBundle] URLForResource:files[i] withExtension:nil];
                CGDataProviderRef provider = url ? CGDataProviderCreateWithURL((CFURLRef)url) : NULL;
                CGFontRef graphics = provider ? CGFontCreateWithDataProvider(provider) : NULL;
                if (graphics) {
                    probes[i] = CTFontCreateWithGraphicsFont(graphics, 12, NULL, NULL);
                    CGFontRelease(graphics);
                }
                if (provider) CGDataProviderRelease(provider);
                if (!probes[i]) NSLog(@"chistocloud: cannot open %@", files[i]);
            }
            if (probes[i] && OTMapsGlyph(probes[i], chars, count)) {
                index = i + 1;
                break;
            }
        }
        result = [NSNumber numberWithUnsignedInteger:index];
        [coverage setObject:result forKey:key];
    }
    return result.unsignedIntegerValue ? probes[result.unsignedIntegerValue - 1] : NULL;
}

static NSAttributedString *OTTypesetString(NSString *text, CTFontRef base, NSDictionary *attributes) {
    NSMutableAttributedString *result = [[[NSMutableAttributedString alloc] initWithString:@""] autorelease];
    /* bound the number of CoreText runs a single remote description can create */
    NSUInteger length = MIN(text.length, 32768u);
    unichar *units = malloc(sizeof(*units) * length);
    if (!units) return nil;
    [text getCharacters:units range:NSMakeRange(0, length)];
    if (length && CFStringIsSurrogateHighCharacter(units[length - 1])) length--;
    CGFloat size = CTFontGetSize(base);
    NSUInteger start = 0;
    CTFontRef previous = NULL;
    for (NSUInteger i = 0; i <= length;) {
        unichar c = i == length ? 0 : units[i];
        NSUInteger step = (CFStringIsSurrogateHighCharacter(c) && i + 1 < length &&
                           CFStringIsSurrogateLowCharacter(units[i + 1])) ? 2 : 1;
        CTFontRef fallback = NULL;
        if (c >= 0x250 && !(c >= 0x400 && c <= 0x4ff)) {
            if ((c >= 0xfe00 && c <= 0xfe0f) || c == 0x200d || c == 0x200c) fallback = previous;
            else fallback = OTFallbackFont(base, units + i, step);
        }
        if (i == length || fallback != previous) {
            if (i > start) {
                NSString *part = [text substringWithRange:NSMakeRange(start, i - start)];
                NSMutableAttributedString *run = [[NSMutableAttributedString alloc] initWithString:part attributes:attributes];
                if (previous) {
                    CTFontRef face = CTFontCreateCopyWithAttributes(previous, size, NULL, NULL);
                    if (face) {
                        [run addAttribute:(id)kCTFontAttributeName value:(id)face range:NSMakeRange(0, run.length)];
                        CFRelease(face);
                    }
                }
                [result appendAttributedString:run];
                [run release];
            }
            start = i;
            previous = fallback;
        }
        i += step;
    }
    free(units);
    if (length < text.length) {
        [result appendAttributedString:[[[NSAttributedString alloc] initWithString:@"…" attributes:attributes] autorelease]];
    }
    return result;
}

static void OTDrawLine(CTLineRef line, CGFloat x, CGFloat baseline) {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CFArrayRef runs = CTLineGetGlyphRuns(line);
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, x, baseline);
    CGContextScaleCTM(context, 1, -1);
    CGContextSetTextMatrix(context, CGAffineTransformIdentity);
    for (CFIndex i = 0; i < CFArrayGetCount(runs); i++) {
        CTRunRef run = CFArrayGetValueAtIndex(runs, i);
        CGContextSetTextPosition(context, 0, 0);
        CTRunDraw(run, context, CFRangeMake(0, 0));
    }
    CGContextRestoreGState(context);
}

static CGSize OTLayoutText(NSString *text, UIFont *font, CGFloat width, NSInteger limit, OTTextLabel *label) {
    if (!text.length || !font || width <= 0) return CGSizeZero;
    CTFontRef base = CTFontCreateWithName((CFStringRef)font.fontName, font.pointSize, NULL);
    if (!base) return CGSizeZero;
    UIColor *color = label.textColor ?: [UIColor blackColor];
    if (label.highlighted && OTThemeIsClassic()) color = label.highlightedTextColor ?: [UIColor whiteColor];
    NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:(id)base, (id)kCTFontAttributeName,
                           (id)color.CGColor, (id)kCTForegroundColorAttributeName, nil];
    static NSCache *cache;
    if (!cache) {
        cache = [[NSCache alloc] init];
        cache.countLimit = 512;
        cache.totalCostLimit = 65536;
    }
    NSArray *key = text.length <= 512 ? [NSArray arrayWithObjects:text, font, color, nil] : nil;
    NSAttributedString *string = key ? [cache objectForKey:key] : nil;
    if (!string) {
        string = OTTypesetString(text, base, attrs);
        if (key && string) [cache setObject:string forKey:key cost:text.length];
    }
    CFRelease(base);
    CTTypesetterRef setter = string ? CTTypesetterCreateWithAttributedString((CFAttributedStringRef)string) : NULL;
    if (!setter) {
        NSLog(@"chistocloud: cannot typeset label");
        return CGSizeZero;
    }
    CGFloat lineHeight = ceil(MAX(font.lineHeight, font.pointSize * 1.25));
    CGFloat widest = 0;
    NSInteger count = 0;
    CFIndex length = string.length;
    NSMutableArray *lines = label ? [NSMutableArray array] : nil;
    for (CFIndex at = 0; at < length && (!limit || count < limit); count++) {
        BOOL last = limit && count + 1 == limit;
        CFIndex take = last ? length - at : CTTypesetterSuggestLineBreak(setter, at, width);
        if (!take) take = CTTypesetterSuggestClusterBreak(setter, at, width);
        if (!take) break;
        CTLineRef line = CTTypesetterCreateLine(setter, CFRangeMake(at, take));
        if (!line) break;
        if (last && CTLineGetTypographicBounds(line, NULL, NULL, NULL) > width) {
            NSAttributedString *dots = [[NSAttributedString alloc] initWithString:@"…" attributes:attrs];
            CTLineRef token = CTLineCreateWithAttributedString((CFAttributedStringRef)dots);
            [dots release];
            CTLineRef shorter = CTLineCreateTruncatedLine(line, width, kCTLineTruncationEnd, token);
            CFRelease(token);
            CFRelease(line);
            if (!shorter) break;
            line = shorter;
        }
        widest = MAX(widest, CTLineGetTypographicBounds(line, NULL, NULL, NULL));
        [lines addObject:(id)line];
        CFRelease(line);
        at += take;
    }
    CFRelease(setter);
    CGFloat height = count * lineHeight;
    if (label) {
        CGFloat flush = label.textAlignment == OTTextAlignmentCenter ? 0.5 : label.textAlignment == OTTextAlignmentRight ? 1 : 0;
        CGFloat y = floor((label.bounds.size.height - height) / 2);
        CGFloat baseline = round((lineHeight + font.ascender + font.descender) / 2);
        for (id value in lines) {
            CTLineRef line = (CTLineRef)value;
            OTDrawLine(line, CTLineGetPenOffsetForFlush(line, flush, width), y + baseline);
            y += lineHeight;
        }
    }
    return CGSizeMake(ceil(widest), height);
}

CGSize OTTextMeasure(NSString *text, UIFont *font, CGFloat width, NSInteger lines) {
    return OTLayoutText(text, font, width, lines, nil);
}

@implementation OTTextLabel

- (CGSize)sizeThatFits:(CGSize)size {
    return OTTextMeasure(self.text, self.font, size.width, self.numberOfLines);
}

static BOOL OTTextIsNativeSafe(NSString *text) {
    if (text.length == 0 || text.length > 32768) return NO;
    for (NSUInteger i = 0; i < text.length; ++i) {
        unichar c = [text characterAtIndex:i];
        /* Latin, Cyrillic, Greek and common punctuation need no fallback font;
           let UIKit draw them natively in every theme and line count. */
        if (c > 0x4ff && !(c >= 0x2010 && c <= 0x2026) &&
            !(c >= 0x20ac && c <= 0x20ad) && c != 0x2122) return NO;
    }
    return YES;
}

- (void)drawTextInRect:(CGRect)rect {
    if (OTTextIsNativeSafe(self.text)) {
        [super drawTextInRect:rect];
        return;
    }
    OTLayoutText(self.text, self.font, self.bounds.size.width, self.numberOfLines, self);
}

@end

@implementation OTTextButton
@synthesize label = _label;

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _label = [[OTTextLabel alloc] initWithFrame:self.bounds];
    _label.backgroundColor = [UIColor clearColor];
    _label.userInteractionEnabled = NO;
    [self addSubview:_label];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = self.bounds;
}

- (NSString *)accessibilityLabel {
    return _label.text;
}

- (void)dealloc {
    [_label release];
    [super dealloc];
}
@end
