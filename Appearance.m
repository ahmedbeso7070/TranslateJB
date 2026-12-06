#import "Appearance.h"
#import "Localization.h"

static NSString *const kThemeKey = @"tj.theme";
static NSString *const kAccentKey = @"tj.accent";

NSArray<NSString *> *TJThemeModes(void) {
    return @[@"system", @"light", @"dark"];
}

NSArray<NSString *> *TJAccentNames(void) {
    return @[@"blue", @"green", @"purple", @"orange", @"pink"];
}

NSString *TJThemeMode(void) {
    NSString *m = [[NSUserDefaults standardUserDefaults] stringForKey:kThemeKey];
    return [TJThemeModes() containsObject:m] ? m : @"system";
}

void TJSetThemeMode(NSString *mode) {
    if (![TJThemeModes() containsObject:mode]) return;
    [[NSUserDefaults standardUserDefaults] setObject:mode forKey:kThemeKey];
}

NSString *TJAccentName(void) {
    NSString *a = [[NSUserDefaults standardUserDefaults] stringForKey:kAccentKey];
    return [TJAccentNames() containsObject:a] ? a : @"blue";
}

void TJSetAccentName(NSString *name) {
    if (![TJAccentNames() containsObject:name]) return;
    [[NSUserDefaults standardUserDefaults] setObject:name forKey:kAccentKey];
}

UIColor *TJAccentColorFor(NSString *name) {
    if ([name isEqualToString:@"green"])  return UIColor.systemGreenColor;
    if ([name isEqualToString:@"purple"]) return UIColor.systemPurpleColor;
    if ([name isEqualToString:@"orange"]) return UIColor.systemOrangeColor;
    if ([name isEqualToString:@"pink"])   return UIColor.systemPinkColor;
    return UIColor.systemBlueColor;
}

void TJApplyAppearance(UIWindow *window) {
    if (!window) return;

    NSString *mode = TJThemeMode();
    if ([mode isEqualToString:@"dark"]) {
        window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    } else if ([mode isEqualToString:@"light"]) {
        window.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    } else {
        window.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    }

    window.tintColor = TJAccentColorFor(TJAccentName());

    BOOL rtl = [TJCurrentLanguage() isEqualToString:@"ar"];
    window.semanticContentAttribute = rtl
        ? UISemanticContentAttributeForceRightToLeft
        : UISemanticContentAttributeForceLeftToRight;
}
