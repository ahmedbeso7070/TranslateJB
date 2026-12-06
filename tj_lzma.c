#include "tj_lzma.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define PROB_BITS 11
#define PROB_INIT (1u << (PROB_BITS - 1))
#define MOVE_BITS 5
#define TOP (1u << 24)
#define MAX_OUT ((uint64_t)1 << 31)          // sanity cap: 2 GiB

typedef uint16_t prob_t;

typedef struct {
    const unsigned char *in;
    size_t inlen, inpos;
    uint32_t range, code;
    int err;
    unsigned char *out;
    size_t cap, pos;
} dec_t;

static void rc_norm(dec_t *d) {
    if (d->range < TOP) {
        unsigned b = 0;
        if (d->inpos < d->inlen) b = d->in[d->inpos++]; else d->err = 1;
        d->range <<= 8;
        d->code = (d->code << 8) | b;
    }
}

static unsigned rc_bit(dec_t *d, prob_t *p) {
    rc_norm(d);
    uint32_t bound = (d->range >> PROB_BITS) * *p;
    if (d->code < bound) {
        d->range = bound;
        *p += ((1u << PROB_BITS) - *p) >> MOVE_BITS;
        return 0;
    }
    d->range -= bound;
    d->code -= bound;
    *p -= *p >> MOVE_BITS;
    return 1;
}

static unsigned rc_direct(dec_t *d, int nbits) {
    unsigned r = 0;
    while (nbits--) {
        rc_norm(d);
        d->range >>= 1;
        unsigned bit = 0;
        if (d->code >= d->range) { d->code -= d->range; bit = 1; }
        r = (r << 1) | bit;
    }
    return r;
}

static unsigned tree(dec_t *d, prob_t *p, int nbits) {
    unsigned m = 1;
    for (int i = 0; i < nbits; i++) m = (m << 1) | rc_bit(d, p + m);
    return m - (1u << nbits);
}

static unsigned tree_rev(dec_t *d, prob_t *p, int nbits) {
    unsigned m = 1, sym = 0;
    for (int i = 0; i < nbits; i++) {
        unsigned bit = rc_bit(d, p + m);
        m = (m << 1) | bit;
        sym |= bit << i;
    }
    return sym;
}

typedef struct {
    prob_t choice, choice2;
    prob_t low[16][8], mid[16][8], high[256];
} len_t;

static unsigned dec_len(dec_t *d, len_t *l, unsigned posState) {
    if (!rc_bit(d, &l->choice)) return tree(d, l->low[posState], 3);
    if (!rc_bit(d, &l->choice2)) return 8 + tree(d, l->mid[posState], 3);
    return 16 + tree(d, l->high, 8);
}

static int grow(dec_t *d, size_t need) {
    if (need <= d->cap) return 0;
    if (need > MAX_OUT) return -1;
    size_t nc = d->cap ? d->cap : 65536;
    while (nc < need) nc *= 2;
    unsigned char *n = realloc(d->out, nc);
    if (!n) return -1;
    d->out = n;
    d->cap = nc;
    return 0;
}

int tj_unlzma(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen) {
    *out = NULL;
    *outlen = 0;
    if (!in || inlen < 13 + 5) return -1;

    unsigned props = in[0];
    if (props >= 9 * 5 * 5) return -1;
    unsigned lc = props % 9, rest = props / 9, lp = rest % 5, pb = rest / 5;
    uint64_t usize = 0;
    for (int i = 0; i < 8; i++) usize |= (uint64_t)in[5 + i] << (8 * i);
    int known = usize != UINT64_MAX;
    if (known && usize > MAX_OUT) return -1;

    dec_t d;
    memset(&d, 0, sizeof d);
    d.in = in;
    d.inlen = inlen;
    d.inpos = 13;
    if (in[d.inpos] != 0) return -1;             // first range-coder byte is always 0
    d.inpos++;
    for (int i = 0; i < 4; i++) d.code = (d.code << 8) | in[d.inpos++];
    d.range = 0xFFFFFFFFu;
    if (known && grow(&d, (size_t)usize + 1) != 0) return -1;
    if (!known && grow(&d, inlen * 4) != 0) return -1;

    size_t nlit = (size_t)0x300 << (lc + lp);
    prob_t *lit = malloc(nlit * sizeof *lit);
    prob_t *isMatch = malloc(12 * 16 * sizeof *isMatch);
    prob_t *isRep = malloc(12 * sizeof *isRep);
    prob_t *isRepG0 = malloc(12 * sizeof *isRepG0);
    prob_t *isRepG1 = malloc(12 * sizeof *isRepG1);
    prob_t *isRepG2 = malloc(12 * sizeof *isRepG2);
    prob_t *isRep0Long = malloc(12 * 16 * sizeof *isRep0Long);
    prob_t (*posSlot)[64] = malloc(4 * sizeof *posSlot);
    prob_t *spec = malloc(115 * sizeof *spec);
    prob_t *align = malloc(16 * sizeof *align);
    len_t *lenc = malloc(sizeof *lenc), *replen = malloc(sizeof *replen);
    int ok = lit && isMatch && isRep && isRepG0 && isRepG1 && isRepG2 && isRep0Long &&
             posSlot && spec && align && lenc && replen;
    int rc = -1;
    if (!ok) goto done;

    #define FILLP(p, n) for (size_t i_ = 0; i_ < (n); i_++) (p)[i_] = PROB_INIT
    FILLP(lit, nlit); FILLP(isMatch, 12 * 16); FILLP(isRep, 12); FILLP(isRepG0, 12);
    FILLP(isRepG1, 12); FILLP(isRepG2, 12); FILLP(isRep0Long, 12 * 16);
    FILLP((prob_t *)posSlot, 4 * 64); FILLP(spec, 115); FILLP(align, 16);
    FILLP((prob_t *)lenc, sizeof *lenc / sizeof(prob_t));
    FILLP((prob_t *)replen, sizeof *replen / sizeof(prob_t));

    unsigned state = 0;
    uint32_t rep0 = 0, rep1 = 0, rep2 = 0, rep3 = 0;
    unsigned pbMask = (1u << pb) - 1, lpMask = (1u << lp) - 1;

    for (;;) {
        if (d.err) goto done;
        if (known && d.pos >= usize) break;
        unsigned posState = (unsigned)d.pos & pbMask;

        if (!rc_bit(&d, &isMatch[(state << 4) + posState])) {      // literal
            if (grow(&d, d.pos + 1) != 0) goto done;
            unsigned prev = d.pos ? d.out[d.pos - 1] : 0;
            prob_t *p = lit + (size_t)0x300 * ((((unsigned)d.pos & lpMask) << lc) + (prev >> (8 - lc)));
            unsigned sym = 1;
            if (state >= 7) {
                if (rep0 >= d.pos) goto done;
                unsigned mb = d.out[d.pos - rep0 - 1];
                do {
                    unsigned mbit = (mb >> 7) & 1;
                    mb <<= 1;
                    unsigned bit = rc_bit(&d, p + ((1 + mbit) << 8) + sym);
                    sym = (sym << 1) | bit;
                    if (mbit != bit) break;
                } while (sym < 0x100);
            }
            while (sym < 0x100) sym = (sym << 1) | rc_bit(&d, p + sym);
            d.out[d.pos++] = (unsigned char)sym;
            state = state < 4 ? 0 : (state < 10 ? state - 3 : state - 6);
            continue;
        }

        unsigned len;
        if (rc_bit(&d, &isRep[state])) {
            if (!rc_bit(&d, &isRepG0[state])) {
                if (!rc_bit(&d, &isRep0Long[(state << 4) + posState])) {   // short rep
                    if (rep0 >= d.pos || grow(&d, d.pos + 1) != 0) goto done;
                    d.out[d.pos] = d.out[d.pos - rep0 - 1];
                    d.pos++;
                    state = state < 7 ? 9 : 11;
                    continue;
                }
            } else {
                uint32_t dist;
                if (!rc_bit(&d, &isRepG1[state])) dist = rep1;
                else {
                    if (!rc_bit(&d, &isRepG2[state])) dist = rep2;
                    else { dist = rep3; rep3 = rep2; }
                    rep2 = rep1;
                }
                rep1 = rep0;
                rep0 = dist;
            }
            len = dec_len(&d, replen, posState);
            state = state < 7 ? 8 : 11;
        } else {
            rep3 = rep2; rep2 = rep1; rep1 = rep0;
            len = dec_len(&d, lenc, posState);
            state = state < 7 ? 7 : 10;
            unsigned slot = tree(&d, posSlot[len < 4 ? len : 3], 6);
            if (slot < 4) rep0 = slot;
            else {
                int nd = (int)(slot >> 1) - 1;
                uint32_t dist = (2u | (slot & 1)) << nd;
                if (slot < 14) dist += tree_rev(&d, spec + dist - slot - 1, nd);
                else {
                    dist += rc_direct(&d, nd - 4) << 4;
                    dist += tree_rev(&d, align, 4);
                }
                rep0 = dist;
            }
            if (rep0 == 0xFFFFFFFFu) { rc = 0; break; }                // end marker
        }

        len += 2;
        if (rep0 >= d.pos) goto done;
        if (known && len > usize - d.pos) len = (unsigned)(usize - d.pos);
        if (grow(&d, d.pos + len) != 0) goto done;
        for (unsigned i = 0; i < len; i++, d.pos++) d.out[d.pos] = d.out[d.pos - rep0 - 1];
    }
    if (known && d.pos != usize) goto done;
    rc = 0;

done:
    free(lit); free(isMatch); free(isRep); free(isRepG0); free(isRepG1); free(isRepG2);
    free(isRep0Long); free(posSlot); free(spec); free(align); free(lenc); free(replen);
    if (rc != 0 || d.err) { free(d.out); return -1; }
    *out = d.out;
    *outlen = d.pos;
    return 0;
}
