# The `pza` command

```
pza a [options] FILE...     compress:  site.zip -> site.zip.pza
pza x [options] FILE...     extract:   site.zip.pza -> site.zip
pza list FILE...            what each .pza holds: original size, stored size, hash
pza t FILE...               test each .pza: extract and verify in memory, write nothing
pza info FILE...            the structure of each file, and what PZA does with it
pza report [FILE]           a bug report (no file contents) and a link to open an issue
pza bench FILE...           how fast this machine runs a, a --no-verify and x on them
pza selftest                the samples inside the binary
pza --version, pza -V       the build and the system
```

The command follows the pack-algorithm family's (PJA's `doc/CLI.md` is the
model); this page says what PZA does and where it differs.

**Names.** A `.pza` does not store the original's extension: `a` appends
`.pza` to the whole name (`site.zip` -> `site.zip.pza`) and `x` removes it
(`site.zip.pza` -> `site.zip`). A name that does not end in `.pza` gets
`.out` when extracted.

**Any file.** `a` takes any file. One with no deflate stream PZA rebuilds,
or whose coded form would not be smaller, is stored as it is: the `.pza` is
then the file and a 30-byte header.

| switch | what it does |
|---|---|
| `-o PATH` | output name with one input; a directory if it exists or ends in `/` |
| `--output-dir=DIR` | output directory |
| `-f`, `--force` | replace an existing output, only with something that verified. Never an input of the run, also under another name (a link): that is refused, and the file fails |
| `-th N`, `--threads=N` | threads; by default the processors, up to 8. Files are worked on at once, the largest first; when there are fewer files than threads, the rest go to each file's 16 MiB blocks and to the images inside. The `.pza` is the same with any N. Each file's lines come out in the order of the inputs |
| `--fast` | `a`: zpaq `-m4`'s model instead of `-m5`'s: about 3 times as fast, a few percent larger. `x` reads both |
| `--best` | `a`: `-m5`'s model in blocks of 64 MiB instead of 16 MiB: about 3% smaller for files whose data pass 16 MiB, on fewer threads. And each deflate stream is searched for its recipe: without `--best`, a zip of an encoder PPA does not emulate (PKZIP 2.04g's) tries the last stream's predictor first, 2 to 3 times faster and about 0.1% larger. PNG images inside go through PPA's highest level (its fastest with `--fast`). Otherwise, below 16 MiB, the same `.pza` as without it |
| `--max-output=SIZE` | `x`, `t`: refuse a declared original above SIZE (`256M` by default, `K`/`M`/`G`, `0` = no limit), before decoding. With any limit, also one whose streams hold more than `a` keeps (below, "Memory") |
| `--keep-corrupt` | `x`: an output that does not verify stays as `NAME.corrupt` |
| `--no-verify` | `a`: do not decompress the stream to check it before writing (faster; a codec bug would then only show when extracting, where the hash catches it). The `.pza` is the same byte for byte |
| `--no-sync` | do not wait for each output to reach the disk before it takes its name; after a power cut an output may be empty or missing |
| `--clean-temps` | `a`, `x`: delete the temporaries an interrupted run left in the directories this run writes to: only PZA's (`.pza-tmp-PID-N`), only regular files, only older than an hour, never one whose process is still running |
| `-n`, `--dry-run` | do everything but write |
| `-q`, `--quiet` | only errors |
| `--stats` | `a`, `x`, `t`: where each file's time went (read, encode, verify, decode, hash, write) |
| `--json` | `a`, `x`, `t`, `info`, `list`: one JSON object a line for each file, in the order of the inputs, then `{"summary": ...}` |
| `--cpu=PATH` | accepted for the family's scripts: PZA has one path, `plain`; any other is refused (exit 2) |
| `-o REPORT` | `report`: the file the report goes to (never over an existing one) |
| `--with-file` | `report`: also copy FILE beside the report as `pza-report-NAME`, to attach if you choose to (without FILE: exit 2) |
| `-r N` | `bench`: runs of each measure, the best counts (3 by default) |
| `--` | everything after it is a file |

`--fast` and `--best` together are refused (exit 2). All warnings and
errors go to stderr.

| exit status | when |
|---|---|
| 0 | every file went through (`t`: every `.pza` verified; `selftest`: every check passed) |
| 1 | a file failed: it is not a `.pza` (`x`, `t`, `list`), it is damaged, it could not be read or written; `selftest`: a check failed |
| 2 | usage error: an unknown command or option, a value out of range, an option for another command, `--cpu` with a path not here |
| 3 | a bug in PZA: an exception that is not about the file or the system. The run ends with `This is a bug in PZA. Please run: pza report FILE and open an issue at https://github.com/YadeWira/PZA/issues` |
| 130, 143, 129, 141 | ended by SIGINT, SIGTERM, SIGHUP or SIGPIPE, after deleting the temporaries it was writing |

## Memory

A file is worked on whole in memory, one a thread. `-th 1`, one file and
one block at a time, takes the least. `a` leaves as they are in the `.pza`:

- the streams that do not fit in what it opens of a file: 256 MiB plus 16
  times the file's size, 2 GiB at most, so that a small zip that holds
  gigabytes does not take all the memory the machine has;
- images whose pixels, or JPEG coefficients, take more than 32 MiB plus 32
  times the images' size, all of a file's together (512 MiB the largest),
  so that a small file that declares gigabytes of pixels takes neither the
  memory nor the time; and PNGs under 1 KB;
- streams cut into very many tiny blocks: more than one every 3 bytes, or,
  in large streams, every 10.

On top of what it opens, finding out how a stream was made may take some
150 bytes for each byte of it (most take far less), one stream at a time
in each file; and each thread that compresses or extracts a block has its
model, hundreds of MiB each with `--best`.

`x` and `t` refuse, before decoding, a `.pza` whose streams hold more than
`a` opens. `a` does not write one, but 0.1.0 and 0.2.0 could, from files
that expand that much: `--max-output=0` extracts those.

## Checking and reporting

- **`pza t`**: what `x` does, without writing: the header, the declared
  size against `--max-output`, decoding, then the size and the BLAKE3-128.
  `NAME: OK` for each one that verifies, `pza: NAME: ...` on stderr for
  each that does not (exit 1).
- **`pza info`**: for any other file, what `a` does with it: taken (its
  size before and after, and the deflate streams it rebuilds) or stored.
  For a `.pza`, its header (format, flags, original size, BLAKE3-128) and
  whether it extracts and verifies. File contents are never printed.
- **`pza report`**: PZA's version and build, the system, the command line
  (paths cut to their names), and for FILE its size, BLAKE3-128, structure
  and what `a` does with it. No file contents and no names of the entries
  inside a zip. Then a link that opens a GitHub issue with the report in
  it. `--with-file` copies the file beside the report: it goes nowhere
  unless you attach it.
- **`pza bench`**: for each file, the best of N runs of `a`, `a --no-verify`
  and `x`, in milliseconds and MB/s of the original, and the write alone.
  Nothing is written beside the inputs.
- **`pza selftest`**: the binary carries samples (`pas/pzaselftest.inc`,
  written by `tools/gen_selftest.py` from `tests/samples`) and the
  BLAKE3-128 of the `.pza` each one has to give: each is compressed,
  compared with it and extracted back.
- **`pza --version`**: version, commit (from `PZA_COMMIT` at build time;
  `build.sh` takes it from git), build date, FPC, target, system, processor,
  `cpu_path: plain`, processors, default threads, `.pza` format.

## Nothing written that did not verify

- `a` writes the `.pza` only after it has decompressed its own stream and
  compared it with the input (unless `--no-verify`). Each deflate stream it
  keeps as its bytes was already rebuilt bit for bit from them and its
  recipe before it was taken; one that is not stays as it is.
- `x` validates the header, refuses a declared size above `--max-output`
  before decoding, decodes with that size as the cap, checks the size and
  the BLAKE3-128, and only then writes.
- Writing goes to a temporary in the same directory (`.pza-tmp-PID-N`),
  flushed to the disk (unless `--no-sync`) and renamed to the output only
  once it is complete; on Unix the directory is flushed after. Without `-f`
  the name is taken only if it is still free. A run cut short never leaves a
  partial file under the output's name; a temporary left by `kill -9` or a
  power cut is named by the next run that writes there, and deleted only
  with `--clean-temps`.
