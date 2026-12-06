// Decompresses .xz streams (what most modern .deb packages use for data.tar.xz)
// using the vendored xz-embedded decoder in vendor/xz. Decode only.
#ifndef TJ_XZ_H
#define TJ_XZ_H

#include <stddef.h>

// Returns 0 on success; *out is malloc'd and must be freed by the caller.
int tj_unxz(const unsigned char *in, size_t inlen, unsigned char **out, size_t *outlen);

#endif
