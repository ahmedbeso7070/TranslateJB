// Decoder for the legacy ".lzma" (LZMA-alone) format, e.g. data.tar.lzma in old
// .deb packages (Theos builds them by default). Decode only. Public-domain algorithm.
#ifndef TJ_LZMA_H
#define TJ_LZMA_H

#include <stddef.h>

// Returns 0 on success; *out is malloc'd and must be freed by the caller.
int tj_unlzma(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen);

#endif
