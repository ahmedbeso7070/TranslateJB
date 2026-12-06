#import "Scripts.h"

static NSError *TJScriptError(NSString *message) {
    return [NSError errorWithDomain:@"TranslateJB" code:2
                           userInfo:[NSDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey]];
}

// Decodes UTF-8 (or UTF-16 with a BOM). Returns nil when the text is in another encoding.
static NSString *TJDecode(NSData *data) {
    NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!s) s = [[NSString alloc] initWithData:data encoding:NSUTF16StringEncoding];
    return s;
}

// Removes what could break out of the quoting context the text is placed in.
// quote: '"', '\'' or 0 (a comment: only line breaks are removed).
static NSString *TJSafeFor(NSString *s, unichar quote) {
    NSMutableString *r = [NSMutableString stringWithCapacity:[s length]];
    for (NSUInteger i = 0; i < [s length]; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\n' || c == '\r') c = ' ';
        if (quote == '"' && (c == '"' || c == '`' || c == '\\' || c == '$')) continue;
        if (quote == '\'' && c == '\'') continue;
        [r appendFormat:@"%C", c];
    }
    return r;
}

// Translates one piece of text, keeping its leading and trailing whitespace.
static NSString *TJTranslatePiece(NSString *piece, unichar quote, Translator *t, BOOL ar) {
    if (![Translator hasCJK:piece]) return piece;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSUInteger a = 0, b = [piece length];
    while (a < b && [ws characterIsMember:[piece characterAtIndex:a]]) a++;
    while (b > a && [ws characterIsMember:[piece characterAtIndex:b - 1]]) b--;
    NSString *lead = [piece substringToIndex:a];
    NSString *core = [piece substringWithRange:NSMakeRange(a, b - a)];
    NSString *trail = [piece substringFromIndex:b];
    NSString *tr = [t translateText:core toArabic:ar];
    return [NSString stringWithFormat:@"%@%@%@", lead, TJSafeFor(tr, quote), trail];
}

// Text between quotes. Inside double quotes the variable references stay as they are
// and only the text around them is translated.
static NSString *TJTranslateQuoted(NSString *content, unichar quote, Translator *t, BOOL ar) {
    if (![Translator hasCJK:content]) return content;
    if (quote == '\'') return TJTranslatePiece(content, quote, t, ar);

    static NSRegularExpression *tokens = nil;
    @synchronized ([NSObject class]) {
        if (!tokens) {
            tokens = [NSRegularExpression
                regularExpressionWithPattern:@"\\$\\{[^}]*\\}|\\$\\([^)]*\\)|\\$[A-Za-z_][A-Za-z0-9_]*|\\$[0-9@#?*!$-]|\\\\."
                                     options:0 error:nil];
        }
    }
    NSMutableString *out = [NSMutableString string];
    NSUInteger pos = 0;
    NSArray *matches = [tokens matchesInString:content options:0 range:NSMakeRange(0, [content length])];
    for (NSUInteger i = 0; i < [matches count]; i++) {
        NSTextCheckingResult *m = [matches objectAtIndex:i];
        NSRange r = [m range];
        [out appendString:TJTranslatePiece([content substringWithRange:NSMakeRange(pos, r.location - pos)], quote, t, ar)];
        [out appendString:[content substringWithRange:r]];
        pos = r.location + r.length;
    }
    [out appendString:TJTranslatePiece([content substringFromIndex:pos], quote, t, ar)];
    return out;
}

// One line of a shell-style script. Comments and quoted strings are translated.
static NSString *TJScriptLine(NSString *line, Translator *t, BOOL ar) {
    if (![Translator hasCJK:line]) return line;
    NSString *cr = @"";
    if ([line hasSuffix:@"\r"]) {
        cr = @"\r";
        line = [line substringToIndex:[line length] - 1];
    }

    NSMutableString *out = [NSMutableString string];
    NSUInteger n = [line length], i = 0;
    while (i < n) {
        unichar c = [line characterAtIndex:i];
        if (c == '\\' && i + 1 < n) {                     // escaped character in code
            [out appendString:[line substringWithRange:NSMakeRange(i, 2)]];
            i += 2;
            continue;
        }
        if (c == '#' && (i == 0 || [[NSCharacterSet whitespaceCharacterSet]
                                    characterIsMember:[line characterAtIndex:i - 1]])) {
            NSString *rest = [line substringFromIndex:i + 1];
            if (i == 0 && [rest hasPrefix:@"!"]) {        // shebang
                [out appendFormat:@"#%@", rest];
            } else {
                [out appendFormat:@"#%@", TJTranslatePiece(rest, 0, t, ar)];
            }
            i = n;
            break;
        }
        if (c == '"' || c == '\'') {
            NSUInteger j = i + 1;
            BOOL found = NO;
            while (j < n) {
                unichar d = [line characterAtIndex:j];
                if (c == '"' && d == '\\' && j + 1 < n) { j += 2; continue; }
                if (d == c) { found = YES; break; }
                j++;
            }
            if (!found) {                                  // unbalanced: leave the rest alone
                [out appendString:[line substringFromIndex:i]];
                i = n;
                break;
            }
            NSString *content = [line substringWithRange:NSMakeRange(i + 1, j - i - 1)];
            [out appendFormat:@"%C%@%C", c, TJTranslateQuoted(content, c, t, ar), c];
            i = j + 1;
            continue;
        }
        [out appendFormat:@"%C", c];
        i++;
    }
    [out appendString:cr];
    return out;
}

@implementation Scripts

+ (NSData *)processScriptData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err {
    NSString *text = TJDecode(data);
    if (!text) {
        if (err) *err = TJScriptError(@"unsupported text encoding");
        return nil;
    }
    if (![Translator hasCJK:text]) return data;
    NSArray *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:[lines count]];
    for (NSUInteger i = 0; i < [lines count]; i++) {
        if (t.cancelled) return data;
        [out addObject:TJScriptLine([lines objectAtIndex:i], t, ar)];
    }
    return [[out componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
}

// Control file: "Name: ..." and "Description: ..." (with its indented continuation lines).
+ (NSData *)processControlData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err {
    NSString *text = TJDecode(data);
    if (!text) {
        if (err) *err = TJScriptError(@"unsupported text encoding");
        return nil;
    }
    if (![Translator hasCJK:text]) return data;
    NSArray *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:[lines count]];
    BOOL inDescription = NO;
    for (NSUInteger i = 0; i < [lines count]; i++) {
        NSString *line = [lines objectAtIndex:i];
        NSString *newLine = line;
        BOOL continuation = [line hasPrefix:@" "] || [line hasPrefix:@"\t"];
        if (!continuation) {
            inDescription = NO;
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location != NSNotFound) {
                NSString *field = [[line substringToIndex:colon.location] lowercaseString];
                if ([field isEqualToString:@"name"] || [field isEqualToString:@"description"]) {
                    inDescription = [field isEqualToString:@"description"];
                    NSString *head = [line substringToIndex:colon.location + 1];
                    NSString *value = [line substringFromIndex:colon.location + 1];
                    newLine = [head stringByAppendingString:TJTranslatePiece(value, 0, t, ar)];
                }
            }
        } else if (inDescription) {
            newLine = TJTranslatePiece(line, 0, t, ar);
        }
        [out addObject:newLine];
    }
    return [[out componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
}

+ (NSData *)processTextData:(NSData *)data translator:(Translator *)t toArabic:(BOOL)ar error:(NSError **)err {
    NSString *text = TJDecode(data);
    if (!text) {
        if (err) *err = TJScriptError(@"unsupported text encoding");
        return nil;
    }
    if (![Translator hasCJK:text]) return data;
    NSArray *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:[lines count]];
    for (NSUInteger i = 0; i < [lines count]; i++) {
        NSString *line = [lines objectAtIndex:i];
        NSString *cr = @"";
        if ([line hasSuffix:@"\r"]) { cr = @"\r"; line = [line substringToIndex:[line length] - 1]; }
        [out addObject:[TJTranslatePiece(line, 0, t, ar) stringByAppendingString:cr]];
    }
    return [[out componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
}

@end
