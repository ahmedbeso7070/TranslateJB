// Generic runtime-translation hook. TranslateJB copies this dylib into every
// generated tweak and writes "<name>.map.plist" (Chinese -> translation) next to it.
// UIKit swizzles always. CoreText is hooked ONLY for calls coming from SwiftUI and
// only when "<name>.swiftui" exists next to the dylib (delete that file to turn it
// off): translating inside UIKit's own CoreText calls breaks its text ranges
// (NSRangeException -> crash), SwiftUI builds its own layout from the string.
// "<name>.learn" makes the hook list untranslated Chinese text in "<name>.missed.txt".
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSDictionary<NSString *, NSString *> *gMap;
static NSArray<NSString *> *gKeys;      // longest first
static NSCache *gCache;
static BOOL gLearn;
static NSArray<NSString *> *gMissedPaths;   // tried in order; first writable one wins
static NSMutableSet<NSString *> *gMissedSeen;
static dispatch_queue_t gMissedQ;

static BOOL TJHasCJK(NSString *s);

static void TJRecordMiss(NSString *s) {
    if (!gLearn || !gMissedQ || s.length == 0 || s.length > 400) return;
    dispatch_async(gMissedQ, ^{
        if ([gMissedSeen containsObject:s]) return;
        [gMissedSeen addObject:s];
        NSString *line = [[[s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"]
                           stringByAppendingString:@"\n"] copy];
        for (NSString *path in gMissedPaths) {
            @try {
                NSFileManager *fm = [NSFileManager defaultManager];
                if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:nil attributes:nil];
                NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
                if (!h) continue;
                [h seekToEndOfFile];
                [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
                [h closeFile];
                return;
            } @catch (__unused id e) {}
        }
    });
}

static BOOL TJHasCJK(NSString *s) {
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= 0x3400 && c <= 0x9FFF) || (c >= 0xF900 && c <= 0xFAFF)) return YES;
    }
    return NO;
}

static NSString *TJT(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0 || !gMap) return s;
    if (!TJHasCJK(s)) return s;
    NSString *cached = [gCache objectForKey:s];
    if (cached) return cached;
    NSString *r = gMap[s];
    if (!r) {
        r = s;
        for (NSString *k in gKeys) {
            if ([r rangeOfString:k].location != NSNotFound)
                r = [r stringByReplacingOccurrencesOfString:k withString:gMap[k]];
        }
    }
    [gCache setObject:r forKey:s];
    if (TJHasCJK(r)) TJRecordMiss(s);
    return r;
}

static NSAttributedString *TJTA(NSAttributedString *a) {
    if (![a isKindOfClass:[NSAttributedString class]] || a.length == 0 || !gMap) return a;
    if (!TJHasCJK(a.string)) return a;
    NSMutableAttributedString *m = [a mutableCopy];
    BOOL changed = NO;
    for (NSString *k in gKeys) {
        NSString *v = gMap[k];
        NSUInteger from = 0;
        while (from < m.length) {
            NSRange r = [m.string rangeOfString:k options:0 range:NSMakeRange(from, m.length - from)];
            if (r.location == NSNotFound) break;
            [m replaceCharactersInRange:r withString:v];
            from = r.location + v.length;
            changed = YES;
        }
    }
    if (TJHasCJK(m.string)) TJRecordMiss(a.string);
    return changed ? m : a;
}

#pragma mark - swizzle helpers

static void TJHookObj(Class c, SEL s) {                      // - (void)setX:(NSString *)
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    void (*orig)(id, SEL, id) = (void (*)(id, SEL, id))method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self, id v) {
        orig(self, s, TJT(v));
    }));
}

static void TJHookAttr(Class c, SEL s) {                     // - (void)setAttributedX:(NSAttributedString *)
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    void (*orig)(id, SEL, id) = (void (*)(id, SEL, id))method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self, id v) {
        orig(self, s, TJTA(v));
    }));
}

static void TJHookObjState(Class c, SEL s, BOOL attributed) { // - (void)setTitle:(id) forState:(NSUInteger)
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    void (*orig)(id, SEL, id, NSUInteger) = (void (*)(id, SEL, id, NSUInteger))method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id self, id v, NSUInteger st) {
        orig(self, s, attributed ? (id)TJTA(v) : (id)TJT(v), st);
    }));
}

#pragma mark - CoreText (SwiftUI callers only)

static BOOL gSwiftUI;

static BOOL TJCallerIsSwiftUI(void *ret) {
    Dl_info i;
    return dladdr(ret, &i) && i.dli_fname && strstr(i.dli_fname, "SwiftUI") != NULL;
}

// Learning mode only: which image calls CoreText with Chinese text (written once per image/function).
static void TJNoteCT(const char *fn, CFAttributedStringRef a, void *ret) {
    if (!gLearn || !a) return;
    if (!TJHasCJK(((__bridge NSAttributedString *)a).string)) return;
    Dl_info i;
    const char *img = (dladdr(ret, &i) && i.dli_fname) ? i.dli_fname : "?";
    TJRecordMiss([NSString stringWithFormat:@"# CT %s from %s", fn, img]);
}

static CTFramesetterRef (*orig_fs)(CFAttributedStringRef);
static CTFramesetterRef my_fs(CFAttributedStringRef a) {
    TJNoteCT("fs", a, __builtin_return_address(0));
    if (a && TJCallerIsSwiftUI(__builtin_return_address(0)))
        return orig_fs((__bridge CFAttributedStringRef)TJTA((__bridge NSAttributedString *)a));
    return orig_fs(a);
}

static CTLineRef (*orig_line)(CFAttributedStringRef);
static CTLineRef my_line(CFAttributedStringRef a) {
    TJNoteCT("line", a, __builtin_return_address(0));
    if (a && TJCallerIsSwiftUI(__builtin_return_address(0)))
        return orig_line((__bridge CFAttributedStringRef)TJTA((__bridge NSAttributedString *)a));
    return orig_line(a);
}

static CTTypesetterRef (*orig_ts)(CFAttributedStringRef);
static CTTypesetterRef my_ts(CFAttributedStringRef a) {
    TJNoteCT("ts", a, __builtin_return_address(0));
    if (a && TJCallerIsSwiftUI(__builtin_return_address(0)))
        return orig_ts((__bridge CFAttributedStringRef)TJTA((__bridge NSAttributedString *)a));
    return orig_ts(a);
}

static CTTypesetterRef (*orig_tso)(CFAttributedStringRef, CFDictionaryRef);
static CTTypesetterRef my_tso(CFAttributedStringRef a, CFDictionaryRef o) {
    TJNoteCT("tso", a, __builtin_return_address(0));
    if (a && TJCallerIsSwiftUI(__builtin_return_address(0)))
        return orig_tso((__bridge CFAttributedStringRef)TJTA((__bridge NSAttributedString *)a), o);
    return orig_tso(a, o);
}

typedef void (*TJMSHook)(void *symbol, void *replace, void **result);

static TJMSHook TJFindMSHook(void) {
    TJMSHook f = (TJMSHook)dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (f) return f;
    const char *libs[] = {
        "@loader_path/.jbroot/usr/lib/libsubstrate.dylib",
        "/var/jb/usr/lib/libsubstrate.dylib",
        "/usr/lib/libsubstrate.dylib",
        "/var/jb/usr/lib/libellekit.dylib",
        "/usr/lib/libellekit.dylib",
    };
    for (size_t i = 0; i < sizeof libs / sizeof libs[0]; i++) {
        void *h = dlopen(libs[i], RTLD_LAZY);
        if (h && (f = (TJMSHook)dlsym(h, "MSHookFunction"))) return f;
    }
    return NULL;
}

#pragma mark - string drawing (what SwiftUI Text ends up calling, via UIFoundation)

// The whole attributed string is replaced BEFORE UIFoundation lays it out, so measuring and
// drawing both see the same (translated) text and no range can go out of bounds.
static void TJNoteSel(const char *sel, id str) {
    if (!gLearn) return;
    NSString *plain = [str isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)str string]
                     : ([str isKindOfClass:[NSString class]] ? str : nil);
    if (plain && TJHasCJK(plain)) TJRecordMiss([NSString stringWithFormat:@"# DRAW %s", sel]);
}

static void TJHookDrawing(void) {
    Class A = [NSAttributedString class], S = [NSString class];
    Method m;
    SEL sel;

    sel = @selector(boundingRectWithSize:options:context:);
    if ((m = class_getInstanceMethod(A, sel))) {
        CGRect (*o)(id, SEL, CGSize, NSInteger, id) = (CGRect (*)(id, SEL, CGSize, NSInteger, id))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^CGRect(id self, CGSize z, NSInteger op, id c) {
            TJNoteSel("attr.boundingRect", self);
            return o(TJTA(self), sel, z, op, c);
        }));
    }
    sel = @selector(drawWithRect:options:context:);
    if ((m = class_getInstanceMethod(A, sel))) {
        void (*o)(id, SEL, CGRect, NSInteger, id) = (void (*)(id, SEL, CGRect, NSInteger, id))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self, CGRect r, NSInteger op, id c) {
            TJNoteSel("attr.drawWithRect", self);
            o(TJTA(self), sel, r, op, c);
        }));
    }
    sel = @selector(drawInRect:);
    if ((m = class_getInstanceMethod(A, sel))) {
        void (*o)(id, SEL, CGRect) = (void (*)(id, SEL, CGRect))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self, CGRect r) {
            TJNoteSel("attr.drawInRect", self);
            o(TJTA(self), sel, r);
        }));
    }
    sel = @selector(drawAtPoint:);
    if ((m = class_getInstanceMethod(A, sel))) {
        void (*o)(id, SEL, CGPoint) = (void (*)(id, SEL, CGPoint))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self, CGPoint p) {
            TJNoteSel("attr.drawAtPoint", self);
            o(TJTA(self), sel, p);
        }));
    }
    sel = @selector(size);
    if ((m = class_getInstanceMethod(A, sel))) {
        CGSize (*o)(id, SEL) = (CGSize (*)(id, SEL))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^CGSize(id self) {
            TJNoteSel("attr.size", self);
            return o(TJTA(self), sel);
        }));
    }
    // NSString + attributes (UIKit category)
    sel = @selector(sizeWithAttributes:);
    if ((m = class_getInstanceMethod(S, sel))) {
        CGSize (*o)(id, SEL, id) = (CGSize (*)(id, SEL, id))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^CGSize(id self, id a) {
            TJNoteSel("str.sizeWithAttributes", self);
            return o(TJT(self), sel, a);
        }));
    }
    sel = @selector(drawInRect:withAttributes:);
    if ((m = class_getInstanceMethod(S, sel))) {
        void (*o)(id, SEL, CGRect, id) = (void (*)(id, SEL, CGRect, id))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self, CGRect r, id a) {
            TJNoteSel("str.drawInRect", self);
            o(TJT(self), sel, r, a);
        }));
    }
    sel = @selector(drawAtPoint:withAttributes:);
    if ((m = class_getInstanceMethod(S, sel))) {
        void (*o)(id, SEL, CGPoint, id) = (void (*)(id, SEL, CGPoint, id))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self, CGPoint p, id a) {
            TJNoteSel("str.drawAtPoint", self);
            o(TJT(self), sel, p, a);
        }));
    }
    sel = @selector(boundingRectWithSize:options:attributes:context:);
    if ((m = class_getInstanceMethod(S, sel))) {
        CGRect (*o)(id, SEL, CGSize, NSInteger, id, id) = (CGRect (*)(id, SEL, CGSize, NSInteger, id, id))method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^CGRect(id self, CGSize z, NSInteger op, id a, id c) {
            TJNoteSel("str.boundingRect", self);
            return o(TJT(self), sel, z, op, a, c);
        }));
    }
}

#pragma mark - setup

static void TJInstall(void) {
    // UIKit
    TJHookObj([UILabel class], @selector(setText:));
    TJHookAttr([UILabel class], @selector(setAttributedText:));
    TJHookObjState([UIButton class], @selector(setTitle:forState:), NO);
    TJHookObjState([UIButton class], @selector(setAttributedTitle:forState:), YES);
    TJHookObj([UITextField class], @selector(setPlaceholder:));
    TJHookAttr([UITextField class], @selector(setAttributedPlaceholder:));
    TJHookObj([UINavigationItem class], @selector(setTitle:));
    TJHookObj([UIViewController class], @selector(setTitle:));
    TJHookObj([UITabBarItem class], @selector(setTitle:));
    TJHookObj([UIAlertController class], @selector(setTitle:));
    TJHookObj([UIAlertController class], @selector(setMessage:));

    // UIAlertAction +actionWithTitle:style:handler:
    Method am = class_getClassMethod([UIAlertAction class], @selector(actionWithTitle:style:handler:));
    if (am) {
        id (*orig)(id, SEL, id, NSInteger, id) = (id (*)(id, SEL, id, NSInteger, id))method_getImplementation(am);
        method_setImplementation(am, imp_implementationWithBlock(^id(id self, id title, NSInteger st, id h) {
            return orig(self, @selector(actionWithTitle:style:handler:), TJT(title), st, h);
        }));
    }
    // Localized strings coming from the app's own .strings files
    Method lm = class_getInstanceMethod([NSBundle class], @selector(localizedStringForKey:value:table:));
    if (lm) {
        id (*orig)(id, SEL, id, id, id) = (id (*)(id, SEL, id, id, id))method_getImplementation(lm);
        method_setImplementation(lm, imp_implementationWithBlock(^id(id self, id k, id v, id t) {
            return TJT(orig(self, @selector(localizedStringForKey:value:table:), k, v, t));
        }));
    }
    if (gSwiftUI) {
        TJHookDrawing();
        TJMSHook hook = TJFindMSHook();
        if (hook) {
            hook((void *)CTFramesetterCreateWithAttributedString, (void *)my_fs, (void **)&orig_fs);
            hook((void *)CTLineCreateWithAttributedString, (void *)my_line, (void **)&orig_line);
            hook((void *)CTTypesetterCreateWithAttributedString, (void *)my_ts, (void **)&orig_ts);
            hook((void *)CTTypesetterCreateWithAttributedStringAndOptions, (void *)my_tso, (void **)&orig_tso);
        }
    }
}

// Global mode (no "<name>.map.plist" next to the dylib): the engine installed once by TranslateJB.
// <root>/Library/TranslateJB/index.json maps a bundle id (or "exe:<process>") to package ids and
// Dictionaries/<id>.json holds each package's {"map": {zh: translation}}. TranslateJB writes both.
static BOOL TJLoadGlobal(NSString *dylibPath, NSMutableDictionary *out) {
    NSString *lib = [[dylibPath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
    NSString *dir = [lib stringByAppendingPathComponent:@"TranslateJB"];
    NSData *idx = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"index.json"]];
    NSDictionary *index = idx ? [NSJSONSerialization JSONObjectWithData:idx options:0 error:nil] : nil;
    if (![index isKindOfClass:[NSDictionary class]]) return NO;
    NSMutableOrderedSet *pkgs = [NSMutableOrderedSet orderedSet];
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
    NSString *exe = [[NSProcessInfo processInfo] processName] ?: @"";
    for (NSString *k in @[bid, [@"exe:" stringByAppendingString:exe]]) {
        id v = index[k];
        if ([v isKindOfClass:[NSArray class]]) [pkgs addObjectsFromArray:v];
    }
    for (NSString *pkg in pkgs) {
        if (![pkg isKindOfClass:[NSString class]] || [pkg containsString:@"/"]) continue;
        NSString *f = [[dir stringByAppendingPathComponent:@"Dictionaries"] stringByAppendingPathComponent:[pkg stringByAppendingString:@".json"]];
        NSData *dd = [NSData dataWithContentsOfFile:f];
        NSDictionary *pj = dd ? [NSJSONSerialization JSONObjectWithData:dd options:0 error:nil] : nil;
        NSDictionary *m = [pj isKindOfClass:[NSDictionary class]] ? pj[@"map"] : nil;
        if (![m isKindOfClass:[NSDictionary class]]) continue;
        for (id k in m) {
            id v = m[k];
            if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]] && [k length]) out[k] = v;
        }
    }
    return out.count > 0;
}

__attribute__((constructor)) static void TJInit(void) {
    @autoreleasepool {
        Dl_info info;
        if (!dladdr((void *)&TJInit, &info) || !info.dli_fname) return;
        NSString *path = [NSString stringWithUTF8String:info.dli_fname];
        NSString *base = [path stringByDeletingPathExtension];
        NSString *mapPath = [base stringByAppendingString:@".map.plist"];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableDictionary *clean = [NSMutableDictionary dictionary];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:mapPath];
        NSDictionary *extra = nil;
        if ([d isKindOfClass:[NSDictionary class]] && d.count > 0) {
            // per-package mode: <name>.map.plist (+ optional .extra.plist) next to the dylib
            extra = [NSDictionary dictionaryWithContentsOfFile:[base stringByAppendingString:@".extra.plist"]];
            for (NSDictionary *src in @[d, [extra isKindOfClass:[NSDictionary class]] ? extra : @{}]) {
                for (id k in src) {
                    id v = src[k];
                    if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]] && [k length])
                        clean[k] = v;
                }
            }
            gSwiftUI = [fm fileExistsAtPath:[base stringByAppendingString:@".swiftui"]];
            gLearn = [fm fileExistsAtPath:[base stringByAppendingString:@".learn"]];
        } else {
            if (!TJLoadGlobal(path, clean)) return;     // nothing enabled for this process: do nothing
            gSwiftUI = YES;
        }
        if (gLearn) {
            NSString *file = [[base lastPathComponent] stringByAppendingString:@".missed.txt"];
            NSMutableArray *paths = [NSMutableArray array];
            [paths addObject:[base stringByAppendingString:@".missed.txt"]];
            [paths addObject:[@"/var/mobile/Documents" stringByAppendingPathComponent:file]];
            NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
            if (docs.count) [paths addObject:[docs[0] stringByAppendingPathComponent:file]];
            [paths addObject:[NSTemporaryDirectory() stringByAppendingPathComponent:file]];
            gMissedPaths = paths;
            gMissedSeen = [NSMutableSet set];
            gMissedQ = dispatch_queue_create("tj.missed", DISPATCH_QUEUE_SERIAL);
        }
        gMap = clean;
        gKeys = [clean.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return a.length < b.length ? NSOrderedDescending : (a.length > b.length ? NSOrderedAscending : NSOrderedSame);
        }];
        gCache = [NSCache new];
        TJInstall();
        if (gLearn) TJRecordMiss([NSString stringWithFormat:@"# loaded in %@ swiftui=%d mshook=%d map=%lu extra=%lu total=%lu",
                                  [[NSBundle mainBundle] bundleIdentifier], gSwiftUI, orig_fs != NULL,
                                  (unsigned long)d.count, (unsigned long)[extra count], (unsigned long)clean.count]);
    }
}
