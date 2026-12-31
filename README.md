# PZA

**packZIP Algorithm**: lossless recompression of **deflate** streams, the
compression inside **zip** archives (and jar, apk, cbz, docx, odt, epub,
kra...), **gzip** files, bare **zlib** streams, **PDF** and **SWF**, in
FreePascal, with a small C part; no libraries. The successor of packZIP: a new codec and
format of its own (it does not read packZIP's `.pz` files), smaller and
verified before anything is written.

| Component | Status |
|---|---|
| CI | [![CI][ciBadge]][ciLink] |
| Latest release | [![Release][relBadge]][relLink] |

```sh
pza a site.zip           # -> site.zip.pza, about 60% smaller
pza x site.zip.pza       # -> site.zip, the same file byte for byte
```

The original comes back **byte for byte**, and nothing is written under an
output's name unless it verified: compressing decompresses the result and
compares it with the input before writing, and extracting checks the size
and the BLAKE3 hash stored in the `.pza`.

The format may still change until a 0.9.x freezes it, as PJA's did; what a
release publishes will keep opening in every later one
([doc/STABILITY.md](doc/STABILITY.md)).

PZA belongs to a family of recompressors that share that rule: the original
comes back byte for byte, and nothing is written unless it verified.

| Sibling | Formats | Successor of |
|---|---|---|
| [PJA](https://github.com/YadeWira/PJA) | JPEG, JPEG-LS and JPEG 2000 | [packJPG](https://github.com/YadeWira/packJPG) |
| [PMPA](https://github.com/YadeWira/PMPA) | MPEG audio (MP1, MP2, MP3) | [packMP3](https://github.com/YadeWira/packMP3), [packMP2](https://github.com/YadeWira/packMP2) |
| [PRA](https://github.com/YadeWira/PRA) | raster images (PNM, BMP, TIFF, PSD, HDR, ...) | [packPNM](https://github.com/packjpg/packPNM) |
| [PPA](https://github.com/YadeWira/PPA) | the PNG family (PNG, APNG, MNG, JNG) | [packPNG](https://github.com/YadeWira/packPNG) |
| [PAIA](https://github.com/YadeWira/PAIA) | animated images (GIF, WebP, FLI/FLC, ANI, ...) | (new) |
| [POA](https://github.com/YadeWira/POA) | Ogg (Vorbis, Opus, FLAC, Speex, Theora) | (new) |
| [PDA](https://github.com/YadeWira/PDA) | documents (PDF, Office, OpenDocument, EPUB, CHM, ...) | (new) |
| **PZA** | deflate streams: zip, gzip, zlib, PDF, SWF | packZIP |
| [PEA](https://github.com/YadeWira/PEA) | executables (PE, ELF, Mach-O), UPX-packed or not | (new) |

| Cousin | What it does | Why a cousin |
|---|---|---|
| [PLZO](https://github.com/YadeWira/plzo) | LZO: a compressor (LZO1X) and a recompressor of LZO streams (lzop, kernels and initramfs, squashfs, ...) | a clean-room LZO, byte for byte with LZO 2.10; not a pack* successor |

## What it handles

- **zip** and everything built on it (jar, apk, cbz, kra, Office and
  OpenDocument files, epub): every deflate entry, with or without a data
  descriptor, zip64 sizes; past a local header whose sizes do not fit.
- **gzip**: every member, with its name, comment, extra field and header
  CRC (`.gz`, `.tgz`, `.svgz`, `.pack.gz`...).
- **zlib**: a stream at the start of a file (a bare `.zlib`, a git object).
- **PDF**: the FlateDecode streams kept as binary (not encrypted, nor in
  ASCII85 or hexadecimal besides).
- **SWF**: a compressed movie (`CWS`); what it holds deflated inside stays
  so.
- **Who wrote the stream**: zlib at any setting, and its flushes along
  the stream; miniz, libdeflate, zlib-ng, zopfli (up to 64 KiB); other encoders
  (7-Zip, Info-ZIP, PKZIP, .NET...) through a predictor and its
  corrections. Each stream is rebuilt bit for bit before it is taken.

- **The JPEG and PNG images inside** any of them, stored or deflated,
  through the codecs of PJA and PPA; one that repeats is kept once.

Every other byte (headers, directories, stored entries, other formats)
goes through the same model, and a file it cannot shrink is stored as it
is ([details][wHandles]).

## Install

From the [latest release][relLink]: Linux (x86-64, x86, arm64; glibc 2.34
or later) or Windows (x64, and x86 on XP and later; checked on Windows 10
and XP); a `.pza` made on one opens on any other ([installing][wInstall],
[platforms][wPlat]). macOS (Apple silicon) support is theoretical: not
tested on a Mac, and a release has no files for it. To build it yourself,
see [Building](#building).

```sh
pza a *.zip *.gz --output-dir=packed   # compress many
pza x packed/*.pza -o restored/        # and back
pza list packed/*.pza                  # sizes and hashes
```

The command's manual is [doc/CLI.md](doc/CLI.md).

## Against other compressors

One file at a time, against precomp (0.4.8 from git, `-lt1`, its default
LZMA2), packZIP (0.1.0, zip only) and general-purpose compressors (xz
5.8.3 `-9e`, zstd 1.5.7 `--ultra -22 --long=27`, zpaq 7.15 `-m5`). Each
set's whole output against its input; a file a tool does not shrink counts
at its own size; every file was extracted and compared
([how, and the details][wComp]).

| set | files | size | xz | zstd | zpaq | packZIP | precomp | PZA `--fast` | PZA |
|---|---|---|---|---|---|---|---|---|---|
| gzip (`.gz`, `.tgz`, `.pack.gz`) | 18 | 17.4 MB | 79.41% | 79.62% | 79.50% | 79.43% (zip only) | **26.11%** | 27.72% | 27.23% |
| zip family (zip, jar, kra, cbz, DOS-era zips) | 56 | 45.8 MB | 44.10% | 44.96% | 40.88% | 41.55% | 39.33% | 40.01% | **38.31%** |
| a `.tar.gz` of C sources (19.2 MB inside) | 1 | 3.4 MB | 99.99% | 99.93% | 99.89% | 99.99% | 68.85% | 54.94% | **51.03%** |

Time for all 75 files (66.6 MB), one thread each, on two Xeon E5-2697A v4
under a load of about 55 (so only roughly):

| | xz | zstd | zpaq | packZIP | precomp | PZA `--fast` | PZA |
|---|---|---|---|---|---|---|---|
| compress | 45 s | **32 s** | 583 s | 165 s | 100 s | 1,154 s | 2,585 s |
| extract | 1.8 s | **0.8 s** | 588 s | 3.7 s | 24 s | 376 s | 1,057 s |

PZA is the smallest on the zip family and on the source tarball, and
never larger than packZIP (smaller on 59 of the 75 files). precomp is smaller on the
gzip set and on the archives that hold JPEG, PNG or other archives,
28 files against PZA's 40. These are 0.1.0's figures, which did not open
the images inside; now it does (83 zip files of the sample corpus, half
of them with images: 11.2% smaller than 0.2.1 with `--fast`), but not the
archives, PDFs or SWFs inside an archive.
PZA is by far the slowest: its model is zpaq `-m5`'s, it searches each
stream's recipe, and it decodes its own output before writing.

## Safe by design

PZA's first rule is that the original comes back byte for byte, or nothing
is written. Measured against the other recompressors of deflate on the
same files and the same damage ([how][wSafe]):

| | PZA | precomp | packZIP |
|---|---|---|---|
| 2,000 single-bit flips in the compressed file (10 samples): a wrong file given back without an error | **0** | 78 | **0** |
| the same flips: no answer within 10 s | **0** | 975 | **0** |
| disk full: a truncated file under the output's name | **no** | **no** | yes |
| writes through a symbolic link at the output's name | **no** | **no** (refuses) | yes |
| killed while writing: a partial file under the output's name | **no** | yes (one that does not restore) | not seen |

It is design, not luck: a stored hash and size, a decode-and-compare before
writing, a temporary that takes the output's name only when it is complete
and on the disk (and is deleted on Ctrl-C), and each stream taken only
after its rebuild gave the same bits. What it does not do: repair a damaged
`.pza` (keep backups, or use an archiver with recovery records) or
authenticate it (the hash catches accidents, not tampering).

## Against archivers

One archive per set, 8 threads; every file extracted and compared. Size,
then the time to write / extract. 7-Zip 25.01 `-mx9`; zpaq-std 2.21.0
`-m5`; zpaq-std with PZA's plugin, `-sae:pza:pza1 -m5`.

| set | 7-Zip | zpaq-std | zpaq-std + PZA |
|---|---|---|---|
| gzip (18) | 75.75%, 3.4 / 0.5 s | 76.36%, 173 / 157 s | **75.12%**, 119 / 113 s |
| zip family (56) | 42.64%, 7.3 / 0.5 s | 39.36%, 215 / 352 s | **37.69%**, 509 / 158 s |
| `.tar.gz` of C sources | 99.98%, 0.4 / 0.0 s | 99.92%, 21 / 20 s | **49.75%**, 125 / 60 s |

zpaq-std + PZA is the smallest on every set, and any zpaq extracts its
archives without the plugin. On the gzip set it gains little: the plugin
takes only the streams zlib wrote (recipe kind 0), and the `pza` command,
which takes the others too, gets that set to 27.23%.

## In 7-Zip and zpaq-std

**7-Zip** and 7-Zip-zstd: libpza (`pza.dll` or `pza.so`, in the
release's `lib` archives) goes in the `Codecs` folder, and its method `PZA1` first in the
chain; it opens the deflate streams, and LZMA2 or zstd compresses what they
hold. Extracting needs it too ([doc/LIBRARY.md](doc/LIBRARY.md)):

```sh
7z a -mf=off -m0=PZA1 -m1=LZMA2 site.7z site/
```

The same file is a C library (`pas/lib/pza.h`).

**[zpaq-std](https://github.com/YadeWira/zpaq-std)** loads PZA's plugin
(`pza.so`, `pza.dll` or `pza32.dll` in its `codecs` folder; each release
carries it) as the codec `pza1`:

```sh
zpaq-std a site.zpaq site/ -sae:pza:pza1 -m5
```

Each block carries a ZPAQL decoder that deflates the streams again, so any
zpaq extracts it, even without the plugin. `pza1` takes the streams zlib
wrote (most gzip and Java/Android zips); the `pza` command takes the others
too ([details][wPlugin]).

## Reporting a bug

```sh
pza report site.zip -o report.txt   # what happened, on which machine
```

It writes a plain-text report (PZA's build, the system, the command line,
and the file's size, hash and what `pza a` does with it, but no contents,
no names of the entries inside it and no folder names) and prints a link
that opens a [new issue][issues] with it filled in. `--with-file` puts a
copy of the file beside it, to attach if you choose to ([details][wBugs],
[doc/CLI.md](doc/CLI.md#checking-and-reporting)).

## More

The [wiki][wiki] has the rest: [benchmarks][wComp], the [zpaq-std
plugin][wPlugin], [building and testing][wBuild], [how it works][wHow],
the [source layout][wLayout], [FreePascal pitfalls][wFpc] and the
[release history][wRel]. The `.pza` layout is described at the top of
`pas/pzaformat.pas` and `pas/pzacodec.pas`; the deflate recipes in
`vendor/ppa/PREFLATE.md`.

## Building

FreePascal 3.2 and a C compiler (gcc or clang):

```sh
./build.sh                 # -> build/pza, and the tests in build/tests
sh .github/test.sh         # every test, as CI runs them
```

## License

MIT, see `LICENSE`. The deflate engine is PPA's (vendor/ppa), with zlib's,
miniz's, libdeflate's, zlib-ng's and zopfli's choices; the model is a port of
libzpaq's (public domain). See `NOTICE` for these and other credits.

[ciBadge]: https://github.com/YadeWira/PZA/actions/workflows/ci.yml/badge.svg "Continuous Integration"
[ciLink]: https://github.com/YadeWira/PZA/actions/workflows/ci.yml
[relBadge]: https://img.shields.io/github/v/release/YadeWira/PZA?include_prereleases
[relLink]: https://github.com/YadeWira/PZA/releases/latest
[wiki]: https://github.com/YadeWira/PZA/wiki
[wComp]: https://github.com/YadeWira/PZA/wiki/Benchmarks
[wSafe]: https://github.com/YadeWira/PZA/wiki/Safety-and-robustness
[wHandles]: https://github.com/YadeWira/PZA/wiki/What-PZA-handles
[wInstall]: https://github.com/YadeWira/PZA/wiki/Installing
[wPlat]: https://github.com/YadeWira/PZA/wiki/Platforms
[wPlugin]: https://github.com/YadeWira/PZA/wiki/The-zpaq-std-plugin
[wBuild]: https://github.com/YadeWira/PZA/wiki/Building
[wHow]: https://github.com/YadeWira/PZA/wiki/How-it-works
[wLayout]: https://github.com/YadeWira/PZA/wiki/Source-layout
[wFpc]: https://github.com/YadeWira/PZA/wiki/FreePascal-pitfalls
[wRel]: https://github.com/YadeWira/PZA/wiki/Releases
[wBugs]: https://github.com/YadeWira/PZA/wiki/Reporting-bugs
[issues]: https://github.com/YadeWira/PZA/issues
