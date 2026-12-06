#include "tj_core.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

// ======================================================================
// helpers
// ======================================================================

static unsigned long parse_oct(const unsigned char *p, size_t n) {
    unsigned long v = 0;
    size_t i = 0;
    while (i < n && p[i] == ' ') i++;
    for (; i < n && p[i] >= '0' && p[i] <= '7'; i++) v = v * 8 + (unsigned long)(p[i] - '0');
    return v;
}

static unsigned long parse_dec(const unsigned char *p, size_t n) {
    unsigned long v = 0;
    size_t i = 0;
    while (i < n && p[i] == ' ') i++;
    for (; i < n && p[i] >= '0' && p[i] <= '9'; i++) v = v * 10 + (unsigned long)(p[i] - '0');
    return v;
}

static char *field_str(const unsigned char *p, size_t n) {
    size_t l = 0;
    while (l < n && p[l]) l++;
    char *s = malloc(l + 1);
    if (!s) return NULL;
    memcpy(s, p, l);
    s[l] = 0;
    return s;
}

static int is_zero_block(const unsigned char *h) {
    for (int i = 0; i < 512; i++) if (h[i]) return 0;
    return 1;
}

// ======================================================================
// ar
// ======================================================================

int tj_ar_parse(const unsigned char *buf, size_t len, tj_ar *out) {
    out->members = NULL;
    out->count = 0;
    if (len < 8 || memcmp(buf, "!<arch>\n", 8) != 0) return -1;

    size_t cap = 8, pos = 8;
    out->members = malloc(cap * sizeof(tj_ar_member));
    if (!out->members) return -1;

    while (pos + 60 <= len) {
        const unsigned char *h = buf + pos;
        if (h[58] != '`' || h[59] != '\n') goto fail;
        size_t size = (size_t)parse_dec(h + 48, 10);
        if (pos + 60 + size > len) goto fail;

        if (out->count == cap) {
            cap *= 2;
            tj_ar_member *m = realloc(out->members, cap * sizeof(tj_ar_member));
            if (!m) goto fail;
            out->members = m;
        }
        tj_ar_member *m = &out->members[out->count];
        // name: 16 bytes, space padded, optional trailing '/'
        size_t nl = 16;
        while (nl > 0 && h[nl - 1] == ' ') nl--;
        if (nl > 0 && h[nl - 1] == '/') nl--;
        if (nl >= sizeof(m->name)) goto fail;
        memcpy(m->name, h, nl);
        m->name[nl] = 0;

        m->size = size;
        m->data = malloc(size ? size : 1);
        if (!m->data) goto fail;
        memcpy(m->data, buf + pos + 60, size);
        out->count++;

        pos += 60 + size + (size & 1);
    }
    return 0;

fail:
    tj_ar_free(out);
    return -1;
}

void tj_ar_free(tj_ar *ar) {
    if (!ar || !ar->members) return;
    for (size_t i = 0; i < ar->count; i++) free(ar->members[i].data);
    free(ar->members);
    ar->members = NULL;
    ar->count = 0;
}

int tj_ar_write(const tj_ar *ar, unsigned char **out, size_t *outlen) {
    size_t total = 8;
    for (size_t i = 0; i < ar->count; i++) {
        total += 60 + ar->members[i].size + (ar->members[i].size & 1);
    }
    unsigned char *o = malloc(total);
    if (!o) return -1;
    memcpy(o, "!<arch>\n", 8);
    size_t p = 8;
    for (size_t i = 0; i < ar->count; i++) {
        const tj_ar_member *m = &ar->members[i];
        char hdr[128];
        // deb members: no trailing slash, mtime/uid/gid 0, mode 100644
        snprintf(hdr, sizeof hdr, "%-16s%-12lu%-6lu%-6lu%-8lo%-10lu`\n",
                 m->name, 0UL, 0UL, 0UL, 0100644UL, (unsigned long)m->size);
        memcpy(o + p, hdr, 60);
        p += 60;
        if (m->size) memcpy(o + p, m->data, m->size);
        p += m->size;
        if (m->size & 1) o[p++] = '\n';
    }
    *out = o;
    *outlen = total;
    return 0;
}

// ======================================================================
// gzip
// ======================================================================

int tj_gunzip(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen) {
    z_stream s;
    memset(&s, 0, sizeof s);
    if (inflateInit2(&s, 15 + 16) != Z_OK) return -1;

    size_t cap = inlen * 4 + 4096;
    unsigned char *o = malloc(cap);
    if (!o) { inflateEnd(&s); return -1; }
    s.next_in = (Bytef *)in;
    s.avail_in = (uInt)inlen;

    for (;;) {
        if (s.total_out == cap) {
            cap *= 2;
            unsigned char *n = realloc(o, cap);
            if (!n) { free(o); inflateEnd(&s); return -1; }
            o = n;
        }
        s.next_out = o + s.total_out;
        s.avail_out = (uInt)(cap - s.total_out);
        int r = inflate(&s, Z_NO_FLUSH);
        if (r == Z_STREAM_END) break;
        if (r != Z_OK) { free(o); inflateEnd(&s); return -1; }
    }
    *outlen = s.total_out;
    *out = o;
    inflateEnd(&s);
    return 0;
}

int tj_gzip(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen) {
    z_stream s;
    memset(&s, 0, sizeof s);
    if (deflateInit2(&s, Z_BEST_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY) != Z_OK)
        return -1;

    size_t cap = inlen + inlen / 100 + 1024;
    unsigned char *o = malloc(cap);
    if (!o) { deflateEnd(&s); return -1; }
    s.next_in = (Bytef *)in;
    s.avail_in = (uInt)inlen;

    for (;;) {
        if (s.total_out == cap) {
            cap *= 2;
            unsigned char *n = realloc(o, cap);
            if (!n) { free(o); deflateEnd(&s); return -1; }
            o = n;
        }
        s.next_out = o + s.total_out;
        s.avail_out = (uInt)(cap - s.total_out);
        int r = deflate(&s, Z_FINISH);
        if (r == Z_STREAM_END) break;
        if (r != Z_OK && r != Z_BUF_ERROR) { free(o); deflateEnd(&s); return -1; }
    }
    *outlen = s.total_out;
    *out = o;
    deflateEnd(&s);
    return 0;
}

// ======================================================================
// tar
// ======================================================================

// Extracts the path= record from a pax extended header (if any).
static char *pax_path(const unsigned char *data, size_t size) {
    size_t p = 0;
    while (p < size) {
        size_t start = p;
        size_t reclen = 0;
        while (p < size && data[p] >= '0' && data[p] <= '9') {
            reclen = reclen * 10 + (data[p] - '0');
            p++;
        }
        if (reclen == 0 || start + reclen > size || p >= size || data[p] != ' ') return NULL;
        size_t kstart = p + 1;
        size_t end = start + reclen;             // record ends after '\n'
        size_t eq = kstart;
        while (eq < end && data[eq] != '=') eq++;
        if (eq < end && eq - kstart == 4 && memcmp(data + kstart, "path", 4) == 0) {
            size_t vstart = eq + 1;
            size_t vend = end;
            if (vend > vstart && data[vend - 1] == '\n') vend--;
            char *v = malloc(vend - vstart + 1);
            if (!v) return NULL;
            memcpy(v, data + vstart, vend - vstart);
            v[vend - vstart] = 0;
            return v;
        }
        p = end;
    }
    return NULL;
}

int tj_tar_read(const unsigned char *buf, size_t len, tj_tar *out) {
    out->items = NULL;
    out->count = 0;
    size_t cap = 128, pos = 0;
    out->items = malloc(cap * sizeof(tj_tar_entry));
    if (!out->items) return -1;
    char *pending = NULL;   // name from a GNU 'L' or pax 'x' header

    while (pos + 512 <= len) {
        const unsigned char *h = buf + pos;
        if (is_zero_block(h)) break;

        size_t size = (size_t)parse_oct(h + 124, 12);
        char type = (char)h[156];
        if (type == 0) type = '0';
        if (size > len || pos + 512 + size > len) goto fail;
        const unsigned char *data = buf + pos + 512;
        size_t padded = (size + 511) / 512 * 512;

        char *name = NULL;
        int is_ext = (type == 'L' || type == 'x' || type == 'g');
        if (is_ext) {
            name = field_str(h, 100);
        } else if (pending) {
            name = pending;
            pending = NULL;
        } else if (memcmp(h + 257, "ustar", 5) == 0 && h[345] != 0) {
            char *pre = field_str(h + 345, 155);
            char *nm = field_str(h, 100);
            if (!pre || !nm) { free(pre); free(nm); goto fail; }
            name = malloc(strlen(pre) + strlen(nm) + 2);
            if (!name) { free(pre); free(nm); goto fail; }
            sprintf(name, "%s/%s", pre, nm);
            free(pre);
            free(nm);
        } else {
            name = field_str(h, 100);
        }
        if (!name) goto fail;

        if (type == 'L') {
            free(pending);
            pending = field_str(data, size);
            if (!pending) { free(name); goto fail; }
        } else if (type == 'x') {
            char *pp = pax_path(data, size);
            if (pp) { free(pending); pending = pp; }
        }

        if (out->count == cap) {
            cap *= 2;
            tj_tar_entry *n = realloc(out->items, cap * sizeof(tj_tar_entry));
            if (!n) { free(name); goto fail; }
            out->items = n;
        }
        tj_tar_entry *e = &out->items[out->count++];
        e->name = name;
        e->typeflag = type;
        memcpy(e->header, h, 512);
        e->data = data;
        e->size = size;
        e->newdata = NULL;
        e->newsize = 0;

        pos += 512 + padded;
    }
    free(pending);
    return 0;

fail:
    free(pending);
    tj_tar_free(out);
    return -1;
}

void tj_tar_free(tj_tar *t) {
    if (!t || !t->items) return;
    for (size_t i = 0; i < t->count; i++) {
        free(t->items[i].name);
        free(t->items[i].newdata);
    }
    free(t->items);
    t->items = NULL;
    t->count = 0;
}

static void tar_set_size_and_checksum(unsigned char *h, size_t size) {
    char b[32];
    snprintf(b, sizeof b, "%011lo", (unsigned long)size);
    memcpy(h + 124, b, 11);
    h[135] = 0;
    memset(h + 148, ' ', 8);
    unsigned long sum = 0;
    for (int i = 0; i < 512; i++) sum += h[i];
    snprintf(b, sizeof b, "%06lo", sum);
    memcpy(h + 148, b, 6);
    h[154] = 0;
    h[155] = ' ';
}

int tj_tar_write(const tj_tar *t, unsigned char **out, size_t *outlen) {
    size_t total = 1024;   // end-of-archive marker
    for (size_t i = 0; i < t->count; i++) {
        const tj_tar_entry *e = &t->items[i];
        size_t sz = e->newdata ? e->newsize : e->size;
        total += 512 + (sz + 511) / 512 * 512;
    }
    unsigned char *o = calloc(1, total);
    if (!o) return -1;
    size_t p = 0;
    for (size_t i = 0; i < t->count; i++) {
        const tj_tar_entry *e = &t->items[i];
        unsigned char h[512];
        memcpy(h, e->header, 512);
        size_t sz = e->newdata ? e->newsize : e->size;
        const unsigned char *d = e->newdata ? e->newdata : e->data;
        if (e->newdata) tar_set_size_and_checksum(h, sz);
        memcpy(o + p, h, 512);
        p += 512;
        if (sz) memcpy(o + p, d, sz);
        p += (sz + 511) / 512 * 512;
    }
    *out = o;
    *outlen = total;
    return 0;
}

// ======================================================================
// UTF-8 / UTF-16 helpers
// ======================================================================

static int is_cjk_cp(unsigned long c) {
    return (c >= 0x3000 && c <= 0x303F)     // CJK punctuation
        || (c >= 0x3040 && c <= 0x30FF)     // kana
        || (c >= 0x3400 && c <= 0x9FFF)     // ideographs
        || (c >= 0xF900 && c <= 0xFAFF)
        || (c >= 0xFF00 && c <= 0xFFEF);    // fullwidth forms
}

static int next_cp(const unsigned char *s, size_t n, size_t *i, unsigned long *cp) {
    size_t k = *i;
    unsigned char c = s[k];
    int extra;
    unsigned long v;
    if (c < 0x80)                 { v = c; extra = 0; }
    else if ((c & 0xE0) == 0xC0)  { if (c < 0xC2) return 0; v = c & 0x1F; extra = 1; }
    else if ((c & 0xF0) == 0xE0)  { v = c & 0x0F; extra = 2; }
    else if ((c & 0xF8) == 0xF0)  { if (c > 0xF4) return 0; v = c & 0x07; extra = 3; }
    else return 0;
    if (k + (size_t)extra >= n) return 0;
    for (int j = 1; j <= extra; j++) {
        unsigned char cc = s[k + j];
        if ((cc & 0xC0) != 0x80) return 0;
        v = (v << 6) | (cc & 0x3F);
    }
    *cp = v;
    *i = k + extra + 1;
    return 1;
}

static int encode_utf8(unsigned long cp, char *o) {
    if (cp < 0x80) { o[0] = (char)cp; return 1; }
    if (cp < 0x800) { o[0] = (char)(0xC0 | (cp >> 6)); o[1] = (char)(0x80 | (cp & 0x3F)); return 2; }
    if (cp < 0x10000) {
        o[0] = (char)(0xE0 | (cp >> 12));
        o[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        o[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    o[0] = (char)(0xF0 | (cp >> 18));
    o[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    o[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    o[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

// A candidate string must look like real UI text, not random binary bytes:
// only printable ASCII / whitespace / CJK, at least 2 CJK characters, and CJK
// making up at least half of the characters. Returns 1 if it qualifies.
static int text_char_ok(unsigned long cp) {
    if (cp == 9 || cp == 10 || cp == 13) return 1;
    if (cp >= 0x20 && cp <= 0x7E) return 1;
    return is_cjk_cp(cp);
}

static int qualifies(int cjk, int total) {
    return cjk >= 2 && cjk * 2 >= total;
}

// Valid UTF-8 and text-like; *ok_cjk = qualifies as UI text.
static int utf8_scan(const unsigned char *s, size_t n, int *ok_cjk) {
    size_t i = 0;
    int cjk = 0, total = 0;
    *ok_cjk = 0;
    while (i < n) {
        unsigned long cp;
        if (!next_cp(s, n, &i, &cp)) return 0;
        if (!text_char_ok(cp)) return 0;
        if (cp == 9 || cp == 10 || cp == 13 || cp == 32) { total++; continue; }
        total++;
        if (is_cjk_cp(cp)) cjk++;
    }
    *ok_cjk = qualifies(cjk, total);
    return 1;
}

// ======================================================================
// string patching
// ======================================================================

static int patch_utf8_segment(unsigned char *p, size_t n, tj_translate_fn fn, void *ctx) {
    char *src = malloc(n + 1);
    if (!src) return 0;
    memcpy(src, p, n);
    src[n] = 0;
    char dst[4096];
    int r = fn(src, dst, sizeof dst, ctx);
    free(src);
    if (r <= 0 || (size_t)r > n || (size_t)r >= sizeof dst) return 0;
    if (memchr(dst, 0, (size_t)r)) return 0;
    memcpy(p, dst, (size_t)r);
    memset(p + r, ' ', n - (size_t)r);
    return 1;
}

static int patch_utf16_segment(unsigned char *p, size_t units, tj_translate_fn fn, void *ctx) {
    // source: UTF-16 units -> UTF-8 (surrogates were already rejected)
    char *src = malloc(units * 4 + 1);
    if (!src) return 0;
    size_t k = 0;
    for (size_t i = 0; i < units; i++) {
        unsigned long u = (unsigned long)p[2 * i] | ((unsigned long)p[2 * i + 1] << 8);
        k += (size_t)encode_utf8(u, src + k);
    }
    src[k] = 0;
    char dst[4096];
    int r = fn(src, dst, sizeof dst, ctx);
    free(src);
    if (r <= 0 || (size_t)r >= sizeof dst) return 0;

    // translation: UTF-8 -> UTF-16 units
    uint16_t *u16 = malloc((size_t)r * 2 + 2);
    if (!u16) return 0;
    size_t m = 0, i = 0;
    while (i < (size_t)r) {
        unsigned long cp;
        if (!next_cp((const unsigned char *)dst, (size_t)r, &i, &cp)) { free(u16); return 0; }
        if (cp > 0xFFFF) {
            cp -= 0x10000;
            u16[m++] = (uint16_t)(0xD800 + (cp >> 10));
            u16[m++] = (uint16_t)(0xDC00 + (cp & 0x3FF));
        } else {
            u16[m++] = (uint16_t)cp;
        }
    }
    if (m > units) { free(u16); return 0; }
    for (size_t j = 0; j < m; j++) {
        p[2 * j] = (unsigned char)(u16[j] & 0xFF);
        p[2 * j + 1] = (unsigned char)(u16[j] >> 8);
    }
    for (size_t j = m; j < units; j++) {
        p[2 * j] = 0x20;
        p[2 * j + 1] = 0;
    }
    free(u16);
    return 1;
}

// Whole-buffer heuristic scan. Only used for data that is not a Mach-O file: on a
// real binary it matches random code/data bytes and corrupts them.
static int patch_raw(unsigned char *buf, size_t len,
                     tj_translate_fn fn, void *ctx, int *seen) {
    int patched = 0, found = 0;
    if (seen) *seen = 0;
    if (!buf || !fn) return -1;

    // Pass 1: NUL-terminated UTF-8 strings.
    size_t i = 0;
    while (i < len) {
        size_t start = i;
        while (i < len && buf[i] != 0) i++;
        if (i >= len) break;          // unterminated tail
        size_t end = i;
        i++;                          // skip the NUL
        if (end - start < 6) continue;
        int ok = 0;
        if (!utf8_scan(buf + start, end - start, &ok) || !ok) continue;
        found++;
        patched += patch_utf8_segment(buf + start, end - start, fn, ctx);
    }

    // Pass 2: NUL-terminated UTF-16LE strings at even offsets.
    // A real string starts at the start of the data or right after a NUL
    // terminator (its previous unit has a zero high byte), and we never look
    // inside a run we already examined.
    for (size_t p = 0; p + 1 < len; p += 2) {
        if (p >= 2 && buf[p - 1] != 0) continue;
        size_t j = p, units = 0;
        int cjk = 0, total = 0, ok = 1, real_units = 0;
        while (j + 1 < len) {
            unsigned long u = (unsigned long)buf[j] | ((unsigned long)buf[j + 1] << 8);
            if (u == 0) break;
            if (!text_char_ok(u)) { ok = 0; break; }
            if (is_cjk_cp(u)) cjk++;
            // two printable ASCII bytes in one unit is ASCII text read at the
            // wrong offset, not a real UTF-16 character
            if (!((u & 0xFF) >= 0x20 && (u & 0xFF) <= 0x7E && (u >> 8) >= 0x20 && (u >> 8) <= 0x7E))
                real_units++;
            total++;
            units++;
            j += 2;
        }
        if (!ok || units == 0 || j + 1 >= len) continue;   // invalid, or no terminator
        if (!qualifies(cjk, total) || real_units == 0) { p = j; continue; }
        found++;
        if (patch_utf16_segment(buf + p, units, fn, ctx)) patched++;
        p = j;   // never revisit the inside of this run
    }

    if (seen) *seen = found;
    return patched;
}

// ======================================================================
// Mach-O aware patching: only the string sections are touched
// ======================================================================

typedef struct { size_t off, len; int utf16; } tj_range;

static uint32_t rd32le(const unsigned char *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static uint64_t rd64le(const unsigned char *p) {
    return (uint64_t)rd32le(p) | ((uint64_t)rd32le(p + 4) << 32);
}
static uint32_t rd32be(const unsigned char *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static int add_range(tj_range **r, size_t *n, size_t *cap, size_t off, size_t len, int utf16) {
    if (*n == *cap) {
        size_t nc = *cap ? *cap * 2 : 8;
        tj_range *nr = realloc(*r, nc * sizeof **r);
        if (!nr) return -1;
        *r = nr;
        *cap = nc;
    }
    (*r)[*n].off = off;
    (*r)[*n].len = len;
    (*r)[*n].utf16 = utf16;
    (*n)++;
    return 0;
}

// One 64-bit little-endian Mach-O image at buf[base .. base+slen).
static void collect_thin(const unsigned char *buf, size_t len, size_t base, size_t slen,
                         tj_range **r, size_t *n, size_t *cap) {
    if (slen < 32 || base > len || slen > len - base) return;
    const unsigned char *h = buf + base;
    if (rd32le(h) != 0xFEEDFACFu) return;
    uint32_t ncmds = rd32le(h + 16), sizeofcmds = rd32le(h + 20);
    if (sizeofcmds > slen - 32) return;
    size_t p = 32;
    for (uint32_t i = 0; i < ncmds; i++) {
        if (p + 8 > slen) break;
        uint32_t cmd = rd32le(h + p), cs = rd32le(h + p + 4);
        if (cs < 8 || cs > slen - p) break;
        if (cmd == 0x19 && cs >= 72) {                    // LC_SEGMENT_64
            uint32_t nsects = rd32le(h + p + 64);
            size_t sec = p + 72;
            for (uint32_t s = 0; s < nsects; s++, sec += 80) {
                if (sec + 80 > p + cs) break;
                const unsigned char *sh = h + sec;
                int is8 = memcmp(sh, "__cstring\0", 10) == 0;
                int is16 = memcmp(sh, "__ustring\0", 10) == 0;
                if (!(is8 || is16) || memcmp(sh + 16, "__TEXT\0", 7) != 0) continue;
                uint64_t size = rd64le(sh + 40);
                uint32_t off = rd32le(sh + 48);
                if (size == 0 || (uint64_t)off + size > slen) continue;
                if (add_range(r, n, cap, base + off, (size_t)size, is16) != 0) return;
            }
        }
        p += cs;
    }
}

// Inside a string section every valid, non-control code point is allowed
// (emoji, symbols, Latin-1 ...), unlike the heuristic scan of raw data.
static int sec_cp_ok(unsigned long cp) {
    if (cp == 9 || cp == 10 || cp == 13) return 1;
    if (cp < 0x20 || cp == 0x7F) return 0;
    if (cp >= 0x80 && cp < 0xA0) return 0;
    if (cp >= 0xD800 && cp <= 0xDFFF) return 0;
    return cp <= 0x10FFFF;
}

static int patch_section_utf8(unsigned char *buf, size_t off, size_t len,
                              tj_translate_fn fn, void *ctx, int *found) {
    int patched = 0;
    size_t i = off, end = off + len;
    while (i < end) {
        size_t start = i;
        while (i < end && buf[i] != 0) i++;
        if (i >= end) break;                    // no terminator inside the section
        size_t send = i;
        i++;
        if (send - start < 3) continue;
        size_t k = 0;
        int ok = 1, cjk = 0;
        while (k < send - start) {
            unsigned long cp;
            if (!next_cp(buf + start, send - start, &k, &cp) || !sec_cp_ok(cp)) { ok = 0; break; }
            if (is_cjk_cp(cp)) cjk++;
        }
        if (!ok || cjk < 1) continue;
        (*found)++;
        patched += patch_utf8_segment(buf + start, send - start, fn, ctx);
    }
    return patched;
}

static int patch_section_utf16(unsigned char *buf, size_t off, size_t len,
                               tj_translate_fn fn, void *ctx, int *found) {
    int patched = 0;
    size_t end = off + (len & ~(size_t)1);
    size_t p = off;
    while (p + 1 < end) {
        size_t j = p;
        int ok = 1, cjk = 0;
        while (j + 1 < end) {
            unsigned long u = (unsigned long)buf[j] | ((unsigned long)buf[j + 1] << 8);
            if (u == 0) break;
            if (!sec_cp_ok(u)) ok = 0;
            if (is_cjk_cp(u)) cjk++;
            j += 2;
        }
        if (j + 1 >= end) break;                // no terminator inside the section
        size_t units = (j - p) / 2;
        if (ok && units > 0 && cjk >= 1) {
            (*found)++;
            patched += patch_utf16_segment(buf + p, units, fn, ctx);
        }
        p = j + 2;
    }
    return patched;
}

int tj_patch_cjk_strings(unsigned char *buf, size_t len,
                         tj_translate_fn fn, void *ctx, int *seen) {
    if (seen) *seen = 0;
    if (!buf || !fn) return -1;

    int macho = 0;
    tj_range *rg = NULL;
    size_t n = 0, cap = 0;
    if (len >= 8) {
        if (rd32le(buf) == 0xFEEDFACFu) {
            macho = 1;
            collect_thin(buf, len, 0, len, &rg, &n, &cap);
        } else if (rd32le(buf) == 0xFEEDFACEu) {
            macho = 1;                          // 32-bit image: not supported, leave untouched
        } else if (buf[0] == 0xCA && buf[1] == 0xFE && buf[2] == 0xBA && buf[3] == 0xBE) {
            macho = 1;
            uint32_t nfat = rd32be(buf + 4);
            if (nfat > 0 && nfat < 32 && 8 + (size_t)nfat * 20 <= len) {
                for (uint32_t i = 0; i < nfat; i++) {
                    const unsigned char *fa = buf + 8 + (size_t)i * 20;
                    collect_thin(buf, len, rd32be(fa + 8), rd32be(fa + 12), &rg, &n, &cap);
                }
            }
        }
    }
    if (!macho) return patch_raw(buf, len, fn, ctx, seen);

    int patched = 0, found = 0;
    for (size_t i = 0; i < n; i++) {
        patched += rg[i].utf16
            ? patch_section_utf16(buf, rg[i].off, rg[i].len, fn, ctx, &found)
            : patch_section_utf8(buf, rg[i].off, rg[i].len, fn, ctx, &found);
    }
    free(rg);
    if (seen) *seen = found;
    return patched;
}
