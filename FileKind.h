#import <Foundation/Foundation.h>

// What a file is, decided from its content first and its name second, so files
// without an extension (a "postrm" script, a Mach-O app binary called "Debs")
// are recognised too.
typedef NS_ENUM(NSInteger, TJKind) {
    TJKindUnknown = 0,
    TJKindDeb,        // ar archive
    TJKindIpa,        // zip named .ipa
    TJKindPlist,
    TJKindStrings,
    TJKindMachO,      // app binary, .dylib, framework binary
    TJKindScript,     // shell-style script: preinst, postinst, prerm, postrm, .sh ...
    TJKindControl,    // Debian control file
    TJKindText        // .txt / .md
};

// `data` needs at least the first 512 bytes (the whole file is fine).
TJKind TJDetectKind(NSString *name, NSData *data);

BOOL TJKindIsSupported(TJKind kind);
BOOL TJDataIsMachO(NSData *data);
NSString *TJKindLabel(TJKind kind);     // "DEB", "SCRIPT", ...
NSString *TJKindSymbol(TJKind kind);    // SF Symbol name for the UI
