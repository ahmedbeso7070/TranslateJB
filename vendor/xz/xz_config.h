/* SPDX-License-Identifier: 0BSD
 *
 * Userspace shim for the Linux kernel's XZ decoder (xz-embedded, 0BSD).
 * Maps the kernel helpers used by the decoder onto libc. Only the decoder is
 * vendored; no encoder. Integrity checks are skipped (XZ_DEC_ANY_CHECK):
 * the input comes from a package the user chose, so this is acceptable.
 */
#ifndef XZ_CONFIG_H
#define XZ_CONFIG_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

#include "xz.h"

#define STATIC static
#define STATIC_RW_DATA

#define XZ_DEC_ANY_CHECK
#define XZ_DEC_X86
#define XZ_DEC_ARM
#define XZ_DEC_ARMTHUMB
#define XZ_DEC_ARM64
#define XZ_DEC_POWERPC
#define XZ_DEC_SPARC
#define XZ_DEC_RISCV

#define kmalloc_obj(obj) ((__typeof__(&(obj)))malloc(sizeof(obj)))
#define kfree(p) free(p)
#define vmalloc(n) malloc(n)
#define vfree(p) free(p)
#define fallthrough __attribute__((__fallthrough__))
#ifndef __always_inline
#define __always_inline inline __attribute__((__always_inline__))
#endif
#define min(a, b) ({ __typeof__(a) tj_a_ = (a); __typeof__(b) tj_b_ = (b); tj_a_ < tj_b_ ? tj_a_ : tj_b_; })

static inline uint32_t tj_rd32le(const void *p) {
    const uint8_t *b = p;
    return (uint32_t)b[0] | ((uint32_t)b[1] << 8) | ((uint32_t)b[2] << 16) | ((uint32_t)b[3] << 24);
}
static inline uint32_t tj_rd32be(const void *p) {
    const uint8_t *b = p;
    return ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) | ((uint32_t)b[2] << 8) | (uint32_t)b[3];
}
static inline void tj_wr32le(uint32_t v, void *p) {
    uint8_t *b = p;
    b[0] = (uint8_t)v; b[1] = (uint8_t)(v >> 8); b[2] = (uint8_t)(v >> 16); b[3] = (uint8_t)(v >> 24);
}
static inline void tj_wr32be(uint32_t v, void *p) {
    uint8_t *b = p;
    b[0] = (uint8_t)(v >> 24); b[1] = (uint8_t)(v >> 16); b[2] = (uint8_t)(v >> 8); b[3] = (uint8_t)v;
}

#define get_unaligned_le32(p) tj_rd32le(p)
#define get_unaligned_be32(p) tj_rd32be(p)
#define put_unaligned_le32(v, p) tj_wr32le((v), (p))
#define put_unaligned_be32(v, p) tj_wr32be((v), (p))
#define get_le32(p) tj_rd32le(p)

#define memeq(a, b, size) (memcmp((a), (b), (size)) == 0)
#define memzero(buf, size) memset((buf), 0, (size))

#endif
