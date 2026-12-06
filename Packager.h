#import <Foundation/Foundation.h>
#import "Translator.h"

// Translates inside .deb packages and .dylib / Mach-O binaries.
// Logs go through the `log` block (called from a background thread).
@interface Packager : NSObject

// .deb: unpacks data.tar.(gz|xz), translates .plist/.strings and binaries inside,
// and repacks the archive (data.tar.xz is written back as data.tar.gz).
// zstd and lzma are not supported.
+ (NSData *)translateDeb:(NSData *)deb
              translator:(Translator *)t
                toArabic:(BOOL)arabic
                     log:(void (^)(NSString *line))log
                   error:(NSError **)error;

// .ipa: a zip. Translates Payload/**/*.plist and *.strings (Arabic when requested),
// patches Mach-O / dylib files in place (English only), and writes a new zip.
+ (NSData *)translateIpa:(NSData *)ipa
             translator:(Translator *)t
               toArabic:(BOOL)arabic
                    log:(void (^)(NSString *line))log
                  error:(NSError **)error;

// .dylib / Mach-O: patches Chinese strings with English in place (same file size).
// Arabic is not applied here because the replacement must fit the original slot.
+ (NSData *)translateDylib:(NSData *)dylib
                translator:(Translator *)t
                       log:(void (^)(NSString *line))log
                     error:(NSError **)error;

@end
