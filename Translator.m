#import "Translator.h"
#import "Glossary.h"

static NSArray<NSString *> *TJErrorMarkers(void) {
    return @[@"IS AN INVALID", @"MYMEMORY WARNING", @"QUERY LENGTH LIMIT",
             @"INVALID LANGPAIR", @"AMOUNT OF WORDS", @"PLEASE SELECT"];
}

typedef NS_ENUM(NSInteger, TJEngine) { TJEngineMyMemory = 0, TJEngineGoogle, TJEngineGoogle2, TJEngineCount };

static NSString *TJEngineName(NSInteger e) {
    switch (e) {
        case TJEngineMyMemory: return @"MyMemory";
        case TJEngineGoogle:   return @"Google";
        case TJEngineGoogle2:  return @"Google 2";
        default:               return @"-";
    }
}

// MyMemory codes (zh-CN, en-GB, ar-SA) -> Google codes (zh-CN, en, ar)
static NSString *TJGoogleLang(NSString *code) {
    if ([code isEqualToString:@"zh-CN"]) return @"zh-CN";
    NSRange r = [code rangeOfString:@"-"];
    return r.location == NSNotFound ? code : [code substringToIndex:r.location];
}

@interface Translator ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *cache;
@property (atomic) NSInteger engine;
@property (atomic) int googleFails;
@end

@implementation Translator

- (instancetype)init {
    if ((self = [super init])) {
        _cache = [NSMutableDictionary dictionary];
    }
    return self;
}

+ (BOOL)hasLatin:(NSString *)s {
    return [s rangeOfString:@"[A-Za-z]" options:NSRegularExpressionSearch].location != NSNotFound;
}

+ (BOOL)hasCJK:(NSString *)s {
    return [s rangeOfString:@"[\\x{3400}-\\x{9FFF}\\x{3040}-\\x{30FF}]"
                    options:NSRegularExpressionSearch].location != NSNotFound;
}

// Remove control characters that XML plists cannot contain.
+ (NSString *)sanitize:(NSString *)s {
    NSMutableString *r = [NSMutableString stringWithCapacity:s.length];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c >= 0x20 || c == '\n' || c == '\t') {
            [r appendFormat:@"%C", c];
        }
    }
    return r;
}

+ (NSArray<NSString *> *)splitLine:(NSString *)line max:(NSUInteger)max {
    NSMutableArray<NSString *> *pieces = [NSMutableArray array];
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSString *rest = line;
    while (rest.length > max) {
        NSRange r = [rest rangeOfString:@" " options:NSBackwardsSearch range:NSMakeRange(0, max)];
        NSUInteger cut = (r.location != NSNotFound && r.location > 0) ? r.location : max;
        [pieces addObject:[[rest substringToIndex:cut] stringByTrimmingCharactersInSet:ws]];
        rest = [[rest substringFromIndex:cut] stringByTrimmingCharactersInSet:ws];
    }
    [pieces addObject:rest];
    return pieces;
}

- (NSString *)currentEngineName { return TJEngineName(self.engine); }

- (void)resetEngines {
    self.engine = TJEngineMyMemory;
    self.googleFails = 0;
    self.quotaExceeded = NO;
}

// Moves to the next engine when `failed` is still the current one.
- (void)engineExhausted:(NSInteger)failed {
    NSString *next = nil;
    @synchronized (self) {
        if (self.engine != failed) return;
        self.engine = failed + 1;
        self.googleFails = 0;
        if (self.engine >= TJEngineCount) self.quotaExceeded = YES;
        else next = TJEngineName(self.engine);
    }
    void (^cb)(NSString *) = self.onEngineSwitch;
    if (next && cb) cb(next);
}

- (NSString *)callAPI:(NSString *)s from:(NSString *)from to:(NSString *)to {
    for (;;) {
        NSInteger e = self.engine;
        if (e >= TJEngineCount || self.cancelled) return s;
        NSString *r = (e == TJEngineMyMemory) ? [self callMyMemory:s from:from to:to]
                                              : [self callGoogle:s from:from to:to variant:(int)(e - TJEngineGoogle)];
        if (r) return r;
        [self engineExhausted:e];
    }
}

// Unofficial free Google endpoints. Returns nil when this engine is blocked / limited.
// variant 0: translate.googleapis.com (gtx)   variant 1: clients5.google.com (dict-chrome-ex)
- (NSString *)callGoogle:(NSString *)s from:(NSString *)from to:(NSString *)to variant:(int)variant {
    NSString *qs;
    qs = [NSString stringWithFormat:@"client=%@&sl=%@&tl=%@&q=%@%@",
          variant == 0 ? @"gtx" : @"dict-chrome-ex", TJGoogleLang(from), TJGoogleLang(to),
          [s stringByAddingPercentEncodingWithAllowedCharacters:
               [NSCharacterSet characterSetWithCharactersInString:
                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"]],
          variant == 0 ? @"&dt=t" : @""];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@?%@",
                                       variant == 0 ? @"https://translate.googleapis.com/translate_a/single"
                                                    : @"https://clients5.google.com/translate_a/t", qs]];
    if (!url) return s;

    for (int attempt = 1; attempt <= 3; attempt++) {
        [NSThread sleepForTimeInterval:0.25];
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block NSData *data = nil;
        __block NSInteger status = 0;
        __block NSError *err = nil;
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.timeoutInterval = 20;
        [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X)" forHTTPHeaderField:@"User-Agent"];
        [[[NSURLSession sharedSession] dataTaskWithRequest:req
            completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
                data = d; err = e;
                status = [r isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)r).statusCode : 0;
                dispatch_semaphore_signal(sem);
            }] resume];
        dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);

        if (status == 429 || status == 403 || status == 503) return nil;      // limited / blocked
        if (!err && data && status == 200) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSMutableString *out = [NSMutableString string];
            if ([json isKindOfClass:NSArray.class] && [(NSArray *)json count] > 0) {
                id first = ((NSArray *)json)[0];
                if ([first isKindOfClass:NSArray.class]) {           // gtx: [[["tr","orig",..],..],..]  or  [["tr","zh-CN"]]
                    for (id seg in (NSArray *)first) {
                        if ([seg isKindOfClass:NSArray.class] && [(NSArray *)seg count] > 0 &&
                            [((NSArray *)seg)[0] isKindOfClass:NSString.class]) [out appendString:((NSArray *)seg)[0]];
                        else if ([seg isKindOfClass:NSString.class]) { [out appendString:seg]; break; }
                    }
                } else if ([first isKindOfClass:NSString.class]) {   // ["tr"]
                    [out appendString:first];
                }
            } else if ([json isKindOfClass:NSDictionary.class]) {    // {"sentences":[{"trans":".."}]}
                for (id sen in ((NSDictionary *)json)[@"sentences"]) {
                    id t = [sen isKindOfClass:NSDictionary.class] ? ((NSDictionary *)sen)[@"trans"] : nil;
                    if ([t isKindOfClass:NSString.class]) [out appendString:t];
                }
            }
            if (out.length > 0) { self.googleFails = 0; return [Translator sanitize:out]; }
        }
        [NSThread sleepForTimeInterval:1.0 * attempt];
    }
    // three failures in a row on three requests = this engine is not usable
    if (++self.googleFails >= 3) return nil;
    return s;
}

- (NSString *)callMyMemory:(NSString *)s from:(NSString *)from to:(NSString *)to {
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://api.mymemory.translated.net/get"];
    c.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"q" value:s],
        [NSURLQueryItem queryItemWithName:@"langpair" value:[NSString stringWithFormat:@"%@|%@", from, to]]
    ];
    NSURL *url = c.URL;
    if (!url) return s;

    for (int attempt = 1; attempt <= 5; attempt++) {
        [NSThread sleepForTimeInterval:0.5];
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        __block NSData *data = nil;
        __block NSError *err = nil;
        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url
            completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
                data = d;
                err = e;
                dispatch_semaphore_signal(sem);
            }];
        [task resume];
        dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);

        if (!err && data) {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([json isKindOfClass:NSDictionary.class]) {
                id rd = ((NSDictionary *)json)[@"responseData"];
                id text = [rd isKindOfClass:NSDictionary.class] ? ((NSDictionary *)rd)[@"translatedText"] : nil;
                if ([text isKindOfClass:NSString.class] && [(NSString *)text length] > 0) {
                    NSString *up = [(NSString *)text uppercaseString];
                    for (NSString *m in TJErrorMarkers()) {
                        if ([up containsString:m]) {
                            if ([m isEqualToString:@"MYMEMORY WARNING"]) return nil;   // daily limit: next engine
                            return s;   // other API error text, keep original
                        }
                    }
                    return [Translator sanitize:(NSString *)text];
                }
            }
        }
        [NSThread sleepForTimeInterval:2.0 * attempt];   // back off and retry
    }
    return s;
}

- (NSString *)translate:(NSString *)text from:(NSString *)from to:(NSString *)to {
    if (!([Translator hasLatin:text] || [Translator hasCJK:text])) return text;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@", from, to, text];
    @synchronized (self) {
        NSString *hit = self.cache[key];
        if (hit) return hit;
    }
    if (self.cancelled || self.quotaExceeded) return text;

    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSString *piece in [Translator splitLine:line max:450]) {
            if ([[piece stringByTrimmingCharactersInSet:ws] length] == 0) {
                [parts addObject:piece];
            } else {
                [parts addObject:[self callAPI:piece from:from to:to]];
            }
        }
        NSString *joiner = [Translator hasLatin:[parts componentsJoinedByString:@""]] ? @" " : @"";
        [lines addObject:[parts componentsJoinedByString:joiner]];
    }
    NSString *result = [lines componentsJoinedByString:@"\n"];
    @synchronized (self) {
        self.cache[key] = result;
    }
    return result;
}

- (NSString *)translateText:(NSString *)zh toArabic:(BOOL)ar {
    NSString *en = [self translate:TJGlossaryApply(zh) from:@"zh-CN" to:@"en-GB"];
    if (!ar) return en;
    return [self translate:en from:@"en-GB" to:@"ar-SA"];
}

@end
