#import <Foundation/Foundation.h>
#import "Translator.h"

// Translates the human-readable parts of text files that are not plists:
//  - shell-style scripts (postrm, postinst, *.sh): comments and the text inside
//    quotes. Code, variables ($VAR, ${VAR}, $(cmd)) and shebangs stay untouched.
//  - Debian "control" files: the Name and Description fields.
//  - plain text (.txt, .md): every line that contains Chinese.
// Each returns the original data unchanged when there is nothing to translate.
@interface Scripts : NSObject
+ (NSData *)processScriptData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err;
+ (NSData *)processControlData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err;
+ (NSData *)processTextData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err;
@end
