#include "tj_xz.h"

#include <stdlib.h>
#include "vendor/xz/xz.h"

// Dictionary cap: xz-embedded allocates the dictionary only as the stream needs it.
#define TJ_XZ_DICT_MAX (64u * 1024u * 1024u)

int tj_unxz(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen) {
    *out = NULL;
    *outlen = 0;
    if (!in || inlen == 0) return -1;

    xz_crc32_init();
    struct xz_dec *dec = xz_dec_init(XZ_DYNALLOC, TJ_XZ_DICT_MAX);
    if (!dec) return -1;

    size_t cap = inlen * 4 + 65536;
    unsigned char *buf = malloc(cap);
    if (!buf) { xz_dec_end(dec); return -1; }

    struct xz_buf b;
    b.in = in;
    b.in_pos = 0;
    b.in_size = inlen;
    b.out = buf;
    b.out_pos = 0;
    b.out_size = cap;

    int rc = -1;
    for (;;) {
        size_t before_in = b.in_pos, before_out = b.out_pos;
        enum xz_ret r = xz_dec_run(dec, &b);

        if (r == XZ_STREAM_END) { rc = 0; break; }

        if (b.out_pos == b.out_size) {          // output full: grow and continue
            size_t ncap = cap * 2;
            unsigned char *nb = realloc(buf, ncap);
            if (!nb) break;
            buf = nb;
            cap = ncap;
            b.out = buf;
            b.out_size = cap;
            continue;
        }
        // XZ_UNSUPPORTED_CHECK (e.g. CRC64, the xz default) is reported once and
        // decoding simply continues; we skip the check, see vendor/xz/xz_config.h.
        if (r == XZ_OK || r == XZ_UNSUPPORTED_CHECK) {
            if (b.in_pos == before_in && b.out_pos == before_out) break;   // no progress
            continue;
        }
        break;                                   // XZ_DATA_ERROR, XZ_BUF_ERROR, memory errors...
    }

    xz_dec_end(dec);
    if (rc != 0) { free(buf); return -1; }
    *out = buf;
    *outlen = b.out_pos;
    return 0;
}
