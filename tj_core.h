// Portable C core: .deb (ar + tar + gzip) container handling and
// Chinese-string patching for Mach-O / dylib files.
// No Objective-C here, so it can be tested on any Linux box with zlib.
#ifndef TJ_CORE_H
#define TJ_CORE_H

#include <stddef.h>

// ---------- ar (the .deb container) ----------
typedef struct {
    char name[32];          // e.g. "data.tar.gz"
    unsigned char *data;    // malloc'd
    size_t size;
} tj_ar_member;

typedef struct {
    tj_ar_member *members;
    size_t count;
} tj_ar;

int  tj_ar_parse(const unsigned char *buf, size_t len, tj_ar *out);  // copies data
int  tj_ar_write(const tj_ar *ar, unsigned char **out, size_t *outlen); // malloc'd
void tj_ar_free(tj_ar *ar);

// ---------- gzip ----------
int tj_gunzip(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen);
int tj_gzip(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen);

// ---------- tar ----------
typedef struct {
    char *name;                   // malloc'd
    char typeflag;                // '0' regular file, '5' dir, 'L'/'x'/'g' extension headers
    unsigned char header[512];    // original header block
    const unsigned char *data;    // points into the source buffer (not owned)
    size_t size;                  // original size
    unsigned char *newdata;       // if set, replaces the content (malloc'd, owned)
    size_t newsize;
} tj_tar_entry;

typedef struct {
    tj_tar_entry *items;
    size_t count;
} tj_tar;

// buf must stay alive while the tj_tar is used.
int  tj_tar_read(const unsigned char *buf, size_t len, tj_tar *out);
int  tj_tar_write(const tj_tar *t, unsigned char **out, size_t *outlen); // malloc'd
void tj_tar_free(tj_tar *t);

// ---------- Chinese strings in binaries ----------
// Translate callback: src is a NUL-terminated UTF-8 string containing CJK text.
// Write an English (UTF-8, no NUL) translation into dst (capacity cap) and return
// its byte length, or 0 to leave the string unchanged.
typedef int (*tj_translate_fn)(const char *src, char *dst, size_t cap, void *ctx);

// Patches strings in place (buffer size never changes). A translation is only
// applied when it fits in the original slot; the rest is padded with spaces.
// Handles NUL-terminated UTF-8 C strings and UTF-16LE CFString data.
// Returns the number of strings patched, or -1 on error. *seen gets the candidate count.
int tj_patch_cjk_strings(unsigned char *buf, size_t len,
                         tj_translate_fn fn, void *ctx, int *seen);

#endif
