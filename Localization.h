#import <Foundation/Foundation.h>

// Interface language support.
// To add a UI string: add the same key to BOTH tables in Localization.m.
// To add a language: see DEVELOPMENT.md.

extern NSNotificationName const TJLanguageChangedNotification;

NSArray<NSString *> *TJSupportedLanguages(void);      // e.g. @[@"ar", @"en"]
NSString *TJLanguageDisplayName(NSString *code);      // e.g. "العربية"
NSString *TJCurrentLanguage(void);                    // @"ar" or @"en"
void TJSetLanguage(NSString *code);                   // saves and posts TJLanguageChangedNotification

// Returns the text for a key in the current language (falls back to English, then to the key).
NSString *TJString(NSString *key);
