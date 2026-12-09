#import "EngineStore.h"
#import "Tweaker.h"
#import "Translator.h"

static NSError *ESErr(NSString *m) { return [NSError errorWithDomain:@"EngineStore" code:1 userInfo:@{NSLocalizedDescriptionKey: m}]; }

@implementation EngineStore

+ (NSString *)root {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *c = [NSMutableArray array];
    // The app lives in <jbroot>/Applications, so its own path gives the root even if the directory listing is denied.
    NSRange ar = [NSBundle.mainBundle.bundlePath rangeOfString:@"/Applications/"];
    if (ar.location != NSNotFound && ar.location > 0) [c addObject:[NSBundle.mainBundle.bundlePath substringToIndex:ar.location]];
    for (NSString *n in [fm contentsOfDirectoryAtPath:@"/var/containers/Bundle/Application" error:nil])
        if ([n hasPrefix:@".jbroot-"]) [c addObject:[@"/var/containers/Bundle/Application" stringByAppendingPathComponent:n]];
    [c addObject:@"/var/jb"];
    [c addObject:@""];
    NSString *fallback = nil;
    for (NSString *r in c) {
        if (![fm fileExistsAtPath:[r stringByAppendingString:@"/var/lib/dpkg/status"]]) continue;
        if ([fm fileExistsAtPath:[r stringByAppendingString:@"/Library/MobileSubstrate/DynamicLibraries/TJHook.dylib"]]) return r;
        if (!fallback) fallback = r;
    }
    return fallback ?: @"";
}

+ (NSString *)dir { return [[self root] stringByAppendingString:@"/Library/TranslateJB"]; }
+ (NSString *)statePath { return [[self dir] stringByAppendingPathComponent:@"packages.plist"]; }

+ (NSArray<NSDictionary *> *)installedPackages {
    NSString *s = [NSString stringWithContentsOfFile:[[self root] stringByAppendingString:@"/var/lib/dpkg/status"]
                                            encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *blk in [s componentsSeparatedByString:@"\n\n"]) {
        NSString *pkg = nil, *name = nil, *ver = @""; BOOL ok = NO;
        for (NSString *l in [blk componentsSeparatedByString:@"\n"]) {
            if ([l hasPrefix:@"Package: "]) pkg = [l substringFromIndex:9];
            else if ([l hasPrefix:@"Name: "]) name = [l substringFromIndex:6];
            else if ([l hasPrefix:@"Version: "]) ver = [l substringFromIndex:9];
            else if ([l hasPrefix:@"Status: "]) ok = [l hasSuffix:@"install ok installed"];
        }
        if (!ok || !pkg.length) continue;
        if ([pkg hasPrefix:@"gsc."] || [pkg hasPrefix:@"cy+"] || [pkg hasPrefix:@"firmware"] || [pkg hasPrefix:@"apt"] ||
            [pkg hasPrefix:@"bash"] || [pkg hasPrefix:@"coreutils"] || [pkg hasPrefix:@"dpkg"] || [pkg hasPrefix:@"lib"] ||
            [pkg hasPrefix:@"com.apple."] || [pkg hasPrefix:@"ellekit"] || [pkg hasPrefix:@"mobilesubstrate"] ||
            [pkg hasPrefix:@"preferenceloader"] || [pkg hasPrefix:@"roothide."] || [pkg hasPrefix:@"com.roothide."]) continue;
        [out addObject:@{@"id": pkg, @"name": name.length ? name : pkg, @"version": ver}];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return out;
}

+ (NSMutableDictionary *)state {
    return [[NSDictionary dictionaryWithContentsOfFile:[self statePath]] mutableCopy] ?: [NSMutableDictionary dictionary];
}
+ (NSDictionary *)stateForPackage:(NSString *)pkg { return [self state][pkg]; }

+ (void)rebuildIndex {
    NSMutableDictionary *state = [self state], *idx = [NSMutableDictionary dictionary];
    for (NSString *pkg in state) {
        NSDictionary *st = state[pkg];
        if (![st[@"enabled"] boolValue]) continue;
        NSArray *keys = [(st[@"bundles"] ?: @[]) arrayByAddingObjectsFromArray:
                         [(st[@"exes"] ?: @[]) valueForKey:@"description"]];
        NSUInteger nb = [st[@"bundles"] count];
        for (NSUInteger i = 0; i < keys.count; i++) {
            NSString *k = i < nb ? keys[i] : [@"exe:" stringByAppendingString:keys[i]];
            NSMutableArray *a = idx[k] ?: [NSMutableArray array];
            [a addObject:pkg]; idx[k] = a;
        }
    }
    NSData *d = [NSJSONSerialization dataWithJSONObject:idx options:0 error:nil];
    [d writeToFile:[[self dir] stringByAppendingPathComponent:@"index.json"] atomically:YES];
}

+ (BOOL)translatePackage:(NSString *)pkg name:(NSString *)name toArabic:(BOOL)ar
              translator:(Translator *)t log:(void (^)(NSString *))log error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dict = [[self dir] stringByAppendingPathComponent:@"Dictionaries"];
    [fm createDirectoryAtPath:dict withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0777} error:nil];
    NSString *list = [NSString stringWithContentsOfFile:
        [[self root] stringByAppendingFormat:@"/var/lib/dpkg/info/%@.list", pkg] encoding:NSUTF8StringEncoding error:nil];
    if (!list.length) { if (error) *error = ESErr(@"file list of this package not found"); return NO; }
    NSArray *rels = [list componentsSeparatedByString:@"\n"];
    NSDictionary *r = [Tweaker mapForInstalledPaths:rels root:[self root] translator:t toArabic:ar log:log error:error];
    if (!r) return NO;
    NSMutableArray *bundles = [NSMutableArray array], *exes = [NSMutableArray array];
    NSSet *generic = [NSSet setWithObjects:@"com.apple.UIKit", @"com.apple.Foundation", @"com.apple.CoreFoundation", nil];
    for (NSString *b in r[@"filter"][@"Bundles"] ?: @[]) if (![generic containsObject:b]) [bundles addObject:b];
    for (NSString *e in r[@"filter"][@"Executables"] ?: @[]) [exes addObject:e];
    if ((!bundles.count && !exes.count) || [r[@"prefs"] boolValue]) {
        [bundles addObject:@"com.apple.Preferences"]; [bundles addObject:@"com.apple.springboard"];
    }
    NSDictionary *pj = @{@"id": pkg, @"name": name ?: pkg, @"lang": ar ? @"ar" : @"en",
                         @"bundles": bundles, @"executables": exes, @"map": r[@"map"]};
    NSData *d = [NSJSONSerialization dataWithJSONObject:pj options:0 error:nil];
    if (![d writeToFile:[dict stringByAppendingFormat:@"/%@.json", pkg] atomically:YES]) {
        if (error) *error = ESErr([@"cannot write to " stringByAppendingString:dict]); return NO;
    }
    NSMutableDictionary *st = [self state];
    st[pkg] = @{@"enabled": @YES, @"lang": ar ? @"ar" : @"en", @"count": @([r[@"map"] count]),
                @"bundles": bundles, @"exes": exes};
    [st writeToFile:[self statePath] atomically:YES];
    [self rebuildIndex];
    return YES;
}

+ (void)setEnabled:(BOOL)on package:(NSString *)pkg {
    NSMutableDictionary *st = [self state];
    NSMutableDictionary *p = [st[pkg] mutableCopy];
    if (!p) return;
    p[@"enabled"] = @(on); st[pkg] = p;
    [st writeToFile:[self statePath] atomically:YES];
    [self rebuildIndex];
}

+ (void)removePackage:(NSString *)pkg {
    NSMutableDictionary *st = [self state];
    [st removeObjectForKey:pkg];
    [st writeToFile:[self statePath] atomically:YES];
    [[NSFileManager defaultManager] removeItemAtPath:[[self dir] stringByAppendingFormat:@"/Dictionaries/%@.json", pkg] error:nil];
    [self rebuildIndex];
}
@end
