# What does not change

PZA's formats are **not frozen before 0.9.0**, as the rest of its family's
were not before theirs. Until then a release may change what it writes.
What it may not do is stop reading what a published release wrote: every
`.pza` and every zpaq block a published PZA wrote is read by every later
release. A change to what PZA writes therefore comes with a new version
number in the file, and the reader keeps the old one.

From 0.9.0 every format below is fixed.

What may always change: speed, the encoder's choices, and the streams PZA
takes (more, never fewer, but for limits on memory). For the same file a later release may write
other bytes, in a format every later release reads.

One case needs an option: a `.pza` of 0.1.0 or 0.2.0 whose streams hold
more than 256 MiB plus 16 times the original (or 2 GiB) extracts with
`--max-output=0` (libpza: `max_size` `SIZE_MAX`), since a file made to exhaust the memory looks the same.

A release that meets a version it does not know refuses the file and says
so ("a .pza of format 2, which this version does not read", "a model of a
later PZA", "a recipe of a later PZA"); it never reads it as something
else. In every case the size and the BLAKE3-128 in the header decide: what
does not match them is not written under the output's name.

## The `.pza` file

Described at the top of `pas/pzaformat.pas` (the header) and
`pas/pzacodec.pas` (the payload). Five numbers say how to read one
(today's values are 0.1.0's but where it says):

| number | where | values today |
|---|---|---|
| format | header, byte 4 | 1: magic `PZA\x1A`, flags (bit 0, stored), original size, BLAKE3-128, payload |
| codec version | payload, byte 0 | 1: the model's byte, the segments (raw, deflate), the data; 2 (since 0.3.0), the same and the images taken out of the data |
| image kind | codec version 2, each image | 0, the same as an earlier one; 1, PJA's codec stream (its versions 5 and 7); 2, PPA's (each with its own version byte, fixed since those projects' 0.9.0) |
| model | payload, byte 1 | 0, the data as they are; 1, one zpaq block; 2, several zpaq blocks |
| recipe version | each deflate segment's recipe, byte 0 | 3 to 7, PPA's (`vendor/ppa/PREFLATE.md`): 3, zlib's parameters and flushes, miniz, corrections; 4 adds libdeflate; 5, zopfli; 6, zopfli's Rust port; 7, zlib-ng |

A recipe carries the lowest version that can say it, so a file with no
zlib-ng stream has no recipe of version 7.

A file with no JPEG or PNG inside is written as codec version 1, which
every release reads; one with an image taken is version 2, which 0.2.1 and
earlier refuse ("a payload of a later PZA"). What a release finds in a file
may grow without a new version: since 0.4.0, the streams of PDF and SWF
files are segments like any other, and 0.3.0 extracts them.

A number's meaning includes everything that decides the bytes: the zpaq
models `-m4` and `-m5` as libzpaq 7.12 computes them (a block's own header
holds its model), and the encoders a recipe names (zlib, miniz,
libdeflate, zlib-ng and zopfli at the versions in `vendor/ppa`), bit for
bit. An encoder that chooses differently is a new recipe version, never a
change to an old one.

`tests/compat/format1/` holds `.pza` files of format 1: every model byte
but 0, a stored file, and a recipe of each kind, encoder and version.
`.github/test.sh` extracts them on every platform and checks them against
the size and hash they carry. A later format adds its own folder and keeps
this one. (`mixed.zip.blocks.pza` was put together from `test_format`'s
payload, whose blocks are of a few KiB; `pza` itself cuts blocks only
above 16 MiB; `movie.swf.pza` is 0.4.0's.)

`tests/compat/codec2/` holds files of codec version 2: JPEG (baseline,
progressive, arithmetic, lossless) and PNG images, and a repeated one
(`images.zip.palette.pza` has PPA's version 9, a palette as its colours'
differences; `doc.pdf.pza`, 0.4.0's, a PDF's streams and a JPEG).

## zpaq-std's pza1

The zpaq-std plugin's codec `pza1` (`pas/plugin/README.md`) is **frozen
from 0.1.0, the release that published it**, already before 0.9.0, as the
family's zpaq-std codecs are: its stream (`pas/pzapza1.pas`) and its ZPAQL
decoder (`pas/plugin/pza1zpaql.inc`) stay byte for byte, because every
block of a zpaq archive carries the decoder that reads it. A better model,
or streams of other encoders, is a new codec name; `pza1` stays in the
plugin. Any zpaq extracts its blocks without the plugin. What an encoder
keeps may change: since 0.2.0 at most 256 MiB of what a file holds.

## libpza's filter stream

`doc/LIBRARY.md`, "The stream", what the 7-Zip method `PZA1` (`03 7F 80`)
writes. Its version byte, its records' tags and its recipes follow the same
rule: what a published release writes is read by every later one; what is
not known is refused as `PZA_E_VERSION` ("Unsupported Method" in 7-Zip). A
stream that changes after its first release, 0.2.0, takes the next method name and
ID (`PZA2`, `03 7F 81`). `tests/compat/filter1/` holds one of version 1,
which `.github/test.sh` decodes on every platform.

## The command line

`doc/CLI.md`: the commands, the options and the exit codes (0, 1, 2, 3)
are the family's. An option may be added; one that exists keeps its
meaning. So do the fields `--json` writes: more may come, none changes its
meaning.
