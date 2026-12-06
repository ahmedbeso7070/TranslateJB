#import <Foundation/Foundation.h>

// Jailbreak glossary: known Chinese terms are replaced with their usual English
// names before the text is sent to the translation service, so "隐根" becomes
// "roothide" instead of a literal guess. Returns the input when nothing matched.
NSString *TJGlossaryApply(NSString *zh);

// Shortens an English text with common abbreviations until it fits maxBytes
// (UTF-8). Returns nil when it cannot be made to fit. Used for in-place binary
// patching, where the translation must not be longer than the original string.
NSString *TJShortenToFit(NSString *english, NSUInteger maxBytes);
