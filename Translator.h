#import <Foundation/Foundation.h>

// Translates text through MyMemory (free, no key). Calls are synchronous,
// so run them on a background queue.
@interface Translator : NSObject
// Set to YES from another thread to stop sending requests (the text comes back unchanged).
@property (atomic) BOOL cancelled;
// Set when EVERY engine is used up (MyMemory, then "Google", then "Google 2"); later requests are skipped.
@property (atomic) BOOL quotaExceeded;
// Called (any thread) when the daily limit of one engine is reached and the next one takes over.
@property (atomic, copy) void (^onEngineSwitch)(NSString *engineName);
// Name of the engine in use right now.
- (NSString *)currentEngineName;
// Translates many texts at once (Microsoft batch API) and fills the cache, so the per-text
// calls that follow are instant. Safe to call with duplicates; falls back silently.
- (void)prefetch:(NSArray<NSString *> *)texts toArabic:(BOOL)ar;
// Writes the translation cache to disk (it is loaded again on the next launch).
- (void)saveCache;
// Starts again from the first engine (call before each run).
- (void)resetEngines;
- (NSString *)translate:(NSString *)text from:(NSString *)from to:(NSString *)to;
// Chinese -> English (with the jailbreak glossary applied first), then English -> Arabic when `ar`.
- (NSString *)translateText:(NSString *)zh toArabic:(BOOL)ar;
+ (BOOL)hasLatin:(NSString *)s;
+ (BOOL)hasCJK:(NSString *)s;
+ (NSString *)sanitize:(NSString *)s;
@end
