#import "FileKind.h"
#include <string.h>

BOOL TJDataIsMachO(NSData *d) {
    if ([d length] < 4) return NO;
    const unsigned char *b = [d bytes];
    // little-endian 0xFEEDFACF / 0xFEEDFACE, big-endian fat 0xCAFEBABE / 0xCAFEBABF
    if (b[0] == 0xCF && b[1] == 0xFA && b[2] == 0xED && b[3] == 0xFE) return YES;
    if (b[0] == 0xCE && b[1] == 0xFA && b[2] == 0xED && b[3] == 0xFE) return YES;
    if (b[0] == 0xCA && b[1] == 0xFE && b[2] == 0xBA && b[3] == 0xBE) return YES;
    if (b[0] == 0xCA && b[1] == 0xFE && b[2] == 0xBA && b[3] == 0xBF) return YES;
    return NO;
}

// True when the first bytes look like text (no NUL bytes).
static BOOL TJLooksLikeText(const unsigned char *b, NSUInteger n) {
    if (n == 0) return NO;
    NSUInteger lim = n < 512 ? n : 512;
    for (NSUInteger i = 0; i < lim; i++) {
        if (b[i] == 0) return NO;
    }
    return YES;
}

static BOOL TJStartsWith(const unsigned char *b, NSUInteger n, const char *prefix) {
    size_t l = strlen(prefix);
    return n >= l && memcmp(b, prefix, l) == 0;
}

TJKind TJDetectKind(NSString *name, NSData *data) {
    NSString *base = [[name lastPathComponent] lowercaseString];
    NSString *ext = [base pathExtension];
    const unsigned char *b = [data bytes];
    NSUInteger n = [data length];

    // 1. content signatures
    if (TJStartsWith(b, n, "!<arch>\n")) return TJKindDeb;
    if (n >= 4 && b[0] == 'P' && b[1] == 'K' && b[2] == 3 && b[3] == 4) {
        return [ext isEqualToString:@"ipa"] ? TJKindIpa : TJKindUnknown;
    }
    if (TJDataIsMachO(data)) return TJKindMachO;
    if (TJStartsWith(b, n, "bplist")) {
        return [ext isEqualToString:@"strings"] ? TJKindStrings : TJKindPlist;
    }

    BOOL text = TJLooksLikeText(b, n);
    if (!text) return TJKindUnknown;

    // 2. text files: shebang, extension, well-known names, plist XML
    if (TJStartsWith(b, n, "#!")) return TJKindScript;
    if ([ext isEqualToString:@"plist"]) return TJKindPlist;
    if ([ext isEqualToString:@"strings"]) return TJKindStrings;
    if ([ext isEqualToString:@"sh"] || [ext isEqualToString:@"bash"] ||
        [ext isEqualToString:@"zsh"] || [ext isEqualToString:@"command"]) return TJKindScript;
    if ([ext isEqualToString:@"txt"] || [ext isEqualToString:@"md"] ||
        [ext isEqualToString:@"text"]) return TJKindText;

    NSArray *scriptNames = @[@"preinst", @"postinst", @"prerm", @"postrm", @"extrainst_", @"triggers"];
    if ([scriptNames containsObject:base]) return TJKindScript;
    if ([base isEqualToString:@"control"] && TJStartsWith(b, n, "Package:")) return TJKindControl;

    if (TJStartsWith(b, n, "<?xml") || TJStartsWith(b, n, "<plist")) return TJKindPlist;
    return TJKindUnknown;
}

BOOL TJKindIsSupported(TJKind kind) {
    return kind != TJKindUnknown;
}

NSString *TJKindLabel(TJKind kind) {
    switch (kind) {
        case TJKindDeb:     return @"DEB";
        case TJKindIpa:     return @"IPA";
        case TJKindPlist:   return @"PLIST";
        case TJKindStrings: return @"STRINGS";
        case TJKindMachO:   return @"MACH-O";
        case TJKindScript:  return @"SCRIPT";
        case TJKindControl: return @"CONTROL";
        case TJKindText:    return @"TEXT";
        default:            return @"?";
    }
}

NSString *TJKindSymbol(TJKind kind) {
    switch (kind) {
        case TJKindDeb:     return @"shippingbox.fill";
        case TJKindIpa:     return @"square.stack.3d.up.fill";
        case TJKindPlist:   return @"list.bullet.rectangle.fill";
        case TJKindStrings: return @"character.book.closed.fill";
        case TJKindMachO:   return @"cpu.fill";
        case TJKindScript:  return @"terminal.fill";
        case TJKindControl: return @"info.circle.fill";
        case TJKindText:    return @"doc.plaintext.fill";
        default:            return @"questionmark.circle.fill";
    }
}
