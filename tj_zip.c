#include "tj_zip.h"

#include <stdlib.h>
#include <string.h>
#include <zlib.h>

static uint16_t rd16(const unsigned char *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t rd32(const unsigned char *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static void wr16(unsigned char *p, uint16_t v) { p[0] = (unsigned char)v; p[1] = (unsigned char)(v >> 8); }
static void wr32(unsigned char *p, uint32_t v) {
    p[0] = (unsigned char)v; p[1] = (unsigned char)(v >> 8);
    p[2] = (unsigned char)(v >> 16); p[3] = (unsigned char)(v >> 24);
}

void tj_zip_free(tj_zip *z) {
    if (!z || !z->items) return;
    for (size_t i = 0; i < z->count; i++) {
        free(z->items[i].name);
        free(z->items[i].newdata);
    }
    free(z->items);
    z->items = NULL;
    z->count = 0;
}

int tj_zip_read(const unsigned char *buf, size_t len, tj_zip *z) {
    z->items = NULL;
    z->count = 0;
    if (len < 22) return -1;

    // End of central directory: search backwards (it may be followed by a comment).
    size_t eocd = (size_t)-1;
    size_t lowest = len > 22 + 65535 ? len - 22 - 65535 : 0;
    for (size_t i = len - 22 + 1; i-- > lowest;) {
        if (rd32(buf + i) == 0x06054b50u) { eocd = i; break; }
    }
    if (eocd == (size_t)-1) return -1;

    size_t count = rd16(buf + eocd + 10);
    size_t cdsize = rd32(buf + eocd + 12);
    size_t cdoff = rd32(buf + eocd + 16);
    if (cdoff > len || cdsize > len - cdoff) return -1;

    z->items = calloc(count ? count : 1, sizeof(tj_zip_entry));
    if (!z->items) return -1;

    size_t p = cdoff;
    for (size_t i = 0; i < count; i++) {
        if (p + 46 > len || rd32(buf + p) != 0x02014b50u) goto fail;
        const unsigned char *h = buf + p;
        tj_zip_entry *e = &z->items[z->count];
        e->madeby = rd16(h + 4);
        e->flags = rd16(h + 8) & 0x0800;
        e->method = rd16(h + 10);
        e->crc = rd32(h + 16);
        e->csize = rd32(h + 20);
        e->usize = rd32(h + 24);
        size_t nlen = rd16(h + 28), xlen = rd16(h + 30), clen = rd16(h + 32);
        e->extattr = rd32(h + 38);
        size_t lho = rd32(h + 42);
        if (p + 46 + nlen > len) goto fail;
        e->name = malloc(nlen + 1);
        if (!e->name) goto fail;
        memcpy(e->name, h + 46, nlen);
        e->name[nlen] = 0;
        z->count++;                       // count it now so tj_zip_free releases the name

        // Local header gives where the data starts (its name/extra lengths may differ).
        if (lho + 30 > len || rd32(buf + lho) != 0x04034b50u) goto fail;
        size_t lnlen = rd16(buf + lho + 26), lxlen = rd16(buf + lho + 28);
        size_t dataoff = lho + 30 + lnlen + lxlen;
        if (dataoff > len || e->csize > len - dataoff) goto fail;
        e->cdata = buf + dataoff;
        if (e->method != 0 && e->method != 8) goto fail;

        p += 46 + nlen + xlen + clen;
    }
    return 0;

fail:
    tj_zip_free(z);
    return -1;
}

int tj_zip_content(const tj_zip_entry *e, unsigned char **out, size_t *outlen) {
    *out = NULL;
    *outlen = 0;
    if (e->method == 0) {
        unsigned char *o = malloc(e->csize ? e->csize : 1);
        if (!o) return -1;
        memcpy(o, e->cdata, e->csize);
        *out = o;
        *outlen = e->csize;
        return 0;
    }
    z_stream s;
    memset(&s, 0, sizeof s);
    if (inflateInit2(&s, -MAX_WBITS) != Z_OK) return -1;
    unsigned char *o = malloc(e->usize ? e->usize : 1);
    if (!o) { inflateEnd(&s); return -1; }
    s.next_in = (Bytef *)e->cdata;
    s.avail_in = (uInt)e->csize;
    s.next_out = o;
    s.avail_out = (uInt)e->usize;
    int r = inflate(&s, Z_FINISH);
    size_t got = s.total_out;
    inflateEnd(&s);
    if (r != Z_STREAM_END || got != e->usize) { free(o); return -1; }
    *out = o;
    *outlen = got;
    return 0;
}

// Writes one entry's bytes (compressed with its method) into the output buffer.
static int put_entry_bytes(const tj_zip_entry *e, unsigned char **data, size_t *dlen,
                           uint16_t *method, uint32_t *crc, size_t *usize) {
    if (!e->newdata) {
        *data = (unsigned char *)e->cdata;     // unchanged: copy the original bytes
        *dlen = e->csize;
        *method = e->method;
        *crc = e->crc;
        *usize = e->usize;
        return 0;
    }
    *usize = e->newsize;
    *crc = (uint32_t)crc32(0L, e->newdata, (uInt)e->newsize);
    if (e->method == 0) {
        *data = e->newdata;
        *dlen = e->newsize;
        *method = 0;
        return 0;
    }
    // deflate raw (negative windowBits), as zip requires
    z_stream s;
    memset(&s, 0, sizeof s);
    if (deflateInit2(&s, Z_BEST_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK)
        return -1;
    size_t cap = deflateBound(&s, e->newsize) + 64;
    unsigned char *o = malloc(cap);
    if (!o) { deflateEnd(&s); return -1; }
    s.next_in = e->newdata;
    s.avail_in = (uInt)e->newsize;
    s.next_out = o;
    s.avail_out = (uInt)cap;
    int r = deflate(&s, Z_FINISH);
    size_t produced = s.total_out;
    deflateEnd(&s);
    if (r != Z_STREAM_END) { free(o); return -1; }
    *data = o;
    *dlen = produced;
    *method = 8;
    return 1;                                  // caller frees *data
}

int tj_zip_write(const tj_zip *z, unsigned char **out, size_t *outlen) {
    // Pass 1: decide the bytes of every entry and the total size.
    size_t n = z->count;
    unsigned char **datas = calloc(n ? n : 1, sizeof *datas);
    size_t *dlens = calloc(n ? n : 1, sizeof *dlens);
    uint16_t *methods = calloc(n ? n : 1, sizeof *methods);
    uint32_t *crcs = calloc(n ? n : 1, sizeof *crcs);
    size_t *usizes = calloc(n ? n : 1, sizeof *usizes);
    int *owned = calloc(n ? n : 1, sizeof *owned);
    if (!datas || !dlens || !methods || !crcs || !usizes || !owned) goto fail_alloc;

    size_t total = 0;
    for (size_t i = 0; i < n; i++) {
        const tj_zip_entry *e = &z->items[i];
        int rc = put_entry_bytes(e, &datas[i], &dlens[i], &methods[i], &crcs[i], &usizes[i]);
        if (rc < 0) goto fail;
        owned[i] = (rc == 1);
        size_t nlen = strlen(e->name);
        total += 30 + nlen + dlens[i];                 // local header + data
        total += 46 + nlen;                            // central directory entry
    }
    total += 22;                                       // end of central directory

    unsigned char *o = malloc(total);
    if (!o) goto fail;

    // Pass 2: local headers and data, remembering each offset.
    size_t *offs = calloc(n ? n : 1, sizeof *offs);
    if (!offs) { free(o); goto fail; }
    size_t p = 0;
    for (size_t i = 0; i < n; i++) {
        const tj_zip_entry *e = &z->items[i];
        size_t nlen = strlen(e->name);
        offs[i] = p;
        unsigned char *h = o + p;
        wr32(h, 0x04034b50u);
        wr16(h + 4, 20);                               // version needed
        wr16(h + 6, e->flags);
        wr16(h + 8, methods[i]);
        wr16(h + 10, 0);                               // time
        wr16(h + 12, 0x21);                            // date: 1980-01-01
        wr32(h + 14, crcs[i]);
        wr32(h + 18, (uint32_t)dlens[i]);
        wr32(h + 22, (uint32_t)usizes[i]);
        wr16(h + 26, (uint16_t)nlen);
        wr16(h + 28, 0);
        memcpy(h + 30, e->name, nlen);
        p += 30 + nlen;
        if (dlens[i]) memcpy(o + p, datas[i], dlens[i]);
        p += dlens[i];
    }

    // Pass 3: central directory, then the end record.
    size_t cdstart = p;
    for (size_t i = 0; i < n; i++) {
        const tj_zip_entry *e = &z->items[i];
        size_t nlen = strlen(e->name);
        unsigned char *h = o + p;
        wr32(h, 0x02014b50u);
        wr16(h + 4, e->madeby ? e->madeby : 20);
        wr16(h + 6, 20);
        wr16(h + 8, e->flags);
        wr16(h + 10, methods[i]);
        wr16(h + 12, 0);
        wr16(h + 14, 0x21);
        wr32(h + 16, crcs[i]);
        wr32(h + 20, (uint32_t)dlens[i]);
        wr32(h + 24, (uint32_t)usizes[i]);
        wr16(h + 28, (uint16_t)nlen);
        wr16(h + 30, 0);
        wr16(h + 32, 0);
        wr16(h + 34, 0);
        wr16(h + 36, 0);
        wr32(h + 38, e->extattr);
        wr32(h + 42, (uint32_t)offs[i]);
        memcpy(h + 46, e->name, nlen);
        p += 46 + nlen;
    }
    size_t cdsize = p - cdstart;
    unsigned char *end = o + p;
    wr32(end, 0x06054b50u);
    wr16(end + 4, 0);
    wr16(end + 6, 0);
    wr16(end + 8, (uint16_t)n);
    wr16(end + 10, (uint16_t)n);
    wr32(end + 12, (uint32_t)cdsize);
    wr32(end + 16, (uint32_t)cdstart);
    wr16(end + 20, 0);
    p += 22;

    for (size_t i = 0; i < n; i++) if (owned[i]) free(datas[i]);
    free(datas); free(dlens); free(methods); free(crcs); free(usizes); free(owned); free(offs);
    *out = o;
    *outlen = p;
    return 0;

fail:
    for (size_t i = 0; i < n; i++) if (owned[i]) free(datas[i]);
fail_alloc:
    free(datas); free(dlens); free(methods); free(crcs); free(usizes); free(owned);
    return -1;
}
