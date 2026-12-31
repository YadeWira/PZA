# libpza: PZA as a library and a 7-Zip plugin

`libpza` is one shared object (`pza.so`, `pza.dll`) that does two jobs, as
the libraries of the rest of its family do:

- a **C library** (`pas/lib/pza.h`): one file in memory to a `.pza` and
  back, and a **filter** over a stream of any bytes, which opens the
  deflate streams inside it;
- a **codec plugin for 7-Zip and 7-Zip-zstd**, the method `PZA1`, which is
  that filter.

It is built from `pas/lib/`: `pzalib.pas` (the exports), `pza7z.c` (7-Zip's
interfaces), and `pas/pzafilter.pas` (the filter).

```sh
pas/lib/build.sh build/lib                                             # pza.so
CC=x86_64-w64-mingw32-gcc FPC="fpc -Twin64 -Px86_64" pas/lib/build.sh build/w64   # pza.dll
CC="gcc -m32" FPC=/path/to/fpc-i386/fpc pas/lib/build.sh build/lib32   # 32-bit pza.so
```

## The C interface

| function | what it does |
|---|---|
| `pza_version()` | `"pza 0.4.0"` |
| `pza_compress(in, size, &out, &out_size, threads)` | a file -> a `.pza`, the bytes `pza a` writes, decoded back and compared first. `PZA_E_NOT_TAKEN` when PZA would only store it, or the file is empty or over 2 GiB: the caller stores it its own way |
| `pza_decompress(in, size, &out, &out_size, max_size, threads)` | a `.pza` -> the original, checked against its size and BLAKE3-128. `max_size` caps the original (0: 2 GiB). `PZA_E_MEMORY` too when its streams hold more than PZA writes (256 MiB plus 16 times the original, 2 GiB at most), as a few of 0.1.0's and 0.2.0's may: `SIZE_MAX` reads them |
| `pza_filter_encode(read, ctx, write, ctx, threads)` | the filter (below) over a stream given by callbacks |
| `pza_filter_decode(...)` | its stream back |
| `pza_free(p)` | frees what the library returned (never `free()`) |

Errors: `PZA_E_DATA` (damaged, or not PZA's), `PZA_E_MEMORY` (out of memory
or over a cap), `PZA_E_READ` and `PZA_E_WRITE` (a callback failed),
`PZA_E_ARG` (a null pointer), `PZA_E_VERSION` (a newer PZA wrote it). Every
function may be called from several threads at once; no exception leaves
the library.

With no memory left a call returns `PZA_E_MEMORY`; it neither ends your
process nor damages its heap, as 0.2.1 and earlier could. One rare case is
left, on Windows with several threads: FreePascal ends the process (exit
code 226) when another thread takes the memory a new one needs to start. In
our tests, a zip with images on 4 threads, it was about one call in 1,000,
only with 2.8 to 2.9 MB left. With `threads` 1, libpza itself starts no thread.

## The filter

In a solid block an archiver's compressor meets deflate's output, which it
cannot shrink. The filter puts in its place what the stream holds, and the
recipe to write it again:

```
solid block --> PZA1 --> [ raw bytes | recipe, data | raw bytes | ... ] --> LZMA2 --> archive
```

What comes out is **larger** than what went in: it is meant for the
compressor after it. Used alone it makes files grow.

It looks for the local header of a zip entry (`PK 03 04`, method 8, not
encrypted) and for a gzip member's header (`1F 8B 08`) at any byte. The
deflate stream after the header is inflated, which also tells where it
ends, and is taken when a recipe gives the same bits back (checked) and the
recipe is at most 32 bytes and an eighth of the stream. Everything else,
the headers included, goes through as it is. Not taken: streams of more
than 256 MiB, or that hold more than that; shorter than 32 bytes, or of
blocks of less than 16 bytes on average; bare zlib
streams (PNG, PDF, SWF, git objects), which have no signature to look for
(`pza_compress` does open PDF and SWF files).

### The stream

```
"PZAF" 01                 magic and version
records, each a tag byte:
  00 n bytes              n raw bytes (1 to 256 KiB)
  01 p s r recipe data    a deflate stream of s bytes (1 to 256 MiB): its
                          recipe (r bytes, at most 32 + s / 8) and the p
                          bytes it holds (at most 256 MiB)
  FF                      the end
```

A damaged or hostile input costs bounded work: headers that lead nowhere
stop being looked at past a budget in proportion to the input, and a
zopfli recipe past what PZA writes (100 iterations, 64 KiB held) is refused.

Numbers are varints (7 bits a byte, low first). A recipe is the same as in
a `.pza` (`pas/pzadefl.pas`). The tags 02 to FE are left for records of
later releases. The raw bytes carry no check of their own: the archive's
CRC covers them.

The stream depends on the input alone, not on the threads nor on how the
input was read (`pas/pzafilter.pas` says how the work is cut).

## The 7-Zip plugin

Put the library in the `Codecs` folder next to 7-Zip: `7z.exe` on Windows,
`7z` and `7z.so` on Linux (7-Zip 23 or later; p7zip builds its interfaces
differently and does not load it). The library must be of 7-Zip's word
size. `7z i` lists `37F80 PZA1`.

```sh
7z a -mf=off -m0=PZA1 -m1=LZMA2 site.7z site/       # 7-Zip
7z a -mf=off -m0=PZA1 -m1=zstd  site.7z site/       # 7-Zip-zstd
7z x site.7z
```

`-mf=off` keeps 7-Zip from putting its own filter for executables before
PZA1. **The archive needs the plugin to be extracted.** A stream a newer
PZA wrote shows as "Unsupported Method", damaged data as "Data Error".

Measured on 24/12/2026 with 7-Zip 25.01 on Linux (`-mx=9 -mmt=8`, solid,
the machine busy: the times are rough), on files of 2 KB to 2 MB of a
corpus of samples, every file extracted and compared:

| set | 7-Zip alone | 7-Zip + PZA1 |
|---|---|---|
| 60 zip-based files, 17,537,261 bytes | 13,607,466 (2 s) | **12,323,776** (31 s; extracting 1 s) |
| 11 gzip files, 1,671,760 bytes | 1,672,236 (0.2 s) | **1,484,617** (12 s; extracting 0.2 s) |

The time goes to finding the recipes; extracting only writes the streams
again. The `pza` command makes smaller files (its model is zpaq's), many
times slower to extract.

The method ID is in the slot 7-Zip's `DOC/Methods.txt` keeps for an
experimental method, which the family shares by tens (PZA: `03 7F 80` to
`8F`), until PZA has an ID of its own. zpaq-std's codec `pza1`
(`pas/plugin/README.md`) is another stream.

## The test

`pas/lib/test_lib.c`, run by `.github/test.sh` with the samples: the round
trips, the stream the first release with the filter wrote
(`tests/compat/filter1/`), damage and later versions, the filter on inputs cut short and read
in pieces of 1 byte to 1 MiB on 1 and 4 threads (the same stream each
time), callbacks that fail, four calls at once, inputs made to cost time or
memory, and a process with little memory left (`pas/tests/check_low_memory.py`
on Linux, `pas/tests/low_memory_win.c` on Windows). Where there is a 7-Zip of
the library's word size, an archive of the samples through it and back.
