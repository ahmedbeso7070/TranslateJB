#import <Foundation/Foundation.h>
@class Translator;

// Per-package dictionaries for the global TJHook engine (<root>/Library/TranslateJB).
@interface EngineStore : NSObject
+ (NSString *)root;
+ (NSArray<NSDictionary *> *)installedPackages;   // @{id, name, version}
+ (NSDictionary *)stateForPackage:(NSString *)pkg; // @{enabled, lang, count} or nil
+ (BOOL)translatePackage:(NSString *)pkg name:(NSString *)name toArabic:(BOOL)ar
              translator:(Translator *)t log:(void (^)(NSString *))log error:(NSError **)error;
+ (void)setEnabled:(BOOL)on package:(NSString *)pkg;
+ (void)removePackage:(NSString *)pkg;
@end
