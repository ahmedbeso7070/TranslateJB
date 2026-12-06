// Minimal zip (IPA) reader/writer. Supports stored and deflated entries, no zip64,
// no encryption. Entries that are not changed are copied as their original bytes.
#ifndef TJ_ZIP_H
#define TJ_ZIP_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    char *name;                       // malloc'd, e.g. "Payload/App.app/Info.plist"
    uint16_t method;                  // 0 stored, 8 deflate
    uint16_t flags;                   // only the UTF-8 name bit is kept
    uint32_t crc;
    uint32_t extattr;                 // external attributes, kept on write
    uint16_t madeby;                  // "version made by", kept on write
    const unsigned char *cdata;       // compressed bytes, point into the source buffer
    size_t csize;
    size_t usize;
    unsigned char *newdata;           // set when the content was replaced (malloc'd)
    size_t newsize;
} tj_zip_entry;

typedef struct {
    tj_zip_entry *items;
    size_t count;
} tj_zip;

// buf must stay alive while tj_zip is used.
int  tj_zip_read(const unsigned char *buf, size_t len, tj_zip *z);
// Decompresses the original content of one entry (malloc'd, caller frees).
int  tj_zip_content(const tj_zip_entry *e, unsigned char **out, size_t *outlen);
// Writes the archive. Entries with newdata are recompressed with their method.
int  tj_zip_write(const tj_zip *z, unsigned char **out, size_t *outlen);
void tj_zip_free(tj_zip *z);

#endif
