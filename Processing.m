#import "Processing.h"

// Only these plist keys hold human-readable text.
static NSSet<NSString *> *TJTextKeys(void) {
    static NSSet *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = [NSSet setWithObjects:@"label", @"footerText", @"subtitle", @"title", @"validTitles", nil];
    });
    return keys;
}

static NSError *TJError(NSString *message) {
    return [NSError errorWithDomain:@"TranslateJB" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

// zh -> en, then en -> ar (only when Arabic is requested).
static NSString *TJText(Translator *t, NSString *s, BOOL ar) {
    NSString *x = s;
    if ([Translator hasCJK:x]) {
        x = [t translate:x from:@"zh-CN" to:@"en-GB"];
    }
    if (ar && [Translator hasLatin:x] && ![Translator hasCJK:x]) {
        x = [t translate:x from:@"en-GB" to:@"ar-SA"];
    }
    return [Translator sanitize:x];
}

static id TJWalk(id node, NSString *key, Translator *t, BOOL ar) {
    if ([node isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        [(NSDictionary *)node enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
            out[k] = TJWalk(v, k, t, ar);
        }];
        return out;
    }
    if ([node isKindOfClass:NSArray.class]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id v in (NSArray *)node) {
            [out addObject:TJWalk(v, key, t, ar)];
        }
        return out;
    }
    if ([node isKindOfClass:NSString.class] && key && [TJTextKeys() containsObject:key]) {
        return TJText(t, (NSString *)node, ar);
    }
    return node;
}

@implementation Processing

+ (NSData *)processPlistData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err {
    NSPropertyListFormat fmt = NSPropertyListXMLFormat_v1_0;
    NSError *e = nil;
    id root = [NSPropertyListSerialization propertyListWithData:data
                                                        options:NSPropertyListMutableContainers
                                                         format:&fmt
                                                          error:&e];
    if (!root) {
        if (err) *err = e ?: TJError(@"could not read plist");
        return nil;
    }
    id translated = TJWalk(root, nil, t, ar);
    return [NSPropertyListSerialization dataWithPropertyList:translated format:fmt options:0 error:err];
}

+ (NSData *)processStringsData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err {
    // Binary .strings (bplist): translate the values and write it back in binary.
    if (data.length >= 6 && memcmp(data.bytes, "bplist", 6) == 0) {
        NSPropertyListFormat fmt = NSPropertyListBinaryFormat_v1_0;
        NSError *e = nil;
        NSMutableDictionary *d = [[NSPropertyListSerialization propertyListWithData:data
                                                                            options:NSPropertyListMutableContainers
                                                                             format:&fmt
                                                                              error:&e] mutableCopy];
        if (!d) {
            if (err) *err = e ?: TJError(@"could not read binary strings");
            return nil;
        }
        for (NSString *k in [d allKeys]) {
            id v = d[k];
            if ([v isKindOfClass:NSString.class]) {
                d[k] = TJText(t, (NSString *)v, ar);
            }
        }
        return [NSPropertyListSerialization dataWithPropertyList:d format:fmt options:0 error:err];
    }

    // Text .strings: "key" = "value";
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) text = [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
    if (!text) {
        if (err) *err = TJError(@"unsupported text encoding");
        return nil;
    }

    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"^(\\s*\"(?:[^\"\\\\]|\\\\.)*\"\\s*=\\s*)\"((?:[^\"\\\\]|\\\\.)*)\"(\\s*;\\s*)$"
                             options:0 error:nil];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (m) {
            NSString *prefix = [line substringWithRange:[m rangeAtIndex:1]];
            NSString *value = [line substringWithRange:[m rangeAtIndex:2]];
            NSString *suffix = [line substringWithRange:[m rangeAtIndex:3]];
            NSString *decoded = [[value stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"]
                                 stringByReplacingOccurrencesOfString:@"\\\"" withString:@"\""];
            NSString *newValue = TJText(t, decoded, ar);
            NSString *encoded = [[newValue stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]
                                 stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
            [out addObject:[NSString stringWithFormat:@"%@\"%@\"%@", prefix, encoded, suffix]];
        } else {
            [out addObject:line];
        }
    }
    return [[out componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
}

@end
