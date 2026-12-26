#import "OTLocalization.h"

NSString * const OTLanguageDidChangeNotification = @"OTLanguageDidChangeNotification";
static NSString * const OTLanguageDefaultsKey = @"OTLanguage";

static NSDictionary *OTLanguageTable(NSString *language) {
    static NSMutableDictionary *tables;
    if (!tables) tables = [[NSMutableDictionary alloc] init];
    NSDictionary *table = [tables objectForKey:language];
    if (table) return table;
    NSString *name = [NSString stringWithFormat:@"Localizable-%@", language];
    NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"strings"];
    if (!path) {
        [tables setObject:[NSDictionary dictionary] forKey:language];
        return [NSDictionary dictionary];
    }
    table = [NSDictionary dictionaryWithContentsOfFile:path];
    if (!table) table = [NSDictionary dictionary];
    [tables setObject:table forKey:language];
    return table;
}

NSString *OTCurrentLanguage(void) {
    NSString *language = [[NSUserDefaults standardUserDefaults] stringForKey:OTLanguageDefaultsKey];
    if ([language isEqualToString:@"ru"]) return @"ru";
    return @"en";
}

void OTSetCurrentLanguage(NSString *language) {
    NSString *chosen = [language isEqualToString:@"ru"] ? @"ru" : @"en";
    if ([chosen isEqualToString:OTCurrentLanguage()] &&
        [[NSUserDefaults standardUserDefaults] objectForKey:OTLanguageDefaultsKey]) return;
    [[NSUserDefaults standardUserDefaults] setObject:chosen forKey:OTLanguageDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter] postNotificationName:OTLanguageDidChangeNotification object:nil];
}

NSString *OTL(NSString *key) {
    if (!key.length) return @"";
    NSString *language = OTCurrentLanguage();
    NSString *value = [OTLanguageTable(language) objectForKey:key];
    if (!value && ![language isEqualToString:@"en"]) value = [OTLanguageTable(@"en") objectForKey:key];
    return value ?: key;
}
