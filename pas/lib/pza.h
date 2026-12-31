/* libpza: PZA as a library, for archivers and other programs.

   PZA recompresses deflate streams losslessly (in zip and gzip files): the
   original comes back byte for byte. The library is one shared object
   (pza.so, pza.dll, pza.dylib) with a C interface, shaped as the rest of
   its family's (libpja, libppa, libpoa, libpea); every function may be
   called from several threads at once.

   Two ways to use it:

   - One file in memory: pza_compress() writes a .pza (the same bytes as
     the `pza` command, with the original's size and BLAKE3 hash), and
     pza_decompress() gives the original back. A file PZA would only store,
     or whose .pza would not be smaller, comes back as PZA_E_NOT_TAKEN, and
     the caller stores it its own way.

   - A filter over a stream of any bytes, for an archiver that puts many
     files in one stream (a solid block): pza_filter_encode() replaces each
     deflate stream it can write again bit for bit (in zip entries and gzip
     members) by the bytes it holds and a short recipe, and passes every
     other byte through untouched. What comes out is LARGER: it is meant
     for the archiver's own compressor (LZMA2, zstd...), which then sees
     the data. pza_filter_decode() gives the stream back. The filter's
     format is in doc/LIBRARY.md.

   Every buffer the library returns is freed with pza_free(), never with
   free().

   PZA's formats are not frozen before 0.9.0: what a published release
   wrote is read by every later one; what a later release wrote may not
   open in an earlier one, which says so with PZA_E_VERSION. */
#ifndef PZA_H
#define PZA_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32) && !defined(_WIN64)
#define PZA_CALL __cdecl
#else
#define PZA_CALL
#endif

enum {
  PZA_OK = 0,
  PZA_E_NOT_TAKEN = 1,  /* pza_compress: PZA would store the file as it is
                           (its model does not make it smaller), or the .pza
                           would not be smaller, or the file is empty or
                           over 2 GiB: store it as is */
  PZA_E_DATA = 2,       /* the input is damaged or not PZA's */
  PZA_E_MEMORY = 3,     /* out of memory, or over a size limit */
  PZA_E_READ = 4,       /* the filter's read callback failed */
  PZA_E_WRITE = 5,      /* the filter's write callback failed */
  PZA_E_ARG = 6,        /* a null pointer or a bad argument */
  PZA_E_VERSION = 7     /* written by a newer PZA: a .pza format, a filter
                           version or record this release does not know;
                           also damage that lands on one of those bytes,
                           which cannot be told apart */
};

/* Error codes may be added; a caller treats one it does not know as an
   error, as it treats PZA_E_DATA. */

/* "pza 0.4.0" */
const char *PZA_CALL pza_version(void);

/* A file -> a .pza, verified by decoding it back. Any file is tried (a
   zip, gzip, PDF or SWF gains most); PZA_E_NOT_TAKEN when PZA would only store it.
   threads (1 to 64): for a file whose data pass 16 MiB, and for the JPEG and
   PNG images inside; the .pza is the same with any. On PZA_OK, *out holds *out_size bytes (fewer than
   in_size), to free with pza_free(). */
int PZA_CALL pza_compress(const void *in, size_t in_size, void **out, size_t *out_size, int threads);

/* A .pza -> the original, checked against its size and hash. Also a .pza
   the `pza` command stored (flag "stored"). max_size caps the original's
   size (0: no cap but the library's own, 2^31; above the cap:
   PZA_E_MEMORY, before decoding). Also PZA_E_MEMORY: its streams hold more
   than PZA writes, 256 MiB plus 16 times the original and 2 GiB at most;
   only 0.1.0 and 0.2.0 wrote such files, and max_size SIZE_MAX reads them. PZA_E_VERSION: a newer PZA wrote it. */
int PZA_CALL pza_decompress(const void *in, size_t in_size, void **out, size_t *out_size,
                            size_t max_size, int threads);

void PZA_CALL pza_free(void *p);

/* The filter's callbacks. read: up to size bytes into buf; returns how
   many (0 at the end), or -1 on an error. write: all size bytes; returns 0,
   or -1 on an error. */
typedef ptrdiff_t (PZA_CALL *pza_read_fn)(void *ctx, void *buf, size_t size);
typedef int (PZA_CALL *pza_write_fn)(void *ctx, const void *buf, size_t size);

/* Every byte read -> the filter's stream, written. threads (1 to 64):
   the filter's stream is the same with any. */
int PZA_CALL pza_filter_encode(pza_read_fn read, void *read_ctx, pza_write_fn write, void *write_ctx,
                               int threads);
/* The filter's stream, read -> the original bytes, written. PZA_E_VERSION:
   a newer PZA wrote it (a filter version or a record it does not know, or a
   stream's recipe of a later version); what came before it may have
   been written already. */
int PZA_CALL pza_filter_decode(pza_read_fn read, void *read_ctx, pza_write_fn write, void *write_ctx,
                               int threads);

#ifdef __cplusplus
}
#endif
#endif
