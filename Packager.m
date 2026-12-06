#import "Packager.h"
#import "Processing.h"
#import "FileKind.h"
#import "Scripts.h"
#import "Glossary.h"
#import "tj_core.h"
#import "tj_xz.h"
#import "tj_lzma.h"
#import "tj_zip.h"
#import <string.h>

typedef struct {
    Translator *translator;
    void (^log)(NSString *line);
} TJPatchContext;

// Called by tj_patch_cjk_strings for each Chinese string found in a binary.
static int TJPatchCallback(const char *src, char *dst, size_t cap, void *vctx) {
    TJPatchContext *c = (TJPatchContext *)vctx;
    __block int result = 0;
    @autoreleasepool {
        NSString *zh = [NSString stringWithUTF8String:src];
        if (!zh) return 0;
        NSString *en = [c->translator translateText:zh toArabic:NO];
        en = [Translator sanitize:en ?: @""];
        // Translator returns the original text when the request fails.
        if (en.length == 0 || [en isEqualToString:zh]) return 0;
        if (strlen(en.UTF8String ?: "") >= cap) {          // too long: try abbreviations
            NSString *shorter = TJShortenToFit(en, cap - 1);
            if (shorter) en = shorter;
        }
        const char *u = en.UTF8String;
        size_t n = u ? strlen(u) : 0;
        if (n == 0 || n >= cap) {
            if (c->log) c->log([NSString stringWithFormat:@"    too long, kept: %@", zh]);
            return 0;
        }
        memcpy(dst, u, n);
        result = (int)n;
        if (c->log) c->log([NSString stringWithFormat:@"    %@  ->  %@", zh, en]);
    }
    return result;
}

static NSError *TJError(NSString *message) {
    return [NSError errorWithDomain:@"TranslateJB" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL TJIsMachO(NSData *d) {
    if (d.length < 4) return NO;
    const uint8_t *b = d.bytes;
    // little-endian 0xFEEDFACF / 0xFEEDFACE, big-endian fat 0xCAFEBABE / 0xCAFEBABF
    if (b[0] == 0xCF && b[1] == 0xFA && b[2] == 0xED && b[3] == 0xFE) return YES;
    if (b[0] == 0xCE && b[1] == 0xFA && b[2] == 0xED && b[3] == 0xFE) return YES;
    if (b[0] == 0xCA && b[1] == 0xFE && b[2] == 0xBA && b[3] == 0xBE) return YES;
    if (b[0] == 0xCA && b[1] == 0xFE && b[2] == 0xBA && b[3] == 0xBF) return YES;
    return NO;
}

// Patches Chinese strings in a copy of `data`. Returns nil only on hard failure.
static NSData *TJPatchBinary(NSData *data, Translator *t, void (^log)(NSString *), int *countOut) {
    NSMutableData *copy = [data mutableCopy];
    TJPatchContext ctx = { t, log };
    int seen = 0;
    int n = tj_patch_cjk_strings(copy.mutableBytes, copy.length, TJPatchCallback, &ctx, &seen);
    if (n < 0) return nil;
    if (log && seen > 0) {
        log([NSString stringWithFormat:@"    found %d Chinese strings: %d translated, %d kept (no translation or too long)",
             seen, n, seen - n]);
    }
    if (countOut) *countOut = n;
    return copy;
}

// Translates one file by what it is (content first, name second). Returns nil when
// nothing changed or the file type is not translatable.
static NSData *TJProcessFile(NSString *path, NSData *content, Translator *t, BOOL ar, void (^log)(NSString *)) {
    TJKind kind = TJDetectKind(path, content);
    NSError *err = nil;
    NSData *out = nil;
    switch (kind) {
        case TJKindPlist:   out = [Processing processPlistData:content translator:t toArabic:ar error:&err]; break;
        case TJKindStrings: out = [Processing processStringsData:content translator:t toArabic:ar error:&err]; break;
        case TJKindScript:  out = [Scripts processScriptData:content translator:t toArabic:ar error:&err]; break;
        case TJKindControl: out = [Scripts processControlData:content translator:t toArabic:ar error:&err]; break;
        case TJKindText:    out = [Scripts processTextData:content translator:t toArabic:ar error:&err]; break;
        case TJKindMachO: {
            if (log) log([NSString stringWithFormat:@"  binary: %@", path]);
            int n = 0;
            out = TJPatchBinary(content, t, log, &n);
            if (log && n > 0) log([NSString stringWithFormat:@"    strings translated: %d", n]);
            return n > 0 ? out : nil;
        }
        default: return nil;
    }
    if (!out) {
        if (log) log([NSString stringWithFormat:@"  [skip] %@: %@", path, err.localizedDescription ?: @"failed"]);
        return nil;
    }
    if ([out isEqualToData:content]) return nil;       // nothing to translate
    if (log) log([NSString stringWithFormat:@"  %@: %@", TJKindLabel(kind), path]);
    return out;
}

// control.tar.*: translates preinst/postinst/prerm/postrm and the control file,
// then stores the tar back (xz is rewritten as gzip, like data.tar.xz).
static void TJRewriteControlMember(tj_ar_member *m, Translator *t, BOOL ar, void (^log)(NSString *)) {
    unsigned char *raw = NULL, *newTar = NULL, *gz = NULL;
    size_t rawLen = 0, newLen = 0, gzLen = 0;
    tj_tar tar;
    memset(&tar, 0, sizeof tar);
    int loaded = 0;
    BOOL isGz = strcmp(m->name, "control.tar.gz") == 0;
    BOOL isXz = strcmp(m->name, "control.tar.xz") == 0;
    BOOL isLzma = strcmp(m->name, "control.tar.lzma") == 0;
    BOOL isPlain = strcmp(m->name, "control.tar") == 0;

    if (isGz) {
        if (tj_gunzip(m->data, m->size, &raw, &rawLen) != 0) goto done;
    } else if (isXz) {
        if (tj_unxz(m->data, m->size, &raw, &rawLen) != 0) goto done;
    } else if (isLzma) {
        if (tj_unlzma(m->data, m->size, &raw, &rawLen) != 0) goto done;
    } else if (isPlain) {
        raw = malloc(m->size ? m->size : 1);
        if (!raw) goto done;
        memcpy(raw, m->data, m->size);
        rawLen = m->size;
    } else {
        goto done;                                      // zstd / lzma: left untouched
    }
    if (tj_tar_read(raw, rawLen, &tar) != 0) goto done;
    loaded = 1;

    int changed = 0;
    for (size_t i = 0; i < tar.count; i++) {
        tj_tar_entry *e = &tar.items[i];
        if (e->typeflag != '0' || e->size == 0) continue;
        NSString *path = [NSString stringWithUTF8String:e->name] ?: @"";
        NSData *content = [NSData dataWithBytesNoCopy:(void *)e->data length:e->size freeWhenDone:NO];
        NSData *nc = TJProcessFile(path, content, t, ar, log);
        if (!nc.length) continue;
        e->newdata = malloc(nc.length);
        if (!e->newdata) goto done;
        memcpy(e->newdata, nc.bytes, nc.length);
        e->newsize = nc.length;
        changed++;
    }
    if (!changed) goto done;
    if (tj_tar_write(&tar, &newTar, &newLen) != 0) goto done;
    if (isPlain) {
        free(m->data);
        m->data = newTar;
        m->size = newLen;
        newTar = NULL;
    } else {
        if (tj_gzip(newTar, newLen, &gz, &gzLen) != 0) goto done;
        free(m->data);
        m->data = gz;
        m->size = gzLen;
        gz = NULL;
        if (isXz || isLzma) strcpy(m->name, "control.tar.gz");
    }

done:
    if (loaded) tj_tar_free(&tar);
    free(raw);
    free(newTar);
    free(gz);
}

@implementation Packager

+ (NSData *)translateDylib:(NSData *)dylib
                translator:(Translator *)t
                       log:(void (^)(NSString *))log
                     error:(NSError **)error {
    int n = 0;
    NSData *out = TJPatchBinary(dylib, t, log, &n);
    if (!out) {
        if (error) *error = TJError(@"could not patch the binary");
        return nil;
    }
    if (log) log([NSString stringWithFormat:@"  binary strings translated: %d", n]);
    return out;
}

+ (NSData *)translateDeb:(NSData *)deb
              translator:(Translator *)t
                toArabic:(BOOL)arabic
                     log:(void (^)(NSString *))log
                   error:(NSError **)error {
    const unsigned char *in = deb.bytes;
    size_t inLen = deb.length;

    tj_ar ar;
    if (tj_ar_parse(in, inLen, &ar) != 0) {
        if (error) *error = TJError(@"not a valid .deb file (ar archive)");
        return nil;
    }

    NSData *result = nil;
    unsigned char *tarBuf = NULL, *newTarGz = NULL, *newTar = NULL, *outBuf = NULL;
    size_t tarLen = 0, newTarGzLen = 0, newTarLen = 0, outLen = 0;
    tj_tar tar;
    memset(&tar, 0, sizeof tar);
    int tarLoaded = 0;

    // find data.tar.*
    tj_ar_member *dm = NULL;
    for (size_t i = 0; i < ar.count; i++) {
        if (strncmp(ar.members[i].name, "data.tar", 8) == 0) { dm = &ar.members[i]; break; }
    }
    if (!dm) { if (error) *error = TJError(@"no data.tar member in this .deb"); goto done; }

    BOOL gzipped = strcmp(dm->name, "data.tar.gz") == 0;
    BOOL xzInput = strcmp(dm->name, "data.tar.xz") == 0;
    BOOL lzmaInput = strcmp(dm->name, "data.tar.lzma") == 0;
    if (gzipped) {
        if (tj_gunzip(dm->data, dm->size, &tarBuf, &tarLen) != 0) {
            if (error) *error = TJError(@"could not decompress data.tar.gz");
            goto done;
        }
    } else if (xzInput) {
        if (tj_unxz(dm->data, dm->size, &tarBuf, &tarLen) != 0) {
            if (error) *error = TJError(@"could not decompress data.tar.xz");
            goto done;
        }
    } else if (lzmaInput) {
        if (tj_unlzma(dm->data, dm->size, &tarBuf, &tarLen) != 0) {
            if (error) *error = TJError(@"could not decompress data.tar.lzma");
            goto done;
        }
    } else if (strcmp(dm->name, "data.tar") == 0) {
        tarBuf = malloc(dm->size ? dm->size : 1);
        if (!tarBuf) goto done;
        memcpy(tarBuf, dm->data, dm->size);
        tarLen = dm->size;
    } else {
        if (error) *error = TJError([NSString stringWithFormat:
            @"%s is not supported yet (supported: data.tar.xz, data.tar.lzma, data.tar.gz, data.tar).", dm->name]);
        goto done;
    }

    if (tj_tar_read(tarBuf, tarLen, &tar) != 0) {
        if (error) *error = TJError(@"could not read the tar inside the .deb");
        goto done;
    }
    tarLoaded = 1;

    int changed = 0;
    for (size_t i = 0; i < tar.count; i++) {
        tj_tar_entry *e = &tar.items[i];
        if (e->typeflag != '0' || e->size == 0) continue;
        NSString *path = [NSString stringWithUTF8String:e->name] ?: @"";
        NSData *content = [NSData dataWithBytesNoCopy:(void *)e->data length:e->size freeWhenDone:NO];
        NSData *newContent = TJProcessFile(path, content, t, arabic, log);

        if (newContent && newContent.length) {
            e->newdata = malloc(newContent.length);
            if (!e->newdata) goto done;
            memcpy(e->newdata, newContent.bytes, newContent.length);
            e->newsize = newContent.length;
            changed++;
        }
    }
    if (log) log([NSString stringWithFormat:@"  files changed: %d", changed]);

    if (tj_tar_write(&tar, &newTar, &newTarLen) != 0) {
        if (error) *error = TJError(@"could not rebuild the tar");
        goto done;
    }
    // xz input is repacked as gzip: dpkg and package managers read data.tar.gz,
    // and the app has no xz encoder. control.tar.* is left untouched.
    if (gzipped || xzInput || lzmaInput) {
        if (tj_gzip(newTar, newTarLen, &newTarGz, &newTarGzLen) != 0) {
            if (error) *error = TJError(@"could not compress data.tar.gz");
            goto done;
        }
        free(dm->data);
        dm->data = newTarGz;
        dm->size = newTarGzLen;
        newTarGz = NULL;
        if (xzInput || lzmaInput) strcpy(dm->name, "data.tar.gz");   // name must match the content
    } else {
        free(dm->data);
        dm->data = malloc(newTarLen ? newTarLen : 1);
        if (!dm->data) goto done;
        memcpy(dm->data, newTar, newTarLen);
        dm->size = newTarLen;
    }

    for (size_t i = 0; i < ar.count; i++) {              // maintainer scripts + control file
        if (strncmp(ar.members[i].name, "control.tar", 11) == 0) {
            TJRewriteControlMember(&ar.members[i], t, arabic, log);
        }
    }

    if (tj_ar_write(&ar, &outBuf, &outLen) != 0) {
        if (error) *error = TJError(@"could not rebuild the .deb");
        goto done;
    }
    result = [NSData dataWithBytes:outBuf length:outLen];

done:
    if (tarLoaded) tj_tar_free(&tar);
    free(tarBuf);
    free(newTar);
    free(newTarGz);
    free(outBuf);
    tj_ar_free(&ar);
    return result;
}

+ (NSData *)translateIpa:(NSData *)ipa
             translator:(Translator *)t
               toArabic:(BOOL)arabic
                    log:(void (^)(NSString *))log
                  error:(NSError **)error {
    tj_zip z;
    if (tj_zip_read((const unsigned char *)ipa.bytes, ipa.length, &z) != 0) {
        if (error) *error = TJError(@"not a valid .ipa (zip) file");
        return nil;
    }

    int changed = 0;
    for (size_t i = 0; i < z.count; i++) {
        tj_zip_entry *e = &z.items[i];
        NSString *path = [NSString stringWithUTF8String:e->name] ?: @"";
        if (![path hasPrefix:@"Payload/"] || [path hasSuffix:@"/"]) continue;
        NSString *lower = path.lowercaseString;

        unsigned char *content = NULL;
        size_t clen = 0;
        if (tj_zip_content(e, &content, &clen) != 0) {
            if (log) log([NSString stringWithFormat:@"  [skip] could not read %@", path]);
            continue;
        }
        // NoCopy hands `content` to NSData, which frees it with free().
        NSData *cd = [NSData dataWithBytesNoCopy:content length:clen freeWhenDone:YES];
        NSData *newContent = nil;

        if ([lower hasSuffix:@".plist"] || [lower hasSuffix:@".strings"]) {
            NSError *err = nil;
            if ([lower hasSuffix:@".strings"]) {
                newContent = [Processing processStringsData:cd translator:t toArabic:arabic error:&err];
            } else {
                newContent = [Processing processPlistData:cd translator:t toArabic:arabic error:&err];
            }
            if (log) log(newContent ? [NSString stringWithFormat:@"  text: %@", path]
                                     : [NSString stringWithFormat:@"  [skip] %@: %@", path, err.localizedDescription]);
        } else if ([lower hasSuffix:@".dylib"] || TJIsMachO(cd)) {
            if (log) log([NSString stringWithFormat:@"  binary: %@", path]);
            newContent = [self translateDylib:cd translator:t log:log error:nil];
        }

        if (newContent.length) {
            e->newdata = malloc(newContent.length);
            if (!e->newdata) break;
            memcpy(e->newdata, newContent.bytes, newContent.length);
            e->newsize = newContent.length;
            changed++;
        }
    }
    if (log) log([NSString stringWithFormat:@"  files changed: %d", changed]);

    unsigned char *outBuf = NULL;
    size_t outLen = 0;
    NSData *result = nil;
    if (tj_zip_write(&z, &outBuf, &outLen) == 0) {
        result = [NSData dataWithBytes:outBuf length:outLen];
    } else if (error) {
        *error = TJError(@"could not rebuild the .ipa");
    }
    free(outBuf);
    tj_zip_free(&z);
    return result;
}

@end
