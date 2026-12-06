#import <UIKit/UIKit.h>

// Appearance: theme (system / light / dark), accent color, and layout direction.
// To add a theme or accent color: see DEVELOPMENT.md.

NSArray<NSString *> *TJThemeModes(void);     // @[@"system", @"light", @"dark"]
NSArray<NSString *> *TJAccentNames(void);    // @[@"blue", @"green", ...]

NSString *TJThemeMode(void);
void TJSetThemeMode(NSString *mode);

NSString *TJAccentName(void);
void TJSetAccentName(NSString *name);
UIColor *TJAccentColorFor(NSString *name);

// Applies theme, accent color and language direction to a window.
void TJApplyAppearance(UIWindow *window);
