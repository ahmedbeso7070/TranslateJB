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

// Installed package: `rels` are the paths dpkg lists (e.g. "/Library/MobileSubstrate/..."), `root` the
// jbroot prefix. Returns @{@"map": zh->translation, @"filter": Substrate Filter dict, @"prefs": BOOL,
// @"found": count} or nil (see error).
+ (NSDictionary *)mapForInstalledPaths:(NSArray<NSString *> *)rels
                                  root:(NSString *)root
                            translator:(Translator *)t
                              toArabic:(BOOL)arabic
                                   log:(void (^)(NSString *))log
                                 error:(NSError **)error;
@end
