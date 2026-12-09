#import "Tweaker.h"
#import "tj_core.h"
#import "tj_xz.h"
#import "tj_lzma.h"
#import "tj_zip.h"
#import <string.h>

static NSError *TJTErr(NSString *m) {
    return [NSError errorWithDomain:@"TranslateJB" code:20 userInfo:@{NSLocalizedDescriptionKey: m}];
}

static BOOL TJTHasCJK(NSString *s) {
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= 0x3400 && c <= 0x9FFF) || (c >= 0xF900 && c <= 0xFAFF)) return YES;
    }
    return NO;
}

#pragma mark - collecting Chinese text

static int TJCollectCb(const char *src, char *dst, size_t cap, void *ctx) {
    NSMutableOrderedSet *set = (__bridge NSMutableOrderedSet *)ctx;
    @autoreleasepool {
        NSString *s = [NSString stringWithUTF8String:src];
        if (s.length && TJTHasCJK(s)) [set addObject:s];
    }
    return 0;   // never modify
}

static void TJCollectObject(id obj, NSMutableOrderedSet *out) {
    if ([obj isKindOfClass:[NSString class]]) {
        if (TJTHasCJK(obj)) [out addObject:obj];
    } else if ([obj isKindOfClass:[NSDictionary class]]) {
        for (id v in [obj allValues]) TJCollectObject(v, out);
    } else if ([obj isKindOfClass:[NSArray class]]) {
        for (id v in obj) TJCollectObject(v, out);
    }
}

static void TJCollectFile(NSString *path, NSData *content, NSMutableOrderedSet *out) {
    NSString *lower = path.lowercaseString;
    if ([lower hasSuffix:@".plist"] || [lower hasSuffix:@".strings"]) {
        id obj = [NSPropertyListSerialization propertyListWithData:content options:0 format:NULL error:nil];
        if (obj) TJCollectObject(obj, out);
    } else if ([lower hasSuffix:@".dylib"] || TJDataIsMachO(content)) {
        NSMutableData *copy = [content mutableCopy];
        int seen = 0;
        tj_patch_cjk_strings(copy.mutableBytes, copy.length, TJCollectCb, (__bridge void *)out, &seen);
    }
}

#pragma mark - reading the source package

static NSData *TJDebDataTar(NSData *deb, NSString **err) {
    tj_ar ar;
    if (tj_ar_parse(deb.bytes, deb.length, &ar) != 0) { *err = @"not a valid .deb file"; return nil; }
    NSData *result = nil;
    tj_ar_member *dm = NULL;
    for (size_t i = 0; i < ar.count; i++)
        if (strncmp(ar.members[i].name, "data.tar", 8) == 0) { dm = &ar.members[i]; break; }
    if (!dm) { *err = @"no data.tar member in this .deb"; tj_ar_free(&ar); return nil; }
    unsigned char *buf = NULL; size_t len = 0; int rc = -1;
    if (!strcmp(dm->name, "data.tar.gz")) rc = tj_gunzip(dm->data, dm->size, &buf, &len);
    else if (!strcmp(dm->name, "data.tar.xz")) rc = tj_unxz(dm->data, dm->size, &buf, &len);
    else if (!strcmp(dm->name, "data.tar.lzma")) rc = tj_unlzma(dm->data, dm->size, &buf, &len);
    else if (!strcmp(dm->name, "data.tar")) {
        buf = malloc(dm->size ? dm->size : 1);
        if (buf) { memcpy(buf, dm->data, dm->size); len = dm->size; rc = 0; }
    }
    if (rc == 0 && buf) result = [NSData dataWithBytesNoCopy:buf length:len freeWhenDone:YES];
    else { free(buf); *err = [NSString stringWithFormat:@"%s is not supported", dm->name]; }
    tj_ar_free(&ar);
    return result;
}

// Union of Substrate filters (Bundles/Executables/Classes lists), so a tweak that injects into
// several apps (e.g. the app and Sileo) keeps all of them.
static void TJMergeFilter(NSDictionary **dst, NSDictionary *src) {
    NSMutableDictionary *m = [*dst mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *k in src) {
        id v = src[k];
        if (![v isKindOfClass:[NSArray class]]) { if (!m[k]) m[k] = v; continue; }
        NSMutableOrderedSet *u = [NSMutableOrderedSet orderedSetWithArray:m[k] ?: @[]];
        [u addObjectsFromArray:v];
        m[k] = u.array;
    }
    *dst = m;
}

// Fills strings and the target filter (a Substrate "Filter" dictionary).
static BOOL TJScanSource(NSData *data, TJKind kind, NSMutableOrderedSet *strings,
                         NSDictionary **filter, NSString **errOut) {
    if (kind == TJKindIpa) {
        tj_zip z;
        if (tj_zip_read(data.bytes, data.length, &z) != 0) { *errOut = @"not a valid .ipa"; return NO; }
        for (size_t i = 0; i < z.count; i++) {
            NSString *path = [NSString stringWithUTF8String:z.items[i].name] ?: @"";
            if (![path hasPrefix:@"Payload/"] || [path hasSuffix:@"/"]) continue;
            unsigned char *c = NULL; size_t cl = 0;
            if (tj_zip_content(&z.items[i], &c, &cl) != 0) continue;
            NSData *cd = [NSData dataWithBytesNoCopy:c length:cl freeWhenDone:YES];
            NSArray *parts = path.pathComponents;
            if (parts.count == 4 && [parts[3] isEqualToString:@"Info.plist"]) {
                NSDictionary *info = [NSPropertyListSerialization propertyListWithData:cd options:0 format:NULL error:nil];
                NSString *bid = info[@"CFBundleIdentifier"];
                if (bid.length) TJMergeFilter(filter, @{@"Bundles": @[bid]});
            }
            TJCollectFile(path, cd, strings);
        }
        tj_zip_free(&z);
        return YES;
    }
    NSData *tarData = data;
    if (kind == TJKindDeb) {
        NSString *e = nil;
        tarData = TJDebDataTar(data, &e);
        if (!tarData) { *errOut = e; return NO; }
        tj_tar tar;
        if (tj_tar_read(tarData.bytes, tarData.length, &tar) != 0) { *errOut = @"could not read the tar inside the .deb"; return NO; }
        for (size_t i = 0; i < tar.count; i++) {
            tj_tar_entry *en = &tar.items[i];
            if (en->typeflag != '0' || en->size == 0) continue;
            NSString *path = [NSString stringWithUTF8String:en->name] ?: @"";
            NSData *cd = [NSData dataWithBytesNoCopy:(void *)en->data length:en->size freeWhenDone:NO];
            NSString *lower = path.lowercaseString;
            if ([lower containsString:@"library/mobilesubstrate/dynamiclibraries/"] && [lower hasSuffix:@".plist"]) {
                NSDictionary *p = [NSPropertyListSerialization propertyListWithData:cd options:0 format:NULL error:nil];
                if ([p[@"Filter"] isKindOfClass:[NSDictionary class]]) TJMergeFilter(filter, p[@"Filter"]);
                continue;
            }
            NSRange ar = [path rangeOfString:@".app/Info.plist"];
            if (ar.location != NSNotFound && [path containsString:@"Applications/"]) {
                NSDictionary *info = [NSPropertyListSerialization propertyListWithData:cd options:0 format:NULL error:nil];
                NSString *bid = info[@"CFBundleIdentifier"];
                if (bid.length) TJMergeFilter(filter, @{@"Bundles": @[bid]});
            }
            TJCollectFile(path, cd, strings);
        }
        tj_tar_free(&tar);
        return YES;
    }
    TJCollectFile(@"x.dylib", data, strings);     // Mach-O / dylib
    return YES;
}

#pragma mark - writing the tweak deb

static void TJOct(unsigned char *dst, size_t width, unsigned long long v) {
    char tmp[32];
    snprintf(tmp, sizeof tmp, "%0*llo", (int)(width - 1), v);
    memcpy(dst, tmp, width - 1);
    dst[width - 1] = 0;
}

static void TJTarAdd(NSMutableData *tar, NSString *path, NSData *content, BOOL dir, unsigned mode) {
    unsigned char h[512];
    memset(h, 0, sizeof h);
    const char *name = path.UTF8String;
    if (!name || strlen(name) > 99) return;
    memcpy(h, name, strlen(name));
    TJOct(h + 100, 8, mode);
    TJOct(h + 108, 8, 0);
    TJOct(h + 116, 8, 0);
    TJOct(h + 124, 12, dir ? 0 : content.length);
    TJOct(h + 136, 12, (unsigned long long)[[NSDate date] timeIntervalSince1970]);
    memset(h + 148, ' ', 8);
    h[156] = dir ? '5' : '0';
    memcpy(h + 257, "ustar", 5);
    memcpy(h + 263, "00", 2);
    memcpy(h + 265, "root", 4);
    memcpy(h + 297, "wheel", 5);
    unsigned sum = 0;
    for (int i = 0; i < 512; i++) sum += h[i];
    snprintf((char *)h + 148, 7, "%06o", sum);
    h[154] = 0; h[155] = ' ';
    [tar appendBytes:h length:512];
    if (!dir && content.length) {
        [tar appendData:content];
        NSUInteger pad = (512 - content.length % 512) % 512;
        if (pad) { unsigned char z[512] = {0}; [tar appendBytes:z length:pad]; }
    }
}

static NSData *TJFinishTar(NSMutableData *tar) {
    unsigned char z[1024] = {0};
    [tar appendBytes:z length:1024];
    unsigned char *gz = NULL; size_t gl = 0;
    if (tj_gzip(tar.bytes, tar.length, &gz, &gl) != 0) return nil;
    return [NSData dataWithBytesNoCopy:gz length:gl freeWhenDone:YES];
}

static NSData *TJLoadHookDylib(void) {
    NSMutableArray *c = [NSMutableArray array];
    NSString *inBundle = [[NSBundle mainBundle] pathForResource:@"TJHook" ofType:@"dylib"];
    if (inBundle) [c addObject:inBundle];
    NSString *tail = @"/Library/MobileSubstrate/DynamicLibraries/TJHook.dylib";
    [c addObject:[@"/var/jb" stringByAppendingString:tail]];
    [c addObject:tail];
    NSString *root = @"/var/containers/Bundle/Application";
    for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil]) {
        if ([n hasPrefix:@".jbroot-"]) [c addObject:[[root stringByAppendingPathComponent:n] stringByAppendingString:tail]];
    }
    for (NSString *p in c) {
        NSData *d = [NSData dataWithContentsOfFile:p];
        if (d.length > 1000) return d;
    }
    return nil;
}

@implementation Tweaker

+ (NSData *)tweakDebForData:(NSData *)data kind:(TJKind)kind fileName:(NSString *)fileName
                 translator:(Translator *)t toArabic:(BOOL)arabic layout:(NSInteger)layout
                        log:(void (^)(NSString *))log error:(NSError **)error {
    NSData *hook = TJLoadHookDylib();
    if (!hook) {
        if (error) *error = TJTErr(@"TJHook.dylib was not found. Build and install TranslateJB with 'make package install' (it builds the Hook subproject too).");
        return nil;
    }
    NSMutableOrderedSet *strings = [NSMutableOrderedSet orderedSet];
    NSDictionary *filter = nil;
    NSString *serr = nil;
    if (!TJScanSource(data, kind, strings, &filter, &serr)) {
        if (error) *error = TJTErr(serr ?: @"could not read the source file");
        return nil;
    }
    if (log) log([NSString stringWithFormat:@"  found %lu Chinese strings", (unsigned long)strings.count]);
    if (strings.count == 0) {
        if (error) *error = TJTErr(@"no Chinese text found in this file");
        return nil;
    }
    if (!filter) {
        filter = @{@"Bundles": @[@"com.apple.UIKit"]};
        if (log) log(@"  [warning] target app unknown: the tweak will load in every UIKit app. Edit its .plist filter to limit it.");
    } else if (log) {
        log([NSString stringWithFormat:@"  target: %@", filter]);
    }

    [t prefetch:strings.array toArabic:arabic];   // one batch request instead of one per text
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    for (NSString *zh in strings) {
        if (t.cancelled || t.quotaExceeded) break;
        NSString *tr = [t translateText:zh toArabic:arabic];
        tr = [Translator sanitize:tr ?: @""];
        if (tr.length && ![tr isEqualToString:zh]) {
            map[zh] = tr;
            if (log) log([NSString stringWithFormat:@"    %@  ->  %@", zh, tr]);
        }
    }
    if (map.count == 0) {
        if (error) *error = TJTErr(@"nothing was translated (quota used up or no connection)");
        return nil;
    }

    // names
    NSString *stem = fileName.stringByDeletingPathExtension;
    NSMutableString *clean = [NSMutableString string];
    for (NSUInteger i = 0; i < stem.length; i++) {
        unichar c = [stem characterAtIndex:i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) [clean appendFormat:@"%C", c];
    }
    if (clean.length == 0) [clean appendString:@"Target"];
    if (clean.length > 24) [clean deleteCharactersInRange:NSMakeRange(24, clean.length - 24)];
    NSString *name = [clean stringByAppendingString:(arabic ? @"AR" : @"EN")];
    NSString *prefix = layout == 1 ? @"./var/jb" : @".";
    NSString *dlDir = [prefix stringByAppendingString:@"/Library/MobileSubstrate/DynamicLibraries"];

    NSData *mapData = [NSPropertyListSerialization dataWithPropertyList:map
                                                                 format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    NSData *filterData = [NSPropertyListSerialization dataWithPropertyList:@{@"Filter": filter}
                                                                    format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (!mapData || !filterData) {
        if (error) *error = TJTErr(@"could not serialise the translation map");
        return nil;
    }

    // data.tar.gz
    NSMutableData *dt = [NSMutableData data];
    NSArray *dirs = layout == 1
        ? @[@"./", @"./var/", @"./var/jb/", @"./var/jb/Library/", @"./var/jb/Library/MobileSubstrate/", [dlDir stringByAppendingString:@"/"]]
        : @[@"./", @"./Library/", @"./Library/MobileSubstrate/", [dlDir stringByAppendingString:@"/"]];
    for (NSString *d in dirs) TJTarAdd(dt, d, nil, YES, 0755);
    TJTarAdd(dt, [NSString stringWithFormat:@"%@/%@.dylib", dlDir, name], hook, NO, 0755);
    TJTarAdd(dt, [NSString stringWithFormat:@"%@/%@.plist", dlDir, name], filterData, NO, 0644);
    TJTarAdd(dt, [NSString stringWithFormat:@"%@/%@.map.plist", dlDir, name], mapData, NO, 0644);
    // empty marker files: delete "<name>.swiftui" to switch the SwiftUI hook off,
    TJTarAdd(dt, [NSString stringWithFormat:@"%@/%@.swiftui", dlDir, name], [NSData data], NO, 0644);
    NSData *dataGz = TJFinishTar(dt);

    // control.tar.gz
    NSString *ctl = [NSString stringWithFormat:
        @"Package: com.local.%@\nName: %@ %@\nVersion: 1.0.0\nArchitecture: %@\n"
        @"Description: Runtime translation (%@) generated by TranslateJB\n"
        @"Maintainer: TranslateJB\nAuthor: TranslateJB\nSection: Tweaks\nDepends: mobilesubstrate\n",
        name.lowercaseString, clean, arabic ? @"Arabic" : @"English",
        layout == 1 ? @"iphoneos-arm64" : @"iphoneos-arm64e", arabic ? @"zh-ar" : @"zh-en"];
    NSMutableData *ct = [NSMutableData data];
    TJTarAdd(ct, @"./", nil, YES, 0755);
    TJTarAdd(ct, @"./control", [ctl dataUsingEncoding:NSUTF8StringEncoding], NO, 0644);
    NSData *ctlGz = TJFinishTar(ct);
    if (!dataGz || !ctlGz) {
        if (error) *error = TJTErr(@"could not compress the package");
        return nil;
    }

    // ar
    tj_ar ar;
    ar.count = 3;
    ar.members = calloc(3, sizeof(tj_ar_member));
    if (!ar.members) return nil;
    NSData *parts[3] = { [@"2.0\n" dataUsingEncoding:NSUTF8StringEncoding], ctlGz, dataGz };
    const char *names[3] = { "debian-binary", "control.tar.gz", "data.tar.gz" };
    for (int i = 0; i < 3; i++) {
        strncpy(ar.members[i].name, names[i], 31);
        ar.members[i].data = malloc(parts[i].length);
        memcpy(ar.members[i].data, parts[i].bytes, parts[i].length);
        ar.members[i].size = parts[i].length;
    }
    unsigned char *out = NULL; size_t outLen = 0;
    NSData *result = nil;
    if (tj_ar_write(&ar, &out, &outLen) == 0) result = [NSData dataWithBytes:out length:outLen];
    else if (error) *error = TJTErr(@"could not write the .deb");
    free(out);
    tj_ar_free(&ar);
    if (log && result) log([NSString stringWithFormat:@"  tweak: %@ (%lu translations)", name, (unsigned long)map.count]);
    return result;
}


+ (NSData *)extraMapFromMissedData:(NSData *)data fileName:(NSString *)fileName
                        translator:(Translator *)t toArabic:(BOOL)arabic
                               log:(void (^)(NSString *))log
                     installedPath:(NSString **)installed error:(NSError **)error {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) { if (error) *error = TJTErr(@"the missed-text file is not UTF-8"); return nil; }
    NSMutableArray *unesc = [NSMutableArray array];
    for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
        NSString *z = [raw stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
        if (z.length && TJTHasCJK(z)) [unesc addObject:z];
    }
    [t prefetch:unesc toArabic:arabic];
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
        if (t.cancelled || t.quotaExceeded) break;
        NSString *zh = [raw stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
        if (zh.length == 0 || !TJTHasCJK(zh) || map[zh]) continue;
        NSString *tr = [Translator sanitize:[t translateText:zh toArabic:arabic] ?: @""];
        if (tr.length && ![tr isEqualToString:zh]) {
            map[zh] = tr;
            if (log) log([NSString stringWithFormat:@"    %@  ->  %@", zh, tr]);
        }
    }
    if (map.count == 0) { if (error) *error = TJTErr(@"nothing was translated"); return nil; }

    NSString *base = fileName;
    if ([base hasSuffix:@".missed.txt"]) base = [base substringToIndex:base.length - 11];
    NSString *tail = @"/Library/MobileSubstrate/DynamicLibraries/";
    NSMutableArray *dirs = [NSMutableArray arrayWithObjects:[@"/var/jb" stringByAppendingString:tail], tail, nil];
    NSString *root = @"/var/containers/Bundle/Application";
    for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil])
        if ([n hasPrefix:@".jbroot-"]) [dirs addObject:[[root stringByAppendingPathComponent:n] stringByAppendingString:tail]];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in dirs) {
        if (![fm fileExistsAtPath:[d stringByAppendingFormat:@"%@.dylib", base]]) continue;
        NSString *ep = [d stringByAppendingFormat:@"%@.extra.plist", base];
        NSMutableDictionary *all = [[NSDictionary dictionaryWithContentsOfFile:ep] mutableCopy] ?: [NSMutableDictionary dictionary];
        [all addEntriesFromDictionary:map];
        NSData *pd = [NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
        if (pd && [pd writeToFile:ep atomically:YES]) { if (installed) *installed = ep; break; }
    }
    return [NSPropertyListSerialization dataWithPropertyList:map format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
}


static BOOL TJScannable(NSString *disk, NSString *lower) {
    NSString *ext = lower.pathExtension;
    if ([ext isEqualToString:@"plist"] || [ext isEqualToString:@"strings"] || [ext isEqualToString:@"dylib"]) return YES;
    if (ext.length) return NO;
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:disk];
    NSData *head = [h readDataOfLength:4];
    [h closeFile];
    if (head.length < 4) return NO;
    uint32_t m; memcpy(&m, head.bytes, 4);
    return m == 0xfeedfacf || m == 0xcffaedfe || m == 0xcafebabe || m == 0xbebafeca;
}

+ (NSDictionary *)mapForInstalledPaths:(NSArray<NSString *> *)rels root:(NSString *)root
                            translator:(Translator *)t toArabic:(BOOL)arabic
                                   log:(void (^)(NSString *))log error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableOrderedSet *strings = [NSMutableOrderedSet orderedSet];
    NSDictionary *filter = nil;
    BOOL prefs = NO;
    for (NSString *rel in rels) {
        @autoreleasepool {
            NSString *disk = [root stringByAppendingString:rel];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:disk isDirectory:&isDir] || isDir) continue;
            NSString *lower = rel.lowercaseString;
            if ([lower containsString:@"library/preferencebundles/"] || [lower containsString:@"library/preferenceloader/"]) prefs = YES;
            if (!TJScannable(disk, lower)) continue;
            unsigned long long size = [[fm attributesOfItemAtPath:disk error:nil] fileSize];
            if (size == 0 || size > 60ull * 1024 * 1024) continue;
            NSData *data = [NSData dataWithContentsOfFile:disk options:NSDataReadingMappedIfSafe error:nil];
            if (!data) continue;
            if ([lower containsString:@"library/mobilesubstrate/dynamiclibraries/"] && [lower hasSuffix:@".plist"]) {
                NSDictionary *p = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
                if ([p[@"Filter"] isKindOfClass:[NSDictionary class]]) TJMergeFilter(&filter, p[@"Filter"]);
                continue;
            }
            if ([lower containsString:@"applications/"] && [lower hasSuffix:@".app/info.plist"]) {
                NSDictionary *info = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
                NSString *bid = info[@"CFBundleIdentifier"];
                if (bid.length) TJMergeFilter(&filter, @{@"Bundles": @[bid]});
            }
            TJCollectFile(rel, data, strings);
        }
    }
    if (log) log([NSString stringWithFormat:@"  found %lu Chinese strings", (unsigned long)strings.count]);
    if (strings.count == 0) {
        if (error) *error = TJTErr(@"no Chinese text found in this package");
        return nil;
    }
    [t prefetch:strings.array toArabic:arabic];
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    for (NSString *zh in strings) {
        if (t.cancelled || t.quotaExceeded) break;
        NSString *tr = [Translator sanitize:[t translateText:zh toArabic:arabic] ?: @""];
        if (tr.length && ![tr isEqualToString:zh]) map[zh] = tr;
    }
    if (map.count == 0) {
        if (error) *error = TJTErr(@"nothing was translated (all translation services are used up or offline)");
        return nil;
    }
    return @{@"map": map, @"filter": filter ?: @{}, @"prefs": @(prefs), @"found": @(strings.count)};
}

@end
