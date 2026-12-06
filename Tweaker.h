#import <Foundation/Foundation.h>
#import "Translator.h"
#import "FileKind.h"

// Builds an installable runtime-translation tweak (.deb) for an .ipa, .deb or
// Mach-O/.dylib instead of patching the target itself.
// Layout: 0 = roothide (default), 1 = rootless (/var/jb).
@interface Tweaker : NSObject
+ (NSData *)tweakDebForData:(NSData *)data
                       kind:(TJKind)kind
                   fileName:(NSString *)fileName
                 translator:(Translator *)t
                   toArabic:(BOOL)arabic
                     layout:(NSInteger)layout
                        log:(void (^)(NSString *))log
                      error:(NSError **)error;

// "<name>.missed.txt" (written by the hook in learning mode) -> "<name>.extra.plist".
// Also tries to install it next to the tweak's dylib. `installedPath` gets where it went (or nil).
+ (NSData *)extraMapFromMissedData:(NSData *)data
                          fileName:(NSString *)fileName
                        translator:(Translator *)t
                          toArabic:(BOOL)arabic
                               log:(void (^)(NSString *))log
                     installedPath:(NSString **)installed
                             error:(NSError **)error;
@end
