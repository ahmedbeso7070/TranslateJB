#import <Foundation/Foundation.h>
#import "Translator.h"

@interface Processing : NSObject
+ (NSData *)processPlistData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err;
+ (NSData *)processStringsData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err;
@end
